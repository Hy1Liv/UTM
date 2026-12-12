/*
 * test_bus.c
 * ePhone
 *
 * Host tests for Engine/src/ep_bus.c. These focus on the last bytes of each
 * window, where a four-byte access must not read or write past the allocation.
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ep_bus.h"

static int failures;

static void check(int condition, const char *name)
{
    if (condition) {
        printf("PASS %s\n", name);
    } else {
        printf("FAIL %s\n", name);
        failures++;
    }
}

int main(void)
{
    EPBus bus;
    uint8_t *rom = (uint8_t *)calloc(1, EP_ROM_SIZE);
    check(rom != NULL, "ROM fixture allocates");
    if (rom == NULL) return 1;
    rom[EP_ROM_SIZE - 1] = 0xAA;
    rom[EP_ROM_SIZE - 2] = 0xBB;

    ep_bus_init(&bus);
    check(!bus.faulted, "bus initializes");
    check(ep_bus_load_rom(&bus, rom, EP_ROM_SIZE) == 0, "ROM loads");

    check(ep_bus_read8(&bus, EP_ROM_BASE + EP_ROM_SIZE - 1) == 0xAA,
          "last ROM byte reads");
    check((ep_bus_read32(&bus, EP_ROM_BASE + EP_ROM_SIZE - 1) & 0xFFu) == 0xAA,
          "last ROM word read stays in bounds");

    ep_bus_write32(&bus, EP_RAM_BASE + EP_RAM_SIZE - 1, 0x11223344u);
    check(ep_bus_read8(&bus, EP_RAM_BASE + EP_RAM_SIZE - 1) == 0x44,
          "last RAM byte write stays in bounds");
    check(ep_bus_read8(&bus, EP_RAM_BASE) == 0x00,
          "RAM start was not touched");
    check((ep_bus_read32(&bus, EP_RAM_BASE + EP_RAM_SIZE - 1) & 0xFFu) == 0x44,
          "last RAM word read stays in bounds");

    ep_bus_write16(&bus, EP_FB_BASE + EP_FB_BYTES - 2, 0xF800u);
    check(ep_bus_read16(&bus, EP_FB_BASE + EP_FB_BYTES - 2) == 0xF800u,
          "last framebuffer pixel writes");
    check((ep_bus_read32(&bus, EP_FB_BASE + EP_FB_BYTES - 1) & 0xFFu) == 0x00,
          "framebuffer word edge read stays in bounds");

    ep_bus_write8(&bus, EP_UART_BASE + EP_UART_DATA, 'O');
    ep_bus_write8(&bus, EP_UART_BASE + EP_UART_DATA, 'K');
    check(strcmp(bus.uart, "OK") == 0, "UART collects bytes");
    check(ep_bus_read8(&bus, EP_UART_BASE + EP_UART_STATUS) == 1,
          "UART reports ready");

    ep_bus_write32(&bus, EP_POWER_BASE, 1);
    check(bus.halted, "power register halts the machine");

    ep_bus_free(&bus);
    free(rom);

    if (failures != 0) {
        printf("%d bus test(s) failed\n", failures);
        return 1;
    }
    printf("all bus tests passed\n");
    return 0;
}
