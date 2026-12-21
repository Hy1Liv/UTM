/*
 * ePhone iOS JIT memory for QEMU's TCG code buffer.
 *
 * QEMU's TCG writes translated code through a writable alias and executes it
 * through an executable alias (split-W^X, tcg_splitwx_diff). The allocator
 * first tries a local MAP_JIT or plain dual mapping, which works with Xcode or
 * another debugger on systems without TXM. If that fails (for example on TXM),
 * it asks StikDebug for an RX region, checks that every 16 KiB page was
 * prepared, builds the RW alias with vm_remap, tells StikDebug to detach, and
 * hands the pair to tcg/region.c.
 *
 * The region belongs to the process, not to one loaded copy of the core. The
 * app bridge keeps the first region for the app session and passes it to each
 * later JIT core copy, so every JIT boot reuses one 128 MiB region.
 *
 * This file is part of ePhone and is GPL-2.0-or-later, like QEMU.
 */

#ifndef EPHONE_IOS_JIT_H
#define EPHONE_IOS_JIT_H

#include <stddef.h>
#include <stdint.h>

typedef struct EPhoneIOSJitMapping {
    uint8_t *rw_addr;   /* writable alias: TCG emits code here */
    uint8_t *rx_addr;   /* executable alias: TCG runs code here */
    size_t size;
} EPhoneIOSJitMapping;

/* Allocates code memory, reusing the prewarmed region when it fits. Returns a
 * mapping with rw_addr == NULL when no executable memory can be obtained. */
EPhoneIOSJitMapping ephone_ios_jit_allocate(size_t bytes);

/* Last allocation failure for the calling thread; never NULL. */
const char *ephone_ios_jit_last_error(void);

/* Called by the app bridge after loading a JIT core and before qemu_main().
 * Claims the TCG code buffer while StikDebug is attached and can prepare it,
 * then detaches StikDebug. Returns 1 when a dual mapping is ready. */
int ephone_qemu_prepare_jit(size_t bytes);

/* Hand a region from an earlier JIT core copy to this copy. */
void ephone_qemu_set_jit_mapping(void *rw, void *rx, size_t size);

/* Read back this copy's region so the app bridge can reuse it. Returns 1 when
 * a mapping is held. */
int ephone_qemu_get_jit_mapping(void **rw, void **rx, size_t *size);

/* How the region was obtained: "StikDebug", "MAP_JIT", "plain", "session"
 * or "none". */
const char *ephone_qemu_jit_route(void);

#endif /* EPHONE_IOS_JIT_H */
