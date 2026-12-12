/*
 * EPEngine.h
 * ePhone
 *
 * Public C API for ePhone's own ARMv6 machine. This file is original work.
 * The engine runs a built-in platform test ROM. It models a subset of the
 * S5L8900, but it does not run Apple firmware or boot iPhone OS.
 */

#ifndef EP_ENGINE_H
#define EP_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define EP_FRAME_WIDTH 320
#define EP_FRAME_HEIGHT 480
#define EP_FRAME_PIXELS (EP_FRAME_WIDTH * EP_FRAME_HEIGHT)

typedef struct EPEngine EPEngine;

/* Creates a stopped S5L8900-style machine with the built-in test ROM. */
EPEngine *ep_engine_create(void);

/* Frees the machine and its memory. Safe with NULL. */
void ep_engine_destroy(EPEngine *engine);

/* Returns the machine to its reset state and reloads the test ROM. */
void ep_engine_reset(EPEngine *engine);

/* Runs at most max_instructions. A halted machine runs nothing. */
void ep_engine_run(EPEngine *engine, uint32_t max_instructions);

/*
 * Loads an iPhone OS kernelcache into RAM and points the CPU at the kernel
 * entry. The loader accepts an optional IMG3 container, optional LZSS
 * compression and a 32-bit ARM Mach-O image. It does not build XNU boot
 * arguments or a device tree, so the kernel is expected to stop early.
 * Returns 0 on success. The status string holds the entry or the reason.
 */
int ep_engine_load_ios_kernel(EPEngine *engine, const uint8_t *bytes, size_t length);

/* Reloads the platform test ROM and resets the machine. */
void ep_engine_restore_platform_test(EPEngine *engine);

/* True after the test ROM writes the power-off register. */
int ep_engine_is_halted(const EPEngine *engine);

/* Human-readable state: "ready", "running", "halted" or "fault: ...". */
const char *ep_engine_status(const EPEngine *engine);

/* Number of guest instructions run since reset. */
uint64_t ep_engine_instruction_count(const EPEngine *engine);

/* Copies the visible ARM register file. Useful for diagnostics. */
void ep_engine_cpu_registers(const EPEngine *engine, uint32_t out[16]);

/* Free-running 32-bit machine timer. It advances once per instruction. */
uint32_t ep_engine_timer(const EPEngine *engine);

/* 16-bit RGB565 framebuffer, row-major, EP_FRAME_WIDTH pixels per row. */
const uint16_t *ep_engine_framebuffer(const EPEngine *engine);

/*
 * Copies the framebuffer as RGBA8888. dst_len must be at least
 * EP_FRAME_PIXELS * 4. Returns 0 on success, -1 on a short buffer.
 */
int ep_engine_copy_rgba(const EPEngine *engine, uint8_t *dst, size_t dst_len);

/* Newline-separated bytes written by the guest to its UART. */
const char *ep_engine_uart(const EPEngine *engine);

/* Records a touch. Coordinates are in guest pixels. */
void ep_engine_touch(EPEngine *engine, int down, int x, int y);

#ifdef __cplusplus
}
#endif

#endif /* EP_ENGINE_H */
