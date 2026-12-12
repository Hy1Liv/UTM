/*
 * test_engine.c
 * ePhone
 *
 * Host test for the public engine: run the built-in S5L8900 platform ROM,
 * check the devices and framebuffer, then reset and run it again. No Apple
 * firmware is involved.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "EPEngine.h"

static int failures = 0;

static void check(int condition, const char *message)
{
    if (condition) {
        printf("PASS  %s\n", message);
    } else {
        printf("FAIL  %s\n", message);
        failures++;
    }
}

static void write_ppm(EPEngine *engine)
{
    const char *path = getenv("EP_ENGINE_PPM");
    if (path == NULL) return;
    const uint16_t *fb = ep_engine_framebuffer(engine);
    FILE *file = fopen(path, "wb");
    if (file == NULL || fb == NULL) return;
    fprintf(file, "P6\n%d %d\n255\n", EP_FRAME_WIDTH, EP_FRAME_HEIGHT);
    for (size_t i = 0; i < EP_FRAME_PIXELS; i++) {
        uint16_t px = fb[i];
        unsigned char rgb[3];
        rgb[0] = (unsigned char)((((px >> 11) & 0x1F) * 255) / 31);
        rgb[1] = (unsigned char)((((px >> 5) & 0x3F) * 255) / 63);
        rgb[2] = (unsigned char)(((px & 0x1F) * 255) / 31);
        fwrite(rgb, 1, 3, file);
    }
    fclose(file);
}

static int run_to_halt(EPEngine *engine, uint64_t limit)
{
    uint64_t ran = 0;
    while (!ep_engine_is_halted(engine) && ran < limit) {
        ep_engine_run(engine, 100000);
        ran += 100000;
        if (strncmp(ep_engine_status(engine), "fault:", 6) == 0) {
            return -1;
        }
    }
    return ep_engine_is_halted(engine) ? 0 : -2;
}

int main(void)
{
    EPEngine *engine = ep_engine_create();
    check(engine != NULL, "engine allocates");
    if (engine == NULL) return 1;

    check(strcmp(ep_engine_status(engine), "ready") == 0, "engine starts ready");
    check(ep_engine_copy_rgba(engine, NULL, 0) == -1, "RGBA copy rejects a null buffer");

    int result = run_to_halt(engine, 20000000);
    if (result != 0) {
        printf("engine status: %s\n", ep_engine_status(engine));
    }
    check(result == 0, "test ROM halts");
    check(ep_engine_is_halted(engine), "halted flag is set");
    check(ep_engine_instruction_count(engine) > 100000, "test ROM executed a real workload");
    check(ep_engine_timer(engine) == (uint32_t)ep_engine_instruction_count(engine),
          "timer advances once per instruction");

    const char *uart = ep_engine_uart(engine);
    check(strstr(uart, "Test ROM OK") != NULL, "UART contains the test message");
    check(strstr(uart, "ePhone S5L8900 platform") != NULL,
          "UART names the S5L8900 platform");
    check(strstr(uart, "NAND OK") != NULL, "NAND page path runs");
    check(strstr(uart, "Thumb OK") != NULL, "Thumb code runs");
    check(strstr(uart, "Timer OK") != NULL, "timer reaches its target");
    check(strstr(uart, "IRQ OK") != NULL, "VIC interrupt reaches the handler");

    const uint16_t *fb = ep_engine_framebuffer(engine);
    check(fb != NULL, "framebuffer is available");
    write_ppm(engine);
    if (fb != NULL) {
        check(fb[0] == 0x0861, "first background band is drawn");
        check(fb[200 * EP_FRAME_WIDTH + 10] == 0x10A2, "second background band is drawn");
        check(fb[300 * EP_FRAME_WIDTH + 10] != 0x0861, "lower band differs");
        check(fb[200 * EP_FRAME_WIDTH + 130] == 0xFD20, "orange tile is drawn");
        check(fb[208 * EP_FRAME_WIDTH + 130] == 0x0000, "dark bar is drawn");
    }

    size_t rgba_len = (size_t)EP_FRAME_PIXELS * 4u;
    uint8_t *rgba = (uint8_t *)malloc(rgba_len);
    check(rgba != NULL, "RGBA buffer allocates");
    if (rgba != NULL) {
        memset(rgba, 0, rgba_len);
        check(ep_engine_copy_rgba(engine, rgba, rgba_len) == 0, "RGBA copy succeeds");
        check(rgba[3] == 0xFF, "RGBA alpha is opaque");
        free(rgba);
    }

    ep_engine_reset(engine);
    check(!ep_engine_is_halted(engine), "reset clears the halted state");
    check(strcmp(ep_engine_status(engine), "ready") == 0, "reset returns to ready");
    check(ep_engine_instruction_count(engine) == 0, "reset clears the instruction count");
    check(ep_engine_timer(engine) == 0, "reset clears the timer");
    check(run_to_halt(engine, 20000000) == 0, "reset machine can run again");
    check(strstr(ep_engine_uart(engine), "Test ROM OK") != NULL, "UART works after reset");

    ep_engine_destroy(engine);
    ep_engine_destroy(NULL);

    if (failures != 0) {
        printf("%d engine test(s) failed\n", failures);
        return 1;
    }
    printf("all engine tests passed\n");
    return 0;
}
