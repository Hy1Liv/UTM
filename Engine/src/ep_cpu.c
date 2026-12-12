/*
 * ep_cpu.c
 * ePhone
 *
 * Original ARMv6 integer core. This is a bring-up core for ePhone's own
 * machine. It implements the ARM instruction state and the ARMv6 Thumb-1
 * state, banked exception modes and a short-descriptor MMU. Thumb-2 is
 * rejected with a clear fault instead of being decoded as Thumb-1.
 *
 * No code from S5LBox, QEMU or another emulator is used here.
 */

#include "ep_cpu.h"

#include <stdio.h>
#include <string.h>

typedef enum {
    BANK_USR = 0,
    BANK_FIQ,
    BANK_IRQ,
    BANK_SVC,
    BANK_ABT,
    BANK_UND,
    BANK_COUNT
} BankIndex;

static int bank_index(uint32_t mode)
{
    switch (mode & 0x1Fu) {
    case EP_MODE_FIQ: return BANK_FIQ;
    case EP_MODE_IRQ: return BANK_IRQ;
    case EP_MODE_SVC: return BANK_SVC;
    case EP_MODE_ABT: return BANK_ABT;
    case EP_MODE_UND: return BANK_UND;
    case EP_MODE_USR:
    case EP_MODE_SYS:
    default: return BANK_USR;
    }
}

static int is_privileged_mode(uint32_t mode)
{
    uint32_t m = mode & 0x1Fu;
    return m != EP_MODE_USR;
}

static uint32_t cpu_mode(const EPCpu *cpu)
{
    return cpu->cpsr & 0x1Fu;
}

static uint32_t read_reg(const EPCpu *cpu, unsigned index)
{
    if (index == 15) {
        /* The pipeline has already advanced to the next instruction.
         * ARM reads PC+8; Thumb reads PC+4. */
        return cpu->r[15] + ((cpu->cpsr & EP_CPSR_T) ? 2u : 4u);
    }
    return cpu->r[index];
}

/* Enters or leaves Thumb state through an interworking branch. */
static void branch_to(EPCpu *cpu, uint32_t target)
{
    if (target & 1u) cpu->cpsr |= EP_CPSR_T;
    else cpu->cpsr &= ~EP_CPSR_T;
    cpu->r[15] = target & ~1u;
}

static void write_reg(EPCpu *cpu, unsigned index, uint32_t value)
{
    if (index == 15) {
        cpu->r[15] = value & ~1u;
    } else {
        cpu->r[index] = value;
    }
}

static void set_nz(EPCpu *cpu, uint32_t value)
{
    cpu->cpsr &= ~(EP_CPSR_N | EP_CPSR_Z);
    if (value & 0x80000000u) cpu->cpsr |= EP_CPSR_N;
    if (value == 0) cpu->cpsr |= EP_CPSR_Z;
}

static void save_current_banks(EPCpu *cpu)
{
    int bank = bank_index(cpu_mode(cpu));
    cpu->bank_r13[bank] = cpu->r[13];
    cpu->bank_r14[bank] = cpu->r[14];
    if (bank == BANK_FIQ) {
        unsigned i;
        for (i = 0; i < 5; i++) cpu->fiq_r8_r12[i] = cpu->r[8 + i];
    }
}

static void restore_target_banks(EPCpu *cpu)
{
    int bank = bank_index(cpu_mode(cpu));
    cpu->r[13] = cpu->bank_r13[bank];
    cpu->r[14] = cpu->bank_r14[bank];
    if (bank == BANK_FIQ) {
        unsigned i;
        for (i = 0; i < 5; i++) cpu->r[8 + i] = cpu->fiq_r8_r12[i];
    }
}

/* Changes CPSR mode and swaps the banked registers in one operation. */
static void set_cpsr(EPCpu *cpu, uint32_t value)
{
    uint32_t old_mode = cpu_mode(cpu);
    uint32_t new_mode = value & 0x1Fu;

    if ((old_mode & 0x1Fu) == (new_mode & 0x1Fu)) {
        cpu->cpsr = value;
        return;
    }

    save_current_banks(cpu);
    cpu->cpsr = value;
    restore_target_banks(cpu);
}

static void enter_exception(EPCpu *cpu, uint32_t vector, uint32_t mode,
                            uint32_t return_address)
{
    uint32_t old_cpsr = cpu->cpsr;
    int bank;

    save_current_banks(cpu);
    bank = bank_index(mode);
    cpu->spsr[bank] = old_cpsr;
    cpu->cpsr = (old_cpsr & (EP_CPSR_N | EP_CPSR_Z | EP_CPSR_C | EP_CPSR_V
                           | EP_CPSR_E | EP_CPSR_A))
              | mode | EP_CPSR_I;
    if ((mode & 0x1Fu) == EP_MODE_FIQ) cpu->cpsr |= EP_CPSR_F;
    restore_target_banks(cpu);
    cpu->r[14] = return_address;
    cpu->r[15] = vector;
}

static int guest_fault(EPCpu *cpu, const char *reason)
{
    cpu->faulted = 1;
    snprintf(cpu->fault, sizeof(cpu->fault), "%s", reason);
    if (cpu->bus) ep_bus_set_status(cpu->bus, cpu->fault);
    return -1;
}

static uint32_t rotate_right(uint32_t value, unsigned amount)
{
    amount &= 31u;
    if (amount == 0) return value;
    return (value >> amount) | (value << (32u - amount));
}

static uint32_t shift_value(uint32_t value, unsigned type, unsigned amount,
                            uint32_t *carry, int immediate)
{
    uint32_t c = *carry;

    if (!immediate && amount == 0) return value;

    switch (type) {
    case 0: /* LSL */
        if (amount == 0) return value;
        if (amount < 32u) {
            c = (value >> (32u - amount)) & 1u;
            value <<= amount;
        } else if (amount == 32u) {
            c = value & 1u;
            value = 0;
        } else {
            c = 0;
            value = 0;
        }
        break;
    case 1: /* LSR; immediate #0 means #32 */
        if (amount == 0) amount = 32u;
        if (amount < 32u) {
            c = (value >> (amount - 1u)) & 1u;
            value >>= amount;
        } else if (amount == 32u) {
            c = (value >> 31) & 1u;
            value = 0;
        } else {
            c = 0;
            value = 0;
        }
        break;
    case 2: /* ASR; immediate #0 means #32 */
        if (amount == 0) amount = 32u;
        if (amount < 32u) {
            c = (value >> (amount - 1u)) & 1u;
            value = (uint32_t)(((int32_t)value) >> amount);
        } else {
            c = (value >> 31) & 1u;
            value = (value & 0x80000000u) ? 0xFFFFFFFFu : 0u;
        }
        break;
    case 3: /* ROR / RRX */
        if (amount == 0) {
            uint32_t old_carry = c;
            c = value & 1u;
            value = (value >> 1) | (old_carry << 31);
        } else {
            amount &= 31u;
            if (amount == 0) {
                c = (value >> 31) & 1u;
            } else {
                c = (value >> (amount - 1u)) & 1u;
                value = rotate_right(value, amount);
            }
        }
        break;
    default:
        break;
    }
    *carry = c;
    return value;
}

