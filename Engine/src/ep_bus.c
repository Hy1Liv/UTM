/*
 * ep_bus.c
 * ePhone
 *
 * Memory and devices for the ePhone bring-up machine. Original code.
 */

#include "ep_bus.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void set_status_once(EPBus *bus, const char *text)
{
    if (text != NULL && bus->status[0] == '\0') {
        snprintf(bus->status, sizeof(bus->status), "%s", text);
    }
}

void ep_bus_set_status(EPBus *bus, const char *text)
{
    if (bus == NULL) return;
    snprintf(bus->status, sizeof(bus->status), "%s", text != NULL ? text : "");
}

void ep_bus_init(EPBus *bus)
{
    if (bus == NULL) return;
    memset(bus, 0, sizeof(*bus));
    bus->rom = (uint8_t *)calloc(1, EP_ROM_SIZE);
    bus->ram = (uint8_t *)calloc(1, EP_RAM_SIZE);
    if (bus->rom == NULL || bus->ram == NULL) {
        free(bus->rom);
        free(bus->ram);
        bus->rom = NULL;
        bus->ram = NULL;
        set_status_once(bus, "fault: not enough memory for the machine");
        bus->faulted = 1;
        return;
    }
    ep_bus_reset(bus);
}

void ep_bus_free(EPBus *bus)
{
    if (bus == NULL) return;
    free(bus->rom);
    free(bus->ram);
    bus->rom = NULL;
    bus->ram = NULL;
}

void ep_bus_reset(EPBus *bus)
{
    if (bus == NULL) return;
    if (bus->ram != NULL) memset(bus->ram, 0, EP_RAM_SIZE);
    memset(bus->framebuffer, 0, sizeof(bus->framebuffer));
    memset(bus->uart, 0, sizeof(bus->uart));
    bus->uart_length = 0;
    bus->timer = 0;
    bus->touch_x = 0;
    bus->touch_y = 0;
    bus->touch_down = 0;
    bus->halted = 0;
    bus->faulted = (bus->rom == NULL || bus->ram == NULL);
    bus->reads = 0;
    bus->writes = 0;
    if (bus->faulted) {
        ep_bus_set_status(bus, "fault: machine memory is not ready");
    } else {
        ep_bus_set_status(bus, "ready");
    }
}

int ep_bus_load_rom(EPBus *bus, const uint8_t *bytes, size_t length)
{
    if (bus == NULL || bus->rom == NULL || bytes == NULL) return -1;
    if (length > EP_ROM_SIZE) return -1;
    memset(bus->rom, 0, EP_ROM_SIZE);
    memcpy(bus->rom, bytes, length);
    return 0;
}

static int in_range(uint32_t address, uint32_t base, uint32_t size)
{
    return address >= base && (address - base) < size;
}

uint8_t ep_bus_read8(EPBus *bus, uint32_t address)
{
    if (bus == NULL) return 0;
    bus->reads++;

    if (in_range(address, EP_ROM_BASE, EP_ROM_SIZE)) {
        return bus->rom[address - EP_ROM_BASE];
    }
    if (in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        return bus->ram[address - EP_RAM_BASE];
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        uint16_t pixel = bus->framebuffer[offset / 2u];
        return (offset & 1u) ? (uint8_t)(pixel >> 8) : (uint8_t)(pixel & 0xFFu);
    }
    if (in_range(address, EP_UART_BASE, 0x10u)) {
        uint32_t offset = address - EP_UART_BASE;
        if (offset == EP_UART_RX) return 0; /* no host input is injected */
        if (offset == EP_UART_STATUS) return 0x01; /* always able to send */
        return 0;
    }
    if (in_range(address, EP_TIMER_BASE, 0x10u)) {
        uint32_t offset = address - EP_TIMER_BASE;
        return (uint8_t)(bus->timer >> (offset * 8u));
    }
    if (in_range(address, EP_POWER_BASE, 0x10u)) {
        return (uint8_t)bus->halted;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        if (offset == 0) return (uint8_t)bus->touch_x;
        if (offset == 4) return (uint8_t)bus->touch_y;
        if (offset == 8) return (uint8_t)bus->touch_down;
        return 0;
    }
    return 0;
}

uint16_t ep_bus_read16(EPBus *bus, uint32_t address)
{
    if (bus == NULL) return 0;
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        return bus->framebuffer[offset / 2u];
    }
    return (uint16_t)ep_bus_read8(bus, address) |
           ((uint16_t)ep_bus_read8(bus, address + 1u) << 8);
}

