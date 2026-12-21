/*
 * ePhone exit() shim, compiled into libqemuutil.
 *
 * Every QEMU object links libqemuutil, so the symbol exists for the shared
 * library and for every test or helper binary. ePhone's qemu_main() registers
 * a handler that jumps back to the bridge; without a handler (test binaries,
 * the -unsigned executable) exit() keeps its normal libc behaviour.
 *
 * This file is part of ePhone and is GPL-2.0-or-later, like QEMU.
 */

#include "qemu/osdep.h"

#include <stdatomic.h>
#include <stdlib.h>

static _Atomic(void (*)(int)) ephoneExitHandler;

/* Registered by ui/ephone-adapter.c when qemu_main() starts. */
void ephone_qemu_set_exit_handler(void (*handler)(int))
{
    atomic_store(&ephoneExitHandler, handler);
}

/*
 * ephone-exit.h maps exit() to this function in forced-include code. The
 * #undef here lets the fallback call the real libc exit().
 */
#undef exit
void ephone_qemu_exit(int status)
{
    void (*handler)(int) = atomic_load(&ephoneExitHandler);
    if (handler != NULL) {
        handler(status);
    }
    exit(status);
}
