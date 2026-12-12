/*
 * ep_bus.c
 * ePhone
 *
 * Memory and the S5L8900 register subset for ePhone's original machine.
 * The implementation is deliberately a bring-up model: it has enough of the
 * UART, VIC, timer, NAND and CLCD to test a boot stage, but it is not a full
 * iPhone chipset. No code is copied from another emulator.
 */

#include "ep_bus.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define EP_NAND_CMD_RESET 0xFFu
#define EP_NAND_CMD_ID 0x90u
#define EP_NAND_CMD_STATUS 0x70u
#define EP_NAND_CMD_READ 0x30u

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

static int in_range(uint32_t address, uint32_t base, uint32_t size)
{
    return address >= base && (address - base) < size;
}

static uint32_t compose32(const uint8_t *bytes)
{
    return (uint32_t)bytes[0]
         | ((uint32_t)bytes[1] << 8)
         | ((uint32_t)bytes[2] << 16)
         | ((uint32_t)bytes[3] << 24);
}

/* ------------------------------------------------------------------------- */
/* NAND image                                                                */
/* ------------------------------------------------------------------------- */

static void nand_default_image(EPBus *bus)
{
    static const char page0[] = "EPND ePhone S5L8900 NAND OK\r\n";
    static const char page1[] = "NAND page 1: Thumb and VIC reachable\r\n";

    if (bus->nand == NULL) return;
    memset(bus->nand, 0xFF, EP_NAND_SIZE);
    memcpy(bus->nand, page0, sizeof(page0) - 1u);
    memcpy(bus->nand + EP_NAND_PAGE_SIZE, page1, sizeof(page1) - 1u);
}

