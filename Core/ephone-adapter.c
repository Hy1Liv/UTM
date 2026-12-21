/*
 * ePhone adapter for the UTM QEMU shared library on iOS.
 *
 * The app loads one dylib copy and calls qemu_main() plus the ephone_qemu_*
 * hooks. QEMU's shared-lib build exports qemu_init(), qemu_main_loop() and
 * qemu_cleanup(), but not a qemu_main() and no framebuffer. This file is
 * compiled into the QEMU dylib (ui/ephone-adapter.c) and supplies both.
 *
 * Display: a DisplayChangeListener copies each completed guest surface into a
 * tightly packed BGRA buffer. The app copies that buffer with
 * ephone_qemu_copy_frame() while the display lock is held. No GPU and no
 * window are involved. Placeholder surfaces are never published, so the app
 * never shows a fake screen.
 *
 * Input: touch arrives in guest pixels and is queued as an absolute pointer
 * under the BQL. Keys use QEMU's own QKeyCode names.
 *
 * Locking: touch and key take ephoneHookLock and then the BQL. The QEMU main
 * thread releases the BQL before it closes the hooks, so the order is always
 * ephoneHookLock -> BQL and never the reverse. Frame reads only take the
 * display lock, which the QEMU thread never waits on while holding another
 * lock that the app needs.
 *
 * Exit: QEMU is built with ephone-exit.h, which sends exit() to
 * ephone_qemu_exit(). A fatal QEMU error returns from qemu_main() with a
 * non-zero code instead of terminating the iOS app.
 *
 * Stop: a quit request that arrives while qemu_init() is still running is
 * remembered and applied as soon as the machine is open, so a closed screen
 * cannot leave a machine running in the background.
 *
 * This file is part of ePhone and is GPL-2.0-or-later, like QEMU.
 */

#include "qemu/osdep.h"
#include "qemu/main-loop.h"
#include "qemu/thread.h"
#include "system/system.h"
#include "system/runstate.h"
#include "ui/console.h"
#include "ui/input.h"
#include "ui/surface.h"
#include "qapi/qapi-types-ui.h"
#include "qapi/qapi-types-run-state.h"
#include "qapi/util.h"

#include <pthread.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

/* The app resolves this symbol from the shared library. */
int qemu_main(int argc, const char *argv[]);

/* From util/ephone-exit.c (libqemuutil): routes exit() to a handler. */
void ephone_qemu_set_exit_handler(void (*handler)(int));

/* Must match EPhoneFrame in ePhone/Services/QEMUBridge.h. */
typedef struct {
    uint8_t *bytes;
    int32_t width;
    int32_t height;
    int32_t bytesPerRow;
    int32_t pixelFormat;
    uint64_t frameIndex;
} EPhoneFrame;

typedef struct {
    DisplayChangeListener dcl;
    pthread_mutex_t lock;
    DisplaySurface *surface;
    uint8_t *pixels;
    size_t pixelsSize;
    int width;
    int height;
    int stride;
    int pixelFormat;
    uint64_t sequence;
    bool inited;
    bool haveFrame;
} EPhoneDisplay;

static EPhoneDisplay ephoneDisplay = {
    .lock = PTHREAD_MUTEX_INITIALIZER,
};

/* Serialises touch/key hooks with the hook close on the QEMU thread. */
static pthread_mutex_t ephoneHookLock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic bool ephoneCoreOpen = false;
static _Atomic bool ephonePendingQuit = false;

/* Set only on the QEMU thread while qemu_main() is active. */
static _Thread_local jmp_buf *ephoneExitJump = NULL;
static _Thread_local int ephoneExitCode = 0;

static int ephone_format_from_pixman(pixman_format_code_t format)
{
    /* 0 = BGRA (the app's native Metal order), 1 = RGBA. */
    switch (format) {
    case PIXMAN_r8g8b8x8:
    case PIXMAN_r8g8b8a8:
        return 1;
    default:
        return 0;
    }
}

