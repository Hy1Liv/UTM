/*
 * ePhone adapter for the UTM QEMU shared library on iOS.
 *
 * The app loads one dylib and calls qemu_main() plus the ephone_qemu_* hooks.
 * QEMU's shared-lib build exports qemu_init(), qemu_main_loop() and
 * qemu_cleanup(), but not a qemu_main() and no framebuffer. This file is
 * compiled into the QEMU dylib (ui/ephone-adapter.c) and supplies both.
 *
 * Display: a DisplayChangeListener copies each completed guest surface into a
 * tightly packed BGRA buffer. The app reads that buffer with
 * ephone_qemu_framebuffer(). No GPU and no window are involved.
 *
 * Input: touch arrives in guest pixels and is queued as an absolute pointer
 * under the BQL. Keys use QEMU's own QKeyCode names.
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

#include <stdio.h>
#include <string.h>

/* The app resolves this symbol from the shared library. */
int qemu_main(int argc, const char *argv[]);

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
    QemuMutex lock;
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

static EPhoneDisplay ephoneDisplay;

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

    int width = surface_width(surface);
    int height = surface_height(surface);
    int sourceStride = surface_stride(surface);
    const uint8_t *source = surface_data(surface);
    if (source == NULL || width <= 0 || height <= 0 || sourceStride <= 0) {
        return;
    }

    size_t rowBytes = (size_t)width * 4;
    size_t needed = rowBytes * (size_t)height;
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

    qemu_mutex_lock(&ephoneDisplay.lock);
    if (ephoneDisplay.surface != NULL && !surface_is_placeholder(ephoneDisplay.surface)) {
        ephone_copy_surface_locked(ephoneDisplay.surface);
    }
    qemu_mutex_unlock(&ephoneDisplay.lock);
}

static void ephone_dpy_gfx_switch(DisplayChangeListener *dcl,
                                  DisplaySurface *newSurface)
{
    (void)dcl;

    qemu_mutex_lock(&ephoneDisplay.lock);
    if (newSurface == NULL || surface_is_placeholder(newSurface)) {
        /* Keep the last real guest frame (if any) and never publish the
         * placeholder. The app shows its own waiting overlay until a real
         * scanout arrives. */
        ephoneDisplay.surface = NULL;
        qemu_mutex_unlock(&ephoneDisplay.lock);
        return;
    }
    ephoneDisplay.surface = newSurface;
    ephone_copy_surface_locked(newSurface);
    qemu_mutex_unlock(&ephoneDisplay.lock);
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

static void ephone_display_init(void)
{
    if (ephoneDisplay.inited) {
        return;
    }

    qemu_mutex_init(&ephoneDisplay.lock);
    ephoneDisplay.dcl.ops = &ephoneDclOps;
    ephoneDisplay.dcl.con = qemu_console_lookup_by_index(0);
    if (ephoneDisplay.dcl.con == NULL) {
        fprintf(stderr, "[ephone] no graphics console; "
                        "add -device virtio-gpu-pci\n");
        return;
    }

    register_displaychangelistener(&ephoneDisplay.dcl);
    ephoneDisplay.inited = true;
    fprintf(stderr, "[ephone] display listener attached\n");
}

/* ------------------------------------------------------------------ entry */

int qemu_main(int argc, const char *argv[])
{
    qemu_init(argc, (char **)argv);
    /* qemu_init() returns holding the BQL and with the console created. */
    ephone_display_init();
    qemu_main_loop();
    qemu_cleanup(0);
    return 0;
}

/* ------------------------------------------------------------ framebuffer */

int ephone_qemu_framebuffer(EPhoneFrame *frame)
{
    if (frame == NULL || !ephoneDisplay.inited) {
        return 0;
    }

    qemu_mutex_lock(&ephoneDisplay.lock);
    if (!ephoneDisplay.haveFrame || ephoneDisplay.pixels == NULL) {
        qemu_mutex_unlock(&ephoneDisplay.lock);
        return 0;
    }

    frame->bytes = ephoneDisplay.pixels;
    frame->width = ephoneDisplay.width;
    frame->height = ephoneDisplay.height;
    frame->bytesPerRow = ephoneDisplay.stride;
    frame->pixelFormat = ephoneDisplay.pixelFormat;
    frame->frameIndex = ephoneDisplay.sequence;
    qemu_mutex_unlock(&ephoneDisplay.lock);
    return 1;
}

/* ----------------------------------------------------------------- input */

void ephone_qemu_touch(int slot, int down, int x, int y)
{
    (void)slot;
    if (!ephoneDisplay.inited) {
        return;
    }

    bql_lock();
    QemuConsole *con = qemu_console_lookup_by_index(0);
    int width = con ? qemu_console_get_width(con, 0) : ephoneDisplay.width;
    int height = con ? qemu_console_get_height(con, 0) : ephoneDisplay.height;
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
}

void ephone_qemu_key(int keyCode, int down)
{
    const char *name = NULL;
    switch (keyCode) {
    case 102: name = "home"; break;       /* KEY_HOME */
    case 158: name = "ac_back"; break;    /* KEY_BACK */
    case 116: name = "power"; break;      /* KEY_POWER */
    case 115: name = "volumeup"; break;   /* KEY_VOLUMEUP */
    case 114: name = "volumedown"; break; /* KEY_VOLUMEDOWN */
    default: return;
    }

    if (!ephoneDisplay.inited) {
        return;
    }

    int qcode = qapi_enum_parse(&QKeyCode_lookup, name, -1, NULL);
    if (qcode < 0) {
        return;
    }

    bql_lock();
    QemuConsole *con = qemu_console_lookup_by_index(0);
    if (con != NULL) {
        qemu_input_event_send_key_qcode(con, (QKeyCode)qcode, down != 0);
    }
    bql_unlock();
}

void ephone_qemu_quit(void)
{
    qemu_system_shutdown_request(SHUTDOWN_CAUSE_HOST_UI);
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
