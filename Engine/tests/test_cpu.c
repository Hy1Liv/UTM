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

static void put16(uint32_t address, uint16_t value)
{
    ep_bus_write16(&bus, address, value);
}

static uint16_t get16(uint32_t address)
{
    return ep_bus_read16(&bus, address);
}

static void run_at(uint32_t address, uint32_t instruction)
{
    put32(address, instruction);
    cpu.r[15] = address;
    ep_cpu_step(&cpu);
}

static int run_thumb_at(uint32_t address, uint16_t instruction)
{
    put16(address, instruction);
    cpu.cpsr |= EP_CPSR_T;
    cpu.r[15] = address;
    return ep_cpu_step(&cpu);
}

static int run_thumb_pair(uint32_t address, uint16_t first, uint16_t second)
{
    put16(address, first);
    put16(address + 2u, second);
    cpu.cpsr |= EP_CPSR_T;
    cpu.r[15] = address;
    return ep_cpu_step(&cpu);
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

    /* In an ARM immediate shift, #0 encodes a shift of 32. */
    cpu.r[0] = 0x80000000u;
    run_at(0x114, 0xE1A01020u); /* MOV r1,r0,LSR #0 */
    check(cpu.r[1] == 0u && (cpu.cpsr & EP_CPSR_C) != 0u,
          "LSR immediate #0 means 32");

    cpu.r[0] = 0x80000000u;
    run_at(0x118, 0xE1A01040u); /* MOV r1,r0,ASR #0 */
    check(cpu.r[1] == 0xFFFFFFFFu && (cpu.cpsr & EP_CPSR_C) != 0u,
          "ASR immediate #0 means 32");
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

    reset_machine();
    cpu.r[15] = 0x100u;
    put32(0x100, 0xFA000000u); /* BLX +0 */
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x108u, "ARM BLX target");
    check(cpu.r[14] == 0x104u, "ARM BLX link");
    check((cpu.cpsr & EP_CPSR_T) != 0u, "ARM BLX enters Thumb");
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

static void test_thumb_mov_alu(void)
{
    reset_machine();

    run_thumb_at(0x100, 0x2005); /* MOVS r0,#5 */
    check(cpu.r[0] == 5u && cpu.r[15] == 0x102u, "Thumb MOV immediate and PC");

    run_thumb_at(0x102, 0x2103); /* MOVS r1,#3 */
    run_thumb_at(0x104, 0x1808); /* ADDS r0,r0,r1 */
    check(cpu.r[0] == 8u, "Thumb ADD register");
    check((cpu.cpsr & EP_CPSR_Z) == 0u, "Thumb ADD clears Z");

    cpu.r[0] = 5u;
    cpu.r[1] = 2u;
    run_thumb_at(0x106, 0x1A40); /* SUBS r0,r0,r1 */
    check(cpu.r[0] == 3u, "Thumb SUB register");

    cpu.r[0] = 2u;
    cpu.r[1] = 3u;
    run_thumb_at(0x108, 0x1CC8); /* ADDS r0,r1,#3 */
    check(cpu.r[0] == 6u, "Thumb ADD 3-bit immediate");

    cpu.r[3] = 1u;
    cpu.r[1] = 0u;
    run_thumb_at(0x10A, 0x3301); /* ADDS r3,#1 */
    check(cpu.r[3] == 2u && cpu.r[1] == 0u,
          "Thumb 8-bit immediate writes the Rd field");

    run_thumb_at(0x10A, 0x3802); /* SUBS r0,#2 */
    check(cpu.r[0] == 4u, "Thumb SUB immediate");


    run_thumb_at(0x10C, 0x2804); /* CMP r0,#4 */
    check((cpu.cpsr & EP_CPSR_Z) != 0u, "Thumb CMP immediate sets Z");

    run_thumb_at(0x10E, 0x0082); /* LSL r2,r0,#2 */
    check(cpu.r[2] == 16u, "Thumb LSL immediate");

    run_thumb_at(0x110, 0x0853); /* LSR r3,r2,#1 */
    check(cpu.r[3] == 8u, "Thumb LSR immediate");

    run_thumb_at(0x112, 0x105C); /* ASR r4,r3,#1 */
    check(cpu.r[4] == 4u, "Thumb ASR immediate");

    cpu.r[0] = 0x80000000u;
    cpu.r[1] = 1u;
    run_thumb_at(0x114, 0x4088); /* LSL r0,r1 */
    check(cpu.r[0] == 0u && (cpu.cpsr & EP_CPSR_C) != 0u,
          "Thumb LSL register");

    cpu.r[0] = 0;
    run_thumb_at(0x116, 0x4678); /* MOV r0,pc */
    check(cpu.r[0] == 0x11Au, "Thumb PC read is instruction plus four");

    cpu.r[0] = 0x80000000u;
    run_thumb_at(0x118, 0x0800); /* LSR r0,r0,#32 */
    check(cpu.r[0] == 0u && (cpu.cpsr & EP_CPSR_C) != 0u,
          "Thumb LSR #0 means 32");

    cpu.r[0] = 0x80000000u;
    run_thumb_at(0x11A, 0x1000); /* ASR r0,r0,#32 */
    check(cpu.r[0] == 0xFFFFFFFFu && (cpu.cpsr & EP_CPSR_C) != 0u,
          "Thumb ASR #0 means 32");
}

