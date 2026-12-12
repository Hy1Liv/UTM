/*
 * ep_cpu.h
 * ePhone
 *
 * ARMv6 integer core for the ePhone machine. Written for this project.
 * It executes the ARM and Thumb-1 instruction states, including the
 * ARMv6 Thumb extensions used by boot code. Thumb-2 is not supported.
 */

#ifndef EP_CPU_H
#define EP_CPU_H

#include <stdint.h>

#include "ep_bus.h"

#define EP_MODE_USR 0x10u
#define EP_MODE_FIQ 0x11u
#define EP_MODE_IRQ 0x12u
#define EP_MODE_SVC 0x13u
#define EP_MODE_ABT 0x17u
#define EP_MODE_UND 0x1Bu
#define EP_MODE_SYS 0x1Fu

#define EP_CPSR_N (1u << 31)
#define EP_CPSR_Z (1u << 30)
#define EP_CPSR_C (1u << 29)
#define EP_CPSR_V (1u << 28)
#define EP_CPSR_T (1u << 5)
#define EP_CPSR_F (1u << 6)
#define EP_CPSR_I (1u << 7)
#define EP_CPSR_A (1u << 8)
#define EP_CPSR_E (1u << 9)

typedef struct EPCpu {
    EPBus *bus;
    uint32_t r[16];
    uint32_t cpsr;
    uint32_t spsr[6];
    uint32_t bank_r13[6];
    uint32_t bank_r14[6];
    uint32_t fiq_r8_r12[5];
    uint32_t ttb;
    uint32_t dacr;
    uint32_t control;
    uint32_t fault_address;
    uint64_t instructions;
    uint32_t irq_pending;
    uint32_t fiq_pending;
    int translation_fault;
    int faulted;
    char fault[96];
} EPCpu;

void ep_cpu_reset(EPCpu *cpu, EPBus *bus);

/* Points the CPU at a loaded image: ARM state, SVC mode, IRQ and FIQ masked. */
void ep_cpu_set_entry(EPCpu *cpu, uint32_t pc, uint32_t sp);

/* Runs one instruction. Returns 0 on success, -1 on a guest fault. */
int ep_cpu_step(EPCpu *cpu);

/* Copies the full visible register file for a UI or a test. */
void ep_cpu_registers(const EPCpu *cpu, uint32_t out[16]);

#endif /* EP_CPU_H */
