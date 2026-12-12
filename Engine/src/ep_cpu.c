/*
 * ep_cpu.c
 * ePhone
 *
 * Original ARMv6 integer core. This is a bring-up core for ePhone's own
 * machine. It is intentionally small: it implements the ARM instruction
 * state, banked exception modes and a short-descriptor MMU. Thumb state is
 * reported as unsupported instead of being emulated incorrectly.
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
        /* The pipeline has already advanced to the next instruction. */
        return cpu->r[15] + 4u;
    }
    return cpu->r[index];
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
    cpu->cpsr = (old_cpsr & (EP_CPSR_N | EP_CPSR_Z | EP_CPSR_C | EP_CPSR_V))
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
    case 1: /* LSR */
        if (amount == 0) return value;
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
    case 2: /* ASR */
        if (amount == 0) return value;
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
    enter_exception(cpu, 0x10u, EP_MODE_ABT, cpu->r[15] + 4u);
    return 0;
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
        return (uint16_t)(lo | (hi << 8));
    }
    return ep_bus_read16(cpu->bus, t.physical);
}

static uint32_t read32(EPCpu *cpu, uint32_t va)
{
    Translation t = translate_address(cpu, va, 0);
    if (!t.valid) return 0;
    if ((t.physical & 3u) != 0u) {
        uint32_t value = ep_bus_read8(cpu->bus, t.physical);
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 1u) << 8;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 2u) << 16;
        value |= (uint32_t)ep_bus_read8(cpu->bus, t.physical + 3u) << 24;
        return value;
    }
    return ep_bus_read32(cpu->bus, t.physical);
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
    ep_bus_write8(cpu->bus, t.physical, (uint8_t)(value & 0xFFu));
    ep_bus_write8(cpu->bus, t.physical + 1u, (uint8_t)(value >> 8));
}

static void write32(EPCpu *cpu, uint32_t va, uint32_t value)
{
    Translation t = translate_address(cpu, va, 1);
    if (!t.valid) return;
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
    if (target & 1u) {
        guest_fault(cpu, "Thumb state is not supported");
        return;
    }
    write_reg(cpu, 15, target);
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
    if (target & 1u) {
        guest_fault(cpu, "Thumb state is not supported");
        return;
    }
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
/* Public API                                                                */
/* ------------------------------------------------------------------------- */

void ep_cpu_reset(EPCpu *cpu, EPBus *bus)
{
    memset(cpu, 0, sizeof(*cpu));
    cpu->bus = bus;
    cpu->cpsr = EP_MODE_SVC | EP_CPSR_I | EP_CPSR_F;
    cpu->dacr = 0xFFFFFFFFu;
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
        return guest_fault(cpu, "Thumb state is not supported");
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