static void test_thumb_alu_ops(void)
{
    reset_machine();

    cpu.r[0] = 0xF0u;
    run_thumb_at(0x100, 0x4048); /* EOR r0,r1 */
    cpu.r[1] = 0x0Fu;
    run_thumb_at(0x102, 0x4008); /* AND r0,r1 */
    check(cpu.r[0] == 0x00u, "Thumb AND/EOR");

    cpu.r[0] = 0x0Fu;
    run_thumb_at(0x104, 0x4308); /* ORR r0,r1 */
    check(cpu.r[0] == 0x0Fu, "Thumb ORR");

    run_thumb_at(0x106, 0x4388); /* BIC r0,r1 */
    check(cpu.r[0] == 0x00u, "Thumb BIC");

    run_thumb_at(0x108, 0x43C2); /* MVN r2,r0 */
    check(cpu.r[2] == 0xFFFFFFFFu, "Thumb MVN");

    cpu.r[0] = 3u;
    cpu.r[1] = 4u;
    run_thumb_at(0x10A, 0x4348); /* MUL r0,r1 */
    check(cpu.r[0] == 12u, "Thumb MUL");

    cpu.r[0] = 5u;
    run_thumb_at(0x10C, 0x4240); /* NEG r0,r0 */
    check(cpu.r[0] == 0xFFFFFFFBu, "Thumb NEG");

    cpu.r[0] = 0x80000000u;
    cpu.r[1] = 0x80000000u;
    run_thumb_at(0x10E, 0x4208); /* TST r0,r1 */
    check((cpu.cpsr & EP_CPSR_Z) == 0u && (cpu.cpsr & EP_CPSR_N) != 0u,
          "Thumb TST flags");

    cpu.r[0] = 1u;
    cpu.r[1] = 2u;
    run_thumb_at(0x110, 0x42C8); /* CMN r0,r1 */
    check((cpu.cpsr & EP_CPSR_Z) == 0u, "Thumb CMN");

    cpu.cpsr |= EP_CPSR_C;
    cpu.r[0] = 1u;
    cpu.r[1] = 2u;
    run_thumb_at(0x112, 0x4148); /* ADC r0,r1 */
    check(cpu.r[0] == 4u, "Thumb ADC");

    cpu.cpsr |= EP_CPSR_C;
    cpu.r[0] = 5u;
    cpu.r[1] = 2u;
    run_thumb_at(0x114, 0x4188); /* SBC r0,r1 */
    check(cpu.r[0] == 3u, "Thumb SBC");

    cpu.r[0] = 0x80000001u;
    cpu.r[1] = 1u;
    run_thumb_at(0x116, 0x41C8); /* ROR r0,r1 */
    check(cpu.r[0] == 0xC0000000u, "Thumb ROR");
}

static void test_thumb_high_register(void)
{
    reset_machine();

    cpu.r[8] = 0x1000u;
    run_thumb_at(0x100, 0x4640); /* MOV r0,r8 */
    check(cpu.r[0] == 0x1000u, "Thumb MOV low from high");

    cpu.r[0] = 0x23u;
    run_thumb_at(0x102, 0x4480); /* ADD r8,r0 */
    check(cpu.r[8] == 0x1023u, "Thumb ADD high register");

    cpu.r[9] = 0x1023u;
    run_thumb_at(0x104, 0x45C8); /* CMP r8,r9 */
    check((cpu.cpsr & EP_CPSR_Z) != 0u, "Thumb CMP high registers");

    cpu.r[3] = 0x201u;
    run_thumb_at(0x106, 0x4718); /* BX r3 */
    check((cpu.cpsr & EP_CPSR_T) != 0u && cpu.r[15] == 0x200u,
          "Thumb BX enters Thumb");

    cpu.r[3] = 0x200u;
    run_thumb_at(0x108, 0x4798); /* BLX r3 */
    check((cpu.cpsr & EP_CPSR_T) == 0u && cpu.r[15] == 0x200u,
          "Thumb BLX enters ARM");
    check(cpu.r[14] == 0x10Bu, "Thumb BLX links with the Thumb bit");
}