int ep_bus_load_nand(EPBus *bus, const uint8_t *bytes, size_t length)
{
    if (bus == NULL || bus->nand == NULL || bytes == NULL) return -1;
    if (length > EP_NAND_SIZE) return -1;
    memset(bus->nand, 0xFF, EP_NAND_SIZE);
    memcpy(bus->nand, bytes, length);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* UART                                                                      */
/* ------------------------------------------------------------------------- */

static uint32_t uart_read32(const EPBus *bus, uint32_t address, int *mapped)
{
    uint32_t offset = address - EP_UART_BASE;
    uint32_t channel;
    uint32_t reg;

    if (offset >= EP_UART_COUNT * EP_UART_STRIDE) {
        *mapped = 0;
        return 0;
    }

    channel = offset / EP_UART_STRIDE;
    reg = offset % EP_UART_STRIDE;
    *mapped = 1;

    switch (reg) {
    case EP_UART_UTRSTAT:
        /* Transmitter buffer and shift register are empty. */
        return 0x06u;
    case EP_UART_UTXH:
        return bus->uart_last_tx;
    case EP_UART_URXH:
        return 0; /* Host input is not connected yet. */
    default:
        if ((reg & 3u) == 0u && (reg / 4u) < 12u) {
            return bus->uart_regs[channel][reg / 4u];
        }
        return 0;
    }
}

static void uart_write32(EPBus *bus, uint32_t address, uint32_t value)
{
    uint32_t offset = address - EP_UART_BASE;
    uint32_t channel;
    uint32_t reg;

    if (offset >= EP_UART_COUNT * EP_UART_STRIDE) return;
    channel = offset / EP_UART_STRIDE;
    reg = offset % EP_UART_STRIDE;

    if (reg == EP_UART_UTXH) {
        uint8_t byte = (uint8_t)(value & 0xFFu);
        bus->uart_last_tx = byte;
        if (channel == 0u && bus->uart_length + 1u < sizeof(bus->uart)) {
            bus->uart[bus->uart_length++] = (char)byte;
            bus->uart[bus->uart_length] = '\0';
        }
        return;
    }

    if ((reg & 3u) == 0u && (reg / 4u) < 12u) {
        bus->uart_regs[channel][reg / 4u] = value;
    }
}

/* ------------------------------------------------------------------------- */
/* VIC                                                                       */
/* ------------------------------------------------------------------------- */

static uint32_t vic_raw_value(const EPBus *bus, int bank)
{
    return bus->vic_raw[bank] | bus->vic_soft[bank];
}

static uint32_t vic_irq_value(const EPBus *bus, int bank)
{
    return vic_raw_value(bus, bank) & bus->vic_enable[bank]
         & ~bus->vic_select[bank];
}

static uint32_t vic_fiq_value(const EPBus *bus, int bank)
{
    return vic_raw_value(bus, bank) & bus->vic_enable[bank]
         & bus->vic_select[bank];
}

static uint32_t vic_read32(EPBus *bus, int bank, uint32_t offset, int *mapped)
{
    *mapped = 1;

    switch (offset) {
    case EP_VIC_IRQ_STATUS: return vic_irq_value(bus, bank);
    case EP_VIC_FIQ_STATUS: return vic_fiq_value(bus, bank);
    case EP_VIC_RAW_STATUS: return vic_raw_value(bus, bank);
    case EP_VIC_INT_SELECT: return bus->vic_select[bank];
    case EP_VIC_INT_ENABLE: return bus->vic_enable[bank];
    case EP_VIC_PROTECTION:
    case EP_VIC_PRIORITY_MASK:
        return 0;
    case EP_VIC_ADDRESS: {
        uint32_t active = vic_irq_value(bus, bank);
        unsigned line;
        for (line = 0; line < 32u; line++) {
            if (active & (1u << line)) {
                return bus->vic_vectors[bank][line];
            }
        }
        return 0;
    }
    default:
        if (offset >= EP_VIC_VECTORS && offset < EP_VIC_ADDRESS &&
            ((offset - EP_VIC_VECTORS) & 3u) == 0u) {
            unsigned line = (offset - EP_VIC_VECTORS) / 4u;
            if (line < 32u) return bus->vic_vectors[bank][line];
        }
        *mapped = 0;
        return 0;
    }
}

static void vic_write32(EPBus *bus, int bank, uint32_t offset, uint32_t value)
{
    switch (offset) {
    case EP_VIC_INT_SELECT:
        bus->vic_select[bank] = value;
        break;
    case EP_VIC_INT_ENABLE:
        bus->vic_enable[bank] |= value;
        break;
    case EP_VIC_INT_ENABLE_CLEAR:
        bus->vic_enable[bank] &= ~value;
        break;
    case EP_VIC_SOFT_INT:
        bus->vic_soft[bank] |= value;
        break;
    case EP_VIC_SOFT_INT_CLEAR:
        bus->vic_soft[bank] &= ~value;
        break;
    default:
        if (offset >= EP_VIC_VECTORS && offset < EP_VIC_ADDRESS &&
            ((offset - EP_VIC_VECTORS) & 3u) == 0u) {
            unsigned line = (offset - EP_VIC_VECTORS) / 4u;
            if (line < 32u) bus->vic_vectors[bank][line] = value;
        }
        break;
    }
}

/* ------------------------------------------------------------------------- */
/* Timer                                                                     */
/* ------------------------------------------------------------------------- */

static uint32_t timer_read32(const EPBus *bus, uint32_t offset, int *mapped)
{
    *mapped = 1;

    if (offset == EP_TIMER_TICK_HIGH) return bus->timer_high;
    if (offset == EP_TIMER_TICK_LOW) return bus->timer;
    if (offset == EP_TIMER_IRQ_STATUS) return 0;
    if (offset < EP_TIMER_WINDOW && (offset & 3u) == 0u) {
        return bus->timer_regs[offset / 4u];
    }

    *mapped = 0;
    return 0;
}

static void timer_write32(EPBus *bus, uint32_t offset, uint32_t value)
{
    if (offset == EP_TIMER_IRQ_LATCH) {
        bus->timer_regs[offset / 4u] = value;
        return;
    }
    if (offset < EP_TIMER_WINDOW && (offset & 3u) == 0u) {
        bus->timer_regs[offset / 4u] = value;
    }
}

/* ------------------------------------------------------------------------- */
/* NAND                                                                      */
/* ------------------------------------------------------------------------- */

static void nand_fill_id(EPBus *bus)
{
    bus->nand_fifo[0] = 0xECu;
    bus->nand_fifo[1] = 0xD5u;
    bus->nand_fifo[2] = 0x55u;
    bus->nand_fifo[3] = 0xA5u;
    bus->nand_fifo[4] = 0x00u;
    bus->nand_fifo_position = 0;
    bus->nand_fifo_length = 5;
}

static void nand_fill_status(EPBus *bus)
{
    bus->nand_fifo[0] = 0xE0u;
    bus->nand_fifo_position = 0;
    bus->nand_fifo_length = 1;
}

static void nand_read_page(EPBus *bus, uint32_t page)
{
    uint32_t bank = bus->nand_bank & (EP_NAND_BANKS - 1u);
    uint32_t address = (bank * EP_NAND_PAGES_PER_BANK + page) * EP_NAND_PAGE_SIZE;

    if (bus->nand == NULL || page >= EP_NAND_PAGES_PER_BANK ||
        address + EP_NAND_PAGE_SIZE > EP_NAND_SIZE) {
        memset(bus->nand_fifo, 0xFF, sizeof(bus->nand_fifo));
    } else {
        memcpy(bus->nand_fifo, bus->nand + address, EP_NAND_PAGE_SIZE);
    }
    bus->nand_fifo_position = 0;
    bus->nand_fifo_length = EP_NAND_PAGE_SIZE;
}

static void nand_command(EPBus *bus, uint32_t command)
{
    uint32_t page;

    bus->nand_command = command & 0xFFu;
    switch (bus->nand_command) {
    case EP_NAND_CMD_RESET:
        bus->nand_address_count = 0;
        bus->nand_fifo_position = 0;
        bus->nand_fifo_length = 0;
        bus->nand_status = 0xE0u;
        break;
    case EP_NAND_CMD_ID:
        nand_fill_id(bus);
        break;
    case EP_NAND_CMD_STATUS:
        nand_fill_status(bus);
        break;
    case EP_NAND_CMD_READ:
        page = bus->nand_address[2]
             | (bus->nand_address[3] << 8)
             | (bus->nand_address[4] << 16);
        nand_read_page(bus, page);
        break;
    default:
        break;
    }
}

static uint32_t nand_read32(EPBus *bus, uint32_t offset, int *mapped)
{
    *mapped = 1;

    if (offset == 0x80u) {
        uint32_t value = 0;
        unsigned i;
        for (i = 0; i < 4u; i++) {
            uint8_t byte = 0xFFu;
            if (bus->nand_fifo_position < bus->nand_fifo_length) {
                byte = bus->nand_fifo[bus->nand_fifo_position++];
            }
            value |= (uint32_t)byte << (i * 8u);
        }
        return value;
    }
    if (offset == 0x48u) return 0x0Du; /* ready, address done, transfer done */
    if (offset == 0x08u) return bus->nand_command;
    if (offset == 0x0Cu) return bus->nand_address[0];
    if (offset == 0x10u) return bus->nand_address[1];
    if (offset == 0x2Cu) return bus->nand_address_count;
    if (offset == 0x30u) return bus->nand_bank;
    if (offset == 0x44u) return bus->nand_status;
    if (offset == 0x100u && (EP_NAND_WINDOW >= 0x104u)) return bus->nand_regs[0];

    *mapped = 0;
    return 0;
}

static void nand_write32(EPBus *bus, uint32_t offset, uint32_t value)
{
    if (offset == 0x08u) {
        nand_command(bus, value);
        return;
    }
    if (offset == 0x0Cu || offset == 0x10u) {
        if (bus->nand_address_count < 5u) {
            bus->nand_address[bus->nand_address_count++] = value & 0xFFu;
        }
        return;
    }
    if (offset == 0x2Cu) {
        bus->nand_address_count = value < 5u ? value : 5u;
        return;
    }
    if (offset == 0x30u) {
        bus->nand_bank = value & 0x7u;
        return;
    }
    if (offset == 0x48u) {
        /* Status bits are write-one-to-clear. The model is always ready. */
        return;
    }
    if (offset == 0x80u) {
        /* Programming is outside the bring-up subset. */
        return;
    }
    if (offset == 0x100u && EP_NAND_WINDOW >= 0x104u) {
        bus->nand_regs[0] = value;
    }
}

/* ------------------------------------------------------------------------- */
/* Device read/write                                                         */
/* ------------------------------------------------------------------------- */

static uint32_t device_read32(EPBus *bus, uint32_t address, int *mapped)
{
    *mapped = 0;

    if (in_range(address, EP_UART_BASE, EP_UART_COUNT * EP_UART_STRIDE)) {
        return uart_read32(bus, address, mapped);
    }
    if (in_range(address, EP_VIC0_BASE, 0x1000u)) {
        return vic_read32(bus, 0, address - EP_VIC0_BASE, mapped);
    }
    if (in_range(address, EP_VIC1_BASE, 0x1000u)) {
        return vic_read32(bus, 1, address - EP_VIC1_BASE, mapped);
    }
    if (in_range(address, EP_TIMER_BASE, EP_TIMER_WINDOW) ||
        (address >= EP_TIMER_BASE && address < EP_TIMER_BASE + EP_TIMER_IRQ_STATUS + 4u)) {
        if (address < EP_TIMER_BASE + EP_TIMER_WINDOW) {
            return timer_read32(bus, address - EP_TIMER_BASE, mapped);
        }
        if (address == EP_TIMER_BASE + EP_TIMER_IRQ_STATUS) {
            *mapped = 1;
            return 0;
        }
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW)) {
        return nand_read32(bus, address - EP_NAND_BASE, mapped);
    }
    if (in_range(address, EP_NAND_ECC_BASE, EP_NAND_ECC_WINDOW)) {
        uint32_t offset = address - EP_NAND_ECC_BASE;
        *mapped = 1;
        if (offset == 0x10u) return 1; /* controller ready */
        if ((offset & 3u) == 0u && offset / 4u < EP_NAND_ECC_WINDOW / 4u) {
            return bus->nand_ecc_regs[offset / 4u];
        }
        return 0;
    }
    if (in_range(address, EP_LCD_BASE, EP_LCD_WINDOW)) {
        uint32_t offset = address - EP_LCD_BASE;
        *mapped = 1;
        if ((offset & 3u) == 0u && offset / 4u < EP_LCD_WINDOW / 4u) {
            return bus->lcd_regs[offset / 4u];
        }
        return 0;
    }
    if (in_range(address, EP_TEST_HALT_BASE, 0x10u)) {
        *mapped = 1;
        return (uint32_t)bus->halted;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        *mapped = 1;
        if (offset == 0u) return bus->touch_x;
        if (offset == 4u) return bus->touch_y;
        if (offset == 8u) return bus->touch_down;
        return 0;
    }
    return 0;
}

