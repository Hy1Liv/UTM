/*
 * Force-included into QEMU's target C translation units (not host tools).
 *
 * QEMU calls exit() from fatal error paths in qemu_init() and elsewhere.
 * Inside the iOS app that would kill the whole process, so exit() is sent to
 * ephone_qemu_exit() in util/ephone-exit.c, which calls the handler from
 * ui/ephone-adapter.c. That handler returns control to
 * the ePhone bridge, which then shows the error in the Boot card.
 *
 * This file is part of ePhone and is GPL-2.0-or-later, like QEMU.
 */

#ifndef EPHONE_EXIT_H
#define EPHONE_EXIT_H

#include <stdlib.h>
#include <unistd.h>

void ephone_qemu_exit(int status) __attribute__((noreturn));

#undef exit
#define exit(status) ephone_qemu_exit(status)

#endif /* EPHONE_EXIT_H */