static void test_thumb_pc_relative(void)
{
    reset_machine();

    put32(0x108, 0xDEADBEEFu);
    run_thumb_at(0x100, 0x4801); /* LDR r0,[pc,#4] */
    check(cpu.r[0] == 0xDEADBEEFu, "Thumb PC-relative load");

    run_thumb_at(0x102, 0xA001); /* ADD r0,pc,#4 */
    check(cpu.r[0] == 0x108u, "Thumb ADD from PC");

    cpu.r[0] = 0x201u;
    run_thumb_at(0x104, 0x4687); /* MOV pc,r0 */
    check(cpu.r[15] == 0x200u && (cpu.cpsr & EP_CPSR_T) != 0u,
          "Thumb MOV pc interworks to Thumb");

    cpu.r[0] = 0x300u;
    run_thumb_at(0x106, 0x4687); /* MOV pc,r0 */
    check(cpu.r[15] == 0x300u && (cpu.cpsr & EP_CPSR_T) == 0u,
          "Thumb MOV pc interworks to ARM");
}

static void test_thumb_load_store(void)
{
    reset_machine();
    cpu.r[1] = EP_RAM_BASE + 0x100u;
    cpu.r[0] = 0x12345678u;

    run_thumb_at(0x100, 0x6048); /* STR r0,[r1,#4] */
    check(get32(EP_RAM_BASE + 0x104u) == 0x12345678u,
          "Thumb STR immediate");

    cpu.r[2] = 0;
    run_thumb_at(0x102, 0x684A); /* LDR r2,[r1,#4] */
    check(cpu.r[2] == 0x12345678u, "Thumb LDR immediate");

    cpu.r[3] = 0xABu;
    run_thumb_at(0x104, 0x704B); /* STRB r3,[r1,#1] */
    check(ep_bus_read8(&bus, EP_RAM_BASE + 0x101u) == 0xABu,
          "Thumb STRB immediate");

    cpu.r[4] = 0;
    run_thumb_at(0x106, 0x784C); /* LDRB r4,[r1,#1] */
    check(cpu.r[4] == 0xABu, "Thumb LDRB immediate");

    cpu.r[3] = 0xBEEFu;
    run_thumb_at(0x108, 0x804B); /* STRH r3,[r1,#2] */
    check(get16(EP_RAM_BASE + 0x102u) == 0xBEEFu,
          "Thumb STRH immediate");

    cpu.r[4] = 0;
    run_thumb_at(0x10A, 0x884C); /* LDRH r4,[r1,#2] */
    check(cpu.r[4] == 0xBEEFu, "Thumb LDRH immediate");

    ep_bus_write8(&bus, EP_RAM_BASE + 0x100u, 0x80u);
    cpu.r[0] = 0;
    cpu.r[2] = 0;
    run_thumb_at(0x10C, 0x560A); /* LDRSB r2,[r1,r0] */
    check(cpu.r[2] == 0xFFFFFF80u, "Thumb LDRSB");

    ep_bus_write16(&bus, EP_RAM_BASE + 0x100u, 0x8001u);
    cpu.r[2] = 0;
    run_thumb_at(0x10E, 0x5A0A); /* LDRH r2,[r1,r0] */
    check(cpu.r[2] == 0x00008001u, "Thumb LDRH register offset");

    cpu.r[2] = 0;
    run_thumb_at(0x10E, 0x5E0A); /* LDRSH r2,[r1,r0] */
    check(cpu.r[2] == 0xFFFF8001u, "Thumb LDRSH");

    cpu.r[3] = 0xBEEFu;
    run_thumb_at(0x10E, 0x520B); /* STRH r3,[r1,r0] */
    check(get16(EP_RAM_BASE + 0x100u) == 0xBEEFu,
          "Thumb STRH register offset");

    put32(EP_RAM_BASE + 0x104u, 0x55AA1234u);
    cpu.r[0] = 4u;
    cpu.r[5] = 0;
    run_thumb_at(0x110, 0x580D); /* LDR r5,[r1,r0] */
    check(cpu.r[5] == 0x55AA1234u, "Thumb LDR register offset");
}

