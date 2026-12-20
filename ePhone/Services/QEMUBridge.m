//
//  QEMUBridge.m
//  ePhone
//
//  Runtime bridge to a QEMU core. No QEMU symbol is linked at build time,
//  so the app builds and runs before the core libraries are added. When the
//  libraries are present they are loaded with dlopen() and driven by the
//  command line built in QEMUEngineManager.
//

#import "QEMUBridge.h"

#import <dlfcn.h>
#import <os/proc.h>
#import <pthread.h>
#import <stdatomic.h>
#import <stdlib.h>
#import <string.h>
#import <sys/mman.h>
#import <sys/sysctl.h>
#import <unistd.h>

typedef int (*EPhoneCSOpsFn)(pid_t pid, unsigned int operation, void *buffer, size_t size);
typedef int (*EPhoneQemuMainFn)(int argc, const char *argv[]);
typedef int (*EPhoneFramebufferFn)(EPhoneFrame *frame);
typedef void (*EPhoneTouchFn)(int slot, int down, int x, int y);
typedef void (*EPhoneKeyFn)(int keyCode, int down);
typedef void (*EPhoneHMPFn)(const char *command);
typedef void (*EPhoneQuitFn)(void);
typedef int (*EPhoneInterpreterFn)(void);

static const unsigned int kCSOpsStatus = 0;
static const uint32_t kCSDebugged = 0x10000000u;

static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static char gError[2048] = "No QEMU core loaded.";
static char gJITSummary[256] = "JIT status not probed.";
static char gCorePath[PATH_MAX] = "";
static char gLoadedBinaryName[64] = "";

static void *gLibraryHandle = NULL;
static EPhoneQemuMainFn gQemuMain = NULL;
static EPhoneFramebufferFn gFramebuffer = NULL;
static EPhoneTouchFn gTouch = NULL;
static EPhoneKeyFn gKey = NULL;
static EPhoneHMPFn gHMP = NULL;
static EPhoneQuitFn gQuit = NULL;
static EPhoneInterpreterFn gIsInterpreter = NULL;

static _Atomic int gRunning = 0;
static int gArgCount = 0;
static char **gArguments = NULL;

#pragma mark - Helpers

static void ephoneSetError(NSString *message) {
    pthread_mutex_lock(&gLock);
    snprintf(gError, sizeof(gError), "%s", message.UTF8String ?: "");
    pthread_mutex_unlock(&gLock);
}

static int ephoneReadIntSysctl(const char *name, int *value) {
    int result = 0;
    size_t size = sizeof(result);
    if (sysctlbyname(name, &result, &size, NULL, 0) != 0) {
        return 0;
    }
    *value = result;
    return 1;
}

static int ephoneCanMakeExecutableMemory(void) {
    long pageSize = sysconf(_SC_PAGESIZE);
    if (pageSize <= 0) {
        pageSize = 4096;
    }

    void *page = mmap(NULL, (size_t)pageSize, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (page == MAP_FAILED) {
        return 0;
    }

    /* Write a single "ret" instruction, then ask the kernel to make it
       executable. On a locked-down device this fails with EPERM. */
    ((uint8_t *)page)[0] = 0xC3;
    int executable = mprotect(page, (size_t)pageSize, PROT_READ | PROT_EXEC) == 0;
    munmap(page, (size_t)pageSize);
    return executable ? 1 : 0;
}

#pragma mark - JIT probe

EPhoneJITStatus ephone_check_jit(void) {
    EPhoneJITStatus status;
    memset(&status, 0, sizeof(status));

    int secureKernel = -1;
    if (ephoneReadIntSysctl("kern.secure_kernel", &secureKernel)) {
        status.secure_kernel = secureKernel;
    }

    EPhoneCSOpsFn csops = (EPhoneCSOpsFn)dlsym(RTLD_DEFAULT, "csops");
    uint32_t flags = 0;
    if (csops != NULL) {
        if (csops(getpid(), kCSOpsStatus, &flags, sizeof(flags)) == 0) {
            status.cs_debugged = (flags & kCSDebugged) ? 1 : 0;
        }
    }

    status.executable_memory = ephoneCanMakeExecutableMemory();
    /* JIT is on only when a debugger is attached AND an executable page could
       be created. The memory test alone is not JIT: a development-signed app
       often passes it without any debugger, and the shipped core is an
       interpreter anyway. */
    status.jit_active = (status.cs_debugged && status.executable_memory) ? 1 : 0;

    const char *debuggerText = status.cs_debugged ? "debugger attached" : "no debugger";
    const char *memoryText = status.executable_memory ? "executable memory writable" : "W^X enforced";
    const char *kernelText = secureKernel == 0 ? "secure_kernel off" : "secure_kernel on";

    pthread_mutex_lock(&gLock);
    snprintf(gJITSummary, sizeof(gJITSummary), "%s, %s, %s",
             status.jit_active ? "JIT on" : "JIT off",
             debuggerText, memoryText);
    pthread_mutex_unlock(&gLock);

    (void)kernelText;
    return status;
}

const char *ephone_jit_summary(void) {
    pthread_mutex_lock(&gLock);
    const char *copy = gJITSummary;
    pthread_mutex_unlock(&gLock);
    return copy;
}

#pragma mark - Core loading

static NSArray<NSString *> *ephoneCoreCandidates(NSString *binaryName, BOOL jitEnabled) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (jitEnabled) {
        [names addObject:[NSString stringWithFormat:@"%@-jit", binaryName]];
    } else {
        [names addObject:[NSString stringWithFormat:@"%@-interp", binaryName]];
    }
    [names addObject:binaryName];
    return names;
}