static void device_write32(EPBus *bus, uint32_t address, uint32_t value)
{
    if (in_range(address, EP_UART_BASE, EP_UART_COUNT * EP_UART_STRIDE)) {
        uart_write32(bus, address, value);
        return;
    }
    if (in_range(address, EP_VIC0_BASE, 0x1000u)) {
        vic_write32(bus, 0, address - EP_VIC0_BASE, value);
        return;
    }
    if (in_range(address, EP_VIC1_BASE, 0x1000u)) {
        vic_write32(bus, 1, address - EP_VIC1_BASE, value);
        return;
    }
    if (in_range(address, EP_TIMER_BASE, EP_TIMER_WINDOW)) {
        timer_write32(bus, address - EP_TIMER_BASE, value);
        return;
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW)) {
        nand_write32(bus, address - EP_NAND_BASE, value);
        return;
    }
    if (in_range(address, EP_NAND_ECC_BASE, EP_NAND_ECC_WINDOW)) {
        uint32_t offset = address - EP_NAND_ECC_BASE;
        if ((offset & 3u) == 0u && offset / 4u < EP_NAND_ECC_WINDOW / 4u) {
            bus->nand_ecc_regs[offset / 4u] = value;
        }
        return;
    }
    if (in_range(address, EP_LCD_BASE, EP_LCD_WINDOW)) {
        uint32_t offset = address - EP_LCD_BASE;
        if ((offset & 3u) == 0u && offset / 4u < EP_LCD_WINDOW / 4u) {
            bus->lcd_regs[offset / 4u] = value;
        }
        return;
    }
    if (in_range(address, EP_TEST_HALT_BASE, 0x10u)) {
        if (value != 0u) {
            bus->halted = 1;
            ep_bus_set_status(bus, "halted");
        }
        return;
    }
    if (in_range(address, EP_TOUCH_BASE, 0x10u)) {
        uint32_t offset = address - EP_TOUCH_BASE;
        if (offset == 0u) bus->touch_x = value;
        else if (offset == 4u) bus->touch_y = value;
        else if (offset == 8u) bus->touch_down = value ? 1u : 0u;
    }
}

