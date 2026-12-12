/*
 * test_bus.c
 * ePhone
 *
 * Host tests for the S5L8900 register subset and the memory edges. These
 * tests do not use Apple firmware or a full chipset model.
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

static EPBus bus;

static void reset_bus(void)
{
    ep_bus_reset(&bus);
}

static void test_memory_edges(void)
{
    uint8_t rom[EP_ROM_SIZE];
    memset(rom, 0, sizeof(rom));
    rom[EP_ROM_SIZE - 1] = 0xAA;
    rom[EP_ROM_SIZE - 2] = 0xBB;

    reset_bus();
    check(ep_bus_load_rom(&bus, rom, sizeof(rom)) == 0, "ROM loads");
    check(ep_bus_read8(&bus, EP_ROM_SIZE - 1) == 0xAA,
          "last ROM byte reads");
    check((ep_bus_read32(&bus, EP_ROM_SIZE - 1) & 0xFFu) == 0xAA,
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
    check((ep_bus_read32(&bus, EP_FB_BASE + EP_FB_BYTES - 1) & 0xFFu) == 0xF8u,
          "framebuffer word edge read stays in bounds");

    ep_bus_write32(&bus, EP_FB_BASE + EP_FB_BYTES - 1, 0xA1B2C3D4u);
    check(ep_bus_read8(&bus, EP_FB_BASE + EP_FB_BYTES - 1) == 0xD4u,
          "unaligned framebuffer word write stays in bounds");
}

static void test_uart(void)
{
    reset_bus();
    ep_bus_write8(&bus, EP_UART_BASE + EP_UART_UTXH, 'O');
    ep_bus_write8(&bus, EP_UART_BASE + EP_UART_UTXH, 'K');
    check(strcmp(bus.uart, "OK") == 0, "UART collects bytes");
    check(ep_bus_read8(&bus, EP_UART_BASE + EP_UART_UTRSTAT) == 6,
          "UART reports transmitter empty");
    check(ep_bus_read8(&bus, EP_UART_BASE + EP_UART_UTXH) == 'K',
          "UART returns the last transmitted byte");

    ep_bus_write32(&bus, EP_UART_BASE + EP_UART_UCON, 0x405u);
    check(ep_bus_read32(&bus, EP_UART_BASE + EP_UART_UCON) == 0x405u,
          "UART control register stores");

    ep_bus_write32(&bus, EP_UART_BASE + EP_UART_STRIDE + EP_UART_UTXH, 'X');
    check(strcmp(bus.uart, "OK") == 0, "UART1 does not pollute the console log");
}

static void test_timer(void)
{
    reset_bus();
    ep_bus_tick(&bus);
    ep_bus_tick(&bus);
    ep_bus_tick(&bus);
    check(ep_bus_read32(&bus, EP_TIMER_BASE + EP_TIMER_TICK_LOW) == 3u,
          "timer tick counter advances");
    check(ep_bus_read8(&bus, EP_TIMER_BASE + EP_TIMER_TICK_LOW + 3u) == 0u,
          "timer byte read stays in its register");
    check(ep_bus_read8(&bus, EP_TIMER_BASE + EP_TIMER_TICK_HIGH) == 0u,
          "timer high word reads");
}

static void test_vic(void)
{
    reset_bus();
    ep_bus_raise_irq(&bus, 7);
    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_INT_ENABLE, 1u << 7);
    check((ep_bus_read32(&bus, EP_VIC0_BASE + EP_VIC_IRQ_STATUS) & (1u << 7)) != 0u,
          "VIC reports an enabled raw interrupt");
    check(ep_bus_irq_pending(&bus) != 0, "VIC asks the CPU for an IRQ");

    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_VECTORS + 7u * 4u, 0x1234u);
    check(ep_bus_read32(&bus, EP_VIC0_BASE + EP_VIC_ADDRESS) == 0x1234u,
          "VIC returns the selected vector");

    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_INT_ENABLE_CLEAR, 1u << 7);
    check(ep_bus_irq_pending(&bus) == 0, "VIC clear removes the IRQ");

    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_SOFT_INT, 1u);
    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_INT_ENABLE, 1u);
    check(ep_bus_irq_pending(&bus) != 0, "VIC software interrupt works");
    ep_bus_write32(&bus, EP_VIC0_BASE + EP_VIC_SOFT_INT_CLEAR, 1u);
    check(ep_bus_irq_pending(&bus) == 0, "VIC software interrupt clears");
}

static void test_nand(void)
{
    uint8_t id[5];
    uint8_t text[24];
    unsigned i;

    reset_bus();

    ep_bus_write8(&bus, EP_NAND_BASE + 0x08u, 0x90u);
    for (i = 0; i < sizeof(id); i++) {
        id[i] = ep_bus_read8(&bus, EP_NAND_BASE + 0x80u);
    }
    check(id[0] == 0xECu && id[1] == 0xD5u && id[2] == 0x55u,
          "NAND ID command returns a device ID");

    for (i = 0; i < 5u; i++) {
        ep_bus_write8(&bus, EP_NAND_BASE + (i < 2u ? 0x0Cu : 0x10u), 0);
    }
    ep_bus_write8(&bus, EP_NAND_BASE + 0x08u, 0x30u);
    for (i = 0; i < sizeof(text); i++) {
        text[i] = ep_bus_read8(&bus, EP_NAND_BASE + 0x80u);
    }
    check(memcmp(text, "EPND ePhone", 11) == 0,
          "NAND page read returns the built-in boot page");
    check((ep_bus_read32(&bus, EP_NAND_BASE + 0x48u) & 1u) != 0u,
          "NAND controller reports ready");

    ep_bus_write8(&bus, EP_NAND_BASE + 0x08u, 0x70u);
    check(ep_bus_read8(&bus, EP_NAND_BASE + 0x80u) == 0xE0u,
          "NAND status command reports a good page");

    /* Bank 1 page 0 is a different page from bank 0 page 0. */
    {
        uint8_t *image = (uint8_t *)malloc(EP_NAND_SIZE);
        if (image == NULL) {
            check(0, "NAND bank image allocates");
            return;
        }
        memset(image, 0xFF, EP_NAND_SIZE);
        memcpy(image + EP_NAND_PAGES_PER_BANK * EP_NAND_PAGE_SIZE,
               "BANK1", 5);
        check(ep_bus_load_nand(&bus, image, EP_NAND_SIZE) == 0,
              "NAND bank image loads");
        free(image);

        ep_bus_write8(&bus, EP_NAND_BASE + 0x30u, 1); /* bank 1 */
        ep_bus_write8(&bus, EP_NAND_BASE + 0x08u, 0xFFu); /* reset address */
        for (i = 0; i < 2u; i++) {
            ep_bus_write8(&bus, EP_NAND_BASE + 0x0Cu, 0);
        }
        for (i = 0; i < 3u; i++) {
            ep_bus_write8(&bus, EP_NAND_BASE + 0x10u, 0);
        }
        ep_bus_write8(&bus, EP_NAND_BASE + 0x08u, 0x30u);
        for (i = 0; i < 5u; i++) {
            text[i] = ep_bus_read8(&bus, EP_NAND_BASE + 0x80u);
        }
        check(memcmp(text, "BANK1", 5) == 0,
              "NAND bank selection reads its own page");
    }
}

