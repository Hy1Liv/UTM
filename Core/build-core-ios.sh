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

# Build a TCG interpreter core. It needs no executable memory, so it boots on
# a stock iPhone without StikDebug. A JIT core needs Husks's debugger-side
# allocator and cannot run without that extra service, so it is not shipped.
python3 - "$WORK/husk/scripts/build_ios.sh" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
old = "--enable-shared-lib \\\n"
new = "--enable-shared-lib \\\n            --enable-tcg-interpreter \\\n"
if new in text:
    print("build_ios.sh: TCG interpreter already enabled")
elif old in text:
    text = text.replace(old, new, 1)
    print("build_ios.sh: TCG interpreter enabled")
else:
    raise SystemExit("build_ios.sh: shared-lib flag not found")

old_targets = "--target-list=aarch64-softmmu"
new_targets = "--target-list=aarch64-softmmu,x86_64-softmmu"
if new_targets in text:
    print("build_ios.sh: ARM64 and x86_64 targets already enabled")
elif old_targets in text:
    text = text.replace(old_targets, new_targets, 1)
    print("build_ios.sh: x86_64 target enabled")
else:
    raise SystemExit("build_ios.sh: QEMU target list not found")

path.write_text(text)
PY

echo "==> building QEMU for arm64 iOS, ARM64/ARM32 and x86 (this takes a while)"
SDKMINVER=15.0 ./scripts/build_ios.sh qemu

LIB="$QEMU/_husk_build/libqemu-aarch64-softmmu.dylib"
LIB_X86="$QEMU/_husk_build/libqemu-x86_64-softmmu.dylib"
[ -f "$LIB" ] || { echo "QEMU ARM64 dylib was not produced"; exit 1; }
[ -f "$LIB_X86" ] || { echo "QEMU x86 dylib was not produced"; exit 1; }

OUT="$WORK/out"
mkdir -p "$OUT"
cp "$LIB" "$OUT/libqemu-system-aarch64.dylib"
cp "$LIB_X86" "$OUT/libqemu-system-x86_64.dylib"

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
file "$OUT/libqemu-system-aarch64.dylib" "$OUT/libqemu-system-x86_64.dylib"
nm -gU "$OUT/libqemu-system-aarch64.dylib" | grep -E "_qemu_main$|_ephone_qemu_" || true
nm -gU "$OUT/libqemu-system-aarch64.dylib" | grep -q "_ephone_qemu_is_interpreter"
nm -gU "$OUT/libqemu-system-x86_64.dylib" | grep -q "_ephone_qemu_is_interpreter"
ls -lh "$OUT" "$OUT/pcbios"