/* ------------------------------------------------------------------------- */
/* Lifecycle                                                                 */
/* ------------------------------------------------------------------------- */

void ep_bus_init(EPBus *bus)
{
    if (bus == NULL) return;
    memset(bus, 0, sizeof(*bus));
    bus->rom = (uint8_t *)calloc(1, EP_ROM_SIZE);
    bus->ram = (uint8_t *)calloc(1, EP_RAM_SIZE);
    bus->nand = (uint8_t *)malloc(EP_NAND_SIZE);
    if (bus->rom == NULL || bus->ram == NULL || bus->nand == NULL) {
        free(bus->rom);
        free(bus->ram);
        free(bus->nand);
        bus->rom = NULL;
        bus->ram = NULL;
        bus->nand = NULL;
        set_status_once(bus, "fault: not enough memory for the S5L8900 machine");
        bus->faulted = 1;
        return;
    }
    nand_default_image(bus);
    ep_bus_reset(bus);
}

void ep_bus_free(EPBus *bus)
{
    if (bus == NULL) return;
    free(bus->rom);
    free(bus->ram);
    free(bus->nand);
    bus->rom = NULL;
    bus->ram = NULL;
    bus->nand = NULL;
}

void ep_bus_reset(EPBus *bus)
{
    if (bus == NULL) return;
    if (bus->ram != NULL) memset(bus->ram, 0, EP_RAM_SIZE);
    memset(bus->framebuffer, 0, sizeof(bus->framebuffer));
    memset(bus->uart, 0, sizeof(bus->uart));
    memset(bus->uart_regs, 0, sizeof(bus->uart_regs));
    bus->uart_length = 0;
    bus->uart_last_tx = 0;
    bus->timer = 0;
    bus->timer_high = 0;
    memset(bus->timer_regs, 0, sizeof(bus->timer_regs));
    memset(bus->vic_raw, 0, sizeof(bus->vic_raw));
    memset(bus->vic_soft, 0, sizeof(bus->vic_soft));
    memset(bus->vic_enable, 0, sizeof(bus->vic_enable));
    memset(bus->vic_select, 0, sizeof(bus->vic_select));
    memset(bus->vic_vectors, 0, sizeof(bus->vic_vectors));
    bus->nand_command = 0;
    memset(bus->nand_address, 0, sizeof(bus->nand_address));
    bus->nand_address_count = 0;
    bus->nand_bank = 0;
    bus->nand_status = 0xE0u;
    bus->nand_fifo_position = 0;
    bus->nand_fifo_length = 0;
    memset(bus->nand_regs, 0, sizeof(bus->nand_regs));
    memset(bus->lcd_regs, 0, sizeof(bus->lcd_regs));
    memset(bus->nand_ecc_regs, 0, sizeof(bus->nand_ecc_regs));
    bus->touch_x = 0;
    bus->touch_y = 0;
    bus->touch_down = 0;
    bus->halted = 0;
    bus->faulted = (bus->rom == NULL || bus->ram == NULL || bus->nand == NULL);
    bus->reads = 0;
    bus->writes = 0;
    bus->unmapped_reads = 0;
    bus->unmapped_writes = 0;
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

/* ------------------------------------------------------------------------- */
/* Byte, halfword and word access                                            */
/* ------------------------------------------------------------------------- */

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
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW)
        && address >= EP_NAND_BASE + 0x80u
        && address < EP_NAND_BASE + 0x84u) {
        if (bus->nand_fifo_position < bus->nand_fifo_length) {
            return bus->nand_fifo[bus->nand_fifo_position++];
        }
        return 0xFFu;
    }

    {
        int mapped = 0;
        uint32_t word = device_read32(bus, address & ~3u, &mapped);
        if (mapped) {
            return (uint8_t)(word >> ((address & 3u) * 8u));
        }
    }

    bus->unmapped_reads++;
    return 0;
}