static void test_thumb_sp(void)
{
    reset_machine();
    cpu.r[13] = EP_RAM_BASE + 0x200u;
    cpu.r[0] = 0xCAFEu;

    run_thumb_at(0x100, 0x9001); /* STR r0,[sp,#4] */
    check(get32(EP_RAM_BASE + 0x204u) == 0xCAFEu, "Thumb STR to SP");

    cpu.r[1] = 0;
    run_thumb_at(0x102, 0x9901); /* LDR r1,[sp,#4] */
    check(cpu.r[1] == 0xCAFEu, "Thumb LDR from SP");

    run_thumb_at(0x104, 0xB002); /* ADD sp,#8 */
    check(cpu.r[13] == EP_RAM_BASE + 0x208u, "Thumb ADD SP");

    run_thumb_at(0x106, 0xB081); /* SUB sp,#4 */
    check(cpu.r[13] == EP_RAM_BASE + 0x204u, "Thumb SUB SP");

    run_thumb_at(0x108, 0xAA02); /* ADD r2,sp,#8 */
    check(cpu.r[2] == EP_RAM_BASE + 0x20Cu, "Thumb ADD from SP");
}

static void test_thumb_push_pop(void)
{
    reset_machine();
    cpu.r[13] = EP_RAM_BASE + 0x100u;
    cpu.r[0] = 1u;
    cpu.r[1] = 2u;
    cpu.r[14] = 0x201u;

    run_thumb_at(0x100, 0xB503); /* PUSH {r0,r1,lr} */
    check(cpu.r[13] == EP_RAM_BASE + 0xF4u, "Thumb PUSH moves SP");
    check(get32(EP_RAM_BASE + 0xF4u) == 1u, "Thumb PUSH first register");
    check(get32(EP_RAM_BASE + 0xFCu) == 0x201u, "Thumb PUSH stores LR");

    cpu.r[0] = 0;
    cpu.r[1] = 0;
    cpu.r[14] = 0;
    run_thumb_at(0x102, 0xBD03); /* POP {r0,r1,pc} */
    check(cpu.r[0] == 1u && cpu.r[1] == 2u, "Thumb POP restores registers");
    check(cpu.r[13] == EP_RAM_BASE + 0x100u, "Thumb POP restores SP");
    check(cpu.r[15] == 0x200u && (cpu.cpsr & EP_CPSR_T) != 0u,
          "Thumb POP pc interworks");
}

static void test_thumb_branches(void)
{
    reset_machine();
    cpu.cpsr |= EP_CPSR_Z;
    run_thumb_at(0x100, 0xD002); /* BEQ +2 */
    check(cpu.r[15] == 0x108u, "Thumb conditional branch taken");

    reset_machine();
    run_thumb_at(0x100, 0xD002); /* BEQ +2, Z clear */
    check(cpu.r[15] == 0x102u, "Thumb conditional branch not taken");

    run_thumb_at(0x102, 0xE002); /* B +2 */
    check(cpu.r[15] == 0x10Au, "Thumb unconditional branch");

    reset_machine();
    run_thumb_pair(0x100, 0xF000, 0xF800); /* BL +0 */
    check(cpu.r[15] == 0x104u, "Thumb BL target");
    check(cpu.r[14] == 0x105u, "Thumb BL link");
    check((cpu.cpsr & EP_CPSR_T) != 0u, "Thumb BL stays in Thumb");

    reset_machine();
    run_thumb_pair(0x100, 0xF000, 0xF802); /* BL +4 */
    check(cpu.r[15] == 0x108u, "Thumb BL offset target");

    reset_machine();
    run_thumb_pair(0x100, 0xF000, 0xE800); /* BLX +0 */
    check(cpu.r[15] == 0x104u, "Thumb BLX target");
    check(cpu.r[14] == 0x105u, "Thumb BLX link");
    check((cpu.cpsr & EP_CPSR_T) == 0u, "Thumb BLX enters ARM");

    reset_machine();
    run_thumb_at(0x100, 0xDF00); /* SWI #0 */
    check(cpu.r[15] == 0x08u, "Thumb SWI enters vector");
    check(cpu.r[14] == 0x102u, "Thumb SWI return address");
    check((cpu.cpsr & EP_CPSR_T) == 0u, "Thumb SWI enters ARM state");
    check((cpu.spsr[3] & EP_CPSR_T) != 0u, "Thumb SWI saves T in SPSR");
    put32(0x08, 0xE1B0F00Eu); /* MOVS pc,lr */
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x102u && (cpu.cpsr & EP_CPSR_T) != 0u,
          "Thumb SWI return restores T");
}