/* Caller holds ephoneDisplay.lock. */
static void ephone_copy_surface_locked(DisplaySurface *surface)
{
    /* QEMU shows a placeholder surface ("Display output is not active.")
     * until the guest turns on a scanout. It is not guest pixels. */
    if (surface == NULL || surface_is_placeholder(surface)) {
        return;
    }

    enum {
        EPHONE_MAX_DIM = 8192,
        EPHONE_MAX_FRAME_BYTES = 64 * 1024 * 1024,
    };

    int width = surface_width(surface);
    int height = surface_height(surface);
    int sourceStride = surface_stride(surface);
    const uint8_t *source = surface_data(surface);
    /* Refuse a resolution or stride that the app cannot draw, before any
     * allocation, so a bad guest mode cannot exhaust memory. */
    if (source == NULL || width <= 0 || height <= 0 ||
        width > EPHONE_MAX_DIM || height > EPHONE_MAX_DIM ||
        sourceStride <= 0 || (size_t)sourceStride < (size_t)width * 4) {
        return;
    }

    size_t rowBytes = (size_t)width * 4;
    size_t needed = rowBytes * (size_t)height;
    if (needed > EPHONE_MAX_FRAME_BYTES) {
        return;
    }
    if (needed > ephoneDisplay.pixelsSize) {
        uint8_t *grown = g_realloc(ephoneDisplay.pixels, needed);
        if (grown == NULL) {
            return;
        }
        ephoneDisplay.pixels = grown;
        ephoneDisplay.pixelsSize = needed;
    }

    for (int row = 0; row < height; row++) {
        memcpy(ephoneDisplay.pixels + (size_t)row * rowBytes,
               source + (size_t)row * sourceStride, rowBytes);
    }

    ephoneDisplay.width = width;
    ephoneDisplay.height = height;
    ephoneDisplay.stride = (int)rowBytes;
    ephoneDisplay.pixelFormat = ephone_format_from_pixman(surface_format(surface));
    ephoneDisplay.sequence++;
    ephoneDisplay.haveFrame = true;
}

static void ephone_dpy_gfx_update(DisplayChangeListener *dcl,
                                  int x, int y, int w, int h)
{
    (void)dcl;
    (void)x;
    (void)y;
    (void)w;
    (void)h;

    pthread_mutex_lock(&ephoneDisplay.lock);
    if (ephoneDisplay.surface != NULL && !surface_is_placeholder(ephoneDisplay.surface)) {
        ephone_copy_surface_locked(ephoneDisplay.surface);
    }
    pthread_mutex_unlock(&ephoneDisplay.lock);
}

static void ephone_dpy_gfx_switch(DisplayChangeListener *dcl,
                                  DisplaySurface *newSurface)
{
    (void)dcl;

    pthread_mutex_lock(&ephoneDisplay.lock);
    if (newSurface == NULL || surface_is_placeholder(newSurface)) {
        /* Keep the last real guest frame (if any) and never publish the
         * placeholder. The app shows its own waiting overlay until a real
         * scanout arrives. */
        ephoneDisplay.surface = NULL;
        pthread_mutex_unlock(&ephoneDisplay.lock);
        return;
    }
    ephoneDisplay.surface = newSurface;
    ephone_copy_surface_locked(newSurface);
    pthread_mutex_unlock(&ephoneDisplay.lock);
}

static bool ephone_dpy_gfx_check_format(DisplayChangeListener *dcl,
                                        pixman_format_code_t format)
{
    (void)dcl;
    /* virtio-gpu gives 32-bit surfaces; these are the two byte orders we map. */
    return format == PIXMAN_x8r8g8b8 || format == PIXMAN_a8r8g8b8 ||
           format == PIXMAN_x8b8g8r8 || format == PIXMAN_a8b8g8r8 ||
           format == PIXMAN_r8g8b8x8 || format == PIXMAN_r8g8b8a8;
}

static void ephone_dpy_refresh(DisplayChangeListener *dcl)
{
    graphic_hw_update(dcl->con);
}

static const DisplayChangeListenerOps ephoneDclOps = {
    .dpy_name = "ephone",
    .dpy_refresh = ephone_dpy_refresh,
    .dpy_gfx_update = ephone_dpy_gfx_update,
    .dpy_gfx_switch = ephone_dpy_gfx_switch,
    .dpy_gfx_check_format = ephone_dpy_gfx_check_format,
};

/* Called on the QEMU thread before any machine exists. */
static void ephone_display_reset(void)
{
    pthread_mutex_lock(&ephoneDisplay.lock);
    g_free(ephoneDisplay.pixels);
    ephoneDisplay.pixels = NULL;
    ephoneDisplay.pixelsSize = 0;
    ephoneDisplay.width = 0;
    ephoneDisplay.height = 0;
    ephoneDisplay.stride = 0;
    ephoneDisplay.pixelFormat = 0;
    ephoneDisplay.surface = NULL;
    ephoneDisplay.haveFrame = false;
    ephoneDisplay.inited = false;
    ephoneDisplay.dcl.con = NULL;
    pthread_mutex_unlock(&ephoneDisplay.lock);
}

/* Called on the QEMU thread after the hooks are closed. The listener itself
 * is removed by QEMU's console cleanup. */
static void ephone_display_close(void)
{
    pthread_mutex_lock(&ephoneDisplay.lock);
    ephoneDisplay.surface = NULL;
    ephoneDisplay.haveFrame = false;
    ephoneDisplay.inited = false;
    pthread_mutex_unlock(&ephoneDisplay.lock);
}