uint16_t ep_bus_read16(EPBus *bus, uint32_t address)
{
    if (bus == NULL) return 0;

    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        if ((offset & 1u) == 0u && offset + 2u <= EP_FB_BYTES) {
            bus->reads++;
            return bus->framebuffer[offset / 2u];
        }
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW)
        && address == EP_NAND_BASE + 0x80u) {
        uint32_t lo = ep_bus_read8(bus, address);
        uint32_t hi = ep_bus_read8(bus, address + 1u);
        return (uint16_t)(lo | (hi << 8));
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES) ||
        in_range(address, EP_ROM_BASE, EP_ROM_SIZE) ||
        in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        uint32_t lo = ep_bus_read8(bus, address);
        uint32_t hi = ep_bus_read8(bus, address + 1u);
        return (uint16_t)(lo | (hi << 8));
    }
    {
        int mapped = 0;
        uint32_t word = device_read32(bus, address & ~3u, &mapped);
        if (mapped) {
            return (uint16_t)(word >> ((address & 3u) * 8u));
        }
    }

    bus->unmapped_reads++;
    return 0;
}

uint32_t ep_bus_read32(EPBus *bus, uint32_t address)
{
    if (bus == NULL) return 0;

    if (in_range(address, EP_RAM_BASE, EP_RAM_SIZE)) {
        uint32_t offset = address - EP_RAM_BASE;
        bus->reads++;
        if ((address & 3u) == 0u && offset + 4u <= EP_RAM_SIZE) {
            uint32_t value;
            memcpy(&value, bus->ram + offset, sizeof(value));
            return value;
        }
        {
            uint8_t bytes[4] = { 0, 0, 0, 0 };
            uint32_t available = EP_RAM_SIZE - offset;
            if (available > 4u) available = 4u;
            memcpy(bytes, bus->ram + offset, available);
            return compose32(bytes);
        }
    }
    if (in_range(address, EP_ROM_BASE, EP_ROM_SIZE)) {
        uint32_t offset = address - EP_ROM_BASE;
        bus->reads++;
        if ((address & 3u) == 0u && offset + 4u <= EP_ROM_SIZE) {
            uint32_t value;
            memcpy(&value, bus->rom + offset, sizeof(value));
            return value;
        }
        {
            uint8_t bytes[4] = { 0, 0, 0, 0 };
            uint32_t available = EP_ROM_SIZE - offset;
            if (available > 4u) available = 4u;
            memcpy(bytes, bus->rom + offset, available);
            return compose32(bytes);
        }
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        bus->reads++;
        if ((offset & 3u) == 0u && offset + 4u <= EP_FB_BYTES) {
            return (uint32_t)bus->framebuffer[offset / 2u]
                 | ((uint32_t)bus->framebuffer[offset / 2u + 1u] << 16);
        }
        {
            uint8_t bytes[4] = { 0, 0, 0, 0 };
            uint32_t available = EP_FB_BYTES - offset;
            uint32_t i;
            if (available > 4u) available = 4u;
            for (i = 0; i < available; i++) {
                bytes[i] = ep_bus_read8(bus, address + i);
            }
            return compose32(bytes);
        }
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW)
        && address == EP_NAND_BASE + 0x80u) {
        uint32_t value = 0;
        unsigned i;
        for (i = 0; i < 4u; i++) {
            value |= (uint32_t)ep_bus_read8(bus, address + i) << (i * 8u);
        }
        return value;
    }

    {
        int mapped = 0;
        uint32_t value = device_read32(bus, address, &mapped);
        if (mapped) {
            bus->reads++;
            return value;
        }
    }

    bus->unmapped_reads++;
    return 0;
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
    if (in_range(address, EP_UART_BASE, EP_UART_COUNT * EP_UART_STRIDE)) {
        uart_write32(bus, address, value);
        return;
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW) &&
        address == EP_NAND_BASE + 0x80u) {
        return; /* programming is outside the subset */
    }

    if (in_range(address, EP_ROM_BASE, EP_ROM_SIZE)) {
        return; /* ROM ignores writes */
    }

    if (in_range(address, EP_VIC0_BASE, 0x1000u) ||
        in_range(address, EP_VIC1_BASE, 0x1000u) ||
        in_range(address, EP_TIMER_BASE, EP_TIMER_WINDOW) ||
        in_range(address, EP_NAND_BASE, EP_NAND_WINDOW) ||
        in_range(address, EP_NAND_ECC_BASE, EP_NAND_ECC_WINDOW) ||
        in_range(address, EP_LCD_BASE, EP_LCD_WINDOW) ||
        in_range(address, EP_TEST_HALT_BASE, 0x10u) ||
        in_range(address, EP_TOUCH_BASE, 0x10u)) {
        /* Merge a byte into the little-endian register. A read-modify-write
         * is enough for byte-wide device access. */
        uint8_t old[4];
        uint32_t word;
        unsigned i;
        for (i = 0; i < 4u; i++) old[i] = ep_bus_read8(bus, (address & ~3u) + i);
        word = compose32(old);
        word &= ~(0xFFu << ((address & 3u) * 8u));
        word |= (uint32_t)value << ((address & 3u) * 8u);
        device_write32(bus, address & ~3u, word);
        return;
    }

    bus->unmapped_writes++;
}