static int condition_passes(uint32_t condition, uint32_t cpsr)
{
    int n = (cpsr & EP_CPSR_N) != 0;
    int z = (cpsr & EP_CPSR_Z) != 0;
    int c = (cpsr & EP_CPSR_C) != 0;
    int v = (cpsr & EP_CPSR_V) != 0;

    switch (condition) {
    case 0x0: return z;
    case 0x1: return !z;
    case 0x2: return c;
    case 0x3: return !c;
    case 0x4: return n;
    case 0x5: return !n;
    case 0x6: return v;
    case 0x7: return !v;
    case 0x8: return c && !z;
    case 0x9: return !c || z;
    case 0xA: return n == v;
    case 0xB: return n != v;
    case 0xC: return !z && (n == v);
    case 0xD: return z || (n != v);
    case 0xE: return 1;
    default:  return 0;
    }
}

/* ------------------------------------------------------------------------- */
/* MMU                                                                       */
/*                                                                           */
/* Short-descriptor sections and 4 KB pages are translated. Cache and        */
/* write-buffer attributes are ignored, and permission checks are coarse.    */
/* This is enough for a bring-up guest, not a claim of full ARM1176 support. */
/* ------------------------------------------------------------------------- */

typedef struct {
    uint32_t physical;
    int valid;
} Translation;

static int domain_allows(const EPCpu *cpu, unsigned domain)
{
    return ((cpu->dacr >> (domain * 2u)) & 3u) != 0u;
}

static Translation failed_translation(EPCpu *cpu)
{
    Translation result = { 0u, 0 };
    cpu->translation_fault = 1;
    return result;
}

static Translation translate_address(EPCpu *cpu, uint32_t va, int write)
{
    Translation result = { va, 1 };
    uint32_t first;
    uint32_t domain;

    (void)write;

    if ((cpu->control & 1u) == 0u) return result;

    first = ep_bus_read32(cpu->bus,
                          (cpu->ttb & 0xFFFFC000u) + ((va >> 20) * 4u));
    domain = (first >> 5) & 0xFu;

    if (!domain_allows(cpu, domain)) return failed_translation(cpu);

    switch (first & 3u) {
    case 2u: { /* 1 MB section */
        uint32_t ap = (first >> 10) & 3u;
        if (ap == 0u) return failed_translation(cpu);
        result.physical = (first & 0xFFF00000u) | (va & 0x000FFFFFu);
        return result;
    }
    case 1u: { /* coarse table, 4 KB small pages */
        uint32_t second;
        uint32_t table = first & 0xFFFFFC00u;
        second = ep_bus_read32(cpu->bus, table + (((va >> 12) & 0xFFu) * 4u));
        if ((second & 3u) != 2u) return failed_translation(cpu);
        if (((second >> 4) & 3u) == 0u) return failed_translation(cpu);
        result.physical = (second & 0xFFFFF000u) | (va & 0xFFFu);
        return result;
    }
    default:
        return failed_translation(cpu);
    }
}

static int data_abort(EPCpu *cpu)
{
    /* A data abort links to the faulting instruction plus 8 in both states. */
    uint32_t return_address = cpu->r[15]
                            + ((cpu->cpsr & EP_CPSR_T) ? 6u : 4u);
    enter_exception(cpu, 0x10u, EP_MODE_ABT, return_address);
    return 0;
}

static uint16_t bswap16(uint16_t value)
{
    return (uint16_t)((value >> 8) | (value << 8));
}

static uint32_t bswap32(uint32_t value)
{
    return ((value & 0x000000FFu) << 24)
         | ((value & 0x0000FF00u) << 8)
         | ((value & 0x00FF0000u) >> 8)
         | ((value & 0xFF000000u) >> 24);
}

static uint32_t read8(EPCpu *cpu, uint32_t va)
{
    Translation t = translate_address(cpu, va, 0);
    if (!t.valid) return 0;
    return ep_bus_read8(cpu->bus, t.physical);
}

static uint16_t read16(EPCpu *cpu, uint32_t va)
{
    Translation t = translate_address(cpu, va, 0);
    if (!t.valid) return 0;
    if ((t.physical & 1u) != 0u) {
        uint32_t lo = ep_bus_read8(cpu->bus, t.physical);
        uint32_t hi = ep_bus_read8(cpu->bus, t.physical + 1u);
        uint16_t value = (uint16_t)(lo | (hi << 8));
        return (cpu->cpsr & EP_CPSR_E) ? bswap16(value) : value;
    }
    {
        uint16_t value = ep_bus_read16(cpu->bus, t.physical);
        return (cpu->cpsr & EP_CPSR_E) ? bswap16(value) : value;
    }
}

static uint32_t read32(EPCpu *cpu, uint32_t va)
{
    Translation t = translate_address(cpu, va, 0);
    uint32_t value;
    if (!t.valid) return 0;
    if ((t.physical & 3u) != 0u) {
        value = ep_bus_read8(cpu->bus, t.physical);
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 1u) << 8;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 2u) << 16;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 3u) << 24;
    } else {
        value = ep_bus_read32(cpu->bus, t.physical);
    }
    return (cpu->cpsr & EP_CPSR_E) ? bswap32(value) : value;
}

static void write8(EPCpu *cpu, uint32_t va, uint8_t value)
{
    Translation t = translate_address(cpu, va, 1);
    if (!t.valid) return;
    ep_bus_write8(cpu->bus, t.physical, value);
}

static void write16(EPCpu *cpu, uint32_t va, uint16_t value)
{
    Translation t = translate_address(cpu, va, 1);
    if (!t.valid) return;
    if (cpu->cpsr & EP_CPSR_E) value = bswap16(value);
    ep_bus_write8(cpu->bus, t.physical, (uint8_t)(value & 0xFFu));
    ep_bus_write8(cpu->bus, t.physical + 1u, (uint8_t)(value >> 8));
}

static void write32(EPCpu *cpu, uint32_t va, uint32_t value)
{
    Translation t = translate_address(cpu, va, 1);
    if (!t.valid) return;
    if (cpu->cpsr & EP_CPSR_E) value = bswap32(value);
    if ((t.physical & 3u) != 0u) {
        ep_bus_write8(cpu->bus, t.physical, (uint8_t)(value & 0xFFu));
        ep_bus_write8(cpu->bus, t.physical + 1u, (uint8_t)((value >> 8) & 0xFFu));
        ep_bus_write8(cpu->bus, t.physical + 2u, (uint8_t)((value >> 16) & 0xFFu));
        ep_bus_write8(cpu->bus, t.physical + 3u, (uint8_t)(value >> 24));
    } else {
        ep_bus_write32(cpu->bus, t.physical, value);
    }
}

/* Reads the instruction through the MMU without treating a fetch fault as a
 * data abort. The caller reports a clean guest fault. */
static uint32_t fetch32(EPCpu *cpu, uint32_t va, int *valid)
{
    Translation t = translate_address(cpu, va, 0);
    if (!t.valid) {
        cpu->translation_fault = 0;
        *valid = 0;
        return 0;
    }
    *valid = 1;
    if ((t.physical & 3u) != 0u) {
        uint32_t value = ep_bus_read8(cpu->bus, t.physical);
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 1u) << 8;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 2u) << 16;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 3u) << 24;
        return value;
    }
    return ep_bus_read32(cpu->bus, t.physical);
}

static uint16_t fetch16(EPCpu *cpu, uint32_t va, int *valid)
{
    Translation t = translate_address(cpu, va, 0);
    if (!t.valid) {
        cpu->translation_fault = 0;
        *valid = 0;
        return 0;
    }
    *valid = 1;
    if ((t.physical & 1u) != 0u) {
        uint32_t lo = ep_bus_read8(cpu->bus, t.physical);
        uint32_t hi = ep_bus_read8(cpu->bus, t.physical + 1u);
        return (uint16_t)(lo | (hi << 8));
    }
    return ep_bus_read16(cpu->bus, t.physical);
}

