#!/usr/bin/env python3
"""Wire the ePhone adapter into a QEMU source tree.

Usage: integrate-ephone.py <qemu source>
"""

import pathlib
import sys

qemu = pathlib.Path(sys.argv[1])

# 0. Force-include the exit() shim in QEMU's target C files. Host tools are
#    native builds and do not get project arguments when cross-compiling.
shim_source = pathlib.Path(__file__).resolve().with_name("ephone-exit.h")
if not shim_source.is_file():
    raise SystemExit("integrate-ephone.py: Core/ephone-exit.h not found")
shim_target = qemu / "ui" / "ephone-exit.h"
shim_target.write_text(shim_source.read_text())
top_meson = qemu / "meson.build"
text = top_meson.read_text()
if "ephone-exit.h" not in text:
    anchor = "meson.add_devenv("
    if anchor not in text:
        raise SystemExit("meson.build: meson.add_devenv( not found")
    injection = (
        "# ePhone: send QEMU exit() calls back to the embedding bridge.\n"
        "add_project_arguments('-include', meson.current_source_dir() / 'ui' / 'ephone-exit.h',\n"
        "                      language: 'c')\n\n"
    )
    text = text.replace(anchor, injection + anchor, 1)
    top_meson.write_text(text)
    print("meson.build: ephone-exit.h force-included for target builds")
else:
    print("meson.build: ephone-exit.h already wired")

# 0b. Parenthesise member calls named "exit". The forced exit() macro must
#     rewrite only libc exit(status); these device callbacks use a struct
#     field called exit, and (ptr)(args) still calls the field without
#     expanding the macro.
member_calls = {
    "hw/arm/smmuv3.c": [("c->parent_phases.exit(obj, type);", "(c->parent_phases.exit)(obj, type);")],
    "hw/audio/intel-hda.c": [("cdc->exit(dev);", "(cdc->exit)(dev);")],
    "hw/core/resettable.c": [("rc->phases.exit(obj, type);", "(rc->phases.exit)(obj, type);")],
    "hw/pci/pci.c": [("pc->exit(pci_dev);", "(pc->exit)(pci_dev);")],
    "hw/pci-bridge/cxl_root_port.c": [("rpc->parent_class.exit(pci_dev);", "(rpc->parent_class.exit)(pci_dev);")],
    "hw/pci-bridge/gen_pcie_root_port.c": [("rpc->parent_class.exit(d);", "(rpc->parent_class.exit)(d);")],
    "hw/usb/hcd-dwc2.c": [("c->parent_phases.exit(obj, type);", "(c->parent_phases.exit)(obj, type);")],
}
for relative, pairs in member_calls.items():
    source = qemu / relative
    if not source.is_file():
        continue
    body = source.read_text()
    changed = False
    for old_call, new_call in pairs:
        if old_call in body:
            body = body.replace(old_call, new_call)
            changed = True
    if changed:
        source.write_text(body)
        print(f"{relative}: parenthesised exit phase call")

# 0c. Put the exit() implementation in libqemuutil so every QEMU binary that
#     compiles code with the forced include (shared library, test binaries)
#     resolves ephone_qemu_exit. The adapter registers a handler at qemu_main().
exit_impl_source = pathlib.Path(__file__).resolve().with_name("ephone-exit-impl.c")
if not exit_impl_source.is_file():
    raise SystemExit("integrate-ephone.py: Core/ephone-exit-impl.c not found")
(qemu / "util" / "ephone-exit.c").write_text(exit_impl_source.read_text())
util_meson = qemu / "util" / "meson.build"
utext = util_meson.read_text()
if "ephone-exit.c" not in utext:
    uanchor = "util_ss.add(files('osdep.c', 'cutils.c', 'unicode.c', 'qemu-timer-common.c'))"
    if uanchor not in utext:
        raise SystemExit("util/meson.build: util_ss.add anchor not found")
    utext = utext.replace(uanchor, "util_ss.add(files('ephone-exit.c'))\n" + uanchor, 1)
    util_meson.write_text(utext)
    print("util/meson.build: added ephone-exit.c")
else:
    print("util/meson.build: already wired")

# 1. Build the adapter into the system emulator.
meson = qemu / "ui" / "meson.build"
text = meson.read_text()
if "ephone-adapter.c" not in text:
    anchor = "system_ss.add(files(\n"
    if anchor not in text:
        raise SystemExit("ui/meson.build: system_ss.add(files( not found")
    text = text.replace(anchor, anchor + "  'ephone-adapter.c',\n", 1)
    meson.write_text(text)
    print("ui/meson.build: added ephone-adapter.c")
else:
    print("ui/meson.build: already wired")

# 2. Export the app-facing entry points from the shared library.
symbols = qemu / "system" / "qemu.symbols"
text = symbols.read_text()
wanted = [
    "qemu_main",
    "ephone_qemu_exit",
    "ephone_qemu_framebuffer",
    "ephone_qemu_copy_frame",
    "ephone_qemu_touch",
    "ephone_qemu_key",
    "ephone_qemu_quit",
    "ephone_qemu_is_interpreter",
]
missing = [name for name in wanted if f"  {name};" not in text]
if missing:
    if not text.lstrip().startswith("{"):
        raise SystemExit("system/qemu.symbols: unexpected shape")
    index = text.index("{") + 1
    text = text[:index] + "\n" + "".join(f"  {name};\n" for name in missing) + text[index:].lstrip("\n")
    symbols.write_text(text)
    print(f"system/qemu.symbols: exported {len(missing)} ePhone symbols")
else:
    print("system/qemu.symbols: already exported")