/* Called on the QEMU thread after qemu_init(), which holds the BQL. */
static void ephone_display_init(void)
{
    if (ephoneDisplay.inited) {
        return;
    }

    ephoneDisplay.dcl.ops = &ephoneDclOps;
    ephoneDisplay.dcl.con = qemu_console_lookup_by_index(0);
    if (ephoneDisplay.dcl.con == NULL) {
        fprintf(stderr, "[ephone] no graphics console; "
                        "add -device virtio-gpu-pci\n");
        return;
    }

    register_displaychangelistener(&ephoneDisplay.dcl);
    pthread_mutex_lock(&ephoneDisplay.lock);
    ephoneDisplay.inited = true;
    pthread_mutex_unlock(&ephoneDisplay.lock);
    fprintf(stderr, "[ephone] display listener attached\n");
}

/* Open the app hooks. A quit request made during init is applied now. */
static void ephone_api_open(void)
{
    atomic_store(&ephoneCoreOpen, true);
    if (atomic_exchange(&ephonePendingQuit, false)) {
        qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_UI);
    }
}

/* Close the app hooks after the main loop returned, with the BQL released.
 * Waits for a hook that is inside a QEMU call to finish first. */
static void ephone_api_close_normal(void)
{
    pthread_mutex_lock(&ephoneHookLock);
    atomic_store(&ephoneCoreOpen, false);
    pthread_mutex_unlock(&ephoneHookLock);
}

/* Error path jumped out of qemu_init(); never wait on a lock here. */
static void ephone_api_close_from_exit(void)
{
    atomic_store(&ephoneCoreOpen, false);
}

/* ------------------------------------------------------------------ entry */

/*
 * exit() handler registered with util/ephone-exit.c. A fatal error on the
 * QEMU thread jumps back to qemu_main() and becomes a normal non-zero return.
 * A call from another thread ends only that thread; the app stays alive.
 */
static void ephone_exit_handler(int status)
{
    jmp_buf *jump = ephoneExitJump;
    if (jump != NULL) {
        ephoneExitCode = status;
        ephoneExitJump = NULL;
        longjmp(*jump, 1);
    }
    pthread_exit((void *)(intptr_t)(status == 0 ? 1 : status));
}

int qemu_main(int argc, const char *argv[])
{
    jmp_buf jump;

    ephone_api_close_from_exit();
    ephone_display_reset();
    ephone_qemu_set_exit_handler(ephone_exit_handler);
    ephoneExitCode = 0;
    ephoneExitJump = &jump;

    if (setjmp(jump) != 0) {
        int code = ephoneExitCode == 0 ? 1 : ephoneExitCode;
        ephoneExitJump = NULL;
        ephone_api_close_from_exit();
        ephone_display_close();
        fprintf(stderr, "[ephone] QEMU stopped itself with code %d\n", code);
        return code;
    }

    qemu_init(argc, (char **)argv);
    /* qemu_init() returns holding the BQL and with the console created. */
    ephone_display_init();
    ephone_api_open();
    qemu_main_loop();
    /* qemu_main_loop() returns holding the BQL. Release it before taking the
     * hook lock, so the order is always hookLock -> BQL. */
    bql_unlock();
    ephone_api_close_normal();
    ephone_display_close();
    bql_lock();
    qemu_cleanup(0);
    bql_unlock();
    ephoneExitJump = NULL;
    return 0;
}


/* ------------------------------------------------------------ framebuffer */

int ephone_qemu_framebuffer(EPhoneFrame *frame)
{
    if (frame == NULL || !atomic_load(&ephoneCoreOpen)) {
        return 0;
    }

    pthread_mutex_lock(&ephoneDisplay.lock);
    if (!ephoneDisplay.inited || !ephoneDisplay.haveFrame || ephoneDisplay.pixels == NULL) {
        pthread_mutex_unlock(&ephoneDisplay.lock);
        return 0;
    }

    frame->bytes = ephoneDisplay.pixels;
    frame->width = ephoneDisplay.width;
    frame->height = ephoneDisplay.height;
    frame->bytesPerRow = ephoneDisplay.stride;
    frame->pixelFormat = ephoneDisplay.pixelFormat;
    frame->frameIndex = ephoneDisplay.sequence;
    pthread_mutex_unlock(&ephoneDisplay.lock);
    return 1;
}

/*
 * Copies the newest guest frame into destination while the display lock is
 * held, so a realloc in the QEMU thread can never free the bytes under the
 * caller. Returns the byte count needed (0 when no guest frame exists). When
 * destination is NULL or too small, nothing is copied but the needed size and
 * the frame size fields are still returned.
 */