static NSArray<NSString *> *ephoneSearchDirectories(void) {
    NSMutableArray<NSString *> *directories = [NSMutableArray array];
    NSBundle *bundle = [NSBundle mainBundle];

    NSString *privateFrameworks = bundle.privateFrameworksPath;
    if (privateFrameworks.length > 0) {
        [directories addObject:privateFrameworks];
    }

    NSString *frameworks = [bundle.bundlePath stringByAppendingPathComponent:@"Frameworks"];
    [directories addObject:frameworks];

    NSString *resourcePath = bundle.resourcePath;
    if (resourcePath.length > 0) {
        [directories addObject:resourcePath];
        [directories addObject:[resourcePath stringByAppendingPathComponent:@"qemu"]];
    }

    [directories addObject:@"/usr/lib"];
    [directories addObject:@"/usr/local/lib"];

    NSArray<NSString *> *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    for (NSString *document in documents) {
        [directories addObject:[document stringByAppendingPathComponent:@"cores"]];
        [directories addObject:document];
    }

    return directories;
}

int ephone_qemu_load_core(const char *binaryName, int jitEnabled) {
    if (binaryName == NULL) {
        ephoneSetError(@"The QEMU core name is empty.");
        return 0;
    }

    char requestedKey[80];
    snprintf(requestedKey, sizeof(requestedKey), "%s%s", binaryName, jitEnabled ? "-jit" : "-interp");

    pthread_mutex_lock(&gLock);
    if (gLibraryHandle != NULL && gQemuMain != NULL) {
        if (strcmp(gLoadedBinaryName, requestedKey) == 0) {
            pthread_mutex_unlock(&gLock);
            return 1;
        }
        if (atomic_load(&gRunning)) {
            pthread_mutex_unlock(&gLock);
            ephoneSetError(@"Stop the running machine before loading a core for another brand or JIT mode.");
            return 0;
        }
        dlclose(gLibraryHandle);
        gLibraryHandle = NULL;
        gQemuMain = NULL;
        gFramebuffer = NULL;
        gTouch = NULL;
        gKey = NULL;
        gHMP = NULL;
        gQuit = NULL;
        gIsInterpreter = NULL;
        gLoadedBinaryName[0] = '\0';
        gCorePath[0] = '\0';
    }
    pthread_mutex_unlock(&gLock);

    NSString *baseName = [NSString stringWithUTF8String:binaryName];
    NSArray<NSString *> *names = ephoneCoreCandidates(baseName, jitEnabled != 0);
    NSArray<NSString *> *directories = ephoneSearchDirectories();

    NSMutableArray<NSString *> *loadErrors = [NSMutableArray array];
    BOOL foundCandidate = NO;

    for (NSString *name in names) {
        NSString *fileName = [NSString stringWithFormat:@"lib%@.dylib", name];
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        for (NSString *directory in directories) {
            [paths addObject:[directory stringByAppendingPathComponent:fileName]];
        }
        [paths addObject:fileName];

        for (NSString *path in paths) {
            BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
            if (exists) {
                foundCandidate = YES;
            }
            dlerror();
            void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
            if (handle == NULL) {
                const char *loadError = dlerror();
                if (exists) {
                    [loadErrors addObject:[NSString stringWithFormat:@"%@: %@", path,
                        loadError ? [NSString stringWithUTF8String:loadError] : @"unknown load error"]];
                }
                continue;
            }

            EPhoneQemuMainFn mainSymbol = (EPhoneQemuMainFn)dlsym(handle, "qemu_main");
            if (mainSymbol == NULL) {
                mainSymbol = (EPhoneQemuMainFn)dlsym(handle, "ephone_qemu_main");
            }
            if (mainSymbol == NULL) {
                if (exists) {
                    [loadErrors addObject:[NSString stringWithFormat:@"%@: loaded, but it exports no qemu_main", path]];
                }
                dlclose(handle);
                continue;
            }

            pthread_mutex_lock(&gLock);
            gLibraryHandle = handle;
            gQemuMain = mainSymbol;
            gFramebuffer = (EPhoneFramebufferFn)dlsym(handle, "ephone_qemu_framebuffer");
            gTouch = (EPhoneTouchFn)dlsym(handle, "ephone_qemu_touch");
            gKey = (EPhoneKeyFn)dlsym(handle, "ephone_qemu_key");
            gHMP = (EPhoneHMPFn)dlsym(handle, "ephone_qemu_hmp");
            gQuit = (EPhoneQuitFn)dlsym(handle, "ephone_qemu_quit");
            gIsInterpreter = (EPhoneInterpreterFn)dlsym(handle, "ephone_qemu_is_interpreter");
            snprintf(gCorePath, sizeof(gCorePath), "%s", path.UTF8String ?: "");
            snprintf(gLoadedBinaryName, sizeof(gLoadedBinaryName), "%s", requestedKey);
            snprintf(gError, sizeof(gError), "%s", "QEMU core loaded.");
            pthread_mutex_unlock(&gLock);

            return 1;
        }
    }

    NSString *message = nil;
    if (foundCandidate) {
        NSString *detail = loadErrors.lastObject ?: @"The core did not export qemu_main.";
        message = [NSString stringWithFormat:
            @"The QEMU core file is present, but it did not load. %@ The dylib must be signed with the same certificate as the app, and the Frameworks folder must be inside the signed app.",
            detail];
    } else {
        message = [NSString stringWithFormat:
            @"No QEMU core found. Add lib%@.dylib to the app's Frameworks folder.",
            jitEnabled ? [baseName stringByAppendingString:@"-jit"] : [baseName stringByAppendingString:@"-interp"]];
    }
    ephoneSetError(message);
    return 0;
}

