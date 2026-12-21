/*
 * ePhone iOS JIT memory for QEMU's TCG code buffer. See ephone-ios-jit.h.
 *
 * On iOS a sideloaded app cannot make its own executable memory. With
 * StikDebug attached, the app asks the debugger for an executable region
 * through a breakpoint protocol (brk #0xf00d, x16 = 1, x0 = 0, x1 = size),
 * then makes its own writable alias with vm_remap. QEMU writes translated
 * code through the RW alias and runs it through the RX alias, which is the
 * split-W^X layout TCG already uses (tcg_splitwx_diff).
 *
 * After a successful allocation StikDebug is told to detach (x16 = 0); the
 * mappings stay valid. Later JIT core copies receive the same region from the
 * app bridge instead of asking StikDebug again.
 *
 * The allocator first tries a local MAP_JIT or plain dual mapping. Those work
 * with Xcode or another debugger on systems without TXM, so they never send a
 * breakpoint to a debugger that does not expect one. If they fail, for example
 * on TXM, it sends the StikDebug breakpoint request. When no mapping can be
 * made, the allocation fails and the app bridge loads the interpreter core
 * instead.
 *
 * Derived from Husk's husk-ios-jit.c (GPL-2.0-or-later) and shadPS4's iOS
 * allocator. This file is part of ePhone and is GPL-2.0-or-later, like QEMU.
 */

#include "qemu/osdep.h"

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if defined(__APPLE__) && TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR && \
    !defined(CONFIG_TCG_INTERPRETER) && !defined(CONFIG_TCG_THREADED_INTERPRETER)

#include "ephone-ios-jit.h"

#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <unistd.h>

/* StikDebug's JIT "syscall": x16 = 1 asks the debugger to allocate x1 bytes
 * of RX memory, prepare every 16 KiB page, and return the address in x0.
 * Passing x0 = 0 asks the debugger to allocate the region. */
