#!/bin/bash
# Build real arm64 iOS QEMU shared libraries for ePhone: the ARM64/ARM32
# core and the x86 core (for the experimental Windows 10 Mobile path).
#
# The heavy lifting is Husk's proven recipe (GPL-2.0-or-later):
#   https://github.com/Leviidev/Husk
# It cross-compiles libffi, glib, pixman, libucontext and libslirp for
# arm64-apple-ios, then builds UTM's QEMU 10.0.12 fork with --enable-shared-lib.
#
# ePhone adds one C file to that build (Core/ephone-adapter.c) which supplies
# qemu_main() and the ephone_qemu_* hooks the app loads.
#
# Usage: Core/build-core-ios.sh [work directory]
# Runs on macOS with Xcode. GitHub Actions does this in build-core.yml.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$ROOT/build-core}"
HUSK_COMMIT="${HUSK_COMMIT:-29abb512d81bf8cc08babcbe7f7007cb557208ef}"

mkdir -p "$WORK"
if [ ! -d "$WORK/husk/.git" ]; then
    git clone https://github.com/Leviidev/Husk "$WORK/husk"
fi
git -C "$WORK/husk" fetch --depth 1 origin "$HUSK_COMMIT"
git -C "$WORK/husk" checkout --force "$HUSK_COMMIT"

cd "$WORK/husk"

echo "==> fetching QEMU and its dependencies"
./scripts/fetch_sources.sh

QEMU="$WORK/husk/third_party/build/qemu-10.0.12-utm"
[ -d "$QEMU" ] || { echo "QEMU source is missing"; exit 1; }

echo "==> applying the UTM shared-library patch once"
if [ ! -f "$QEMU/.husk-patched" ]; then
    ( cd "$QEMU" && patch -p1 -N -r - < "$WORK/husk/patches/qemu-10.0.12-utm.patch" )
    touch "$QEMU/.husk-patched"
fi

echo "==> adding the ePhone adapter"
cp "$ROOT/Core/ephone-adapter.c" "$QEMU/ui/ephone-adapter.c"
python3 "$ROOT/Core/integrate-ephone.py" "$QEMU"

# The app draws guest frames itself. No ANGLE, no virglrenderer, no GL.
# Husk's script enables both; turn them off for this build.
python3 - "$WORK/husk/scripts/build_ios.sh" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = "--enable-opengl --enable-virglrenderer"
new = "--disable-opengl --disable-virglrenderer"
if old in text:
    path.write_text(text.replace(old, new))
    print("build_ios.sh: OpenGL and virglrenderer disabled")
elif new in text:
    print("build_ios.sh: already disabled")
else:
    raise SystemExit("build_ios.sh: QEMU display flags not found")
PY

echo "==> building iOS dependencies (libffi, glib, pixman, libucontext, libslirp)"
SDKMINVER=15.0 ./scripts/build_ios.sh libffi glib pixman libucontext libslirp

# Two QEMU cores are built from the same source tree:
#   - interpreter: built with --enable-tcg-interpreter. It needs no executable
#     memory and is the default fallback on a stock iPhone.
#   - JIT: stock TCG aarch64 backend. On iOS its code buffer comes from
#     Core/ephone-ios-jit.c, which asks StikDebug for an executable region and
#     makes a writable alias with vm_remap. The app tries this core first when
#     StikDebug JIT is active and falls back to the interpreter core when the
#     JIT region cannot be obtained.
python3 - "$WORK/husk/scripts/build_ios.sh" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old_targets = "--target-list=aarch64-softmmu"
new_targets = "--target-list=aarch64-softmmu,x86_64-softmmu"
if new_targets in text:
    print("build_ios.sh: ARM64 and x86_64 targets already enabled")
elif old_targets in text:
    text = text.replace(old_targets, new_targets, 1)
    print("build_ios.sh: x86_64 target enabled")
else:
    raise SystemExit("build_ios.sh: QEMU target list not found")

# Keep both targets but drop any TCG interpreter flag; the caller turns it on
# for the interpreter build below.
flag = "            --enable-tcg-interpreter \\\n"
text = text.replace(flag, "")
if "--enable-shared-lib \\\n" not in text:
    raise SystemExit("build_ios.sh: shared-lib flag not found")
path.write_text(text)
PY

set_tcg_interpreter() {
    local mode="$1"
    python3 - "$WORK/husk/scripts/build_ios.sh" "$mode" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
mode = sys.argv[2]
text = path.read_text()
flag = "            --enable-tcg-interpreter \\\n"
anchor = "--enable-shared-lib \\\n"
if mode == "on":
    if flag in text:
        print("build_ios.sh: TCG interpreter already enabled")
    else:
        if anchor not in text:
            raise SystemExit("build_ios.sh: shared-lib flag not found")
        text = text.replace(anchor, anchor + flag, 1)
        print("build_ios.sh: TCG interpreter enabled")
else:
    text = text.replace(flag, "")
    print("build_ios.sh: TCG interpreter disabled")
path.write_text(text)
PY
}