int ephone_qemu_core_available(void) {
    int available = 0;
    pthread_mutex_lock(&gLock);
    available = (gLibraryHandle != NULL && gQemuMain != NULL) ? 1 : 0;
    pthread_mutex_unlock(&gLock);
    return available;
}

const char *ephone_qemu_core_path(void) {
    return gCorePath;
}

void ephone_qemu_unload_core(void) {
    if (atomic_load(&gRunning)) {
        return;
    }
    pthread_mutex_lock(&gLock);
    if (gLibraryHandle != NULL) {
        dlclose(gLibraryHandle);
        gLibraryHandle = NULL;
    }
    gQemuMain = NULL;
    gFramebuffer = NULL;
    gTouch = NULL;
    gKey = NULL;
    gHMP = NULL;
    gQuit = NULL;
    gIsInterpreter = NULL;
    gLoadedBinaryName[0] = '\0';
    gCorePath[0] = '\0';
    snprintf(gError, sizeof(gError), "%s", "No QEMU core loaded.");
    pthread_mutex_unlock(&gLock);
}

#pragma mark - Execution

static void *ephoneQemuThread(void *context) {
    (void)context;

    EPhoneQemuMainFn mainSymbol = NULL;
    pthread_mutex_lock(&gLock);
    mainSymbol = gQemuMain;
    pthread_mutex_unlock(&gLock);

    int exitCode = -1;
    if (mainSymbol != NULL) {
        exitCode = mainSymbol(gArgCount, (const char **)gArguments);
    }

    atomic_store(&gRunning, 0);
    char message[256];
    snprintf(message, sizeof(message), "QEMU exited with code %d.", exitCode);
    ephoneSetError([NSString stringWithUTF8String:message]);
    return NULL;
}

static void ephoneFreeArguments(void) {
    if (gArguments == NULL) {
        return;
    }
    for (int index = 0; index < gArgCount; index++) {
        free(gArguments[index]);
    }
    free(gArguments);
    gArguments = NULL;
    gArgCount = 0;
}

