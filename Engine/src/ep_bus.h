/*
 * ep_bus.h
 * ePhone
 *
 * Memory bus and the S5L8900 register subset used by ePhone's own ARMv6
 * machine. This is original code. It is a bring-up model, not a complete
 * iPhone chipset and not a copy of another emulator.
 */

#ifndef EP_BUS_H
#define EP_BUS_H

#include <stddef.h>
#include <stdint.h>

/* Boot ROM and main memory. The S5L8900 has 128 MiB at 0x08000000. */
#define EP_ROM_BASE 0x00000000u
#define EP_ROM_SIZE 0x00010000u

#define EP_RAM_BASE 0x08000000u
#define EP_RAM_SIZE (128u * 1024u * 1024u)

/* ePhone display aperture. The test code points the CLCD window here. */
#define EP_FB_BASE 0x30000000u
#define EP_FB_WIDTH 320u
#define EP_FB_HEIGHT 480u
#define EP_FB_BYTES (EP_FB_WIDTH * EP_FB_HEIGHT * 2u)

/* S5L8900 peripherals. Addresses are from public hardware documentation. */
#define EP_UART_BASE 0x3CC00000u
#define EP_UART_COUNT 5u
#define EP_UART_STRIDE 0x4000u

#define EP_UART_ULCON 0x00u
#define EP_UART_UCON 0x04u
#define EP_UART_UFCON 0x08u
#define EP_UART_UMCON 0x0Cu
#define EP_UART_UTRSTAT 0x10u
#define EP_UART_UERSTAT 0x14u
#define EP_UART_UFSTAT 0x18u
#define EP_UART_UMSTAT 0x1Cu
#define EP_UART_UTXH 0x20u
#define EP_UART_URXH 0x24u
#define EP_UART_UBAUD 0x28u
#define EP_UART_UDIVSLOT 0x2Cu

#define EP_VIC0_BASE 0x38E00000u
#define EP_VIC1_BASE 0x38E01000u
#define EP_VIC_IRQ_STATUS 0x000u
#define EP_VIC_FIQ_STATUS 0x004u
#define EP_VIC_RAW_STATUS 0x008u
#define EP_VIC_INT_SELECT 0x00Cu
#define EP_VIC_INT_ENABLE 0x010u
#define EP_VIC_INT_ENABLE_CLEAR 0x014u
#define EP_VIC_SOFT_INT 0x018u
#define EP_VIC_SOFT_INT_CLEAR 0x01Cu
#define EP_VIC_PROTECTION 0x020u
#define EP_VIC_PRIORITY_MASK 0x024u
#define EP_VIC_VECTORS 0x100u
#define EP_VIC_ADDRESS 0xF00u

#define EP_TIMER_BASE 0x3E200000u
#define EP_TIMER_WINDOW 0x1000u
#define EP_TIMER_TICK_HIGH 0x080u
#define EP_TIMER_TICK_LOW 0x084u
#define EP_TIMER_IRQ_LATCH 0xF8u
#define EP_TIMER_IRQ_STATUS 0x10000u

#define EP_NAND_BASE 0x38A00000u
#define EP_NAND_WINDOW 0x1000u
#define EP_NAND_ECC_BASE 0x38F00000u
#define EP_NAND_ECC_WINDOW 0x100u

#define EP_LCD_BASE 0x38900000u
#define EP_LCD_WINDOW 0x1000u
#define EP_LCD_WIN1_BASE 0x058u
#define EP_LCD_WIN1_CONTROL 0x05Cu
#define EP_LCD_ENABLE 0x014u
#define EP_LCD_VIDCON0 0x200u
#define EP_LCD_VIDCON1 0x204u

/* ePhone test registers. These are not S5L8900 devices. */
#define EP_TEST_HALT_BASE 0x3F000000u
#define EP_TOUCH_BASE 0x3F000100u

#define EP_UART_LOG_CAPACITY 4096u
#define EP_NAND_BANKS 8u
#define EP_NAND_PAGE_SIZE 2048u
#define EP_NAND_PAGES_PER_BANK 128u
#define EP_NAND_SIZE (EP_NAND_BANKS * EP_NAND_PAGES_PER_BANK * EP_NAND_PAGE_SIZE)

typedef struct EPBus {
    uint8_t *rom;
    uint8_t *ram;
    uint16_t framebuffer[EP_FB_WIDTH * EP_FB_HEIGHT];

    char uart[EP_UART_LOG_CAPACITY];
    size_t uart_length;
    uint32_t uart_regs[EP_UART_COUNT][12];
    uint8_t uart_last_tx;

    uint32_t timer;
    uint32_t timer_high;
    uint32_t timer_regs[EP_TIMER_WINDOW / 4u];

    uint32_t vic_raw[2];
    uint32_t vic_soft[2];
    uint32_t vic_enable[2];
    uint32_t vic_select[2];
    uint32_t vic_vectors[2][32];

    uint8_t *nand;
    uint32_t nand_command;
    uint32_t nand_address[5];
    uint32_t nand_address_count;
    uint32_t nand_bank;
    uint32_t nand_status;
    uint8_t nand_fifo[EP_NAND_PAGE_SIZE];
    uint32_t nand_fifo_position;
    uint32_t nand_fifo_length;
    uint32_t nand_regs[12];

    uint32_t lcd_regs[EP_LCD_WINDOW / 4u];
    uint32_t nand_ecc_regs[EP_NAND_ECC_WINDOW / 4u];

    uint32_t touch_x;
    uint32_t touch_y;
    uint32_t touch_down;

    int halted;
    int faulted;
    char status[160];
    uint64_t reads;
    uint64_t writes;
    uint64_t unmapped_reads;
    uint64_t unmapped_writes;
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

/* Advances the free-running timer and the machine tick by one instruction. */
void ep_bus_tick(EPBus *bus);

/* Replaces the boot ROM image. Returns 0 on success. */
int ep_bus_load_rom(EPBus *bus, const uint8_t *bytes, size_t length);

/* Replaces the NAND image. The image is padded with erased (0xFF) pages. */
int ep_bus_load_nand(EPBus *bus, const uint8_t *bytes, size_t length);

/* VIC helpers used by the machine loop and by tests. */
int ep_bus_irq_pending(const EPBus *bus);
int ep_bus_fiq_pending(const EPBus *bus);
void ep_bus_raise_irq(EPBus *bus, unsigned line);

/* Sets a short status string; the UI shows it verbatim. */
void ep_bus_set_status(EPBus *bus, const char *text);

#endif /* EP_BUS_H */
