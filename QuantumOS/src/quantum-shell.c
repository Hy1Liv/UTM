/*
 * QuantumOS shell
 *
 * The whole phone UI: home screen, status bar, built-in apps, local store and
 * touch/keyboard input. It draws into the Linux framebuffer (/dev/fb0) and
 * reads evdev input. No X11, Wayland, GTK or compositor is used.
 *
 * Licence: GPL-3.0-or-later.
 */

#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <math.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

#include "font8x8_basic.h"

/* ------------------------------------------------------------------ colours */

typedef struct {
    uint32_t bg0, bg1;
    uint32_t surface, card, card2;
    uint32_t text, muted;
    uint32_t accent, accent2;
    uint32_t danger, ok, line;
} Palette;

static Palette pal;
static int theme_dark = 1;

static void apply_palette(void) {
    if (theme_dark) {
        Palette dark = {
            0x120A2E, 0x04030C,
            0x191137, 0x21184A, 0x2C2160,
            0xF4F1FF, 0x9A93C4,
            0x8B6CFF, 0x38E8D0,
            0xFF6B8A, 0x4DE3A2, 0x3A2E75
        };
        pal = dark;
    } else {
        Palette light = {
            0xF5F2FF, 0xE4DDFA,
            0xFFFFFF, 0xFFFFFF, 0xEEE9FF,
            0x1A1238, 0x625A88,
            0x5B36E8, 0x0BA99A,
            0xD93B60, 0x118A5C, 0xD3C9F5
        };
        pal = light;
    }
}

static inline uint32_t rgb(uint32_t value) {
    return 0xFF000000u | value;
}

static uint32_t blend(uint32_t a, uint32_t b, int mix) {
    if (mix <= 0) return a;
    if (mix >= 256) return b;
    uint32_t ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
    uint32_t br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
    uint32_t rr = (ar * (256 - mix) + br * mix) >> 8;
    uint32_t rg = (ag * (256 - mix) + bg * mix) >> 8;
    uint32_t rb = (ab * (256 - mix) + bb * mix) >> 8;
    return 0xFF000000u | (rr << 16) | (rg << 8) | rb;
}

/* -------------------------------------------------------------- framebuffer */

static int screen_w = 480;
static int screen_h = 1040;
static int screen_bpp = 32;
static int fb_stride = 0; /* pixels per row */
static uint8_t *fb_mem = NULL;
static size_t fb_bytes = 0;

static int open_framebuffer(void) {
    struct fb_var_screeninfo vinfo;
    struct fb_fix_screeninfo finfo;
    for (int attempt = 0; attempt < 40; attempt++) {
        int fd = open("/dev/fb0", O_RDWR);
        if (fd >= 0) {
            if (ioctl(fd, FBIOGET_VSCREENINFO, &vinfo) == 0 &&
                ioctl(fd, FBIOGET_FSCREENINFO, &finfo) == 0) {
                screen_w = (int)vinfo.xres;
                screen_h = (int)vinfo.yres;
                screen_bpp = (int)vinfo.bits_per_pixel;
                fb_stride = (int)(finfo.line_length / 4);
                fb_bytes = finfo.line_length * vinfo.yres;
                fb_mem = mmap(NULL, fb_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
                if (fb_mem != MAP_FAILED) {
                    printf("quantum-shell: framebuffer %dx%d %dbpp stride=%d\n",
                           screen_w, screen_h, screen_bpp, fb_stride);
                    return 0;
                }
            }
            close(fd);
        }
        usleep(250000);
    }
    return -1;
}

static inline uint32_t *fb_row(int y) {
    return (uint32_t *)(fb_mem + (size_t)y * (size_t)fb_stride * 4);
}

static inline void put_pixel(int x, int y, uint32_t color) {
    if (!fb_mem || screen_bpp != 32) return;
    if (x < 0 || y < 0 || x >= screen_w || y >= screen_h) return;
    fb_row(y)[x] = color;
}

static void fill_rect(int x, int y, int w, int h, uint32_t color) {
    if (!fb_mem || screen_bpp != 32) return;
    int x0 = x < 0 ? 0 : x;
    int y0 = y < 0 ? 0 : y;
    int x1 = x + w; if (x1 > screen_w) x1 = screen_w;
    int y1 = y + h; if (y1 > screen_h) y1 = screen_h;
    if (x1 <= x0 || y1 <= y0) return;
    uint32_t pixel = 0xFF000000u | color;
    for (int yy = y0; yy < y1; yy++) {
        uint32_t *row = fb_row(yy);
        for (int xx = x0; xx < x1; xx++) {
            row[xx] = pixel;
        }
    }
}

static void fill_round_rect(int x, int y, int w, int h, int r, uint32_t color) {
    if (w <= 0 || h <= 0) return;
    if (r > w / 2) r = w / 2;
    if (r > h / 2) r = h / 2;
    if (r <= 0) {
        fill_rect(x, y, w, h, color);
        return;
    }
    for (int dy = 0; dy < h; dy++) {
        int inset = 0;
        if (dy < r) {
            int d = r - dy;
            inset = r - (int)sqrt((double)(r * r - d * d));
        } else if (dy >= h - r) {
            int d = dy - (h - r) + 1;
            if (d > r) d = r;
            inset = r - (int)sqrt((double)(r * r - d * d));
        }
        fill_rect(x + inset, y + dy, w - inset * 2, 1, color);
    }
}

static void card_box(int x, int y, int w, int h, int r, uint32_t fill, uint32_t border) {
    fill_round_rect(x, y, w, h, r, border);
    fill_round_rect(x + 1, y + 1, w - 2, h - 2, r > 1 ? r - 1 : 0, fill);
}

static void fill_circle(int cx, int cy, int r, uint32_t color) {
    if (r <= 0) return;
    for (int dy = -r; dy <= r; dy++) {
        int half = (int)sqrt((double)(r * r - dy * dy));
        fill_rect(cx - half, cy + dy, half * 2 + 1, 1, color);
    }
}

static void draw_ring(int cx, int cy, int r, int thickness, uint32_t color, uint32_t inner) {
    (void)inner;
    if (r <= 0) return;
    int inner_r = r - thickness;
    if (inner_r < 0) inner_r = 0;
    for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
            int d2 = dx * dx + dy * dy;
            if (d2 <= r * r && d2 >= inner_r * inner_r) {
                put_pixel(cx + dx, cy + dy, rgb(color));
            }
        }
    }
}

static void draw_line(int x1, int y1, int x2, int y2, int thickness, uint32_t color) {
    int dx = x2 - x1, dy = y2 - y1;
    int steps = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
    if (steps == 0) {
        fill_rect(x1, y1, thickness, thickness, color);
        return;
    }
    if (thickness < 1) thickness = 1;
    for (int i = 0; i <= steps; i++) {
        int x = x1 + (int)lround((double)dx * i / steps);
        int y = y1 + (int)lround((double)dy * i / steps);
        fill_rect(x - thickness / 2, y - thickness / 2, thickness, thickness, color);
    }
}

/* -------------------------------------------------------------------- text */

static int text_width(const char *text, int scale) {
    return (int)strlen(text) * 8 * scale;
}

static void draw_char(int x, int y, char ch, int scale, uint32_t color) {
    unsigned char c = (unsigned char)ch;
    if (c >= 128) c = '?';
    if (c < 32) return;
    for (int row = 0; row < 8; row++) {
        unsigned char bits = (unsigned char)font8x8_basic[c][row];
        for (int col = 0; col < 8; col++) {
            if (bits & (1u << col)) {
                fill_rect(x + col * scale, y + row * scale, scale, scale, color);
            }
        }
    }
}

static void draw_text(int x, int y, const char *text, int scale, uint32_t color) {
    for (; *text; text++, x += 8 * scale) {
        draw_char(x, y, *text, scale, color);
    }
}

static void draw_text_center(int cx, int y, const char *text, int scale, uint32_t color) {
    draw_text(cx - text_width(text, scale) / 2, y, text, scale, color);
}

static void draw_text_right(int right, int y, const char *text, int scale, uint32_t color) {
    draw_text(right - text_width(text, scale), y, text, scale, color);
}

static void draw_text_max(int x, int y, const char *text, int scale, uint32_t color, int max_chars) {
    for (int i = 0; i < max_chars && text[i]; i++) {
        draw_char(x + i * 8 * scale, y, text[i], scale, color);
    }
}