int ephone_qemu_start_lines(const char *arguments) {
    if (!ephone_qemu_core_available()) {
        ephoneSetError(@"Cannot start: no QEMU core is loaded.");
        return -1;
    }
    if (atomic_load(&gRunning)) {
        ephoneSetError(@"Cannot start: QEMU is already running.");
        return -2;
    }
    if (arguments == NULL || arguments[0] == '\0') {
        ephoneSetError(@"Cannot start: the argument list is empty.");
        return -3;
    }

    ephoneFreeArguments();

    NSString *joined = [NSString stringWithUTF8String:arguments];
    if (joined.length == 0) {
        ephoneSetError(@"Cannot start: the argument list is not valid UTF-8.");
        return -3;
    }
    NSArray<NSString *> *lines = [joined componentsSeparatedByString:@"\n"];
    int argc = (int)lines.count;
    /* QEMU parses argv[1..]. The app sends options only, so add a program
       name when the first line starts with a dash. */
    BOOL needsProgramName = (lines.count == 0 || [lines.firstObject hasPrefix:@"-"]);
    int offset = needsProgramName ? 1 : 0;
    int total = argc + offset;

    gArguments = calloc((size_t)total + 1, sizeof(char *));
    if (gArguments == NULL) {
        ephoneSetError(@"Cannot start: out of memory for the argument list.");
        return -4;
    }

    gArgCount = total;
    if (needsProgramName) {
        gArguments[0] = strdup("qemu-system-aarch64");
    }
    for (int index = 0; index < argc; index++) {
        gArguments[index + offset] = strdup(lines[(NSUInteger)index].UTF8String);
    }
    gArguments[total] = NULL;

    atomic_store(&gRunning, 1);

    pthread_t thread;
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    /* QEMU's main loop is not shy with stack. The default iOS stack is too small. */
    pthread_attr_setstacksize(&attributes, 16 * 1024 * 1024);
    int created = pthread_create(&thread, &attributes, ephoneQemuThread, NULL);
    pthread_attr_destroy(&attributes);
    if (created != 0) {
        atomic_store(&gRunning, 0);
        ephoneSetError(@"Cannot start: the QEMU thread was not created.");
        return -5;
    }
    pthread_detach(thread);
    return 0;
}

void ephone_qemu_stop(void) {
    EPhoneHMPFn hmp = NULL;
    EPhoneQuitFn quit = NULL;
    pthread_mutex_lock(&gLock);
    hmp = gHMP;
    quit = gQuit;
    pthread_mutex_unlock(&gLock);

    if (atomic_load(&gRunning)) {
        if (quit != NULL) {
            quit();
        } else if (hmp != NULL) {
            hmp("quit");
        }
    }

    for (int attempt = 0; attempt < 30; attempt++) {
        if (!atomic_load(&gRunning)) {
            return;
        }
        usleep(100 * 1000);
    }

    ephoneSetError(@"QEMU did not stop. The core must handle the monitor 'quit' command.");
}

int ephone_qemu_is_running(void) {
    return atomic_load(&gRunning) ? 1 : 0;
}

#pragma mark - Input and display

void ephone_qemu_send_touch(int slot, int down, int x, int y) {
    EPhoneTouchFn touch = NULL;
    pthread_mutex_lock(&gLock);
    touch = gTouch;
    pthread_mutex_unlock(&gLock);

    if (touch != NULL) {
        touch(slot, down, x, y);
    } else {
        ephoneSetError(@"The loaded core has no touch injection hook.");
    }
}

void ephone_qemu_send_key(int linuxKeyCode, int down) {
    EPhoneKeyFn key = NULL;
    pthread_mutex_lock(&gLock);
    key = gKey;
    pthread_mutex_unlock(&gLock);

    if (key != NULL) {
        key(linuxKeyCode, down);
    } else {
        ephoneSetError(@"The loaded core has no key injection hook.");
    }
}

int ephone_qemu_send_hmp(const char *command) {
    if (command == NULL) {
        return 0;
    }

    EPhoneHMPFn hmp = NULL;
    pthread_mutex_lock(&gLock);
    hmp = gHMP;
    pthread_mutex_unlock(&gLock);

    if (hmp == NULL) {
        ephoneSetError(@"The loaded core has no monitor hook.");
        return 0;
    }

    hmp(command);
    return 1;
}

int ephone_qemu_get_frame(EPhoneFrame *frame) {
    if (frame == NULL) {
        return 0;
    }

    EPhoneFramebufferFn provider = NULL;
    pthread_mutex_lock(&gLock);
    provider = gFramebuffer;
    pthread_mutex_unlock(&gLock);

    if (provider == NULL) {
        return 0;
    }

    EPhoneFrame current;
    memset(&current, 0, sizeof(current));
    if (provider(&current) != 1 || current.bytes == NULL || current.width <= 0 || current.height <= 0) {
        return 0;
    }

    *frame = current;
    return 1;
}

int ephone_qemu_has_framebuffer(void) {
    int available = 0;
    pthread_mutex_lock(&gLock);
    available = gFramebuffer != NULL ? 1 : 0;
    pthread_mutex_unlock(&gLock);
    return available;
}

int ephone_qemu_interpreter_core(void) {
    pthread_mutex_lock(&gLock);
    EPhoneInterpreterFn interp = gIsInterpreter;
    pthread_mutex_unlock(&gLock);
    return interp != NULL ? interp() : 0;
}

const char *ephone_qemu_last_error(void) {
    pthread_mutex_lock(&gLock);
    const char *copy = gError;
    pthread_mutex_unlock(&gLock);
    return copy;
}

uint64_t ephone_available_memory(void) {
    return (uint64_t)os_proc_available_memory();
}
