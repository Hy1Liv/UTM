//
//  QEMUBridge.h
//  ePhone
//
//  C / Objective-C bridge between the SwiftUI app and a qemu-ios fork.
//
//  Link contract
//  -------------
//  The app loads the QEMU core at runtime with dlopen(). Drop a core built
//  with these hooks into the app bundle's Frameworks folder with one of these
//  names:
//
//      libqemu-system-aarch64.dylib      (JIT build, default)
//      libqemu-system-aarch64-jit.dylib  (JIT build, explicit)
//      libqemu-system-aarch64-interp.dylib (TCG interpreter build, no JIT)
//      libqemu-system-arm.dylib
//      libqemu-system-arm-jit.dylib
//      libqemu-system-arm-interp.dylib
//      libqemu-system-x86_64.dylib      (x86 core, TCG interpreter)
//      libqemu-system-x86_64-jit.dylib
//      libqemu-system-x86_64-interp.dylib
//
//  Required export (either name):
//      int qemu_main(int argc, const char *argv[]);
//      int ephone_qemu_main(int argc, const char *argv[]);
//
//  Required by the app's boot flow (the bridge loads without it, but the app
//  unloads the core and Boot stops):
//      int  ephone_qemu_framebuffer(EPhoneFrame *frame);
//
//  Optional exports (see QEMUBridge.m for typedefs):
//      int32_t ephone_qemu_copy_frame(uint8_t *dst, int32_t capacity,
//                                     int32_t *w, int32_t *h,
//                                     int32_t *stride, int32_t *format);
//      void ephone_qemu_touch(int slot, int down, int x, int y);
//      void ephone_qemu_key(int linuxKeyCode, int down);
//      void ephone_qemu_hmp(const char *command);
//
//  A core built after build 52 exports ephone_qemu_copy_frame. Older cores
//  still work through ephone_qemu_framebuffer. Each boot uses a fresh bundled
//  copy of the core (libqemu-system-<arch>-copy2.dylib, -copy3.dylib, ...)
//  because QEMU cannot be initialised twice in one loaded image.
//
//  A core without ephone_qemu_framebuffer is unloaded by the app and Boot does
//  not start, because ePhone does not fake a screen.
//
//  A stock qemu-ios build uses a different loader interface (qemu_ios_*) and
//  library name. It will not load unless it is built with these hooks.
//

#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Result of the executable-memory / debugger probe.
typedef struct {
    /// 1 only when a debugger is attached and executable memory is writable
    /// (JIT on). Executable memory alone does not turn JIT on.
    int32_t jit_active;
    /// 1 when the kernel reports CS_DEBUGGED for this process.
    int32_t cs_debugged;
    /// 1 when an RW page could be made executable (the W^X test). This alone
    /// does not mean JIT is on.
    int32_t executable_memory;
    /// Value of kern.secure_kernel, -1 when unavailable.
    int32_t secure_kernel;
} EPhoneJITStatus;

/// One guest framebuffer described by the QEMU core.
typedef struct {
    /// BGRA8888 pixels owned by the QEMU core. Valid until the next call.
    uint8_t * _Nullable bytes;
    int32_t width;
    int32_t height;
    int32_t bytesPerRow;
    /// 0 = BGRA8888, 1 = RGBA8888.
    int32_t pixelFormat;
    uint64_t frameIndex;
} EPhoneFrame;

/// Probes debugger attach and W^X state. Safe to call from any thread.
EPhoneJITStatus ephone_check_jit(void);

/// Short human readable summary of the last JIT probe.
const char *ephone_jit_summary(void);

/// Loads a QEMU core. Returns 1 on success, 0 when no core was found.
/// `binaryName` is "qemu-system-aarch64", "qemu-system-arm" or
/// "qemu-system-x86_64".
int ephone_qemu_load_core(const char *binaryName, int jitEnabled);

/// 1 when a core is loaded and qemu_main was resolved.
int ephone_qemu_core_available(void);

/// Absolute path of the loaded core, or an empty string.
const char *ephone_qemu_core_path(void);

/// Unloads the core when the machine is stopped. No effect while running.
void ephone_qemu_unload_core(void);

/// Starts qemu_main on a dedicated detached thread. `arguments` holds the
/// command line separated by newline characters. Returns 0 when started.
int ephone_qemu_start_lines(const char * _Nonnull arguments);

/// Asks QEMU to quit through its monitor and waits up to 3 seconds.
void ephone_qemu_stop(void);

/// 1 while the QEMU thread is alive.
int ephone_qemu_is_running(void);

/// 1 when the most recent QEMU thread ended with exit code 0 (the guest
/// powered off), 0 when it ended with an error or has not ended yet.
int ephone_qemu_last_exit_clean(void);

/// Injects one contact of an absolute multi-touch screen.
void ephone_qemu_send_touch(int slot, int down, int x, int y);

/// Injects a guest input key code (102 home, 158 back, 116 power, 114/115 volume).
void ephone_qemu_send_key(int linuxKeyCode, int down);

/// Runs one HMP command ("savevm name", "loadvm name", "quit").
/// Returns 1 when the core accepted the command.
int ephone_qemu_send_hmp(const char *command);

/// Legacy descriptor call kept for older cores. Returns 1 when a frame is
/// available. The byte pointer belongs to the core and can be freed by the
/// next frame, so use ephone_qemu_copy_frame for pixels.
int ephone_qemu_get_frame(EPhoneFrame *frame);

/// Copies the newest guest frame into `destination` (tightly packed BGRA or
/// RGBA, 4 bytes per pixel). Returns the byte count needed, or 0 when there
/// is no guest frame. Pixels are copied only when `destination` is not NULL
/// and `capacity` is large enough. The copy happens under the core's display
/// lock, so the bytes are safe as soon as the call returns.
int32_t ephone_qemu_copy_frame(uint8_t * _Nullable destination, int32_t capacity,
                               int32_t * _Nullable width, int32_t * _Nullable height,
                               int32_t * _Nullable bytesPerRow, int32_t * _Nullable pixelFormat);

/// 1 when the loaded core exports a framebuffer provider.
int ephone_qemu_has_framebuffer(void);

/// 1 when the loaded core is a TCG interpreter build with no JIT backend.
/// Such a core needs `-accel tcg,thread=single`.
int ephone_qemu_interpreter_core(void);

/// Last bridge error, never NULL.
const char *ephone_qemu_last_error(void);

/// Memory headroom in bytes that iOS still lets this app use before it stops
/// the app. Returns 0 when the system does not report a value.
uint64_t ephone_available_memory(void);

NS_ASSUME_NONNULL_END