static const char *skip_wrap_space(const char *p) {
    while (*p == ' ') p++;
    return p;
}

/* Draws word-wrapped text and returns the next source pointer. */
static const char *draw_wrapped_next(int x, int y, const char *text, int scale,
                                     uint32_t color, int width, int max_lines) {
    int max_chars = width / (8 * scale);
    if (max_chars < 1) max_chars = 1;
    const char *p = text;
    for (int line = 0; line < max_lines && *p; line++) {
        const char *line_start = skip_wrap_space(p);
        if (*line_start == '\n') {
            p = line_start + 1;
            y += 10 * scale;
            continue;
        }
        int count = 0;
        const char *q = line_start;
        const char *last_space = NULL;
        while (*q && *q != '\n' && count < max_chars) {
            if (*q == ' ') last_space = q;
            q++;
            count++;
        }
        if (*q && *q != '\n' && *q != ' ' && last_space != NULL && last_space > line_start) {
            q = last_space;
        }
        int draw_count = (int)(q - line_start);
        if (draw_count > max_chars) draw_count = max_chars;
        for (int i = 0; i < draw_count; i++) {
            draw_char(x + i * 8 * scale, y, line_start[i], scale, color);
        }
        p = q;
        if (*p == ' ') p++;
        else if (*p == '\n') p++;
        y += 10 * scale;
    }
    return p;
}

/* ------------------------------------------------------------------ icons */

typedef enum {
    APP_STORE = 0,
    APP_NOTES,
    APP_CALC,
    APP_FILES,
    APP_CLOCK,
    APP_GALLERY,
    APP_SETTINGS,
    APP_ORBIT,
    APP_FOCUS,
    APP_COUNT
} AppID;

static const char *app_name(AppID id) {
    switch (id) {
    case APP_STORE: return "Store";
    case APP_NOTES: return "Notes";
    case APP_CALC: return "Calc";
    case APP_FILES: return "Files";
    case APP_CLOCK: return "Clock";
    case APP_GALLERY: return "Gallery";
    case APP_SETTINGS: return "Settings";
    case APP_ORBIT: return "Orbit";
    case APP_FOCUS: return "Focus";
    default: return "App";
    }
}

static int installed_orbit = 0;
static int installed_focus = 0;

static void draw_app_icon(AppID id, int cx, int cy) {
    fill_round_rect(cx - 40, cy - 40, 80, 80, 22, pal.card2);
    fill_round_rect(cx - 40, cy - 40, 80, 80, 22, pal.line);
    fill_round_rect(cx - 39, cy - 39, 78, 78, 21, pal.card2);
    uint32_t main = pal.accent;
    uint32_t second = pal.accent2;
    switch (id) {
    case APP_STORE:
        draw_line(cx - 12, cy - 10, cx - 7, cy - 22, 3, second);
        draw_line(cx + 12, cy - 10, cx + 7, cy - 22, 3, second);
        draw_line(cx - 7, cy - 22, cx + 7, cy - 22, 3, second);
        fill_round_rect(cx - 22, cy - 12, 44, 32, 7, main);
        fill_circle(cx - 8, cy + 2, 3, pal.card2);
        fill_circle(cx + 8, cy + 2, 3, pal.card2);
        break;
    case APP_NOTES:
        fill_round_rect(cx - 19, cy - 24, 38, 48, 7, main);
        fill_rect(cx - 11, cy - 13, 22, 4, pal.card2);
        fill_rect(cx - 11, cy - 3, 22, 4, pal.card2);
        fill_rect(cx - 11, cy + 7, 14, 4, pal.card2);
        break;
    case APP_CALC:
        fill_round_rect(cx - 21, cy - 25, 42, 50, 8, main);
        fill_round_rect(cx - 14, cy - 18, 28, 10, 3, pal.card2);
        for (int r = 0; r < 2; r++) {
            for (int c = 0; c < 3; c++) {
                fill_round_rect(cx - 14 + c * 11, cy - 2 + r * 11, 7, 7, 2, second);
            }
        }
        break;
    case APP_FILES:
        fill_round_rect(cx - 22, cy - 18, 26, 10, 4, second);
        fill_round_rect(cx - 24, cy - 13, 48, 34, 7, main);
        fill_rect(cx - 14, cy - 3, 22, 3, pal.card2);
        fill_rect(cx - 14, cy + 4, 28, 3, pal.card2);
        break;
    case APP_CLOCK:
        draw_ring(cx, cy, 25, 5, main, pal.card2);
        draw_line(cx, cy, cx, cy - 14, 3, second);
        draw_line(cx, cy, cx + 11, cy + 5, 3, second);
        fill_circle(cx, cy, 4, main);
        break;
    case APP_GALLERY:
        fill_round_rect(cx - 25, cy - 20, 50, 40, 7, main);
        fill_circle(cx + 12, cy - 9, 5, second);
        draw_line(cx - 18, cy + 13, cx - 4, cy - 2, 3, second);
        draw_line(cx - 4, cy - 2, cx + 5, cy + 7, 3, second);
        draw_line(cx + 5, cy + 7, cx + 11, cy + 1, 3, second);
        draw_line(cx + 11, cy + 1, cx + 20, cy + 13, 3, second);
        break;
    case APP_SETTINGS:
        for (int i = 0; i < 3; i++) {
            int y = cy - 16 + i * 16;
            fill_round_rect(cx - 22, y - 1, 44, 3, 1, main);
            int knob = (i == 0) ? cx - 10 : (i == 1 ? cx + 8 : cx - 2);
            fill_circle(knob, y + 1, 6, second);
        }
        break;
    case APP_ORBIT:
        draw_ring(cx, cy, 26, 3, main, pal.card2);
        draw_ring(cx, cy, 15, 3, second, pal.card2);
        fill_circle(cx, cy, 6, main);
        fill_circle(cx + 18, cy - 14, 4, second);
        fill_circle(cx - 12, cy + 9, 3, main);
        break;
    case APP_FOCUS:
        draw_ring(cx, cy, 24, 4, main, pal.card2);
        draw_ring(cx, cy, 13, 4, second, pal.card2);
        fill_circle(cx, cy, 5, main);
        break;
    default:
        break;
    }
}

/* ------------------------------------------------------------------ state */

typedef enum {
    SCREEN_HOME = 0,
    SCREEN_STORE,
    SCREEN_NOTES,
    SCREEN_CALC,
    SCREEN_FILES,
    SCREEN_CLOCK,
    SCREEN_GALLERY,
    SCREEN_SETTINGS,
    SCREEN_ORBIT,
    SCREEN_FOCUS
} Screen;

static Screen screen = SCREEN_HOME;
static int dirty = 1;

static char note_buf[2048];
static char note_preview[700];
static double calc_acc = 0.0;
static char calc_op = 0;
static int calc_has_acc = 0;
static char calc_entry[32] = "0";
static int calc_fresh = 1;
static char settings_message[80];

static time_t focus_end = 0;
static int focus_running = 0;
static int focus_seconds_left = 25 * 60;

static void mkdirs(const char *path) {
    char scratch[256];
    snprintf(scratch, sizeof(scratch), "%s", path);
    for (char *p = scratch + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(scratch, 0755);
            *p = '/';
        }
    }
    mkdir(scratch, 0755);
}

static void load_state(void) {
    theme_dark = 1;
    installed_orbit = 0;
    installed_focus = 0;
    FILE *file = fopen("/home/.quantum/state", "r");
    if (file != NULL) {
        char line[128];
        while (fgets(line, sizeof(line), file) != NULL) {
            int value = 0;
            if (sscanf(line, "theme=%d", &value) == 1) theme_dark = value ? 1 : 0;
            if (sscanf(line, "orbit=%d", &value) == 1) installed_orbit = value ? 1 : 0;
            if (sscanf(line, "focus=%d", &value) == 1) installed_focus = value ? 1 : 0;
        }
        fclose(file);
    }
}

static void save_state(void) {
    mkdirs("/home/.quantum");
    FILE *file = fopen("/home/.quantum/state", "w");
    if (file == NULL) return;
    fprintf(file, "theme=%d\norbit=%d\nfocus=%d\n", theme_dark, installed_orbit, installed_focus);
    fclose(file);
}