static void test_lcd_and_power(void)
{
    reset_bus();
    ep_bus_write32(&bus, EP_LCD_BASE + EP_LCD_WIN1_BASE, EP_FB_BASE);
    ep_bus_write32(&bus, EP_LCD_BASE + EP_LCD_VIDCON0, 1u);
    check(ep_bus_read32(&bus, EP_LCD_BASE + EP_LCD_WIN1_BASE) == EP_FB_BASE,
          "CLCD window base stores");
    check(ep_bus_read32(&bus, EP_LCD_BASE + EP_LCD_VIDCON0) == 1u,
          "CLCD control stores");

    ep_bus_write32(&bus, EP_TEST_HALT_BASE, 1u);
    check(bus.halted, "test halt register stops the machine");
    check(strcmp(bus.status, "halted") == 0, "halt status is visible");
}

int main(void)
{
    ep_bus_init(&bus);
    check(bus.rom != NULL && bus.ram != NULL && bus.nand != NULL,
          "S5L8900 machine allocates");
    check(!bus.faulted, "bus initializes");
    if (bus.faulted) return 1;

    test_memory_edges();
    test_uart();
    test_timer();
    test_vic();
    test_nand();
    test_lcd_and_power();

    ep_bus_free(&bus);
    ep_bus_free(NULL);

    if (failures != 0) {
        printf("%d bus test(s) failed\n", failures);
        return 1;
    }
    printf("all bus tests passed\n");
    return 0;
}
