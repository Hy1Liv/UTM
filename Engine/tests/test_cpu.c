/*
 * test_cpu.c
 * ePhone
 *
 * Host tests for Engine/src/ep_cpu.c. The mock bus is deliberately small:
 * it gives the core low memory, a 64 KB RAM window and enough state for the
 * MMU test. No file or device is touched.
 */

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "ep_cpu.h"

static uint8_t low_memory[0x10000];
static uint8_t ram_memory[0x10000];
static int failures;
static char last_status[160];

static void check(int condition, const char *name)
{
    if (condition) {
        printf("PASS %s\n", name);
    } else {
        printf("FAIL %s\n", name);
        failures++;
    }
}

/* ------------------------------------------------------------------------- */
/* Mock bus                                                                  */
/* ------------------------------------------------------------------------- */

uint8_t ep_bus_read8(EPBus *bus, uint32_t address)
{
    (void)bus;
    if (address < sizeof(low_memory)) return low_memory[address];
    if (address >= EP_RAM_BASE && address < EP_RAM_BASE + sizeof(ram_memory)) {
        return ram_memory[address - EP_RAM_BASE];
    }
    return 0;
}

uint16_t ep_bus_read16(EPBus *bus, uint32_t address)
{
    return (uint16_t)(ep_bus_read8(bus, address)
                    | ((uint16_t)ep_bus_read8(bus, address + 1u) << 8));
}

uint32_t ep_bus_read32(EPBus *bus, uint32_t address)
{
    return (uint32_t)ep_bus_read8(bus, address)
         | ((uint32_t)ep_bus_read8(bus, address + 1u) << 8)
         | ((uint32_t)ep_bus_read8(bus, address + 2u) << 16)
         | ((uint32_t)ep_bus_read8(bus, address + 3u) << 24);
}

void ep_bus_write8(EPBus *bus, uint32_t address, uint8_t value)
{
    (void)bus;
    if (address < sizeof(low_memory)) low_memory[address] = value;
    else if (address >= EP_RAM_BASE && address < EP_RAM_BASE + sizeof(ram_memory)) {
        ram_memory[address - EP_RAM_BASE] = value;
    }
}

void ep_bus_write16(EPBus *bus, uint32_t address, uint16_t value)
{
    ep_bus_write8(bus, address, (uint8_t)(value & 0xFFu));
    ep_bus_write8(bus, address + 1u, (uint8_t)(value >> 8));
}

void ep_bus_write32(EPBus *bus, uint32_t address, uint32_t value)
{
    ep_bus_write8(bus, address, (uint8_t)(value & 0xFFu));
    ep_bus_write8(bus, address + 1u, (uint8_t)((value >> 8) & 0xFFu));
    ep_bus_write8(bus, address + 2u, (uint8_t)((value >> 16) & 0xFFu));
    ep_bus_write8(bus, address + 3u, (uint8_t)(value >> 24));
}

void ep_bus_tick(EPBus *bus)
{
    (void)bus;
}

void ep_bus_set_status(EPBus *bus, const char *text)
{
    (void)bus;
    snprintf(last_status, sizeof(last_status), "%s", text ? text : "");
}

/* ------------------------------------------------------------------------- */
/* Helpers                                                                   */
/* ------------------------------------------------------------------------- */

static EPCpu cpu;
static EPBus bus;

static void put32(uint32_t address, uint32_t value)
{
    ep_bus_write32(&bus, address, value);
}

static uint32_t get32(uint32_t address)
{
    return ep_bus_read32(&bus, address);
}

static void reset_machine(void)
{
    memset(low_memory, 0, sizeof(low_memory));
    memset(ram_memory, 0, sizeof(ram_memory));
    memset(&bus, 0, sizeof(bus));
    memset(&cpu, 0, sizeof(cpu));
    ep_cpu_reset(&cpu, &bus);
}

static void run_at(uint32_t address, uint32_t instruction)
{
    put32(address, instruction);
    cpu.r[15] = address;
    ep_cpu_step(&cpu);
}