static void load_notes(void) {
    note_buf[0] = '\0';
    FILE *file = fopen("/home/notes.txt", "r");
    if (file == NULL) return;
    size_t got = fread(note_buf, 1, sizeof(note_buf) - 1, file);
    fclose(file);
    note_buf[got] = '\0';
    for (size_t i = 0; note_buf[i]; i++) {
        unsigned char c = (unsigned char)note_buf[i];
        if (c != '\n' && (c < 32 || c > 126)) note_buf[i] = ' ';
    }
}

static void save_notes(void) {
    FILE *file = fopen("/home/notes.txt", "w");
    if (file == NULL) return;
    fwrite(note_buf, 1, strlen(note_buf), file);
    fclose(file);
}

/* -------------------------------------------------------------- home screen */

static void draw_background(void) {
    fill_rect(0, 0, screen_w, screen_h, rgb(pal.bg0));
    for (int y = 0; y < screen_h; y++) {
        uint32_t color = blend(rgb(pal.bg0), rgb(pal.bg1), (y * 256) / screen_h);
        fill_rect(0, y, screen_w, 1, color);
    }
}

static void draw_status_bar(void) {
    fill_rect(0, 0, screen_w, 34, rgb(pal.bg1));
    fill_circle(22, 17, 5, rgb(pal.accent2));
    draw_ring(22, 17, 10, 2, pal.accent, pal.bg1);
    draw_text(40, 9, "QuantumOS", 2, rgb(pal.text));
    time_t now = time(NULL);
    struct tm tmv;
    localtime_r(&now, &tmv);
    char clock[16];
    strftime(clock, sizeof(clock), "%H:%M", &tmv);
    draw_text_right(screen_w - 14, 9, clock, 2, rgb(pal.text));
    fill_rect(0, 34, screen_w, 1, pal.line);
}

static void draw_orbital_emblem(int cx, int cy) {
    draw_ring(cx, cy, 38, 2, pal.accent, pal.card);
    draw_ring(cx, cy, 26, 2, pal.accent2, pal.card);
    draw_ring(cx, cy, 14, 2, pal.accent, pal.card);
    fill_circle(cx, cy, 7, rgb(pal.accent2));
    fill_circle(cx + 26, cy - 21, 5, rgb(pal.accent));
    fill_circle(cx - 20, cy + 18, 3, rgb(pal.text));
}

static void draw_home(void) {
    draw_background();
    draw_status_bar();

    /* Hero card with the QuantumOS identity. */
    card_box(20, 54, screen_w - 40, 150, 24, rgb(pal.card), pal.line);
    draw_text(38, 78, "QuantumOS", 4, rgb(pal.text));
    draw_text(40, 122, "Free. Open. Yours.", 2, rgb(pal.accent2));
    draw_text(40, 148, "v1.0  -  Linux inside", 2, rgb(pal.muted));
    draw_orbital_emblem(screen_w - 74, 128);

    draw_text(24, 222, "APPS", 2, rgb(pal.muted));

    AppID apps[9];
    int app_total = 0;
    apps[app_total++] = APP_STORE;
    apps[app_total++] = APP_NOTES;
    apps[app_total++] = APP_CALC;
    apps[app_total++] = APP_FILES;
    apps[app_total++] = APP_CLOCK;
    apps[app_total++] = APP_GALLERY;
    apps[app_total++] = APP_SETTINGS;
    if (installed_orbit) apps[app_total++] = APP_ORBIT;
    if (installed_focus) apps[app_total++] = APP_FOCUS;

    int cell_w = 140, cell_h = 126, gap_x = 10, gap_y = 10;
    int grid_x = (screen_w - (cell_w * 3 + gap_x * 2)) / 2;
    for (int i = 0; i < app_total; i++) {
        int col = i % 3;
        int row = i / 3;
        int x = grid_x + col * (cell_w + gap_x);
        int y = 252 + row * (cell_h + gap_y);
        card_box(x, y, cell_w, cell_h, 20, rgb(pal.card), pal.line);
        draw_app_icon(apps[i], x + cell_w / 2, y + 48);
        draw_text_center(x + cell_w / 2, y + 99, app_name(apps[i]), 2, rgb(pal.text));
    }

    int grid_bottom = 252 + ((app_total + 2) / 3) * (cell_h + gap_y);
    if (grid_bottom < 760) grid_bottom = 760;
    draw_text_center(screen_w / 2, grid_bottom + 10, "Tap an app. Fully offline.", 2, rgb(pal.muted));

    /* Dock: four quick apps. */
    int dock_y = 888;
    card_box(20, dock_y, screen_w - 40, 104, 26, rgb(pal.card), pal.line);
    AppID dock[4] = { APP_STORE, APP_FILES, APP_NOTES, APP_SETTINGS };
    for (int i = 0; i < 4; i++) {
        int cx = 82 + i * 105;
        draw_app_icon(dock[i], cx, dock_y + 40);
        draw_text_center(cx, dock_y + 82, app_name(dock[i]), 1, rgb(pal.muted));
    }
    fill_round_rect(screen_w / 2 - 56, screen_h - 22, 112, 5, 2, rgb(pal.muted));
}

static void open_app(AppID id) {
    switch (id) {
    case APP_STORE: screen = SCREEN_STORE; break;
    case APP_NOTES: screen = SCREEN_NOTES; break;
    case APP_CALC: screen = SCREEN_CALC; break;
    case APP_FILES: screen = SCREEN_FILES; break;
    case APP_CLOCK: screen = SCREEN_CLOCK; break;
    case APP_GALLERY: screen = SCREEN_GALLERY; break;
    case APP_SETTINGS: screen = SCREEN_SETTINGS; break;
    case APP_ORBIT: screen = SCREEN_ORBIT; break;
    case APP_FOCUS: screen = SCREEN_FOCUS; break;
    default: screen = SCREEN_HOME; break;
    }
    dirty = 1;
}

static void tap_home(int x, int y) {
    AppID apps[9];
    int app_total = 0;
    apps[app_total++] = APP_STORE;
    apps[app_total++] = APP_NOTES;
    apps[app_total++] = APP_CALC;
    apps[app_total++] = APP_FILES;
    apps[app_total++] = APP_CLOCK;
    apps[app_total++] = APP_GALLERY;
    apps[app_total++] = APP_SETTINGS;
    if (installed_orbit) apps[app_total++] = APP_ORBIT;
    if (installed_focus) apps[app_total++] = APP_FOCUS;

    int cell_w = 140, cell_h = 126, gap_x = 10, gap_y = 10;
    int grid_x = (screen_w - (cell_w * 3 + gap_x * 2)) / 2;
    for (int i = 0; i < app_total; i++) {
        int col = i % 3;
        int row = i / 3;
        int cx = grid_x + col * (cell_w + gap_x);
        int cy = 252 + row * (cell_h + gap_y);
        if (x >= cx && x < cx + cell_w && y >= cy && y < cy + cell_h) {
            open_app(apps[i]);
            return;
        }
    }
    int dock_y = 888;
    if (y >= dock_y && y < dock_y + 104) {
        AppID dock[4] = { APP_STORE, APP_FILES, APP_NOTES, APP_SETTINGS };
        for (int i = 0; i < 4; i++) {
            int cx = 82 + i * 105;
            if (x >= cx - 48 && x < cx + 48) {
                open_app(dock[i]);
                return;
            }
        }
    }
}

static void draw_app_header(const char *title) {
    draw_background();
    draw_status_bar();
    card_box(16, 46, 92, 40, 14, rgb(pal.card), pal.line);
    draw_text(32, 58, "BACK", 2, rgb(pal.accent2));
    draw_text(124, 52, title, 3, rgb(pal.text));
    fill_rect(0, 100, screen_w, 1, pal.line);
}

/* ------------------------------------------------------------------ store */

static void store_toggle(int *flag) {
    *flag = *flag ? 0 : 1;
    save_state();
    dirty = 1;
}

static void draw_store_product(int y, AppID id, const char *desc, int installed) {
    card_box(20, y, screen_w - 40, 156, 22, rgb(pal.card), pal.line);
    draw_app_icon(id, 76, y + 60);
    draw_text(126, y + 20, app_name(id), 3, rgb(pal.text));
    const char *p = desc;
    for (int line = 0; line < 3 && *p; line++) {
        p = draw_wrapped_next(126, y + 54 + line * 20, p, 2, rgb(pal.muted), 230, 1);
    }
    uint32_t button_fill = installed ? pal.accent2 : pal.accent;
    card_box(screen_w - 176, y + 96, 140, 44, 14, rgb(button_fill), rgb(button_fill));
    draw_text_center(screen_w - 106, y + 110, installed ? "REMOVE" : "INSTALL", 2, rgb(0x0B0820));
    if (installed) {
        card_box(126, y + 102, 100, 38, 12, rgb(pal.card), pal.line);
        draw_text_center(176, y + 112, "OPEN", 2, rgb(pal.accent2));
    }
}