int32_t ephone_qemu_copy_frame(uint8_t *destination, int32_t capacity,
                               int32_t *width, int32_t *height,
                               int32_t *bytesPerRow, int32_t *pixelFormat)
{
    if (width != NULL) {
        *width = 0;
    }
    if (height != NULL) {
        *height = 0;
    }
    if (bytesPerRow != NULL) {
        *bytesPerRow = 0;
    }
    if (pixelFormat != NULL) {
        *pixelFormat = 0;
    }
    if (!atomic_load(&ephoneCoreOpen)) {
        return 0;
    }

    pthread_mutex_lock(&ephoneDisplay.lock);
    if (!ephoneDisplay.inited || !ephoneDisplay.haveFrame ||
        ephoneDisplay.pixels == NULL || ephoneDisplay.width <= 0 ||
        ephoneDisplay.height <= 0 || ephoneDisplay.stride <= 0) {
        pthread_mutex_unlock(&ephoneDisplay.lock);
        return 0;
    }

    int64_t needed64 = (int64_t)ephoneDisplay.stride * (int64_t)ephoneDisplay.height;
    if (needed64 <= 0 || needed64 > 64 * 1024 * 1024) {
        pthread_mutex_unlock(&ephoneDisplay.lock);
        return 0;
    }
    int32_t needed = (int32_t)needed64;

    if (width != NULL) {
        *width = ephoneDisplay.width;
    }
    if (height != NULL) {
        *height = ephoneDisplay.height;
    }
    if (bytesPerRow != NULL) {
        *bytesPerRow = ephoneDisplay.stride;
    }
    if (pixelFormat != NULL) {
        *pixelFormat = ephoneDisplay.pixelFormat;
    }
    if (destination != NULL && capacity >= needed) {
        memcpy(destination, ephoneDisplay.pixels, (size_t)needed);
    }
    pthread_mutex_unlock(&ephoneDisplay.lock);
    return needed;
}

/* ----------------------------------------------------------------- input */

static bool ephone_hook_enter(void)
{
    if (!atomic_load(&ephoneCoreOpen)) {
        return false;
    }
    pthread_mutex_lock(&ephoneHookLock);
    if (!atomic_load(&ephoneCoreOpen)) {
        pthread_mutex_unlock(&ephoneHookLock);
        return false;
    }
    return true;
}

static void ephone_hook_leave(void)
{
    pthread_mutex_unlock(&ephoneHookLock);
}

void ephone_qemu_touch(int slot, int down, int x, int y)
{
    (void)slot;
    if (!ephone_hook_enter()) {
        return;
    }

    bql_lock();
    QemuConsole *con = qemu_console_lookup_by_index(0);
    int width = con ? qemu_console_get_width(con, 0) : 0;
    int height = con ? qemu_console_get_height(con, 0) : 0;
    if (con != NULL && width > 0 && height > 0) {
        if (x < 0) {
            x = 0;
        } else if (x >= width) {
            x = width - 1;
        }
        if (y < 0) {
            y = 0;
        } else if (y >= height) {
            y = height - 1;
        }
        qemu_input_queue_abs(con, INPUT_AXIS_X, x, 0, width);
        qemu_input_queue_abs(con, INPUT_AXIS_Y, y, 0, height);
        qemu_input_queue_btn(con, INPUT_BUTTON_LEFT, down != 0);
        qemu_input_event_sync();
    }
    bql_unlock();
    ephone_hook_leave();
}

void ephone_qemu_key(int keyCode, int down)
{
    const char *name = NULL;
    switch (keyCode) {
    case 102: name = "ac_home"; break;    /* KEY_HOMEPAGE: Android HOME */
    case 158: name = "ac_back"; break;    /* KEY_BACK */
    case 116: name = "power"; break;      /* KEY_POWER */
    case 115: name = "volumeup"; break;   /* KEY_VOLUMEUP */
    case 114: name = "volumedown"; break; /* KEY_VOLUMEDOWN */
    default: return;
    }

    int qcode = qapi_enum_parse(&QKeyCode_lookup, name, -1, NULL);
    if (qcode < 0) {
        return;
    }
    if (!ephone_hook_enter()) {
        return;
    }

    bql_lock();
    QemuConsole *con = qemu_console_lookup_by_index(0);
    if (con != NULL) {
        qemu_input_event_send_key_qcode(con, (QKeyCode)qcode, down != 0);
    }
    bql_unlock();
    ephone_hook_leave();
}

/* Asks QEMU to quit. During init the request is kept and applied at open. */
void ephone_qemu_quit(void)
{
    atomic_store(&ephonePendingQuit, true);
    if (atomic_load(&ephoneCoreOpen)) {
        atomic_store(&ephonePendingQuit, false);
        qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_UI);
    }
}

/* 1 when this core has no JIT backend and needs the single-threaded
 * interpreter accelerator. The app must not ask for thread=multi here. */
int ephone_qemu_is_interpreter(void)
{
#ifdef CONFIG_TCG_INTERPRETER
    return 1;
#else
    return 0;
#endif
}