/* ------------------------------------------------------------------------- */
/* Instruction groups                                                        */
/* ------------------------------------------------------------------------- */

static void set_overflow(EPCpu *cpu, int overflow)
{
    if (overflow) cpu->cpsr |= EP_CPSR_V;
    else cpu->cpsr &= ~EP_CPSR_V;
}

static void set_carry(EPCpu *cpu, int carry)
{
    if (carry) cpu->cpsr |= EP_CPSR_C;
    else cpu->cpsr &= ~EP_CPSR_C;
}

static void data_processing(EPCpu *cpu, uint32_t instruction)
{
    uint32_t opcode = (instruction >> 21) & 0xFu;
    uint32_t set_flags = (instruction >> 20) & 1u;
    uint32_t rn = (instruction >> 16) & 0xFu;
    uint32_t rd = (instruction >> 12) & 0xFu;
    uint32_t operand;
    uint32_t carry = (cpu->cpsr & EP_CPSR_C) ? 1u : 0u;
    uint32_t a = read_reg(cpu, rn);
    uint32_t result = 0;
    int carry_out = (int)carry;
    int overflow = 0;
    int write_result = 1;
    int is_test = 0;

    if (instruction & (1u << 25)) {
        unsigned rotation = (instruction >> 8) & 0xFu;
        operand = rotate_right(instruction & 0xFFu, rotation * 2u);
        if (rotation != 0u) carry_out = (operand >> 31) & 1u;
    } else {
        unsigned rm = instruction & 0xFu;
        unsigned type = (instruction >> 5) & 3u;
        uint32_t value = read_reg(cpu, rm);
        if (instruction & (1u << 4)) {
            unsigned rs = (instruction >> 8) & 0xFu;
            unsigned amount = read_reg(cpu, rs) & 0xFFu;
            operand = shift_value(value, type, amount, &carry, 0);
        } else {
            unsigned amount = (instruction >> 7) & 0x1Fu;
            operand = shift_value(value, type, amount, &carry, 1);
        }
        carry_out = (int)carry;
    }

    switch (opcode) {
    case 0x0: /* AND */
        result = a & operand;
        break;
    case 0x1: /* EOR */
        result = a ^ operand;
        break;
    case 0x2: /* SUB */
    case 0x6: { /* SBC */
        uint32_t borrow = (opcode == 0x6) ? (1u - carry) : 0u;
        uint64_t wide = (uint64_t)a - (uint64_t)operand - borrow;
        result = (uint32_t)wide;
        carry_out = ((wide >> 32) == 0u) ? 1 : 0;
        overflow = (((a ^ operand) & (a ^ result)) >> 31) & 1u;
        break;
    }
    case 0x3: /* RSB */
    case 0x7: { /* RSC */
        uint32_t borrow = (opcode == 0x7) ? (1u - carry) : 0u;
        uint64_t wide = (uint64_t)operand - (uint64_t)a - borrow;
        result = (uint32_t)wide;
        carry_out = ((wide >> 32) == 0u) ? 1 : 0;
        overflow = (((operand ^ a) & (operand ^ result)) >> 31) & 1u;
        break;
    }
    case 0x4: /* ADD */
    case 0x5: { /* ADC */
        uint32_t addcarry = (opcode == 0x5) ? carry : 0u;
        uint64_t wide = (uint64_t)a + (uint64_t)operand + addcarry;
        result = (uint32_t)wide;
        carry_out = (int)(wide >> 32);
        overflow = (((a ^ result) & (operand ^ result)) >> 31) & 1u;
        break;
    }
    case 0x8: /* TST */
        result = a & operand;
        is_test = 1;
        write_result = 0;
        break;
    case 0x9: /* TEQ */
        result = a ^ operand;
        is_test = 1;
        write_result = 0;
        break;
    case 0xA: /* CMP */
    case 0xB: { /* CMN */
        uint64_t wide;
        if (opcode == 0xA) {
            wide = (uint64_t)a - (uint64_t)operand;
            carry_out = ((wide >> 32) == 0u) ? 1 : 0;
            overflow = (((a ^ operand) & (a ^ (uint32_t)wide)) >> 31) & 1u;
        } else {
            wide = (uint64_t)a + (uint64_t)operand;
            carry_out = (int)(wide >> 32);
            overflow = (((a ^ (uint32_t)wide) & (operand ^ (uint32_t)wide)) >> 31) & 1u;
        }
        result = (uint32_t)wide;
        is_test = 1;
        write_result = 0;
        break;
    }
    case 0xC: /* ORR */
        result = a | operand;
        break;
    case 0xD: /* MOV */
        result = operand;
        break;
    case 0xE: /* BIC */
        result = a & ~operand;
        break;
    case 0xF: /* MVN */
        result = ~operand;
        break;
    default:
        break;
    }

    if (write_result) {
        if (set_flags && rd == 15 && is_privileged_mode(cpu_mode(cpu))) {
            int bank = bank_index(cpu_mode(cpu));
            set_cpsr(cpu, cpu->spsr[bank]);
            write_reg(cpu, 15, result);
        } else if (rd == 15) {
            write_reg(cpu, 15, result);
        } else {
            write_reg(cpu, rd, result);
        }
    }

    if (set_flags || is_test) {
        set_nz(cpu, result);
        set_carry(cpu, carry_out);
        set_overflow(cpu, overflow);
    }
}

static void multiply(EPCpu *cpu, uint32_t instruction, int long_form)
{
    uint32_t rd = (instruction >> 16) & 0xFu;
    uint32_t rn = (instruction >> 12) & 0xFu;
    uint32_t rs = (instruction >> 8) & 0xFu;
    uint32_t rm = instruction & 0xFu;
    uint32_t set_flags = (instruction >> 20) & 1u;
    uint32_t result;

    if (!long_form) {
        uint32_t a = read_reg(cpu, rm);
        uint32_t b = read_reg(cpu, rs);
        result = a * b;
        if (rd != rn && rn != 15) result += read_reg(cpu, rn);
        if (rd != 15) cpu->r[rd] = result;
        if (set_flags) set_nz(cpu, result);
        return;
    }

    {
        unsigned op = (instruction >> 21) & 3u;
        uint32_t a = read_reg(cpu, rm);
        uint32_t b = read_reg(cpu, rs);
        if (op == 0u || op == 1u) {
            uint64_t wide = (uint64_t)a * (uint64_t)b;
            if (op == 1u) wide += ((uint64_t)read_reg(cpu, rd) << 32)
                              | read_reg(cpu, rn);
            if (rn != 15) cpu->r[rn] = (uint32_t)wide;
            if (rd != 15) cpu->r[rd] = (uint32_t)(wide >> 32);
            if (set_flags) {
                set_nz(cpu, (uint32_t)(wide >> 32));
                if ((uint32_t)wide == 0u && (uint32_t)(wide >> 32) == 0u) {
                    cpu->cpsr |= EP_CPSR_Z;
                }
            }
        } else {
            int64_t wide = (int64_t)(int32_t)a * (int64_t)(int32_t)b;
            if (op == 3u) {
                uint64_t current = ((uint64_t)read_reg(cpu, rd) << 32)
                                 | read_reg(cpu, rn);
                wide += (int64_t)current;
            }
            if (rn != 15) cpu->r[rn] = (uint32_t)wide;
            if (rd != 15) cpu->r[rd] = (uint32_t)((uint64_t)wide >> 32);
            if (set_flags) {
                set_nz(cpu, (uint32_t)((uint64_t)wide >> 32));
                if (wide == 0) cpu->cpsr |= EP_CPSR_Z;
            }
        }
    }
}