static void draw_store(void) {
    draw_app_header("STORE");
    draw_text(24, 122, "QUANTUM STORE", 2, rgb(pal.accent2));
    draw_text(24, 146, "Free apps, no account, no tracking.", 2, rgb(pal.text));
    draw_text(24, 170, "Offline v1: installs the bundled add-ons.", 2, rgb(pal.muted));

    const char *orbit_desc = "A live orrery with rings, moons and a pulsing star.";
    const char *focus_desc = "A 25-minute focus timer with start, pause and reset.";
    draw_store_product(212, APP_ORBIT, orbit_desc, installed_orbit);
    draw_store_product(384, APP_FOCUS, focus_desc, installed_focus);

    card_box(20, 562, screen_w - 40, 310, 22, rgb(pal.card), pal.line);
    draw_text(40, 586, "WHAT IS REAL IN v1", 2, rgb(pal.accent2));
    const char *text =
        "The store runs on this phone and installs the bundled Orbit and Focus apps. "
        "It keeps your choice in /home.\n\n"
        "Online repositories, .qapp packages and Ed25519 signatures arrive in a later "
        "update. The store source is part of QuantumOS in the ePhone repository.";
    const char *p = text;
    for (int line = 0; line < 11 && *p; line++) {
        p = draw_wrapped_next(40, 618 + line * 20, p, 2, rgb(pal.muted), screen_w - 80, 1);
    }
}

static void tap_store(int x, int y) {
    if (y >= 212 && y < 368) {
        if (x >= screen_w - 176 && x < screen_w - 36 && y >= 212 + 96 && y < 212 + 140) {
            store_toggle(&installed_orbit);
        } else if (installed_orbit && x >= 126 && x < 226 && y >= 212 + 102 && y < 212 + 140) {
            open_app(APP_ORBIT);
        }
    } else if (y >= 384 && y < 540) {
        if (x >= screen_w - 176 && x < screen_w - 36 && y >= 384 + 96 && y < 384 + 140) {
            store_toggle(&installed_focus);
        } else if (installed_focus && x >= 126 && x < 226 && y >= 384 + 102 && y < 384 + 140) {
            open_app(APP_FOCUS);
        }
    }
}

/* ------------------------------------------------------------------ notes */

static void keyboard_geom(int row, int *x0, int *y0, int *key_w, int *key_h, int *gap) {
    *key_h = 52;
    *gap = 4;
    static const int counts[3] = { 10, 9, 7 };
    if (row < 3) {
        *key_w = (row == 0) ? 42 : (row == 1 ? 46 : 48);
        int total = counts[row] * (*key_w) + (counts[row] - 1) * (*gap);
        if (row == 2) total += *gap + 80; /* row 2 has a Delete key */
        *x0 = (screen_w - total) / 2;
        *y0 = 704 + row * 60;
    } else {
        *x0 = 12;
        *y0 = 884;
        *key_w = 0;
        *gap = 8;
    }
}

static void draw_key(int x, int y, int w, int h, const char *label, uint32_t fill, uint32_t text_color) {
    card_box(x, y, w, h, 12, rgb(fill), pal.line);
    int tw = text_width(label, 2);
    int tx = x + (w - tw) / 2;
    int ty = y + (h - 16) / 2;
    draw_text(tx, ty, label, 2, rgb(text_color));
}

static void draw_notes(void) {
    draw_app_header("NOTES");
    card_box(16, 116, screen_w - 32, 574, 20, rgb(pal.surface), pal.line);

    int max_chars = (screen_w - 56) / 16;
    int visible = 26;
    int total = 0;
    if (note_buf[0] == '\0') {
        const char *hint = "Tap the keys below to write a note. It saves to /home/notes.txt.";
        const char *p = hint;
        p = draw_wrapped_next(32, 144, p, 2, rgb(pal.muted), screen_w - 64, 2);
        (void)p;
    } else {
        /* Count wrapped lines. */
        const char *p = note_buf;
        while (*p) {
            if (*p == '\n') { p++; total++; continue; }
            int count = (int)(strcspn(p, "\n"));
            total += (count + max_chars - 1) / max_chars;
            p += count;
        }
        int start = total > visible ? total - visible : 0;
        int line_index = 0;
        int draw_line = 0;
        p = note_buf;
        while (*p) {
            if (*p == '\n') {
                line_index++;
                p++;
                continue;
            }
            int count = (int)(strcspn(p, "\n"));
            for (int off = 0; off < count; off += max_chars) {
                int len = count - off;
                if (len > max_chars) len = max_chars;
                if (line_index >= start && draw_line < visible) {
                    draw_text_max(32, 140 + draw_line * 20, p + off, 2, rgb(pal.text), len);
                    draw_line++;
                }
                line_index++;
            }
            p += count;
        }
        /* Cursor at the end of the last visible line. */
        int cursor_line = total - start - 1;
        int last_len = 0;
        if (total > 0) {
            const char *last = note_buf + strlen(note_buf);
            while (last > note_buf && (last[-1] == '\n')) last--;
            const char *line_start = last;
            while (line_start > note_buf && line_start[-1] != '\n') line_start--;
            int line_len = (int)(last - line_start);
            last_len = ((line_len - 1) % max_chars) + 1;
            if (line_len == 0) last_len = 0;
        }
        if (cursor_line >= 0 && cursor_line < visible) {
            fill_rect(32 + last_len * 16, 140 + cursor_line * 20, 2, 16, rgb(pal.accent2));
        }
    }
    char count_line[32];
    snprintf(count_line, sizeof(count_line), "%d / %d chars", (int)strlen(note_buf), (int)(sizeof(note_buf) - 1));
    draw_text_right(screen_w - 26, 668, count_line, 1, rgb(pal.muted));

    static const char *rows[3] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" };
    for (int row = 0; row < 3; row++) {
        int x0, y0, key_w, key_h, gap;
        keyboard_geom(row, &x0, &y0, &key_w, &key_h, &gap);
        int count = (int)strlen(rows[row]);
        for (int i = 0; i < count; i++) {
            char label[2] = { rows[row][i], '\0' };
            draw_key(x0 + i * (key_w + gap), y0, key_w, key_h, label, pal.card2, pal.text);
        }
        if (row == 2) {
            int del_x = x0 + count * (key_w + gap);
            draw_key(del_x, y0, 80, key_h, "DEL", pal.card, pal.text);
        }
    }
    draw_key(12, 884 + 8, 292, 52, "SPACE", pal.card2, pal.text);
    draw_key(320, 892, 148, 52, "CLEAR", pal.card, pal.danger);
}

static void note_append(char ch) {
    size_t length = strlen(note_buf);
    if (length + 1 >= sizeof(note_buf)) return;
    note_buf[length] = ch;
    note_buf[length + 1] = '\0';
    save_notes();
    dirty = 1;
}

static void note_backspace(void) {
    size_t length = strlen(note_buf);
    if (length == 0) return;
    note_buf[length - 1] = '\0';
    save_notes();
    dirty = 1;
}

static void tap_notes(int x, int y) {
    static const char *rows[3] = { "qwertyuiop", "asdfghjkl", "zxcvbnm" };
    for (int row = 0; row < 3; row++) {
        int x0, y0, key_w, key_h, gap;
        keyboard_geom(row, &x0, &y0, &key_w, &key_h, &gap);
        if (y < y0 || y >= y0 + key_h) continue;
        int count = (int)strlen(rows[row]);
        for (int i = 0; i < count; i++) {
            int kx = x0 + i * (key_w + gap);
            if (x >= kx && x < kx + key_w) {
                note_append(rows[row][i]);
                return;
            }
        }
        if (row == 2) {
            int del_x = x0 + count * (key_w + gap);
            if (x >= del_x && x < del_x + 80) note_backspace();
        }
        return;
    }
    if (y >= 892 && y < 944) {
        if (x >= 12 && x < 304) note_append(' ');
        else if (x >= 320 && x < 468) {
            note_buf[0] = '\0';
            save_notes();
            dirty = 1;
        }
    }
}