uint32_t ep_bus_read32(EPBus *bus, uint32_t address)
{
    if (bus == NULL) return 0;
    if (in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        uint32_t offset = address - EP_RAM_BASE;
        if (offset + 4u > EP_RAM_SIZE) {
            return (uint32_t)ep_bus_read16(bus, address) |
                   ((uint32_t)ep_bus_read16(bus, address + 2u) << 16);
        }
        uint32_t value;
        memcpy(&value, bus->ram + offset, sizeof(value));
        bus->reads++;
        return value;
    }
    if (in_range(address, EP_ROM_BASE, EP_ROM_SIZE)) {
        uint32_t offset = address - EP_ROM_BASE;
        if (offset + 4u > EP_ROM_SIZE) {
            return (uint32_t)ep_bus_read16(bus, address) |
                   ((uint32_t)ep_bus_read16(bus, address + 2u) << 16);
        }
        uint32_t value;
        memcpy(&value, bus->rom + offset, sizeof(value));
        bus->reads++;
        return value;
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        if (offset + 4u > EP_FB_BYTES) {
            return (uint32_t)ep_bus_read16(bus, address) |
                   ((uint32_t)ep_bus_read16(bus, address + 2u) << 16);
        }
        return (uint32_t)bus->framebuffer[offset / 2u] |
               ((uint32_t)bus->framebuffer[offset / 2u + 1u] << 16);
    }
    if (in_range(address, EP_TIMER_BASE, 0x10u)) {
        return bus->timer;
    }
    if (in_range(address, EP_POWER_BASE, 0x10u)) {
        return (uint32_t)bus->halted;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        if (offset == 0) return bus->touch_x;
        if (offset == 4) return bus->touch_y;
        if (offset == 8) return bus->touch_down;
        return 0;
    }
    return (uint32_t)ep_bus_read16(bus, address) |
           ((uint32_t)ep_bus_read16(bus, address + 2u) << 16);
}

void ep_bus_write8(EPBus *bus, uint32_t address, uint8_t value)
{
    if (bus == NULL) return;
    bus->writes++;

    if (in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        bus->ram[address - EP_RAM_BASE] = value;
        return;
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        uint16_t *pixel = &bus->framebuffer[offset / 2u];
        if (offset & 1u) {
            *pixel = (uint16_t)((*pixel & 0x00FFu) | ((uint16_t)value << 8));
        } else {
            *pixel = (uint16_t)((*pixel & 0xFF00u) | value);
        }
        return;
    }
    if (in_range(address, EP_UART_BASE, 0x10u)) {
        uint32_t offset = address - EP_UART_BASE;
        if (offset == EP_UART_DATA) {
            if (bus->uart_length + 1u < sizeof(bus->uart)) {
                bus->uart[bus->uart_length++] = (char)value;
                bus->uart[bus->uart_length] = '\0';
            }
        } else if (offset == EP_UART_CONTROL) {
            /* Loopback and baud settings are accepted but not used. */
        }
        return;
    }
    if (in_range(address, EP_TIMER_BASE, 0x10u)) {
        uint32_t offset = address - EP_TIMER_BASE;
        if (offset == 0) bus->timer = value;
        return;
    }
    if (in_range(address, EP_POWER_BASE, 0x10u)) {
        if (value != 0) {
            bus->halted = 1;
            ep_bus_set_status(bus, "halted");
        }
        return;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        if (offset == 0) bus->touch_x = value;
        else if (offset == 4) bus->touch_y = value;
        else if (offset == 8) bus->touch_down = value ? 1u : 0u;
        return;
    }
    /* ROM and unmapped addresses ignore writes. */
}

void ep_bus_write16(EPBus *bus, uint32_t address, uint16_t value)
{
    if (bus == NULL) return;
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        bus->framebuffer[offset / 2u] = value;
        bus->writes++;
        return;
    }
    ep_bus_write8(bus, address, (uint8_t)(value & 0xFFu));
    ep_bus_write8(bus, address + 1u, (uint8_t)(value >> 8));
}

void ep_bus_write32(EPBus *bus, uint32_t address, uint32_t value)
{
    if (bus == NULL) return;
    if (in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        uint32_t offset = address - EP_RAM_BASE;
        if (offset + 4u > EP_RAM_SIZE) {
            ep_bus_write16(bus, address, (uint16_t)(value & 0xFFFFu));
            ep_bus_write16(bus, address + 2u, (uint16_t)(value >> 16));
            return;
        }
        memcpy(bus->ram + offset, &value, sizeof(value));
        bus->writes++;
        return;
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        if (offset + 4u > EP_FB_BYTES) {
            ep_bus_write16(bus, address, (uint16_t)(value & 0xFFFFu));
            ep_bus_write16(bus, address + 2u, (uint16_t)(value >> 16));
            return;
        }
        bus->framebuffer[offset / 2u] = (uint16_t)(value & 0xFFFFu);
        bus->framebuffer[offset / 2u + 1u] = (uint16_t)(value >> 16);
        bus->writes++;
        return;
    }
    if (in_range(address, EP_UART_BASE, 0x10u)) {
        uint32_t offset = address - EP_UART_BASE;
        if (offset == EP_UART_DATA) {
            ep_bus_write8(bus, address, (uint8_t)(value & 0xFFu));
        }
        return;
    }
    if (in_range(address, EP_TIMER_BASE, 0x10u)) {
        if (address == EP_TIMER_BASE) bus->timer = value;
        return;
    }
    if (in_range(address, EP_POWER_BASE, 0x10u)) {
        if (value != 0) {
            bus->halted = 1;
            ep_bus_set_status(bus, "halted");
        }
        return;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        if (offset == 0) bus->touch_x = value;
        else if (offset == 4) bus->touch_y = value;
        else if (offset == 8) bus->touch_down = value ? 1u : 0u;
        return;
    }
    ep_bus_write16(bus, address, (uint16_t)(value & 0xFFFFu));
    ep_bus_write16(bus, address + 2u, (uint16_t)(value >> 16));
}

void ep_bus_tick(EPBus *bus)
{
    if (bus == NULL) return;
    bus->timer++;
}