void ep_bus_write16(EPBus *bus, uint32_t address, uint16_t value)
{
    if (bus == NULL) return;

    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        if ((offset & 1u) == 0u && offset + 2u <= EP_FB_BYTES) {
            bus->framebuffer[offset / 2u] = value;
            bus->writes++;
            return;
        }
    }
    if (in_range(address, EP_NAND_BASE, EP_NAND_WINDOW) &&
        address == EP_NAND_BASE + 0x80u) {
        return;
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES) ||
        in_range(address, EP_ROM_BASE, EP_ROM_SIZE) ||
        in_range(address, EP_RAM_BASE, EP_RAM_SIZE) ||
        in_range(address, EP_VIC0_BASE, 0x1000u) ||
        in_range(address, EP_VIC1_BASE, 0x1000u) ||
        in_range(address, EP_TIMER_BASE, EP_TIMER_WINDOW) ||
        in_range(address, EP_NAND_BASE, EP_NAND_WINDOW) ||
        in_range(address, EP_NAND_ECC_BASE, EP_NAND_ECC_WINDOW) ||
        in_range(address, EP_LCD_BASE, EP_LCD_WINDOW) ||
        in_range(address, EP_TEST_HALT_BASE, 0x10u) ||
        in_range(address, EP_TOUCH_BASE, 0x10u)) {
        ep_bus_write8(bus, address, (uint8_t)(value & 0xFFu));
        ep_bus_write8(bus, address + 1u, (uint8_t)(value >> 8));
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
        bus->writes++;
        if ((address & 3u) == 0u && offset + 4u <= EP_RAM_SIZE) {
            memcpy(bus->ram + offset, &value, sizeof(value));
        } else {
            unsigned i;
            uint32_t available = EP_RAM_SIZE - offset;
            if (available > 4u) available = 4u;
            for (i = 0; i < available; i++) {
                bus->ram[offset + i] = (uint8_t)(value >> (i * 8u));
            }
        }
        return;
    }
    if (in_range(address, EP_ROM_BASE, EP_ROM_SIZE)) {
        return;
    }
    if (in_range(address, EP_FB_BASE, EP_FB_BYTES)) {
        uint32_t offset = address - EP_FB_BASE;
        bus->writes++;
        if ((offset & 3u) == 0u && offset + 4u <= EP_FB_BYTES) {
            bus->framebuffer[offset / 2u] = (uint16_t)(value & 0xFFFFu);
            bus->framebuffer[offset / 2u + 1u] = (uint16_t)(value >> 16);
        } else {
            unsigned i;
            uint32_t available = EP_FB_BYTES - offset;
            if (available > 4u) available = 4u;
            for (i = 0; i < available; i++) {
                ep_bus_write8(bus, address + i,
                              (uint8_t)(value >> (i * 8u)));
            }
        }
        return;
    }
    if (in_range(address, EP_UART_BASE, EP_UART_COUNT * EP_UART_STRIDE) ||
        in_range(address, EP_VIC0_BASE, 0x1000u) ||
        in_range(address, EP_VIC1_BASE, 0x1000u) ||
        in_range(address, EP_TIMER_BASE, EP_TIMER_WINDOW) ||
        in_range(address, EP_NAND_BASE, EP_NAND_WINDOW) ||
        in_range(address, EP_NAND_ECC_BASE, EP_NAND_ECC_WINDOW) ||
        in_range(address, EP_LCD_BASE, EP_LCD_WINDOW) ||
        in_range(address, EP_TEST_HALT_BASE, 0x10u) ||
        in_range(address, EP_TOUCH_BASE, 0x10u)) {
        device_write32(bus, address, value);
        bus->writes++;
        return;
    }

    bus->unmapped_writes++;
}

void ep_bus_tick(EPBus *bus)
{
    if (bus == NULL) return;
    bus->timer++;
    if (bus->timer == 0u) bus->timer_high++;
}

int ep_bus_irq_pending(const EPBus *bus)
{
    if (bus == NULL) return 0;
    return (vic_irq_value(bus, 0) != 0u) || (vic_irq_value(bus, 1) != 0u);
}

int ep_bus_fiq_pending(const EPBus *bus)
{
    if (bus == NULL) return 0;
    return (vic_fiq_value(bus, 0) != 0u) || (vic_fiq_value(bus, 1) != 0u);
}

void ep_bus_raise_irq(EPBus *bus, unsigned line)
{
    if (bus == NULL) return;
    if (line < 32u) bus->vic_raw[0] |= 1u << line;
    else if (line < 64u) bus->vic_raw[1] |= 1u << (line - 32u);
}