/* ------------------------------------------------------------- calculator */

static void calc_clear(void) {
    calc_acc = 0.0;
    calc_op = 0;
    calc_has_acc = 0;
    strcpy(calc_entry, "0");
    calc_fresh = 1;
}

static double calc_compute(double a, double b, char op) {
    switch (op) {
    case '+': return a + b;
    case '-': return a - b;
    case '*': return a * b;
    case '/': return b == 0.0 ? 0.0 : a / b;
    case '%': return b == 0.0 ? 0.0 : fmod(a, b);
    default: return b;
    }
}

static void calc_format(double value) {
    if (fabs(value) < 1e-12) value = 0.0;
    if (fabs(value) > 1e15) snprintf(calc_entry, sizeof(calc_entry), "%.6g", value);
    else snprintf(calc_entry, sizeof(calc_entry), "%g", value);
    calc_fresh = 1;
}

static void calc_op_press(char op) {
    double value = atof(calc_entry);
    if (op == '=') {
        if (calc_has_acc && calc_op) {
            value = calc_compute(calc_acc, value, calc_op);
            calc_acc = 0.0;
            calc_op = 0;
            calc_has_acc = 0;
        }
        calc_format(value);
        return;
    }
    if (calc_has_acc && calc_op && !calc_fresh) {
        value = calc_compute(calc_acc, value, calc_op);
        calc_acc = value;
        calc_format(value);
    } else {
        calc_acc = value;
        calc_has_acc = 1;
        calc_fresh = 1;
    }
    calc_op = op;
}

static void calc_press(const char *key) {
    if (strcmp(key, "C") == 0) {
        calc_clear();
    } else if (strcmp(key, "DEL") == 0) {
        if (!calc_fresh) {
            size_t length = strlen(calc_entry);
            if (length > 1) calc_entry[length - 1] = '\0';
            else strcpy(calc_entry, "0");
        }
    } else if (strcmp(key, "%") == 0) {
        double value = atof(calc_entry) / 100.0;
        calc_format(value);
    } else if (strcmp(key, "+") == 0 || strcmp(key, "-") == 0 ||
               strcmp(key, "*") == 0 || strcmp(key, "/") == 0 || strcmp(key, "=") == 0) {
        calc_op_press(key[0]);
    } else {
        if (calc_fresh || strcmp(calc_entry, "0") == 0) {
            if (strcmp(key, ".") == 0) {
                strcpy(calc_entry, "0.");
            } else {
                snprintf(calc_entry, sizeof(calc_entry), "%s", key);
            }
            calc_fresh = 0;
        } else if (strlen(calc_entry) < 18) {
            strncat(calc_entry, key, sizeof(calc_entry) - strlen(calc_entry) - 1);
        }
    }
    dirty = 1;
}

static const char *calc_keys[5][4] = {
    { "C", "DEL", "%", "/" },
    { "7", "8", "9", "*" },
    { "4", "5", "6", "-" },
    { "1", "2", "3", "+" },
    { "0", ".", "=", "" }
};

static void calc_button_geom(int row, int col, int *x, int *y, int *w, int *h) {
    int gap = 10;
    int x0 = 29, y0 = 310;
    int bw = 98, bh = 86;
    if (row == 4) {
        *y = y0 + row * (bh + gap);
        *h = bh;
        if (col == 0) { *x = x0; *w = bw * 2 + gap; return; }
        if (col == 1) { *x = x0 + 2 * (bw + gap); *w = bw; return; }
        if (col == 2) { *x = x0 + 3 * (bw + gap); *w = bw; return; }
        *x = 0; *y = 0; *w = 0; *h = 0; return;
    }
    *x = x0 + col * (bw + gap);
    *y = y0 + row * (bh + gap);
    *w = bw;
    *h = bh;
}

static void draw_calc(void) {
    draw_app_header("CALC");
    card_box(24, 122, screen_w - 48, 156, 22, rgb(pal.card), pal.line);
    char op_line[32];
    if (calc_has_acc && calc_op) snprintf(op_line, sizeof(op_line), "%.10g %c", calc_acc, calc_op);
    else snprintf(op_line, sizeof(op_line), "Quantum calculator");
    draw_text(44, 142, op_line, 2, rgb(pal.muted));
    int scale = strlen(calc_entry) > 9 ? 3 : (strlen(calc_entry) > 6 ? 4 : 5);
    draw_text_right(screen_w - 44, 186, calc_entry, scale, rgb(pal.text));

    for (int row = 0; row < 5; row++) {
        for (int col = 0; col < 4; col++) {
            const char *label = calc_keys[row][col];
            if (label[0] == '\0') continue;
            int x, y, w, h;
            calc_button_geom(row, col, &x, &y, &w, &h);
            uint32_t fill = pal.card;
            uint32_t text_color = pal.text;
            if (strcmp(label, "=") == 0) { fill = pal.accent2; text_color = 0x0B0820; }
            else if (strcmp(label, "C") == 0) { fill = pal.card; text_color = pal.danger; }
            else if (strcmp(label, "+") == 0 || strcmp(label, "-") == 0 ||
                     strcmp(label, "*") == 0 || strcmp(label, "/") == 0 ||
                     strcmp(label, "%") == 0) { fill = pal.card2; text_color = pal.accent2; }
            draw_key(x, y, w, h, label, fill, text_color);
        }
    }
}

static void tap_calc(int x, int y) {
    for (int row = 0; row < 5; row++) {
        for (int col = 0; col < 4; col++) {
            int bx, by, bw, bh;
            calc_button_geom(row, col, &bx, &by, &bw, &bh);
            if (bw <= 0) continue;
            if (x >= bx && x < bx + bw && y >= by && y < by + bh) {
                calc_press(calc_keys[row][col]);
                return;
            }
        }
    }
}

/* ------------------------------------------------------------------ files */

typedef struct {
    char name[128];
    int is_dir;
    long long size;
} FileEntry;

static FileEntry files[64];
static int file_count = 0;
static int file_selected = -1;

static int file_compare(const void *a, const void *b) {
    const FileEntry *fa = (const FileEntry *)a;
    const FileEntry *fb = (const FileEntry *)b;
    return strcasecmp(fa->name, fb->name);
}

static void files_refresh(void) {
    file_count = 0;
    DIR *dir = opendir("/home");
    if (dir == NULL) return;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL && file_count < 64) {
        if (entry->d_name[0] == '.') continue;
        char path[300];
        snprintf(path, sizeof(path), "/home/%s", entry->d_name);
        struct stat info;
        if (stat(path, &info) != 0) continue;
        snprintf(files[file_count].name, sizeof(files[file_count].name), "%s", entry->d_name);
        files[file_count].is_dir = S_ISDIR(info.st_mode) ? 1 : 0;
        files[file_count].size = (long long)info.st_size;
        file_count++;
    }
    closedir(dir);
    qsort(files, (size_t)file_count, sizeof(FileEntry), file_compare);
}

static void files_open_preview(int index) {
    file_selected = index;
    note_preview[0] = '\0';
    if (index < 0 || index >= file_count || files[index].is_dir) return;
    char path[300];
    snprintf(path, sizeof(path), "/home/%s", files[index].name);
    FILE *file = fopen(path, "rb");
    if (file == NULL) {
        snprintf(note_preview, sizeof(note_preview), "Cannot read this file.");
        return;
    }
    size_t got = fread(note_preview, 1, sizeof(note_preview) - 1, file);
    fclose(file);
    note_preview[got] = '\0';
    for (size_t i = 0; i < got; i++) {
        unsigned char c = (unsigned char)note_preview[i];
        if (c != '\n' && c != '\t' && (c < 32 || c > 126)) note_preview[i] = ' ';
    }
}

static void format_size(long long bytes, char *out, size_t out_size) {
    if (bytes >= 1024LL * 1024LL) snprintf(out, out_size, "%.1f MB", (double)bytes / (1024.0 * 1024.0));
    else if (bytes >= 1024) snprintf(out, out_size, "%.1f KB", (double)bytes / 1024.0);
    else snprintf(out, out_size, "%lld B", bytes);
}