static void test_data_processing(void)
{
    reset_machine();

    run_at(0x100, 0xE3A00005u); /* MOV r0,#5 */
    check(cpu.r[0] == 5u, "MOV immediate");

    run_at(0x104, 0xE2900001u); /* ADDS r0,r0,#1 */
    check(cpu.r[0] == 6u, "ADD result");
    check((cpu.cpsr & EP_CPSR_Z) == 0u, "ADD clears Z");
    check((cpu.cpsr & EP_CPSR_C) == 0u, "ADD clears C");

    run_at(0x108, 0xE2502006u); /* SUBS r2,r0,#6 */
    check(cpu.r[2] == 0u, "SUB reaches zero");
    check((cpu.cpsr & EP_CPSR_Z) != 0u, "SUB sets Z");
    check((cpu.cpsr & EP_CPSR_C) != 0u, "SUB sets C when no borrow");

    run_at(0x10C, 0xE3B03000u); /* MOVS r3,#0 */
    check(cpu.r[3] == 0u && (cpu.cpsr & EP_CPSR_Z) != 0u, "MOVS sets Z");

    run_at(0x110, 0xE3E00000u); /* MVN r0,#0 */
    run_at(0x114, 0xE2901001u); /* ADDS r1,r0,#1; carries out */
    check(cpu.r[1] == 0u && (cpu.cpsr & EP_CPSR_C) != 0u, "ADD sets C");
}

static void test_shifts(void)
{
    reset_machine();

    /* Carry is set by 0xFFFFFFFF + 1. */
    run_at(0x100, 0xE3E00000u); /* MVN r0,#0 */
    run_at(0x104, 0xE2901001u); /* ADDS r1,r0,#1 */
    run_at(0x108, 0xE3A02000u); /* MOV r2,#0 */
    run_at(0x10C, 0xE1A02062u); /* MOV r2,r2,RRX */
    check(cpu.r[2] == 0x80000000u, "RRX brings carry into bit 31");

    run_at(0x110, 0xE1A030A2u); /* MOV r3,r2,LSR #1 */
    check(cpu.r[3] == 0x40000000u, "LSR immediate");
}

static void test_branches(void)
{
    reset_machine();

    run_at(0x100, 0xE3A00000u); /* MOV r0,#0 */
    run_at(0x104, 0xE3500000u); /* CMP r0,#0 */
    run_at(0x108, 0x0A000001u); /* BEQ +1 */
    check(cpu.r[15] == 0x114u, "BEQ target");

    run_at(0x100, 0xE3500000u); /* CMP r0,#0 (Z still set) */
    run_at(0x104, 0x1A000001u); /* BNE +1, not taken */
    check(cpu.r[15] == 0x108u, "BNE not taken");
}

static void test_load_store(void)
{
    reset_machine();
    cpu.r[1] = EP_RAM_BASE + 0x100u;
    cpu.r[0] = 0x12345678u;

    run_at(0x100, 0xE5810000u); /* STR r0,[r1] */
    check(get32(EP_RAM_BASE + 0x100u) == 0x12345678u, "STR word");

    cpu.r[2] = 0;
    run_at(0x104, 0xE5912000u); /* LDR r2,[r1] */
    check(cpu.r[2] == 0x12345678u, "LDR word");

    ep_bus_write8(&bus, EP_RAM_BASE + 0x100u, 0x80u);
    cpu.r[0] = 0;
    cpu.r[2] = 0;
    run_at(0x108, 0xE1D120D0u); /* LDRSB r2,[r1,r0] */
    check(cpu.r[2] == 0xFFFFFF80u, "LDRSB sign extension");
}

static void test_block_transfer(void)
{
    reset_machine();
    cpu.r[0] = EP_RAM_BASE + 0x200u;
    cpu.r[1] = 0x11111111u;
    cpu.r[2] = 0x22222222u;

    run_at(0x100, 0xE8A00006u); /* STMIA r0!,{r1,r2} */
    check(cpu.r[0] == EP_RAM_BASE + 0x208u, "STM writeback");
    check(get32(EP_RAM_BASE + 0x200u) == 0x11111111u, "STM first word");
    check(get32(EP_RAM_BASE + 0x204u) == 0x22222222u, "STM second word");

    cpu.r[3] = 0;
    cpu.r[4] = 0;
    cpu.r[0] = EP_RAM_BASE + 0x200u;
    run_at(0x104, 0xE8B00018u); /* LDMIA r0!,{r3,r4} */
    check(cpu.r[3] == 0x11111111u && cpu.r[4] == 0x22222222u,
          "LDM loads both words");
    check(cpu.r[0] == EP_RAM_BASE + 0x208u, "LDM writeback");
}

static void test_call_and_exchange(void)
{
    reset_machine();

    put32(0x108, 0xE12FFF1Eu); /* BX lr */
    cpu.r[15] = 0x100u;
    cpu.r[14] = 0;
    put32(0x100, 0xEB000000u); /* BL +0 */
    ep_cpu_step(&cpu);
    check(cpu.r[14] == 0x104u, "BL links next instruction");
    check(cpu.r[15] == 0x108u, "BL target");
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x104u, "BX returns");
}