static void single_transfer(EPCpu *cpu, uint32_t instruction)
{
    uint32_t rn = (instruction >> 16) & 0xFu;
    uint32_t rd = (instruction >> 12) & 0xFu;
    uint32_t base = read_reg(cpu, rn);
    uint32_t offset;
    uint32_t address;
    int pre = (instruction >> 24) & 1u;
    int up = (instruction >> 23) & 1u;
    int byte = (instruction >> 22) & 1u;
    int writeback = (instruction >> 21) & 1u;
    int load = (instruction >> 20) & 1u;
    uint32_t old_base = base;

    if (instruction & (1u << 25)) {
        unsigned rm = instruction & 0xFu;
        unsigned type = (instruction >> 5) & 3u;
        unsigned amount = (instruction >> 7) & 0x1Fu;
        uint32_t carry = (cpu->cpsr & EP_CPSR_C) ? 1u : 0u;
        offset = shift_value(read_reg(cpu, rm), type, amount, &carry, 1);
    } else {
        offset = instruction & 0xFFFu;
    }

    address = up ? base + offset : base - offset;
    if (!pre) {
        address = base;
        writeback = 1;
    }

    if (load) {
        uint32_t value;
        if (byte) {
            value = read8(cpu, address);
        } else {
            value = read32(cpu, address);
        }
        if (rd == 15) {
            write_reg(cpu, 15, value);
        } else {
            cpu->r[rd] = value;
        }
    } else {
        uint32_t value = (rd == 15) ? old_base + 4u : read_reg(cpu, rd);
        if (byte) write8(cpu, address, (uint8_t)value);
        else write32(cpu, address, value);
    }

    if (writeback) {
        uint32_t updated = up ? old_base + offset : old_base - offset;
        if (rn == 15) {
            cpu->r[15] = updated & ~1u;
        } else {
            cpu->r[rn] = updated;
        }
    }
}

static void halfword_transfer(EPCpu *cpu, uint32_t instruction)
{
    uint32_t rn = (instruction >> 16) & 0xFu;
    uint32_t rd = (instruction >> 12) & 0xFu;
    uint32_t base = read_reg(cpu, rn);
    uint32_t offset;
    uint32_t address;
    unsigned type = (instruction >> 5) & 3u;
    int pre = (instruction >> 24) & 1u;
    int up = (instruction >> 23) & 1u;
    int immediate = (instruction >> 22) & 1u;
    int writeback = (instruction >> 21) & 1u;
    int load = (instruction >> 20) & 1u;
    uint32_t old_base = base;

    if (immediate) {
        offset = ((instruction >> 4) & 0xF0u) | (instruction & 0xFu);
    } else {
        offset = read_reg(cpu, instruction & 0xFu);
    }

    address = up ? base + offset : base - offset;
    if (!pre) {
        address = base;
        writeback = 1;
    }

    if (load) {
        uint32_t value;
        switch (type) {
        case 1: value = read16(cpu, address); break;
        case 2: value = (uint32_t)(int32_t)(int8_t)read8(cpu, address); break;
        case 3: value = (uint32_t)(int32_t)(int16_t)read16(cpu, address); break;
        default: value = 0; break;
        }
        if (rd == 15) write_reg(cpu, 15, value);
        else cpu->r[rd] = value;
    } else {
        uint32_t value = (rd == 15) ? old_base + 4u : read_reg(cpu, rd);
        write16(cpu, address, (uint16_t)value);
    }

    if (writeback) {
        uint32_t updated = up ? old_base + offset : old_base - offset;
        if (rn == 15) cpu->r[15] = updated & ~1u;
        else cpu->r[rn] = updated;
    }
}

static void block_transfer(EPCpu *cpu, uint32_t instruction)
{
    uint32_t rn = (instruction >> 16) & 0xFu;
    uint32_t list = instruction & 0xFFFFu;
    uint32_t base = read_reg(cpu, rn);
    uint32_t count = 0;
    uint32_t address;
    uint32_t i;
    int pre = (instruction >> 24) & 1u;
    int up = (instruction >> 23) & 1u;
    int user_bank = (instruction >> 22) & 1u;
    int writeback = (instruction >> 21) & 1u;
    int load = (instruction >> 20) & 1u;
    int restore_cpsr = 0;

    for (i = 0; i < 16; i++) if (list & (1u << i)) count++;
    if (count == 0) return;

    if (up) {
        address = pre ? base + 4u : base;
    } else {
        address = pre ? base - (count * 4u) : base - (count * 4u) + 4u;
    }

    if (load) {
        for (i = 0; i < 16; i++) {
            if ((list & (1u << i)) == 0u) continue;
            if (i == 15) {
                uint32_t value = read32(cpu, address);
                if (user_bank) restore_cpsr = 1;
                write_reg(cpu, 15, value);
                address += 4u;
            } else {
                cpu->r[i] = read32(cpu, address);
                address += 4u;
            }
        }
        if (restore_cpsr && is_privileged_mode(cpu_mode(cpu))) {
            int bank = bank_index(cpu_mode(cpu));
            set_cpsr(cpu, cpu->spsr[bank]);
        }
    } else {
        for (i = 0; i < 16; i++) {
            if ((list & (1u << i)) == 0u) continue;
            write32(cpu, address, (i == 15) ? read_reg(cpu, 15) : cpu->r[i]);
            address += 4u;
        }
    }

    if (writeback) {
        uint32_t updated = up ? base + (count * 4u) : base - (count * 4u);
        if (rn == 15) cpu->r[15] = updated & ~1u;
        else cpu->r[rn] = updated;
    }
}

static void branch(EPCpu *cpu, uint32_t instruction, uint32_t pc)
{
    uint32_t offset = instruction & 0x00FFFFFFu;
    int link = (instruction >> 24) & 1u;
    uint32_t target;

    if (offset & 0x00800000u) offset |= 0xFF000000u;
    target = pc + 8u + (offset << 2);
    if (link) cpu->r[14] = pc + 4u;
    write_reg(cpu, 15, target);
}

static void branch_exchange(EPCpu *cpu, uint32_t instruction, uint32_t pc,
                            int link)
{
    uint32_t target = read_reg(cpu, instruction & 0xFu);
    if (link) cpu->r[14] = pc + 4u;
    branch_to(cpu, target);
}

static void branch_link_exchange_immediate(EPCpu *cpu, uint32_t instruction,
                                           uint32_t pc)
{
    uint32_t offset = instruction & 0x00FFFFFFu;
    uint32_t h = (instruction >> 24) & 1u;
    uint32_t target;

    if (offset & 0x00800000u) offset |= 0xFF000000u;
    target = pc + 8u + (offset << 2) + (h << 1);
    cpu->r[14] = pc + 4u;
    /* BLX (immediate) always changes to Thumb state. */
    cpu->cpsr |= EP_CPSR_T;
    write_reg(cpu, 15, target);
}