check_tcg_interpreter() {
    local want="$1"
    local label="$2"
    python3 - "$QEMU/_husk_build/config-host.h" "$want" "$label" <<'PY'
import pathlib
import re
import sys

text = pathlib.Path(sys.argv[1]).read_text()
want = sys.argv[2] == "yes"
match = re.search(r'^\s*#\s*define\s+CONFIG_TCG_INTERPRETER(?:\s+(\S+))?', text, re.M)
present = bool(match) and (match.group(1) is None or match.group(1) not in ("0", "false", "FALSE"))
if present != want:
    raise SystemExit(f"{sys.argv[3]} core: CONFIG_TCG_INTERPRETER is {'set' if present else 'not set'} in config-host.h")
print(f"config-host.h: CONFIG_TCG_INTERPRETER {'set' if present else 'not set'} ({sys.argv[3]} core)")
PY
}

OUT="$WORK/out"
mkdir -p "$OUT"

echo "==> building the interpreter QEMU core (default fallback, no JIT needed)"
set_tcg_interpreter on
rm -f "$WORK/husk/build/stamps/qemu"
SDKMINVER=15.0 ./scripts/build_ios.sh qemu
check_tcg_interpreter yes interpreter
cp "$WORK/husk/build/logs/qemu.log" "$WORK/husk/build/logs/qemu-interp.log"
LIB="$QEMU/_husk_build/libqemu-aarch64-softmmu.dylib"
LIB_X86="$QEMU/_husk_build/libqemu-x86_64-softmmu.dylib"
[ -f "$LIB" ] || { echo "QEMU ARM64 interpreter dylib was not produced"; exit 1; }
[ -f "$LIB_X86" ] || { echo "QEMU x86 interpreter dylib was not produced"; exit 1; }
cp "$LIB" "$OUT/libqemu-system-aarch64.dylib"
cp "$LIB_X86" "$OUT/libqemu-system-x86_64.dylib"

echo "==> building the JIT QEMU core (StikDebug split-W^X TCG)"
set_tcg_interpreter off
rm -f "$WORK/husk/build/stamps/qemu"
SDKMINVER=15.0 ./scripts/build_ios.sh qemu
check_tcg_interpreter no jit
LIB_JIT="$QEMU/_husk_build/libqemu-aarch64-softmmu.dylib"
LIB_X86_JIT="$QEMU/_husk_build/libqemu-x86_64-softmmu.dylib"
[ -f "$LIB_JIT" ] || { echo "QEMU ARM64 JIT dylib was not produced"; exit 1; }
[ -f "$LIB_X86_JIT" ] || { echo "QEMU x86 JIT dylib was not produced"; exit 1; }
cp "$LIB_JIT" "$OUT/libqemu-system-aarch64-jit.dylib"
cp "$LIB_X86_JIT" "$OUT/libqemu-system-x86_64-jit.dylib"

# x86 guests need SeaBIOS, the std VGA ROM and the e1000 option ROM. Copy
# them beside the cores so the app can pass their folder with -L.
mkdir -p "$OUT/pcbios"
for name in bios-256k.bin vgabios-stdvga.bin pxe-e1000.rom efi-e1000.rom; do
    if [ -f "$QEMU/pc-bios/$name" ]; then
        cp "$QEMU/pc-bios/$name" "$OUT/pcbios/$name"
    else
        echo "missing pc-bios file: $name"
    fi
done
[ -f "$OUT/pcbios/bios-256k.bin" ] || { echo "SeaBIOS (bios-256k.bin) was not found"; exit 1; }
[ -f "$OUT/pcbios/vgabios-stdvga.bin" ] || { echo "std VGA ROM (vgabios-stdvga.bin) was not found"; exit 1; }

# The Linux phone boots a Debian qcow2 through UEFI. Ship the firmware with
# the core so the app can copy it into the guest folder. The UTM source tree
# does not carry the EDK2 blob, so fall back to Debian's AArch64 firmware.
if [ -f "$QEMU/pc-bios/edk2-aarch64-code.fd" ]; then
    cp "$QEMU/pc-bios/edk2-aarch64-code.fd" "$OUT/edk2-aarch64-code.fd"
else
    FW_DEB="$WORK/qemu-efi-aarch64.deb"
    curl -fL --retry 3 -o "$FW_DEB" \
        "https://deb.debian.org/debian/pool/main/e/edk2/qemu-efi-aarch64_2022.11-6+deb12u2_all.deb"
    python3 "$ROOT/Core/extract-uefi-firmware.py" "$FW_DEB" "$OUT/edk2-aarch64-code.fd"
fi

echo "==> result"
file "$OUT/libqemu-system-aarch64.dylib" "$OUT/libqemu-system-x86_64.dylib" \
     "$OUT/libqemu-system-aarch64-jit.dylib" "$OUT/libqemu-system-x86_64-jit.dylib"
nm -gU "$OUT/libqemu-system-aarch64.dylib" | grep -E "_qemu_main$|_ephone_qemu_" || true
for lib in "$OUT/libqemu-system-aarch64.dylib" "$OUT/libqemu-system-x86_64.dylib" \
           "$OUT/libqemu-system-aarch64-jit.dylib" "$OUT/libqemu-system-x86_64-jit.dylib"; do
    nm -gU "$lib" | grep -q "_ephone_qemu_is_interpreter"
    nm -gU "$lib" | grep -q "_ephone_qemu_prepare_jit"
    nm -gU "$lib" | grep -q "_ephone_qemu_set_jit_mapping"
    nm -gU "$lib" | grep -q "_ephone_qemu_get_jit_mapping"
    nm -gU "$lib" | grep -q "_ephone_qemu_jit_route"
done
ls -lh "$OUT" "$OUT/pcbios"