static void test_thumb_system(void)
{
    reset_machine();
    cpu.cpsr |= EP_CPSR_I | EP_CPSR_F;

    run_thumb_at(0x100, 0xB662); /* CPSIE i */
    check((cpu.cpsr & EP_CPSR_I) == 0u, "Thumb CPSIE i");
    run_thumb_at(0x102, 0xB661); /* CPSIE f */
    check((cpu.cpsr & EP_CPSR_F) == 0u, "Thumb CPSIE f");
    run_thumb_at(0x104, 0xB672); /* CPSID i */
    check((cpu.cpsr & EP_CPSR_I) != 0u, "Thumb CPSID i");
    run_thumb_at(0x106, 0xB671); /* CPSID f */
    check((cpu.cpsr & EP_CPSR_F) != 0u, "Thumb CPSID f");
    run_thumb_at(0x108, 0xB667); /* CPSIE aif */
    check((cpu.cpsr & (EP_CPSR_I | EP_CPSR_F)) == 0u, "Thumb CPSIE aif");

    run_thumb_at(0x10A, 0xB658); /* SETEND BE */
    check((cpu.cpsr & EP_CPSR_E) != 0u, "Thumb SETEND BE");

    cpu.r[1] = EP_RAM_BASE + 0x300u;
    ep_bus_write8(&bus, EP_RAM_BASE + 0x300u, 0x01u);
    ep_bus_write8(&bus, EP_RAM_BASE + 0x301u, 0x02u);
    ep_bus_write8(&bus, EP_RAM_BASE + 0x302u, 0x03u);
    ep_bus_write8(&bus, EP_RAM_BASE + 0x303u, 0x04u);
    run_thumb_at(0x10C, 0x680A); /* LDR r2,[r1] in big-endian mode */
    check(cpu.r[2] == 0x01020304u, "Thumb SETEND affects loads");

    cpu.r[3] = 0xAABBCCDDu;
    run_thumb_at(0x10E, 0x600B); /* STR r3,[r1] in big-endian mode */
    check(ep_bus_read8(&bus, EP_RAM_BASE + 0x300u) == 0xAAu,
          "Thumb SETEND affects stores");

    run_thumb_at(0x110, 0xB650); /* SETEND LE */
    check((cpu.cpsr & EP_CPSR_E) == 0u, "Thumb SETEND LE");

    cpu.r[3] = 0x8001u;
    run_thumb_at(0x10E, 0xB21A); /* SXTH r2,r3 */
    check(cpu.r[2] == 0xFFFF8001u, "Thumb SXTH");

    cpu.r[3] = 0x80u;
    run_thumb_at(0x110, 0xB25A); /* SXTB r2,r3 */
    check(cpu.r[2] == 0xFFFFFF80u, "Thumb SXTB");

    cpu.r[3] = 0xFFFF8001u;
    run_thumb_at(0x112, 0xB29A); /* UXTH r2,r3 */
    check(cpu.r[2] == 0x00008001u, "Thumb UXTH");

    cpu.r[3] = 0x80u;
    run_thumb_at(0x114, 0xB2DA); /* UXTB r2,r3 */
    check(cpu.r[2] == 0x00000080u, "Thumb UXTB");

    cpu.r[3] = 0x11223344u;
    run_thumb_at(0x116, 0xBA1A); /* REV r2,r3 */
    check(cpu.r[2] == 0x44332211u, "Thumb REV");
    run_thumb_at(0x118, 0xBA5A); /* REV16 r2,r3 */
    check(cpu.r[2] == 0x22114433u, "Thumb REV16");

    cpu.r[3] = 0x12348080u;
    run_thumb_at(0x11A, 0xBADA); /* REVSH r2,r3 */
    check(cpu.r[2] == 0xFFFF8080u, "Thumb REVSH");
}