static void status_register_transfer(EPCpu *cpu, uint32_t instruction,
                                     uint32_t pc)
{
    uint32_t use_spsr = (instruction >> 22) & 1u;
    uint32_t rd = (instruction >> 12) & 0xFu;
    uint32_t value;

    if (use_spsr && !is_privileged_mode(cpu_mode(cpu))) {
        guest_fault(cpu, "SPSR access from user mode");
        return;
    }
    value = use_spsr ? cpu->spsr[bank_index(cpu_mode(cpu))] : cpu->cpsr;
    if (rd == 15) write_reg(cpu, 15, value);
    else cpu->r[rd] = value;
    (void)pc;
}

static void msr(EPCpu *cpu, uint32_t instruction, uint32_t pc)
{
    uint32_t use_spsr = (instruction >> 22) & 1u;
    uint32_t fields = (instruction >> 16) & 0xFu;
    uint32_t value;
    uint32_t mask = 0;
    uint32_t bank = bank_index(cpu_mode(cpu));

    if (instruction & (1u << 25)) {
        unsigned rotation = (instruction >> 8) & 0xFu;
        value = rotate_right(instruction & 0xFFu, rotation * 2u);
    } else {
        value = read_reg(cpu, instruction & 0xFu);
    }

    if (fields & 1u) mask |= 0x000000FFu;
    if (fields & 2u) mask |= 0x0000FF00u;
    if (fields & 4u) mask |= 0x00FF0000u;
    if (fields & 8u) mask |= 0xFF000000u;

    if (use_spsr) {
        if (is_privileged_mode(cpu_mode(cpu))) {
            cpu->spsr[bank] = (cpu->spsr[bank] & ~mask) | (value & mask);
        }
    } else {
        uint32_t new_cpsr = (cpu->cpsr & ~mask) | (value & mask);
        set_cpsr(cpu, new_cpsr);
    }
    (void)pc;
}

static void swap(EPCpu *cpu, uint32_t instruction)
{
    uint32_t rn = (instruction >> 16) & 0xFu;
    uint32_t rd = (instruction >> 12) & 0xFu;
    uint32_t rm = instruction & 0xFu;
    uint32_t address = read_reg(cpu, rn);
    uint32_t old_value;
    uint32_t new_value = read_reg(cpu, rm);

    if (instruction & (1u << 22)) {
        old_value = read8(cpu, address);
        write8(cpu, address, (uint8_t)new_value);
    } else {
        old_value = read32(cpu, address);
        write32(cpu, address, new_value);
    }
    if (rd == 15) write_reg(cpu, 15, old_value);
    else cpu->r[rd] = old_value;
}

static void coprocessor(EPCpu *cpu, uint32_t instruction)
{
    uint32_t cp_number = (instruction >> 8) & 0xFu;
    uint32_t op1 = (instruction >> 21) & 7u;
    uint32_t crn = (instruction >> 16) & 0xFu;
    uint32_t rt = (instruction >> 12) & 0xFu;
    uint32_t op2 = (instruction >> 5) & 7u;
    uint32_t crm = instruction & 0xFu;
    uint32_t read = (instruction >> 20) & 1u;

    if (cp_number != 15u) {
        guest_fault(cpu, "Unsupported coprocessor");
        return;
    }

    if (read) {
        uint32_t value = 0;
        if (crn == 0u) {
            if (op2 == 0u) value = 0x410FB760u; /* ARM1176JZF-S ID */
            else if (op2 == 1u) value = 0x1DDu; /* cache type */
            else value = 0;
        } else if (crn == 1u) {
            value = cpu->control;
        } else if (crn == 2u) {
            value = cpu->ttb;
        } else if (crn == 3u) {
            value = cpu->dacr;
        } else if (crn == 13u) {
            value = 0;
        } else {
            value = 0;
        }
        if (rt == 15) write_reg(cpu, 15, value);
        else cpu->r[rt] = value;
        return;
    }

    switch (crn) {
    case 1u:
        if (op1 == 0u && crm == 0u) {
            cpu->control = read_reg(cpu, rt);
        }
        break;
    case 2u:
        if (op1 == 0u && crm == 0u) {
            cpu->ttb = read_reg(cpu, rt) & 0xFFFFC000u;
        }
        break;
    case 3u:
        if (op1 == 0u && crm == 0u) {
            cpu->dacr = read_reg(cpu, rt);
        }
        break;
    case 7u:
    case 8u:
        /* Cache and TLB maintenance is not needed by this bring-up core. */
        break;
    case 13u:
        break;
    default:
        break;
    }
    (void)op2;
}

/* ------------------------------------------------------------------------- */
/* Thumb-1 state                                                             */
/*                                                                           */
/* ARMv6 has the 16-bit Thumb-1 instruction set. The two-halfword BL and      */
/* BLX forms are the only 32-bit instructions before ARMv6T2, so other        */
/* 32-bit encodings are rejected rather than decoded as two instructions.     */
/* ------------------------------------------------------------------------- */

static uint32_t sign_extend(unsigned value, unsigned bits)
{
    uint32_t mask = 1u << (bits - 1u);
    uint32_t result = value & ((1u << bits) - 1u);
    return (result ^ mask) - mask;
}

/* Adds or subtracts and sets NZCV. carry_in follows ARM carry: for a
 * subtraction a set carry means there is no borrow. */
static uint32_t thumb_add_sub(EPCpu *cpu, uint32_t a, uint32_t b,
                              int subtract, int carry_in)
{
    uint64_t wide;
    uint32_t result;
    int carry;
    int overflow;

    if (subtract) {
        wide = (uint64_t)a - (uint64_t)b - (carry_in ? 0u : 1u);
        result = (uint32_t)wide;
        carry = (wide >> 32) == 0u;
        overflow = (int)(((a ^ b) & (a ^ result)) >> 31) & 1;
    } else {
        wide = (uint64_t)a + (uint64_t)b + (carry_in ? 1u : 0u);
        result = (uint32_t)wide;
        carry = (wide >> 32) != 0u;
        overflow = (int)(((a ^ result) & (b ^ result)) >> 31) & 1;
    }

    set_nz(cpu, result);
    set_carry(cpu, carry);
    set_overflow(cpu, overflow);
    return result;
}

static uint32_t thumb_shift(EPCpu *cpu, uint32_t value, unsigned type,
                            unsigned amount, int immediate)
{
    uint32_t carry = (cpu->cpsr & EP_CPSR_C) ? 1u : 0u;
    uint32_t result = shift_value(value, type, amount, &carry, immediate);
    set_nz(cpu, result);
    set_carry(cpu, (int)carry);
    return result;
}

static void thumb_alu(EPCpu *cpu, uint16_t instruction)
{
    unsigned op = (instruction >> 6) & 0xFu;
    unsigned rs = (instruction >> 3) & 7u;
    unsigned rd = instruction & 7u;
    uint32_t a = cpu->r[rd];
    uint32_t b = cpu->r[rs];
    uint32_t result = 0;
    uint32_t carry = (cpu->cpsr & EP_CPSR_C) ? 1u : 0u;

    switch (op) {
    case 0x0: /* AND */
        result = a & b;
        set_nz(cpu, result);
        break;
    case 0x1: /* EOR */
        result = a ^ b;
        set_nz(cpu, result);
        break;
    case 0x2: /* LSL register */
        result = thumb_shift(cpu, a, 0u, b & 0xFFu, 0);
        break;
    case 0x3: /* LSR register */
        result = thumb_shift(cpu, a, 1u, b & 0xFFu, 0);
        break;
    case 0x4: /* ASR register */
        result = thumb_shift(cpu, a, 2u, b & 0xFFu, 0);
        break;
    case 0x5: /* ADC */
        result = thumb_add_sub(cpu, a, b, 0, (int)carry);
        break;
    case 0x6: /* SBC */
        result = thumb_add_sub(cpu, a, b, 1, (int)carry);
        break;
    case 0x7: /* ROR register */
        result = thumb_shift(cpu, a, 3u, b & 0xFFu, 0);
        break;
    case 0x8: /* TST */
        set_nz(cpu, a & b);
        return;
    case 0x9: /* NEG */
        result = thumb_add_sub(cpu, 0u, b, 1, 1);
        break;
    case 0xA: /* CMP */
        (void)thumb_add_sub(cpu, a, b, 1, 1);
        return;
    case 0xB: /* CMN */
        (void)thumb_add_sub(cpu, a, b, 0, 0);
        return;
    case 0xC: /* ORR */
        result = a | b;
        set_nz(cpu, result);
        break;
    case 0xD: /* MUL */
        result = a * b;
        set_nz(cpu, result);
        break;
    case 0xE: /* BIC */
        result = a & ~b;
        set_nz(cpu, result);
        break;
    case 0xF: /* MVN */
        result = ~b;
        set_nz(cpu, result);
        break;
    default:
        return;
    }
    cpu->r[rd] = result;
}