static void draw_files(void) {
    draw_app_header("FILES");
    draw_text(24, 120, "/home", 2, rgb(pal.accent2));
    struct statvfs vfs;
    if (statvfs("/", &vfs) == 0) {
        char line[80];
        double free_mb = (double)vfs.f_bavail * (double)vfs.f_frsize / (1024.0 * 1024.0);
        snprintf(line, sizeof(line), "%.0f MB free on the QuantumOS disk", free_mb);
        draw_text_right(screen_w - 24, 120, line, 1, rgb(pal.muted));
    }
    if (file_count == 0) {
        draw_text_center(screen_w / 2, 200, "No files yet in /home.", 2, rgb(pal.muted));
        return;
    }
    int list_bottom = 620;
    for (int i = 0; i < file_count && i < 9; i++) {
        int y = 150 + i * 50;
        int selected = (i == file_selected);
        card_box(20, y, screen_w - 40, 44, 13, rgb(selected ? pal.card2 : pal.card), selected ? pal.accent : pal.line);
        if (files[i].is_dir) {
            fill_round_rect(34, y + 14, 18, 16, 4, rgb(pal.accent2));
            fill_round_rect(34, y + 10, 10, 7, 3, rgb(pal.accent2));
        } else {
            fill_round_rect(36, y + 10, 14, 22, 4, rgb(pal.accent));
            fill_rect(40, y + 16, 7, 2, pal.card);
            fill_rect(40, y + 21, 7, 2, pal.card);
        }
        draw_text_max(64, y + 14, files[i].name, 2, rgb(pal.text), 18);
        char size_line[32];
        if (files[i].is_dir) snprintf(size_line, sizeof(size_line), "FOLDER");
        else format_size(files[i].size, size_line, sizeof(size_line));
        draw_text_right(screen_w - 34, y + 16, size_line, 1, rgb(pal.muted));
    }
    if (file_selected >= 0 && file_selected < file_count) {
        card_box(20, 634, screen_w - 40, 370, 22, rgb(pal.surface), pal.line);
        draw_text(38, 652, files[file_selected].name, 2, rgb(pal.accent2));
        if (files[file_selected].is_dir) {
            const char *msg = "This is a folder. Open files in /home are listed here.";
            const char *p = msg;
            p = draw_wrapped_next(38, 686, p, 2, rgb(pal.muted), screen_w - 76, 2);
            (void)p;
        } else {
            const char *p = note_preview;
            for (int line = 0; line < 13 && *p; line++) {
                p = draw_wrapped_next(38, 686 + line * 20, p, 2, rgb(pal.text), screen_w - 76, 1);
            }
        }
        draw_text(38, 964, "Tap the file name again to close the preview.", 1, rgb(pal.muted));
    }
}

static void tap_files(int x, int y) {
    for (int i = 0; i < file_count && i < 9; i++) {
        int row_y = 150 + i * 50;
        if (x >= 20 && x < screen_w - 20 && y >= row_y && y < row_y + 44) {
            file_selected = (file_selected == i) ? -1 : i;
            if (file_selected == i) files_open_preview(i);
            dirty = 1;
            return;
        }
    }
}

/* ------------------------------------------------------------------ clock */

static void draw_clock(void) {
    draw_app_header("CLOCK");
    time_t now = time(NULL);
    struct tm tmv;
    localtime_r(&now, &tmv);
    char time_line[16], date_line[64];
    strftime(time_line, sizeof(time_line), "%H:%M", &tmv);
    strftime(date_line, sizeof(date_line), "%A, %d %B %Y", &tmv);

    card_box(24, 136, screen_w - 48, 330, 28, rgb(pal.card), pal.line);
    draw_text_center(screen_w / 2, 178, time_line, 7, rgb(pal.text));
    draw_text_center(screen_w / 2, 260, date_line, 2, rgb(pal.accent2));
    draw_ring(screen_w / 2, 370, 42, 4, pal.accent, pal.card);
    draw_line(screen_w / 2, 370, screen_w / 2 + (int)(cos((tmv.tm_min + tmv.tm_sec / 60.0) * 3.14159265 / 30.0 - 3.14159265 / 2.0) * 26),
              screen_w / 2 + (int)(sin((tmv.tm_min + tmv.tm_sec / 60.0) * 3.14159265 / 30.0 - 3.14159265 / 2.0) * 26), 4, pal.accent2);
    draw_line(screen_w / 2, 370, screen_w / 2, 370 - 30, 3, pal.text);
    fill_circle(screen_w / 2, 370, 5, rgb(pal.accent2));

    double uptime = 0.0;
    FILE *file = fopen("/proc/uptime", "r");
    if (file != NULL) {
        if (fscanf(file, "%lf", &uptime) != 1) uptime = 0.0;
        fclose(file);
    }
    int total = (int)uptime;
    char up_line[64];
    snprintf(up_line, sizeof(up_line), "Up %dh %02dm %02ds",
             total / 3600, (total % 3600) / 60, total % 60);
    card_box(24, 494, screen_w - 48, 168, 22, rgb(pal.card), pal.line);
    draw_text(44, 516, "REAL GUEST CLOCK", 2, rgb(pal.accent2));
    draw_text(44, 548, up_line, 2, rgb(pal.text));
    const char *note = "This is the Linux guest clock. There is no fake carrier or battery state.";
    const char *p = note;
    p = draw_wrapped_next(44, 586, p, 2, rgb(pal.muted), screen_w - 88, 2);
    (void)p;
}

/* ---------------------------------------------------------------- gallery */

typedef struct {
    char name[64];
    int width;
    int height;
    uint8_t *rgb;
} PpmImage;

static PpmImage gallery[8];
static int gallery_count = 0;
static int gallery_selected = -1;

static int ppm_token(FILE *file, char *out, size_t out_size) {
    int c;
    do {
        c = fgetc(file);
        if (c == '#') {
            while ((c = fgetc(file)) != '\n' && c != EOF) {}
        }
    } while (c == ' ' || c == '\n' || c == '\r' || c == '\t');
    size_t length = 0;
    while (c != EOF && c != ' ' && c != '\n' && c != '\r' && c != '\t') {
        if (length + 1 < out_size) out[length++] = (char)c;
        c = fgetc(file);
    }
    out[length] = '\0';
    return length > 0 ? 0 : -1;
}

static void load_gallery(void) {
    gallery_count = 0;
    DIR *dir = opendir("/usr/share/quantum/gallery");
    if (dir == NULL) return;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL && gallery_count < 8) {
        size_t len = strlen(entry->d_name);
        if (len < 5 || strcasecmp(entry->d_name + len - 4, ".ppm") != 0) continue;
        char path[300];
        snprintf(path, sizeof(path), "/usr/share/quantum/gallery/%s", entry->d_name);
        FILE *file = fopen(path, "rb");
        if (file == NULL) continue;
        char magic[8], width[16], height[16], maxval[8];
        if (ppm_token(file, magic, sizeof(magic)) != 0 || strcmp(magic, "P6") != 0 ||
            ppm_token(file, width, sizeof(width)) != 0 || ppm_token(file, height, sizeof(height)) != 0 ||
            ppm_token(file, maxval, sizeof(maxval)) != 0) {
            fclose(file);
            continue;
        }
        int w = atoi(width), h = atoi(height), mv = atoi(maxval);
        if (w <= 0 || h <= 0 || w > 1024 || h > 1024 || mv != 255) {
            fclose(file);
            continue;
        }
        size_t bytes = (size_t)w * (size_t)h * 3;
        uint8_t *pixels = malloc(bytes);
        if (pixels == NULL) {
            fclose(file);
            continue;
        }
        /* The token reader stopped before the single whitespace byte. */
        size_t got = fread(pixels, 1, bytes, file);
        fclose(file);
        if (got != bytes) {
            free(pixels);
            continue;
        }
        PpmImage *image = &gallery[gallery_count];
        snprintf(image->name, sizeof(image->name), "%s", entry->d_name);
        size_t name_len = strlen(image->name);
        if (name_len > 4) image->name[name_len - 4] = '\0';
        image->width = w;
        image->height = h;
        image->rgb = pixels;
        gallery_count++;
    }
    closedir(dir);
}

static void draw_ppm(PpmImage *image, int x, int y, int width, int height) {
    if (image == NULL || image->rgb == NULL || width <= 0 || height <= 0) return;
    for (int dy = 0; dy < height; dy++) {
        int sy = dy * image->height / height;
        for (int dx = 0; dx < width; dx++) {
            int sx = dx * image->width / width;
            const uint8_t *p = image->rgb + ((size_t)sy * (size_t)image->width + (size_t)sx) * 3;
            uint32_t color = 0xFF000000u | ((uint32_t)p[0] << 16) | ((uint32_t)p[1] << 8) | p[2];
            int tx = x + dx, ty = y + dy;
            if (tx >= 0 && ty >= 0 && tx < screen_w && ty < screen_h && screen_bpp == 32) {
                fb_row(ty)[tx] = color;
            }
        }
    }
}