static void test_status_registers(void)
{
    reset_machine();
    cpu.cpsr = (cpu.cpsr | EP_CPSR_N | EP_CPSR_Z | EP_CPSR_C | EP_CPSR_V);

    run_at(0x100, 0xE10F0000u); /* MRS r0,CPSR */
    check((cpu.r[0] & 0xF0000000u) == 0xF0000000u, "MRS reads flags");

    cpu.r[0] = 0x80000000u;
    run_at(0x104, 0xE128F000u); /* MSR CPSR_f,r0 */
    check((cpu.cpsr & 0xF0000000u) == 0x80000000u, "MSR writes flags");
    check((cpu.cpsr & 0x1Fu) == EP_MODE_SVC, "MSR keeps mode");
}

static void test_exception(void)
{
    uint32_t old_cpsr;
    uint32_t old_sp;

    reset_machine();
    old_cpsr = cpu.cpsr;
    old_sp = cpu.r[13] = 0x08001000u;

    put32(0x08, 0xE1B0F00Eu); /* MOVS pc,lr */
    run_at(0x100, 0xEF000000u); /* SWI #0 */
    check(cpu.r[15] == 0x08u, "SWI enters vector");
    check(cpu.r[14] == 0x104u, "SWI return address");
    check(cpu.spsr[3] == old_cpsr, "SWI saves CPSR");
    check((cpu.cpsr & 0x1Fu) == EP_MODE_SVC, "SWI stays in SVC");
    check(cpu.r[13] == old_sp, "SVC bank preserves SP");

    ep_cpu_step(&cpu); /* MOVS pc,lr */
    check(cpu.r[15] == 0x104u, "exception return target");
    check((cpu.cpsr & 0xF0000000u) == (old_cpsr & 0xF0000000u),
          "exception return restores flags");
}

static void test_irq(void)
{
    reset_machine();
    cpu.cpsr &= ~EP_CPSR_I;
    cpu.irq_pending = 1u;
    put32(0x18, 0xE1B0F00Eu); /* MOVS pc,lr */
    run_at(0x100, 0xE1A00000u); /* MOV r0,r0 */
    check((cpu.cpsr & 0x1Fu) == EP_MODE_IRQ, "IRQ enters IRQ mode");
    check(cpu.r[15] == 0x18u, "IRQ enters vector");
    check((cpu.cpsr & EP_CPSR_I) != 0u, "IRQ masks further IRQs");
}

static void test_thumb_rejected(void)
{
    reset_machine();
    cpu.cpsr |= EP_CPSR_T;
    check(ep_cpu_step(&cpu) == -1, "Thumb state is rejected");
    check(strstr(cpu.fault, "Thumb") != NULL, "Thumb fault names the mode");
}

static void test_mmu_page(void)
{
    reset_machine();

    /* Keep the code page at 0 mapped, then use a coarse table at 0x40000000. */
    put32(0x4000u, 0x00000C02u);
    put32(0x4000u + (0x400u * 4u), 0x00008001u);
    /* One 4 KB page at VA 0x40000000 maps to PA 0x08000000. */
    put32(0x8000u, 0x08000032u);

    cpu.ttb = 0x4000u;
    cpu.dacr = 1u;
    cpu.control = 1u;
    cpu.r[1] = 0x40000100u;
    put32(EP_RAM_BASE + 0x100u, 0x12345678u);
    run_at(0x100, 0xE5910000u); /* LDR r0,[r1] */
    check(cpu.r[0] == 0x12345678u, "MMU 4 KB page translation");
    check(cpu.faulted == 0, "MMU page translation has no fault");
}

static void test_mmu_section(void)
{
    reset_machine();

    /* A translation table must be 16 KB aligned. */
    put32(0x4000u + 0x000u, 0x00000C02u); /* VA 0x00000000 -> PA 0 */
    put32(0x4000u + (0x400u * 4u), 0x08000C02u); /* VA 0x40000000 -> RAM */

    cpu.ttb = 0x4000u;
    cpu.dacr = 1u; /* domain 0 is client */
    cpu.control = 1u; /* MMU on */
    cpu.r[1] = 0x40000100u;
    put32(EP_RAM_BASE + 0x100u, 0xDEADBEEFu);
    run_at(0x100, 0xE5910000u); /* LDR r0,[r1] */
    check(cpu.r[0] == 0xDEADBEEFu, "MMU section translation");
    check(cpu.faulted == 0, "MMU translation has no fault");
}

int main(void)
{
    test_data_processing();
    test_shifts();
    test_branches();
    test_load_store();
    test_block_transfer();
    test_call_and_exchange();
    test_status_registers();
    test_exception();
    test_irq();
    test_thumb_rejected();
    test_mmu_page();
    test_mmu_section();

    if (failures != 0) {
        printf("\n%d test(s) failed\n", failures);
        return 1;
    }
    printf("\nall CPU tests passed\n");
    return 0;
}