static void test_thumb_ldm_stm(void)
{
    reset_machine();
    cpu.r[0] = EP_RAM_BASE + 0x200u;
    cpu.r[1] = 0x11111111u;
    cpu.r[2] = 0x22222222u;

    run_thumb_at(0x100, 0xC006); /* STMIA r0!,{r1,r2} */
    check(cpu.r[0] == EP_RAM_BASE + 0x208u, "Thumb STM writeback");
    check(get32(EP_RAM_BASE + 0x200u) == 0x11111111u,
          "Thumb STM first word");

    cpu.r[3] = 0;
    cpu.r[4] = 0;
    cpu.r[0] = EP_RAM_BASE + 0x200u;
    run_thumb_at(0x102, 0xC818); /* LDMIA r0!,{r3,r4} */
    check(cpu.r[3] == 0x11111111u && cpu.r[4] == 0x22222222u,
          "Thumb LDM loads both words");
    check(cpu.r[0] == EP_RAM_BASE + 0x208u, "Thumb LDM writeback");
}

static void test_thumb_interworking(void)
{
    reset_machine();

    put32(0x100, 0xE12FFF10u); /* ARM BX r0 */
    cpu.r[0] = 0x201u;
    cpu.r[15] = 0x100u;
    ep_cpu_step(&cpu);
    check((cpu.cpsr & EP_CPSR_T) != 0u && cpu.r[15] == 0x200u,
          "ARM BX enters Thumb");

    put16(0x200, 0x46C0); /* Thumb NOP */
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x202u, "Thumb fetch after ARM BX");

    cpu.r[1] = 0x300u;
    run_thumb_at(0x202, 0x4708); /* BX r1 */
    check((cpu.cpsr & EP_CPSR_T) == 0u && cpu.r[15] == 0x300u,
          "Thumb BX enters ARM");
}

static void test_thumb_irq(void)
{
    reset_machine();
    put16(0x100, 0x46C0); /* NOP */
    put32(0x18, 0xE25EF004u); /* SUBS pc,lr,#4 */
    cpu.cpsr |= EP_CPSR_T;
    cpu.cpsr &= ~EP_CPSR_I;
    cpu.irq_pending = 1u;
    cpu.r[15] = 0x100u;
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x18u, "Thumb IRQ enters vector");
    check((cpu.cpsr & EP_CPSR_T) == 0u, "Thumb IRQ enters ARM state");
    check((cpu.spsr[2] & EP_CPSR_T) != 0u, "Thumb IRQ saves T in SPSR");
    check(cpu.r[14] == 0x104u, "Thumb IRQ return address");
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x100u && (cpu.cpsr & EP_CPSR_T) != 0u,
          "Thumb IRQ real return restores T");
    ep_cpu_step(&cpu);
    check(cpu.r[15] == 0x102u, "Thumb IRQ resumes the interrupted code");
}

static void test_thumb_faults(void)
{
    reset_machine();
    put16(0x100, 0xF000u);
    put16(0x102, 0x0000u);
    cpu.cpsr |= EP_CPSR_T;
    cpu.r[15] = 0x100u;
    check(ep_cpu_step(&cpu) == -1, "Thumb-2 encoding is rejected");
    check(strstr(cpu.fault, "Thumb-2") != NULL,
          "Thumb-2 fault names the encoding");

    reset_machine();
    put16(0x100, 0xE800u);
    put16(0x102, 0x0000u);
    cpu.cpsr |= EP_CPSR_T;
    cpu.r[15] = 0x100u;
    check(ep_cpu_step(&cpu) == -1, "BLX suffix without a prefix is rejected");

    reset_machine();
    check(run_thumb_at(0x100, 0xBE02) == -1, "BKPT stops the guest");
    check(strstr(cpu.fault, "BKPT") != NULL, "BKPT fault names the opcode");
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
    test_thumb_mov_alu();
    test_thumb_alu_ops();
    test_thumb_high_register();
    test_thumb_pc_relative();
    test_thumb_load_store();
    test_thumb_sp();
    test_thumb_push_pop();
    test_thumb_branches();
    test_thumb_system();
    test_thumb_ldm_stm();
    test_thumb_interworking();
    test_thumb_irq();
    test_thumb_faults();
    test_mmu_page();
    test_mmu_section();

    if (failures != 0) {
        printf("\n%d test(s) failed\n", failures);
        return 1;
    }
    printf("\nall CPU tests passed\n");
    return 0;
}
