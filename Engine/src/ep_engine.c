/*
 * ep_engine.c
 * ePhone
 *
 * Lifecycle and public API for ePhone's original ARMv6 S5L8900-style
 * bring-up machine. It runs a built-in platform test, not Apple firmware.
 */

#include "EPEngine.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ep_bus.h"
#include "ep_cpu.h"
#include "ep_ios_boot.h"
#include "ep_rom.h"

struct EPEngine {
    EPBus bus;
    EPCpu cpu;
    int started;
};

EPEngine *ep_engine_create(void)
{
    EPEngine *engine = (EPEngine *)calloc(1, sizeof(EPEngine));
    if (engine == NULL) return NULL;

    ep_bus_init(&engine->bus);
    if (engine->bus.faulted) {
        ep_engine_destroy(engine);
        return NULL;
    }
    if (ep_bus_load_rom(&engine->bus, ep_test_rom, ep_test_rom_length) != 0) {
        ep_engine_destroy(engine);
        return NULL;
    }
    ep_cpu_reset(&engine->cpu, &engine->bus);
    ep_bus_set_status(&engine->bus, "ready");
    return engine;
}

void ep_engine_destroy(EPEngine *engine)
{
    if (engine == NULL) return;
    ep_bus_free(&engine->bus);
    free(engine);
}

void ep_engine_reset(EPEngine *engine)
{
    if (engine == NULL) return;
    ep_bus_reset(&engine->bus);
    if (ep_bus_load_rom(&engine->bus, ep_test_rom, ep_test_rom_length) != 0) {
        engine->bus.faulted = 1;
        ep_bus_set_status(&engine->bus, "fault: test ROM is too large");
        return;
    }
    ep_cpu_reset(&engine->cpu, &engine->bus);
    engine->started = 0;
    ep_bus_set_status(&engine->bus, "ready");
}

void ep_engine_run(EPEngine *engine, uint32_t max_instructions)
{
    if (engine == NULL || max_instructions == 0) return;
    if (engine->bus.faulted || engine->bus.halted || engine->cpu.faulted) return;

    engine->started = 1;
    ep_bus_set_status(&engine->bus, "running");

    uint32_t ran = 0;
    while (ran < max_instructions) {
        if (engine->cpu.faulted) {
            engine->bus.faulted = 1;
            snprintf(engine->bus.status, sizeof(engine->bus.status),
                     "fault: %s", engine->cpu.fault);
            return;
        }
        if (engine->bus.halted) {
            ep_bus_set_status(&engine->bus, "halted");
            return;
        }
        engine->cpu.irq_pending = (uint32_t)ep_bus_irq_pending(&engine->bus);
        engine->cpu.fiq_pending = (uint32_t)ep_bus_fiq_pending(&engine->bus);
        ep_cpu_step(&engine->cpu); /* The CPU advances the machine timer. */
        ran++;
    }

    if (!engine->bus.halted && !engine->bus.faulted) {
        ep_bus_set_status(&engine->bus, "running");
    }
}

int ep_engine_load_ios_kernel(EPEngine *engine, const uint8_t *bytes, size_t length)
{
    if (engine == NULL || bytes == NULL) return -1;

    EPIosBootReport report;
    ep_bus_reset(&engine->bus);
    if (ep_ios_boot_load_kernel(&engine->bus, bytes, length, &report) != EP_IOS_OK) {
        char status[160];
        snprintf(status, sizeof(status), "fault: %s", report.error[0] ? report.error : "the kernel did not load");
        ep_bus_set_status(&engine->bus, status);
        return -1;
    }

    ep_cpu_reset(&engine->cpu, &engine->bus);
    ep_cpu_set_entry(&engine->cpu, report.entry, report.stack);
    engine->cpu.r[0] = report.boot_args; /* XNU start() reads boot_args here. */
    engine->started = 0;

    char status[160];
    snprintf(status, sizeof(status),
             "kernel loaded \xC2\xB7 entry 0x%08X \xC2\xB7 boot args 0x%08X",
             report.entry, report.boot_args);
    ep_bus_set_status(&engine->bus, status);
    return 0;
}

void ep_engine_restore_platform_test(EPEngine *engine)
{
    ep_engine_reset(engine);
}

int ep_engine_is_halted(const EPEngine *engine)
{
    return engine != NULL && engine->bus.halted;
}

const char *ep_engine_status(const EPEngine *engine)
{
    if (engine == NULL) return "fault: engine is not allocated";
    return engine->bus.status;
}

uint64_t ep_engine_instruction_count(const EPEngine *engine)
{
    return engine != NULL ? engine->cpu.instructions : 0;
}

uint32_t ep_engine_timer(const EPEngine *engine)
{
    return engine != NULL ? engine->bus.timer : 0;
}

void ep_engine_cpu_registers(const EPEngine *engine, uint32_t out[16])
{
    if (engine == NULL || out == NULL) return;
    ep_cpu_registers(&engine->cpu, out);
}

const uint16_t *ep_engine_framebuffer(const EPEngine *engine)
{
    return engine != NULL ? engine->bus.framebuffer : NULL;
}

int ep_engine_copy_rgba(const EPEngine *engine, uint8_t *dst, size_t dst_len)
{
    if (engine == NULL || dst == NULL) return -1;
    if (dst_len < (size_t)EP_FRAME_PIXELS * 4u) return -1;

    const uint16_t *src = engine->bus.framebuffer;
    for (size_t i = 0; i < EP_FRAME_PIXELS; i++) {
        uint16_t pixel = src[i];
        uint8_t r = (uint8_t)((pixel >> 11) & 0x1Fu);
        uint8_t g = (uint8_t)((pixel >> 5) & 0x3Fu);
        uint8_t b = (uint8_t)(pixel & 0x1Fu);
        dst[i * 4u + 0u] = (uint8_t)((r << 3) | (r >> 2));
        dst[i * 4u + 1u] = (uint8_t)((g << 2) | (g >> 4));
        dst[i * 4u + 2u] = (uint8_t)((b << 3) | (b >> 2));
        dst[i * 4u + 3u] = 0xFFu;
    }
    return 0;
}

const char *ep_engine_uart(const EPEngine *engine)
{
    if (engine == NULL) return "";
    return engine->bus.uart;
}

void ep_engine_touch(EPEngine *engine, int down, int x, int y)
{
    if (engine == NULL) return;
    if (x < 0) x = 0;
    if (y < 0) y = 0;
    if (x >= EP_FRAME_WIDTH) x = EP_FRAME_WIDTH - 1;
    if (y >= EP_FRAME_HEIGHT) y = EP_FRAME_HEIGHT - 1;
    engine->bus.touch_x = (uint32_t)x;
    engine->bus.touch_y = (uint32_t)y;
    engine->bus.touch_down = down ? 1u : 0u;
}