static void thumb_push_pop(EPCpu *cpu, uint16_t instruction)
{
    int pop = (instruction >> 11) & 1;
    int extra = (instruction >> 8) & 1;
    uint32_t list = instruction & 0xFFu;
    uint32_t count = 0;
    uint32_t address;
    unsigned i;

    for (i = 0; i < 8; i++) if (list & (1u << i)) count++;
    if (extra) count++;
    if (count == 0) return;

    if (pop) {
        address = cpu->r[13];
        for (i = 0; i < 8; i++) {
            if (list & (1u << i)) {
                cpu->r[i] = read32(cpu, address);
                address += 4u;
            }
        }
        cpu->r[13] = address + (extra ? 4u : 0u);
        if (extra) branch_to(cpu, read32(cpu, address));
    } else {
        address = cpu->r[13] - (count * 4u);
        cpu->r[13] = address;
        for (i = 0; i < 8; i++) {
            if (list & (1u << i)) {
                write32(cpu, address, cpu->r[i]);
                address += 4u;
            }
        }
        if (extra) write32(cpu, address, cpu->r[14]);
    }
}

static int thumb_execute(EPCpu *cpu)
{
    uint32_t pc = cpu->r[15] & ~1u;
    uint16_t instruction;
    int fetch_valid = 0;
    unsigned i;

    instruction = fetch16(cpu, pc, &fetch_valid);
    if (!fetch_valid) {
        cpu->fault_address = pc;
        enter_exception(cpu, 0x0Cu, EP_MODE_ABT, pc + 4u);
        return 0;
    }

    /* A 32-bit BL or BLX is the only 32-bit form before ARMv6T2. The first
     * halfword is 11110; the second is 11111 for BL or 11101 for BLX. */
    if ((instruction & 0xF800u) == 0xF000u) {
        uint16_t second;
        int second_valid = 0;
        uint32_t offset;
        uint32_t target;
        int link_exchange;

        second = fetch16(cpu, pc + 2u, &second_valid);
        if (!second_valid) {
            cpu->fault_address = pc;
            enter_exception(cpu, 0x0Cu, EP_MODE_ABT, pc + 4u);
            return 0;
        }
        cpu->r[15] = pc + 4u;
        link_exchange = (second & 0xF800u) == 0xE800u;
        if ((second & 0xF800u) != 0xF800u && !link_exchange) {
            return guest_fault(cpu, "Thumb-2 instruction is not supported");
        }
        offset = ((uint32_t)(instruction & 0x7FFu) << 12)
               | ((uint32_t)(second & 0x7FFu) << 1);
        offset = sign_extend(offset, 23u);
        target = pc + 4u + offset;
        cpu->r[14] = (pc + 4u) | 1u;
        if (link_exchange) {
            cpu->cpsr &= ~EP_CPSR_T;
            cpu->r[15] = target & ~3u;
        } else {
            cpu->r[15] = target & ~1u;
        }
        return 0;
    }

    /* A suffix without its prefix, or a Thumb-2 32-bit encoding. */
    if ((instruction & 0xF800u) == 0xF800u ||
        (instruction & 0xF800u) == 0xE800u) {
        return guest_fault(cpu, "Thumb-2 instruction is not supported");
    }

    cpu->r[15] = pc + 2u;

    /* ARMv6 system instructions. */
    if ((instruction & 0xFFE0u) == 0xB660u) {
        int disable = (instruction & 0x10u) != 0u;
        unsigned flags = instruction & 7u;
        if (!is_privileged_mode(cpu_mode(cpu))) return 0;
        if (flags & 1u) { /* f */
            if (disable) cpu->cpsr |= EP_CPSR_F;
            else cpu->cpsr &= ~EP_CPSR_F;
        }
        if (flags & 2u) { /* i */
            if (disable) cpu->cpsr |= EP_CPSR_I;
            else cpu->cpsr &= ~EP_CPSR_I;
        }
        if (flags & 4u) { /* a */
            if (disable) cpu->cpsr |= EP_CPSR_A;
            else cpu->cpsr &= ~EP_CPSR_A;
        }
        return 0;
    }
    if ((instruction & 0xFFF7u) == 0xB650u) {
        if (instruction & 8u) cpu->cpsr |= EP_CPSR_E;
        else cpu->cpsr &= ~EP_CPSR_E;
        return 0;
    }
    if ((instruction & 0xFE00u) == 0xB200u) {
        unsigned op = (instruction >> 6) & 3u;
        unsigned rm = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        uint32_t value = cpu->r[rm];
        switch (op) {
        case 0: value = (uint32_t)(int32_t)(int16_t)value; break;
        case 1: value = (uint32_t)(int32_t)(int8_t)value; break;
        case 2: value &= 0xFFFFu; break;
        default: value &= 0xFFu; break;
        }
        cpu->r[rd] = value;
        return 0;
    }
    if ((instruction & 0xFE00u) == 0xBA00u) {
        unsigned op = (instruction >> 6) & 3u;
        unsigned rm = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        uint32_t value = cpu->r[rm];
        switch (op) {
        case 0: /* REV */
            value = ((value & 0x000000FFu) << 24)
                  | ((value & 0x0000FF00u) << 8)
                  | ((value & 0x00FF0000u) >> 8)
                  | ((value & 0xFF000000u) >> 24);
            break;
        case 1: /* REV16 */
            value = ((value & 0x00FF00FFu) << 8)
                  | ((value & 0xFF00FF00u) >> 8);
            break;
        case 3: { /* REVSH */
            uint32_t swapped = ((value & 0xFFu) << 8) | ((value >> 8) & 0xFFu);
            value = (uint32_t)(int32_t)(int16_t)swapped;
            break;
        }
        default:
            enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 2u);
            return 0;
        }
        cpu->r[rd] = value;
        return 0;
    }
    if ((instruction & 0xFF00u) == 0xBE00u) {
        return guest_fault(cpu, "BKPT instruction");
    }

    /* Format 1: move shifted register. */
    if ((instruction & 0xF800u) != 0x1800u &&
        (instruction & 0xE000u) == 0x0000u) {
        unsigned op = (instruction >> 11) & 3u;
        unsigned offset = (instruction >> 6) & 0x1Fu;
        unsigned rs = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        unsigned amount = offset;
        if ((op == 1u || op == 2u) && amount == 0u) amount = 32u;
        if (op == 3u) {
            enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 2u);
            return 0;
        }
        cpu->r[rd] = thumb_shift(cpu, cpu->r[rs], op, amount, 1);
        return 0;
    }

    /* Format 2: add or subtract register / 3-bit immediate. */
    if ((instruction & 0xF800u) == 0x1800u) {
        int immediate = (instruction >> 10) & 1;
        int subtract = (instruction >> 9) & 1;
        uint32_t rn_or_imm = (instruction >> 6) & 7u;
        uint32_t rs = (instruction >> 3) & 7u;
        uint32_t a = cpu->r[rs];
        uint32_t b = immediate ? rn_or_imm : cpu->r[rn_or_imm];
        uint32_t result = thumb_add_sub(cpu, a, b, subtract,
                                        subtract ? 1 : 0);
        cpu->r[instruction & 7u] = result;
        return 0;
    }

    /* Format 3: move, compare, add or subtract 8-bit immediate. */
    if ((instruction & 0xE000u) == 0x2000u) {
        unsigned op = (instruction >> 11) & 3u;
        unsigned rd = (instruction >> 8) & 7u;
        uint32_t immediate = instruction & 0xFFu;
        if (op == 0u) {
            set_nz(cpu, immediate);
            cpu->r[rd] = immediate;
        } else if (op == 1u) {
            (void)thumb_add_sub(cpu, cpu->r[rd], immediate, 1, 1);
        } else {
            uint32_t result = thumb_add_sub(cpu, cpu->r[rd], immediate,
                                            op == 3u, op == 3u ? 1 : 0);
            cpu->r[rd] = result;
        }
        return 0;
    }

    /* Format 4: data processing register. */
    if ((instruction & 0xFC00u) == 0x4000u) {
        thumb_alu(cpu, instruction);
        return 0;
    }

    /* Format 5: high-register operations and branch exchange. */
    if ((instruction & 0xFC00u) == 0x4400u) {
        unsigned op = (instruction >> 8) & 3u;
        unsigned hd = (instruction >> 7) & 1u;
        unsigned hs = (instruction >> 6) & 1u;
        unsigned rs = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        unsigned rd_full = rd | (hd << 3);
        unsigned rs_full = rs | (hs << 3);
        uint32_t source = read_reg(cpu, rs_full);

        if (op == 0u) { /* ADD */
            uint32_t destination = (rd_full == 15u) ? read_reg(cpu, 15)
                                                    : cpu->r[rd_full];
            uint32_t result = destination + source;
            if (rd_full == 15u) cpu->r[15] = result & ~1u;
            else cpu->r[rd_full] = result;
        } else if (op == 1u) { /* CMP */
            uint32_t destination = (rd_full == 15u) ? read_reg(cpu, 15)
                                                    : cpu->r[rd_full];
            (void)thumb_add_sub(cpu, destination, source, 1, 1);
        } else if (op == 2u) { /* MOV */
            if (rd_full == 15u) branch_to(cpu, source);
            else cpu->r[rd_full] = source;
        } else { /* BX or BLX */
            if ((instruction & 7u) != 0u) {
                enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 2u);
                return 0;
            }
            if (hd) cpu->r[14] = (pc + 2u) | 1u;
            branch_to(cpu, source);
        }
        return 0;
    }

    /* Format 6: PC-relative load. */
    if ((instruction & 0xF800u) == 0x4800u) {
        unsigned rd = (instruction >> 8) & 7u;
        uint32_t address = ((pc + 4u) & ~3u)
                         + ((uint32_t)(instruction & 0xFFu) << 2);
        uint32_t value = read32(cpu, address);
        if (rd == 15u) branch_to(cpu, value);
        else cpu->r[rd] = value;
        return 0;
    }

    /* Formats 7 and 8: register-offset loads and stores. */
    if ((instruction & 0xF000u) == 0x5000u) {
        unsigned ro = (instruction >> 6) & 7u;
        unsigned rb = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        uint32_t address = cpu->r[rb] + cpu->r[ro];

        if ((instruction & 0x0200u) == 0u) {
            int load = (instruction >> 11) & 1;
            int byte = (instruction >> 10) & 1;
            if (load) {
                uint32_t value = byte ? read8(cpu, address) : read32(cpu, address);
                cpu->r[rd] = value;
            } else if (byte) {
                write8(cpu, address, (uint8_t)cpu->r[rd]);
            } else {
                write32(cpu, address, cpu->r[rd]);
            }
        } else {
            int h = (instruction >> 11) & 1;
            int signed_transfer = (instruction >> 10) & 1;
            if (h == 0 && signed_transfer) {
                cpu->r[rd] = (uint32_t)(int32_t)(int8_t)read8(cpu, address);
            } else if (h == 0) {
                write16(cpu, address, (uint16_t)cpu->r[rd]);
            } else if (signed_transfer) {
                cpu->r[rd] = (uint32_t)(int32_t)(int16_t)read16(cpu, address);
            } else {
                cpu->r[rd] = read16(cpu, address);
            }
        }
        return 0;
    }

    /* Format 9: immediate word or byte transfer. */
    if ((instruction & 0xE000u) == 0x6000u) {
        int byte = (instruction >> 12) & 1;
        int load = (instruction >> 11) & 1;
        unsigned offset = (instruction >> 6) & 0x1Fu;
        unsigned rb = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        uint32_t address = cpu->r[rb] + (byte ? offset : (offset << 2));
        if (load) {
            cpu->r[rd] = byte ? read8(cpu, address) : read32(cpu, address);
        } else if (byte) {
            write8(cpu, address, (uint8_t)cpu->r[rd]);
        } else {
            write32(cpu, address, cpu->r[rd]);
        }
        return 0;
    }

    /* Format 10: immediate halfword transfer. */
    if ((instruction & 0xF000u) == 0x8000u) {
        int load = (instruction >> 11) & 1;
        unsigned offset = (instruction >> 6) & 0x1Fu;
        unsigned rb = (instruction >> 3) & 7u;
        unsigned rd = instruction & 7u;
        uint32_t address = cpu->r[rb] + (offset << 1);
        if (load) cpu->r[rd] = read16(cpu, address);
        else write16(cpu, address, (uint16_t)cpu->r[rd]);
        return 0;
    }

    /* Format 11: SP-relative word transfer. */
    if ((instruction & 0xF000u) == 0x9000u) {
        int load = (instruction >> 11) & 1;
        unsigned rd = (instruction >> 8) & 7u;
        uint32_t address = cpu->r[13]
                         + ((uint32_t)(instruction & 0xFFu) << 2);
        if (load) cpu->r[rd] = read32(cpu, address);
        else write32(cpu, address, cpu->r[rd]);
        return 0;
    }

    /* Format 12: add PC or SP and an immediate. */
    if ((instruction & 0xF000u) == 0xA000u) {
        int use_sp = (instruction >> 11) & 1;
        unsigned rd = (instruction >> 8) & 7u;
        uint32_t base = use_sp ? cpu->r[13] : ((pc + 4u) & ~3u);
        cpu->r[rd] = base + ((uint32_t)(instruction & 0xFFu) << 2);
        return 0;
    }

    /* Format 13: add or subtract SP immediate. */
    if ((instruction & 0xFF00u) == 0xB000u) {
        uint32_t offset = (uint32_t)(instruction & 0x7Fu) << 2;
        if (instruction & 0x80u) cpu->r[13] -= offset;
        else cpu->r[13] += offset;
        return 0;
    }

    /* Format 14: push and pop. */
    if ((instruction & 0xF600u) == 0xB400u) {
        thumb_push_pop(cpu, instruction);
        return 0;
    }

    /* Format 15: multiple load and store. */
    if ((instruction & 0xF000u) == 0xC000u) {
        int load = (instruction >> 11) & 1;
        unsigned rb = (instruction >> 8) & 7u;
        uint32_t list = instruction & 0xFFu;
        uint32_t address = cpu->r[rb];
        uint32_t base_was_listed = (list >> rb) & 1u;
        for (i = 0; i < 8; i++) {
            if (list & (1u << i)) {
                if (load) cpu->r[i] = read32(cpu, address);
                else write32(cpu, address, cpu->r[i]);
                address += 4u;
            }
        }
        if (!base_was_listed) cpu->r[rb] = address;
        return 0;
    }

    /* Format 16: conditional branch. */
    if ((instruction & 0xF000u) == 0xD000u) {
        unsigned condition = (instruction >> 8) & 0xFu;
        uint32_t offset = (uint32_t)sign_extend(instruction & 0xFFu, 8u) << 1;
        if (condition < 0xEu) {
            if (condition_passes(condition, cpu->cpsr)) {
                cpu->r[15] = (pc + 4u + offset) & ~1u;
            }
        } else if (condition == 0xEu) {
            enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 2u);
        } else {
            enter_exception(cpu, 0x08u, EP_MODE_SVC, pc + 2u);
        }
        return 0;
    }

    /* Format 18: unconditional branch. */
    if ((instruction & 0xF800u) == 0xE000u) {
        uint32_t offset = (uint32_t)sign_extend(instruction & 0x7FFu, 11u) << 1;
        cpu->r[15] = (pc + 4u + offset) & ~1u;
        return 0;
    }

    enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 2u);
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Public API                                                                */
/* ------------------------------------------------------------------------- */

