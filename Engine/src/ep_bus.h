/*
 * ep_bus.h
 * ePhone
 *
 * Memory bus for the ePhone ARMv6 machine. This is a small, documented
 * bring-up machine, not a copy of another emulator's chipset.
 */

#ifndef EP_BUS_H
#define EP_BUS_H

#include <stddef.h>
#include <stdint.h>

#define EP_ROM_BASE 0x00000000u
#define EP_ROM_SIZE 0x00010000u

#define EP_RAM_BASE 0x08000000u
#define EP_RAM_SIZE (64u * 1024u * 1024u)

#define EP_FB_BASE 0x30000000u
#define EP_FB_BYTES (320u * 480u * 2u)

#define EP_UART_BASE 0x40000000u
#define EP_UART_DATA 0x00u
#define EP_UART_STATUS 0x04u
#define EP_UART_RX 0x08u
#define EP_UART_CONTROL 0x0Cu

#define EP_TIMER_BASE 0x40001000u
#define EP_POWER_BASE 0x40002000u
#define EP_TOUCH_BASE 0x40003000u

#define EP_UART_LOG_CAPACITY 4096u

typedef struct EPBus {
    uint8_t *rom;
    uint8_t *ram;
    uint16_t framebuffer[320 * 480];

    char uart[EP_UART_LOG_CAPACITY];
    size_t uart_length;

    uint32_t timer;
    uint32_t touch_x;
    uint32_t touch_y;
    uint32_t touch_down;

    int halted;
    int faulted;
    char status[160];
    uint64_t reads;
    uint64_t writes;
} EPBus;

void ep_bus_init(EPBus *bus);
void ep_bus_free(EPBus *bus);
void ep_bus_reset(EPBus *bus);

uint8_t ep_bus_read8(EPBus *bus, uint32_t address);
uint16_t ep_bus_read16(EPBus *bus, uint32_t address);
uint32_t ep_bus_read32(EPBus *bus, uint32_t address);
void ep_bus_write8(EPBus *bus, uint32_t address, uint8_t value);
void ep_bus_write16(EPBus *bus, uint32_t address, uint16_t value);
void ep_bus_write32(EPBus *bus, uint32_t address, uint32_t value);

/* Advances the free-running timer by one guest instruction. */
void ep_bus_tick(EPBus *bus);

/* Replaces the ROM image. Returns 0 on success. */
int ep_bus_load_rom(EPBus *bus, const uint8_t *bytes, size_t length);

/* Sets a short status string; the UI shows it verbatim. */
void ep_bus_set_status(EPBus *bus, const char *text);

#endif /* EP_BUS_H */