static void draw_gallery(void) {
    draw_app_header("GALLERY");
    if (gallery_count == 0) {
        draw_text_center(screen_w / 2, 200, "No pictures in /usr/share/quantum/gallery.", 2, rgb(pal.muted));
        return;
    }
    if (gallery_selected >= 0 && gallery_selected < gallery_count) {
        PpmImage *image = &gallery[gallery_selected];
        card_box(20, 116, screen_w - 40, 480, 24, rgb(pal.card), pal.line);
        draw_ppm(image, 36, 132, screen_w - 72, 448);
        draw_text_center(screen_w / 2, 622, image->name, 3, rgb(pal.text));
        char info[64];
        snprintf(info, sizeof(info), "%dx%d PPM - a real file in the image", image->width, image->height);
        draw_text_center(screen_w / 2, 660, info, 2, rgb(pal.muted));
        draw_text_center(screen_w / 2, 700, "Tap the picture to return.", 2, rgb(pal.accent2));
        return;
    }
    draw_text(24, 120, "Pictures on this phone", 2, rgb(pal.accent2));
    for (int i = 0; i < gallery_count; i++) {
        int col = i % 2;
        int row = i / 2;
        int x = 20 + col * 225;
        int y = 154 + row * 215;
        if (y + 200 > screen_h) break;
        card_box(x, y, 215, 200, 18, rgb(pal.card), pal.line);
        draw_ppm(&gallery[i], x + 12, y + 12, 191, 150);
        draw_text_center(x + 107, y + 170, gallery[i].name, 2, rgb(pal.text));
    }
}

static void tap_gallery(int x, int y) {
    if (gallery_selected >= 0) {
        gallery_selected = -1;
        dirty = 1;
        return;
    }
    for (int i = 0; i < gallery_count; i++) {
        int col = i % 2;
        int row = i / 2;
        int gx = 20 + col * 225;
        int gy = 154 + row * 215;
        if (x >= gx && x < gx + 215 && y >= gy && y < gy + 200) {
            gallery_selected = i;
            dirty = 1;
            return;
        }
    }
}

/* --------------------------------------------------------------- settings */

static void draw_settings(void) {
    draw_app_header("SETTINGS");
    card_box(20, 122, screen_w - 40, 168, 22, rgb(pal.card), pal.line);
    draw_text(40, 144, "APPEARANCE", 2, rgb(pal.accent2));
    draw_text(40, 180, "Theme", 2, rgb(pal.text));
    draw_text(40, 208, theme_dark ? "Midnight: deep space and violet." : "Daylight: soft paper and violet.", 2, rgb(pal.muted));
    const char *theme_label = theme_dark ? "DAYLIGHT" : "MIDNIGHT";
    uint32_t theme_w = (uint32_t)text_width(theme_label, 2) + 36;
    int theme_x = screen_w - 32 - (int)theme_w;
    card_box(theme_x, 232, (int)theme_w, 44, 14, pal.accent, pal.accent);
    draw_text_center(theme_x + (int)theme_w / 2, 246, theme_label, 2, rgb(0x0B0820));

    struct utsname names;
    char kernel[64] = "Linux ARM64";
    if (uname(&names) == 0) snprintf(kernel, sizeof(kernel), "Linux %s", names.release);

    card_box(20, 312, screen_w - 40, 236, 22, rgb(pal.card), pal.line);
    draw_text(40, 334, "SYSTEM", 2, rgb(pal.accent2));
    draw_text(40, 368, "QuantumOS 1.0", 3, rgb(pal.text));
    draw_text(40, 408, kernel, 2, rgb(pal.text));
    struct statvfs vfs;
    char storage[80] = "Storage info unavailable";
    if (statvfs("/", &vfs) == 0) {
        double free_mb = (double)vfs.f_bavail * (double)vfs.f_frsize / (1024.0 * 1024.0);
        double total_mb = (double)vfs.f_blocks * (double)vfs.f_frsize / (1024.0 * 1024.0);
        snprintf(storage, sizeof(storage), "Disk: %.0f of %.0f MB free", free_mb, total_mb);
    }
    draw_text(40, 438, storage, 2, rgb(pal.muted));
    draw_text(40, 470, "Licence: GPL-3.0-or-later", 2, rgb(pal.muted));
    const char *open_note = "Kernel, init and this shell are open. Replace the kernel file or rebuild from source.";
    const char *p = open_note;
    p = draw_wrapped_next(40, 496, p, 2, rgb(pal.muted), screen_w - 80, 2);
    (void)p;

    card_box(20, 570, screen_w - 40, 300, 22, rgb(pal.card), pal.line);
    draw_text(40, 592, "MODIFY EVERYTHING", 2, rgb(pal.accent2));
    const char *text =
        "This is a normal Linux system. The disk holds BusyBox and the Quantum shell, and the "
        "kernel is in the device folder. You can replace it, add files, or build the image from "
        "the scripts in the ePhone repository.\n\n"
        "No account, no telemetry and no locked bootloader.";
    p = text;
    for (int line = 0; line < 11 && *p; line++) {
        p = draw_wrapped_next(40, 626 + line * 20, p, 2, rgb(pal.muted), screen_w - 80, 1);
    }

    card_box(20, 892, screen_w - 40, 64, 18, rgb(pal.card), pal.danger);
    draw_text_center(screen_w / 2, 914, "POWER OFF", 2, rgb(pal.danger));
    if (settings_message[0] != '\0') {
        draw_text_center(screen_w / 2, 976, settings_message, 2, rgb(pal.muted));
    }
}

static void tap_settings(int x, int y) {
    if (y >= 232 && y < 276 && x >= screen_w - 220) {
        theme_dark = !theme_dark;
        apply_palette();
        save_state();
        dirty = 1;
        return;
    }
    if (y >= 892 && y < 956) {
        sync();
        settings_message[0] = '\0';
        if (reboot(RB_POWER_OFF) != 0) {
            snprintf(settings_message, sizeof(settings_message), "Power off needs root.");
            dirty = 1;
        }
    }
}

/* ------------------------------------------------------------------ orbit */

static void draw_orbit(void) {
    draw_app_header("ORBIT");
    fill_circle(screen_w / 2, 430, 46, rgb(pal.accent));
    fill_circle(screen_w / 2, 430, 30, rgb(pal.accent2));
    draw_ring(screen_w / 2, 430, 175, 3, pal.accent, pal.card);
    draw_ring(screen_w / 2, 430, 125, 3, pal.accent2, pal.card);
    draw_ring(screen_w / 2, 430, 80, 3, pal.accent, pal.card);
    double t = (double)(time(NULL) % 360);
    draw_line(screen_w / 2 - 175, 430, screen_w / 2 + 175, 430, 1, pal.line);
    draw_line(screen_w / 2, 430 - 175, screen_w / 2, 430 + 175, 1, pal.line);
    double angles[3] = { t * 2.0, t * 1.2 + 42.0, t * 0.7 + 160.0 };
    int radii[3] = { 80, 125, 175 };
    uint32_t colors[3] = { pal.accent2, pal.text, pal.accent };
    int sizes[3] = { 7, 9, 11 };
    for (int i = 0; i < 3; i++) {
        double a = angles[i] * 3.14159265 / 180.0;
        int px = screen_w / 2 + (int)(cos(a) * radii[i]);
        int py = 430 + (int)(sin(a) * radii[i]);
        fill_circle(px, py, sizes[i], rgb(colors[i]));
        draw_ring(px, py, sizes[i] + 4, 1, colors[i], pal.card);
    }
    draw_text_center(screen_w / 2, 640, "ORBIT", 4, rgb(pal.text));
    const char *note = "A tiny live orrery. The three planets move with the guest clock.";
    const char *p = note;
    p = draw_wrapped_next(48, 694, p, 2, rgb(pal.muted), screen_w - 96, 3);
    (void)p;
    draw_text_center(screen_w / 2, 780, "Installed from Quantum Store", 2, rgb(pal.accent2));
}

/* ------------------------------------------------------------------ focus */