__attribute__((noinline, optnone, naked))
static void *ephone_jit26_prepare_region(void *, size_t)
{
    __asm__(
        "mov x16, #1\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

/* x16 = 0 tells StikDebug to detach. The RX mappings stay valid. */
__attribute__((noinline, optnone, naked))
static void ephone_jit26_detach(void)
{
    __asm__(
        "mov x16, #0\n"
        "brk #0xf00d\n"
        "ret\n"
    );
}

#define EPHONE_JIT_PAGE  16384u
#define EPHONE_JIT_ROUND (EPHONE_JIT_PAGE - 1u)
#define EPHONE_JIT_PAGE_MARKER 0x69
/* StikDebug's gdb-remote packets encode addresses in 9 hex digits. */
#define EPHONE_JIT_MAX_ADDRESS ((uintptr_t)1 << 36)

static pthread_mutex_t gJitLock = PTHREAD_MUTEX_INITIALIZER;
static EPhoneIOSJitMapping gPrewarmed;
static _Atomic(const char *) gJitRoute = "none";
static _Thread_local char gJitError[256];

static void ephone_jit_set_error(const char *message)
{
    snprintf(gJitError, sizeof(gJitError), "%s",
             message != NULL ? message : "JIT memory is not available.");
}

const char *ephone_ios_jit_last_error(void)
{
    return gJitError[0] != '\0' ? gJitError : "JIT memory is not available.";
}

const char *ephone_qemu_jit_route(void)
{
    return atomic_load(&gJitRoute);
}

/* ------------------------------------------------------------- trap guard */

/*
 * Set only while a breakpoint request is in flight on this thread. When no
 * debugger services the brk, the signal arrives here; skip the 4-byte brk and
 * return NULL in x0 instead of letting the SIGTRAP kill the app.
 */
static _Thread_local bool gExpectingJitTrap;
static struct sigaction gPrevSigTrap;
static struct sigaction gPrevSigBus;
static bool gTrapGuardInstalled;

static void ephone_jit_trap_handler(int sig, siginfo_t *info, void *context)
{
    (void)info;
    if (gExpectingJitTrap && context != NULL) {
        ucontext_t *uc = (ucontext_t *)context;
        uc->uc_mcontext->__ss.__pc += 4;
        uc->uc_mcontext->__ss.__x[0] = 0;
        return;
    }

    struct sigaction *previous = (sig == SIGTRAP) ? &gPrevSigTrap : &gPrevSigBus;
    sigaction(sig, previous, NULL);
    raise(sig);
}

static void ephone_jit_install_trap_guard(void)
{
    struct sigaction action;

    if (gTrapGuardInstalled) {
        return;
    }
    memset(&action, 0, sizeof(action));
    action.sa_flags = SA_SIGINFO;
    action.sa_sigaction = ephone_jit_trap_handler;
    sigemptyset(&action.sa_mask);
    sigaction(SIGTRAP, &action, &gPrevSigTrap);
    sigaction(SIGBUS, &action, &gPrevSigBus);
    gTrapGuardInstalled = true;
}

/* Tell StikDebug to detach. The guard skips the brk when no script answers. */
static void ephone_jit_detach(void)
{
    gExpectingJitTrap = true;
    ephone_jit26_detach();
    gExpectingJitTrap = false;
}

/* ---------------------------------------------------------------- self test */

static bool ephone_jit_page_is_executable(void *pointer)
{
    vm_address_t address = (vm_address_t)pointer;
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;

    if (vm_region_recurse_64(mach_task_self(), &address, &size, &depth,
                             (vm_region_recurse_info_t)&info, &count) != KERN_SUCCESS) {
        return false;
    }
    return (info.protection & VM_PROT_EXECUTE) != 0;
}

static _Thread_local sigjmp_buf gSelfTestJump;
static _Thread_local volatile sig_atomic_t gSelfTestRunning;

static void ephone_jit_selftest_fault(int sig)
{
    if (gSelfTestRunning) {
        siglongjmp(gSelfTestJump, 1);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

/* Write two instructions through the RW alias and call them through the RX
 * alias. The self routes check the kernel's execute permission first; the
 * StikDebug route has already verified every prepared page marker. */
static bool ephone_jit_selftest(uint8_t *rx, uint8_t *rw, bool check_execute)
{
    static const uint32_t code[2] = {
        0x52800540u, /* movz w0, #42 */
        0xD65F03C0u, /* ret */
    };
    struct sigaction action, oldBus, oldSegv, oldIll;
    bool ok = false;

    if (rx == NULL || rw == NULL) {
        return false;
    }
    if (check_execute && !ephone_jit_page_is_executable(rx)) {
        return false;
    }

    memset(&action, 0, sizeof(action));
    action.sa_handler = ephone_jit_selftest_fault;
    sigemptyset(&action.sa_mask);
    sigaction(SIGBUS, &action, &oldBus);
    sigaction(SIGSEGV, &action, &oldSegv);
    sigaction(SIGILL, &action, &oldIll);

    gSelfTestRunning = 1;
    if (sigsetjmp(gSelfTestJump, 1) == 0) {
        memcpy(rw, code, sizeof(code));
        sys_icache_invalidate(rx, sizeof(code));
        ok = ((int (*)(void))(void *)rx)() == 42;
    }
    gSelfTestRunning = 0;

    sigaction(SIGBUS, &oldBus, NULL);
    sigaction(SIGSEGV, &oldSegv, NULL);
    sigaction(SIGILL, &oldIll, NULL);
    return ok;
}

/* Writable alias of [rx, rx + size). Try near the RX view first, then
 * anywhere; TCG accepts any fixed delta between the two views. */
static uint8_t *ephone_jit_rw_alias(uint8_t *rx, size_t size)
{
    const uintptr_t step = 64u << 20;
    const uintptr_t reach = (uintptr_t)2 << 30;
    vm_address_t rw = 0;
    vm_prot_t cur = VM_PROT_NONE, max = VM_PROT_NONE;
    kern_return_t kr = KERN_NO_SPACE;

    for (uintptr_t off = 0; off <= reach && kr != KERN_SUCCESS; off += step) {
        for (int side = 0; side < 2 && kr != KERN_SUCCESS; side++) {
            uintptr_t want = side == 0 ? (uintptr_t)rx + size + off
                                       : (uintptr_t)rx - size - off;
            if (side == 1 && (uintptr_t)rx < size + off + step) {
                continue;
            }
            rw = (vm_address_t)want;
            kr = vm_remap(mach_task_self(), &rw, (vm_size_t)size, 0, VM_FLAGS_FIXED,
                          mach_task_self(), (vm_address_t)rx, FALSE, &cur, &max,
                          VM_INHERIT_NONE);
        }
    }
    if (kr != KERN_SUCCESS) {
        rw = 0;
        kr = vm_remap(mach_task_self(), &rw, (vm_size_t)size, 0, VM_FLAGS_ANYWHERE,
                      mach_task_self(), (vm_address_t)rx, FALSE, &cur, &max,
                      VM_INHERIT_NONE);
    }
    if (kr != KERN_SUCCESS) {
        return NULL;
    }
    if (vm_protect(mach_task_self(), rw, (vm_size_t)size, FALSE,
                   VM_PROT_READ | VM_PROT_WRITE) != KERN_SUCCESS) {
        vm_deallocate(mach_task_self(), rw, (vm_size_t)size);
        return NULL;
    }
    return (uint8_t *)rw;
}

/* -------------------------------------------------------------- allocation */

static EPhoneIOSJitMapping ephone_jit_trap_allocation(size_t bytes)
{
    EPhoneIOSJitMapping none = { NULL, NULL, 0 };
    void *rx = NULL;
    uint8_t *rw = NULL;
    size_t offset;

    ephone_jit_install_trap_guard();
    for (int attempt = 0; attempt < 2 && rx == NULL; attempt++) {
        if (attempt > 0) {
            usleep(50 * 1000);
        }
        gExpectingJitTrap = true;
        rx = ephone_jit26_prepare_region(NULL, bytes);
        gExpectingJitTrap = false;
    }
    if (rx == NULL) {
        return none;
    }
    if ((uintptr_t)rx >= EPHONE_JIT_MAX_ADDRESS) {
        fprintf(stderr, "[ephone-jit] StikDebug returned %p, above the 64 GiB packet limit\n", rx);
        ephone_jit_detach();
        vm_deallocate(mach_task_self(), (vm_address_t)rx, bytes);
        return none;
    }

    /* StikDebug's prepare step writes 0x69 at the start of every 16 KiB page.
     * Check all pages so a partial prepare is rejected before TCG runs. */
    for (offset = 0; offset < bytes; offset += EPHONE_JIT_PAGE) {
        if (((const volatile uint8_t *)rx)[offset] != EPHONE_JIT_PAGE_MARKER) {
            fprintf(stderr, "[ephone-jit] StikDebug page %zu of %zu was not prepared\n",
                    offset / EPHONE_JIT_PAGE, bytes / EPHONE_JIT_PAGE);
            ephone_jit_detach();
            vm_deallocate(mach_task_self(), (vm_address_t)rx, bytes);
            return none;
        }
    }

    rw = ephone_jit_rw_alias((uint8_t *)rx, bytes);
    if (rw == NULL) {
        ephone_jit_detach();
        vm_deallocate(mach_task_self(), (vm_address_t)rx, bytes);
        return none;
    }
    if (!ephone_jit_selftest((uint8_t *)rx, rw, false)) {
        ephone_jit_detach();
        vm_deallocate(mach_task_self(), (vm_address_t)rw, bytes);
        vm_deallocate(mach_task_self(), (vm_address_t)rx, bytes);
        return none;
    }

    /* Detach the debugger now. The mappings stay valid, and later JIT core
     * copies reuse this region through the app bridge. */
    ephone_jit_detach();

    fprintf(stderr, "[ephone-jit] StikDebug granted %zu MiB: rw=%p rx=%p\n",
            bytes >> 20, (void *)rw, rx);
    EPhoneIOSJitMapping mapping = { rw, (uint8_t *)rx, bytes };
    return mapping;
}

static EPhoneIOSJitMapping ephone_jit_self_allocation(size_t bytes)
{
    EPhoneIOSJitMapping none = { NULL, NULL, 0 };
    static const int firstProt[2] = {
        PROT_READ | PROT_WRITE | PROT_EXEC,
        PROT_READ | PROT_EXEC,
    };
    uint8_t *rx = NULL;
    uint8_t *rw = NULL;

    /* MAP_JIT: works when the process is debugged or has the
     * dynamic-codesigning entitlement. A refusal is harmless. */
    rx = mmap(NULL, bytes, PROT_READ | PROT_WRITE | PROT_EXEC,
              MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (rx != MAP_FAILED) {
        rw = ephone_jit_rw_alias(rx, bytes);
        if (rw != NULL &&
            vm_protect(mach_task_self(), (vm_address_t)rx, bytes, FALSE,
                       VM_PROT_READ | VM_PROT_EXECUTE) == KERN_SUCCESS &&
            ephone_jit_selftest(rx, rw, true)) {
            fprintf(stderr, "[ephone-jit] MAP_JIT %zu MiB: rw=%p rx=%p\n",
                    bytes >> 20, (void *)rw, (void *)rx);
            atomic_store(&gJitRoute, "MAP_JIT");
            EPhoneIOSJitMapping mapping = { rw, rx, bytes };
            return mapping;
        }
        if (rw != NULL) {
            vm_deallocate(mach_task_self(), (vm_address_t)rw, bytes);
        }
        munmap(rx, bytes);
    }

    /* Plain executable mapping: works when the process is marked debugged
     * on systems without TXM, or on a jailbroken device. */
    for (size_t layout = 0; layout < 2; layout++) {
        rx = mmap(NULL, bytes, firstProt[layout], MAP_PRIVATE | MAP_ANON, -1, 0);
        if (rx == MAP_FAILED) {
            continue;
        }
        rw = ephone_jit_rw_alias(rx, bytes);
        if (rw == NULL ||
            vm_protect(mach_task_self(), (vm_address_t)rx, bytes, FALSE,
                       VM_PROT_READ | VM_PROT_EXECUTE) != KERN_SUCCESS ||
            !ephone_jit_selftest(rx, rw, true)) {
            if (rw != NULL) {
                vm_deallocate(mach_task_self(), (vm_address_t)rw, bytes);
            }
            munmap(rx, bytes);
            continue;
        }
        fprintf(stderr, "[ephone-jit] plain executable mapping %zu MiB: rw=%p rx=%p\n",
                bytes >> 20, (void *)rw, (void *)rx);
        atomic_store(&gJitRoute, "plain");
        EPhoneIOSJitMapping mapping = { rw, rx, bytes };
        return mapping;
    }

    return none;
}

/* Caller holds gJitLock. Try the local routes first so a generic debugger
 * (Xcode, LLDB) or a non-TXM StikDebug session never sees brk #0xf00d. On TXM
 * those routes fail and StikDebug's allocator is used instead. */
static EPhoneIOSJitMapping ephone_jit_claim_locked(size_t bytes)
{
    EPhoneIOSJitMapping mapping = ephone_jit_self_allocation(bytes);
    if (mapping.rw_addr != NULL) {
        return mapping;
    }

    mapping = ephone_jit_trap_allocation(bytes);
    if (mapping.rw_addr != NULL) {
        atomic_store(&gJitRoute, "StikDebug");
        return mapping;
    }

    ephone_jit_set_error("StikDebug did not grant a JIT region and this process cannot make executable memory");
    fprintf(stderr, "[ephone-jit] JIT memory is not available (%s)\n",
            ephone_ios_jit_last_error());
    return mapping;
}

EPhoneIOSJitMapping ephone_ios_jit_allocate(size_t bytes)
{
    EPhoneIOSJitMapping none = { NULL, NULL, 0 };
    EPhoneIOSJitMapping mapping;

    if (bytes == 0) {
        return none;
    }
    bytes = (bytes + EPHONE_JIT_ROUND) & ~(size_t)EPHONE_JIT_ROUND;

    pthread_mutex_lock(&gJitLock);
    mapping = gPrewarmed;
    if (mapping.rw_addr != NULL && mapping.size >= bytes) {
        size_t offset = (mapping.size - bytes) & ~(size_t)EPHONE_JIT_ROUND;
        EPhoneIOSJitMapping slice = {
            mapping.rw_addr + offset,
            mapping.rx_addr + offset,
            bytes,
        };
        pthread_mutex_unlock(&gJitLock);
        return slice;
    }
    mapping = ephone_jit_claim_locked(bytes);
    if (mapping.rw_addr != NULL && gPrewarmed.rw_addr == NULL) {
        gPrewarmed = mapping;
    }
    pthread_mutex_unlock(&gJitLock);
    return mapping;
}

int ephone_qemu_prepare_jit(size_t bytes)
{
    EPhoneIOSJitMapping mapping;

    if (bytes == 0) {
        ephone_jit_set_error("JIT code buffer size is zero");
        return 0;
    }
    bytes = (bytes + EPHONE_JIT_ROUND) & ~(size_t)EPHONE_JIT_ROUND;

    pthread_mutex_lock(&gJitLock);
    if (gPrewarmed.rw_addr != NULL && gPrewarmed.size >= bytes) {
        pthread_mutex_unlock(&gJitLock);
        return 1;
    }
    mapping = ephone_jit_claim_locked(bytes);
    if (mapping.rw_addr != NULL) {
        gPrewarmed = mapping;
    }
    pthread_mutex_unlock(&gJitLock);
    return mapping.rw_addr != NULL ? 1 : 0;
}

void ephone_qemu_set_jit_mapping(void *rw, void *rx, size_t size)
{
    if (rw == NULL || rx == NULL || size == 0) {
        return;
    }
    pthread_mutex_lock(&gJitLock);
    if (gPrewarmed.rw_addr == NULL) {
        gPrewarmed.rw_addr = (uint8_t *)rw;
        gPrewarmed.rx_addr = (uint8_t *)rx;
        gPrewarmed.size = size;
        atomic_store(&gJitRoute, "session");
    }
    pthread_mutex_unlock(&gJitLock);
}

int ephone_qemu_get_jit_mapping(void **rw, void **rx, size_t *size)
{
    int ok = 0;

    pthread_mutex_lock(&gJitLock);
    if (gPrewarmed.rw_addr != NULL && gPrewarmed.rx_addr != NULL) {
        if (rw != NULL) {
            *rw = gPrewarmed.rw_addr;
        }
        if (rx != NULL) {
            *rx = gPrewarmed.rx_addr;
        }
        if (size != NULL) {
            *size = gPrewarmed.size;
        }
        ok = 1;
    }
    pthread_mutex_unlock(&gJitLock);
    return ok;
}

#else /* interpreter build, or a build host that is not iOS */

#include "ephone-ios-jit.h"

EPhoneIOSJitMapping ephone_ios_jit_allocate(size_t bytes)
{
    EPhoneIOSJitMapping none = { NULL, NULL, 0 };
    (void)bytes;
    return none;
}

const char *ephone_ios_jit_last_error(void)
{
    return "JIT is not available in this core";
}

const char *ephone_qemu_jit_route(void)
{
    return "none";
}

int ephone_qemu_prepare_jit(size_t bytes)
{
    (void)bytes;
    return 0;
}

void ephone_qemu_set_jit_mapping(void *rw, void *rx, size_t size)
{
    (void)rw;
    (void)rx;
    (void)size;
}

int ephone_qemu_get_jit_mapping(void **rw, void **rx, size_t *size)
{
    (void)rw;
    (void)rx;
    (void)size;
    return 0;
}

#endif