void ep_cpu_reset(EPCpu *cpu, EPBus *bus)
{
    memset(cpu, 0, sizeof(*cpu));
    cpu->bus = bus;
    cpu->cpsr = EP_MODE_SVC | EP_CPSR_I | EP_CPSR_F;
    cpu->dacr = 0xFFFFFFFFu;
}

void ep_cpu_set_entry(EPCpu *cpu, uint32_t pc, uint32_t sp)
{
    if (cpu == NULL) return;
    cpu->r[15] = pc & ~3u;
    cpu->r[13] = sp;
    cpu->cpsr = EP_MODE_SVC | EP_CPSR_I | EP_CPSR_F;
    cpu->faulted = 0;
    cpu->fault[0] = '\0';
    cpu->ttb = 0;
    cpu->control = 0;
}

void ep_cpu_registers(const EPCpu *cpu, uint32_t out[16])
{
    unsigned i;
    if (!out) return;
    for (i = 0; i < 16; i++) out[i] = cpu->r[i];
}

int ep_cpu_step(EPCpu *cpu)
{
    uint32_t pc;
    uint32_t instruction;
    uint32_t condition;
    int fetch_valid = 0;
    int exception_taken = 0;

    if (!cpu || !cpu->bus || cpu->faulted) return -1;

    if (cpu->fiq_pending && (cpu->cpsr & EP_CPSR_F) == 0u) {
        cpu->fiq_pending = 0;
        enter_exception(cpu, 0x1Cu, EP_MODE_FIQ, cpu->r[15] + 4u);
        exception_taken = 1;
    } else if (cpu->irq_pending && (cpu->cpsr & EP_CPSR_I) == 0u) {
        cpu->irq_pending = 0;
        enter_exception(cpu, 0x18u, EP_MODE_IRQ, cpu->r[15] + 4u);
        exception_taken = 1;
    }

    if (exception_taken) {
        ep_bus_tick(cpu->bus);
        cpu->instructions++;
        return cpu->faulted ? -1 : 0;
    }

    if (cpu->cpsr & EP_CPSR_T) {
        if (thumb_execute(cpu) < 0) return -1;
        if (cpu->translation_fault) {
            cpu->translation_fault = 0;
            data_abort(cpu);
        }
        ep_bus_tick(cpu->bus);
        cpu->instructions++;
        return cpu->faulted ? -1 : 0;
    }

    pc = cpu->r[15] & ~3u;
    instruction = fetch32(cpu, pc, &fetch_valid);
    if (!fetch_valid) {
        cpu->fault_address = pc;
        enter_exception(cpu, 0x0Cu, EP_MODE_ABT, pc + 4u);
        return 0;
    }

    /* The pipeline advances before execute. read_reg(15) adds four more. */
    cpu->r[15] = pc + 4u;

    condition = instruction >> 28;
    if (condition == 0xFu) {
        if ((instruction & 0xFE000000u) == 0xFA000000u) {
            branch_link_exchange_immediate(cpu, instruction, pc);
            ep_bus_tick(cpu->bus);
            cpu->instructions++;
            return cpu->faulted ? -1 : 0;
        }
        return guest_fault(cpu, "Unconditional instruction is not supported");
    }

    if (!condition_passes(condition, cpu->cpsr)) {
        ep_bus_tick(cpu->bus);
        cpu->instructions++;
        return 0;
    }

    if ((instruction & 0x0F000000u) == 0x0F000000u) {
        enter_exception(cpu, 0x08u, EP_MODE_SVC, pc + 4u);
        ep_bus_tick(cpu->bus);
        cpu->instructions++;
        return 0;
    }

    if ((instruction & 0x0E000010u) == 0x0E000010u) {
        coprocessor(cpu, instruction);
    } else if ((instruction & 0x0E000000u) == 0x0A000000u) {
        branch(cpu, instruction, pc);
    } else if ((instruction & 0x0FFFFFF0u) == 0x012FFF10u) {
        branch_exchange(cpu, instruction, pc, 0);
    } else if ((instruction & 0x0FFFFFF0u) == 0x012FFF30u) {
        branch_exchange(cpu, instruction, pc, 1);
    } else if ((instruction & 0x0E000000u) == 0x08000000u) {
        block_transfer(cpu, instruction);
    } else if ((instruction & 0x0FBF0FFFu) == 0x010F0000u) {
        status_register_transfer(cpu, instruction, pc);
    } else if ((instruction & 0x0FB0F000u) == 0x0120F000u ||
               (instruction & 0x0FB0F000u) == 0x0320F000u) {
        msr(cpu, instruction, pc);
    } else if ((instruction & 0x0FB00FF0u) == 0x01000090u) {
        swap(cpu, instruction);
    } else if ((instruction & 0x0FC000F0u) == 0x00000090u) {
        multiply(cpu, instruction, 0);
    } else if ((instruction & 0x0F8000F0u) == 0x00800090u) {
        multiply(cpu, instruction, 1);
    } else if ((instruction & 0x0E000090u) == 0x00000090u &&
               (instruction & 0x60u) != 0u) {
        halfword_transfer(cpu, instruction);
    } else if ((instruction & 0x0C000000u) == 0x04000000u) {
        single_transfer(cpu, instruction);
    } else if ((instruction & 0x0C000000u) == 0x00000000u) {
        data_processing(cpu, instruction);
    } else {
        enter_exception(cpu, 0x04u, EP_MODE_UND, pc + 4u);
    }

    if (cpu->translation_fault) {
        cpu->translation_fault = 0;
        data_abort(cpu);
    }

    ep_bus_tick(cpu->bus);
    cpu->instructions++;
    return cpu->faulted ? -1 : 0;
}