static void focus_sync(void) {
    if (!focus_running) return;
    time_t now = time(NULL);
    long left = (long)(focus_end - now);
    if (left <= 0) {
        focus_seconds_left = 0;
        focus_running = 0;
    } else {
        focus_seconds_left = (int)left;
    }
}

static void draw_focus(void) {
    focus_sync();
    draw_app_header("FOCUS");
    card_box(24, 132, screen_w - 48, 360, 28, rgb(pal.card), pal.line);
    draw_text(44, 156, "25 MINUTE FOCUS", 2, rgb(pal.accent2));
    char line[32];
    int minutes = focus_seconds_left / 60;
    int seconds = focus_seconds_left % 60;
    snprintf(line, sizeof(line), "%02d:%02d", minutes, seconds);
    draw_text_center(screen_w / 2, 220, line, 7, rgb(focus_seconds_left == 0 ? pal.ok : pal.text));
    const char *state = focus_seconds_left == 0 ? "Session complete. Take a breath." :
                        (focus_running ? "Running. Keep this screen open." : "Paused.");
    draw_text_center(screen_w / 2, 330, state, 2, rgb(pal.muted));
    draw_ring(screen_w / 2, 416, 44, 5, pal.accent2, pal.card);
    fill_circle(screen_w / 2, 416, 10, rgb(pal.accent));

    card_box(24, 524, 208, 66, 18, pal.accent, pal.accent);
    draw_text_center(128, 548, focus_running ? "PAUSE" : "START", 2, rgb(0x0B0820));
    card_box(248, 524, 208, 66, 18, rgb(pal.card), pal.line);
    draw_text_center(352, 548, "RESET", 2, rgb(pal.accent2));

    const char *note = "Focus runs fully offline. A finished session shows a clear message on this screen.";
    const char *p = note;
    p = draw_wrapped_next(44, 630, p, 2, rgb(pal.muted), screen_w - 88, 4);
    (void)p;
    draw_text_center(screen_w / 2, 780, "Installed from Quantum Store", 2, rgb(pal.accent2));
}

static void tap_focus(int x, int y) {
    if (y >= 524 && y < 590) {
        if (x >= 24 && x < 232) {
            focus_sync();
            if (focus_running) {
                focus_running = 0;
            } else {
                if (focus_seconds_left <= 0) focus_seconds_left = 25 * 60;
                focus_end = time(NULL) + focus_seconds_left;
                focus_running = 1;
            }
            dirty = 1;
        } else if (x >= 248 && x < 456) {
            focus_running = 0;
            focus_seconds_left = 25 * 60;
            dirty = 1;
        }
    }
}

/* -------------------------------------------------------------- input + ui */

static void handle_tap(int x, int y) {
    if (x < 0) x = 0;
    if (y < 0) y = 0;
    if (x >= screen_w) x = screen_w - 1;
    if (y >= screen_h) y = screen_h - 1;

    if (screen != SCREEN_HOME && x >= 10 && x < 118 && y >= 40 && y < 96) {
        screen = SCREEN_HOME;
        dirty = 1;
        return;
    }
    switch (screen) {
    case SCREEN_HOME: tap_home(x, y); break;
    case SCREEN_STORE: tap_store(x, y); break;
    case SCREEN_NOTES: tap_notes(x, y); break;
    case SCREEN_CALC: tap_calc(x, y); break;
    case SCREEN_FILES: tap_files(x, y); break;
    case SCREEN_GALLERY: tap_gallery(x, y); break;
    case SCREEN_SETTINGS: tap_settings(x, y); break;
    case SCREEN_FOCUS: tap_focus(x, y); break;
    case SCREEN_ORBIT:
    case SCREEN_CLOCK:
    default:
        break;
    }
}

static void handle_key(int code) {
    if (code == KEY_HOME || code == KEY_BACK || code == KEY_ESC) {
        if (screen != SCREEN_HOME) {
            screen = SCREEN_HOME;
        } else {
            gallery_selected = -1;
        }
        dirty = 1;
    }
}

typedef struct {
    int fd;
    int min_x, max_x, min_y, max_y;
    int last_x, last_y;
    int have_x, have_y;
    int down;
} InputDevice;

static InputDevice inputs[16];
static int input_count = 0;

static void open_inputs(void) {
    input_count = 0;
    for (int i = 0; i < 12; i++) {
        char path[64];
        snprintf(path, sizeof(path), "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK);
        if (fd < 0) continue;
        struct input_absinfo ax, ay;
        memset(&ax, 0, sizeof(ax));
        memset(&ay, 0, sizeof(ay));
        int has_x = ioctl(fd, EVIOCGABS(ABS_X), &ax) == 0;
        int has_y = ioctl(fd, EVIOCGABS(ABS_Y), &ay) == 0;
        InputDevice *device = &inputs[input_count];
        memset(device, 0, sizeof(*device));
        device->fd = fd;
        device->min_x = has_x ? ax.minimum : 0;
        device->max_x = has_x ? ax.maximum : 0;
        device->min_y = has_y ? ay.minimum : 0;
        device->max_y = has_y ? ay.maximum : 0;
        input_count++;
    }
}

static int map_axis(int value, int min, int max, int extent) {
    if (max <= min) return value;
    if (value < min) value = min;
    if (value > max) value = max;
    return (int)((long long)(value - min) * (extent - 1) / (max - min));
}

static void read_inputs(void) {
    for (int i = 0; i < input_count; i++) {
        InputDevice *device = &inputs[i];
        struct input_event ev;
        while (read(device->fd, &ev, sizeof(ev)) == (ssize_t)sizeof(ev)) {
            if (ev.type == EV_ABS) {
                if (ev.code == ABS_X) {
                    device->last_x = ev.value;
                    device->have_x = 1;
                } else if (ev.code == ABS_Y) {
                    device->last_y = ev.value;
                    device->have_y = 1;
                }
            } else if (ev.type == EV_KEY) {
                if (ev.code == BTN_TOUCH || ev.code == BTN_LEFT) {
                    if (ev.value == 1 && !device->down) {
                        device->down = 1;
                        if (device->have_x && device->have_y) {
                            int x = map_axis(device->last_x, device->min_x, device->max_x, screen_w);
                            int y = map_axis(device->last_y, device->min_y, device->max_y, screen_h);
                            handle_tap(x, y);
                        }
                    } else if (ev.value == 0) {
                        device->down = 0;
                    }
                } else if (ev.value == 1) {
                    handle_key(ev.code);
                }
            }
        }
    }
}

static void render(void) {
    if (!fb_mem || screen_bpp != 32) return;
    switch (screen) {
    case SCREEN_HOME: draw_home(); break;
    case SCREEN_STORE: draw_store(); break;
    case SCREEN_NOTES: draw_notes(); break;
    case SCREEN_CALC: draw_calc(); break;
    case SCREEN_FILES: files_refresh(); draw_files(); break;
    case SCREEN_CLOCK: draw_clock(); break;
    case SCREEN_GALLERY: draw_gallery(); break;
    case SCREEN_SETTINGS: draw_settings(); break;
    case SCREEN_ORBIT: draw_orbit(); break;
    case SCREEN_FOCUS: draw_focus(); break;
    default: draw_home(); break;
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    printf("quantum-shell: starting\n");
    load_state();
    apply_palette();
    load_notes();
    load_gallery();
    mkdirs("/home/.quantum");
    mkdirs("/home/Notes");
    mkdirs("/home/Pictures");

    if (open_framebuffer() != 0) {
        printf("quantum-shell: no 32-bit framebuffer at /dev/fb0\n");
        return 1;
    }
    if (screen_bpp != 32) {
        printf("quantum-shell: framebuffer is %d bpp, need 32\n", screen_bpp);
        return 1;
    }
    open_inputs();
    printf("quantum-shell: ready, %d input devices\n", input_count);

    time_t last_minute = 0;
    time_t last_second = 0;
    for (;;) {
        if (input_count == 0) open_inputs();
        read_inputs();
        if (dirty) {
            render();
            dirty = 0;
        }
        time_t now = time(NULL);
        if (now / 60 != last_minute) {
            last_minute = now / 60;
            if (screen == SCREEN_HOME || screen == SCREEN_CLOCK) dirty = 1;
        }
        if (now != last_second) {
            last_second = now;
            if (screen == SCREEN_FOCUS || screen == SCREEN_ORBIT) dirty = 1;
        }
        usleep(50000);
    }
    return 0;
}
