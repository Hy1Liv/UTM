#!/usr/bin/env bash
# Boot QuantumOS in QEMU (TCG) with the same machine, display and input
# devices the ePhone app uses. Like the app, it boots the kernel directly with
# no UEFI or other firmware. The test passes only when the shell reports ready
# serially, the Home screen is drawn, and taps open the built-in apps.
#
# Usage: bash scripts/test-quantumos.sh <package-dir> <test-out-dir>

set -euo pipefail

PKG=${1:?package directory with Image, initrd.img, system.img}
OUT=${2:?test output directory}
TIMEOUT=${QUANTUMOS_BOOT_TIMEOUT:-240}

REPO=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
SERIAL="$OUT/serial.log"
QMP="$OUT/qmp.sock"
rm -f "$SERIAL" "$QMP" "$OUT"/*.ppm "$OUT"/*.png

test -f "$PKG/Image"
test -f "$PKG/initrd.img"
test -f "$PKG/system.img"

# Direct kernel boot: no UEFI firmware. This is the Compuxter / QuantumOS boot
# path in the ePhone app. virtio-blk-pci is used because the initramfs carries
# the virtio-pci modules (not virtio-mmio).
qemu-system-aarch64 \
    -M virt -cpu cortex-a57 -m 1024 -smp 2 \
    -accel tcg,thread=multi \
    -kernel "$PKG/Image" \
    -initrd "$PKG/initrd.img" \
    -append "root=/dev/vda rw console=ttyAMA0 loglevel=4" \
    -drive "file=$PKG/system.img,format=raw,if=none,id=primary" \
    -device virtio-blk-pci,drive=primary \
    -device virtio-gpu-pci,xres=480,yres=1040 \
    -device virtio-tablet -device virtio-keyboard \
    -device virtio-rng-pci \
    -nic none \
    -rtc base=utc \
    -qmp "unix:$QMP,server=on,wait=off" \
    -serial "file:$SERIAL" \
    -monitor none \
    -vnc 127.0.0.1:7 \
    > "$OUT/qemu.log" 2>&1 &
QEMU_PID=$!

cleanup() {
    if kill -0 "$QEMU_PID" 2>/dev/null; then
        kill "$QEMU_PID" 2>/dev/null || true
        sleep 1
        kill -9 "$QEMU_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT

echo "Waiting for quantum-shell ready (up to ${TIMEOUT}s)..."
deadline=$((SECONDS + TIMEOUT))
ready=0
while [ "$SECONDS" -lt "$deadline" ]; do
    if grep -q "quantum-shell: ready" "$SERIAL" 2>/dev/null; then
        ready=1
        break
    fi
    if ! kill -0 "$QEMU_PID" 2>/dev/null; then
        echo "QEMU exited early" >&2
        break
    fi
    sleep 2
done

if [ "$ready" -ne 1 ]; then
    echo "QuantumOS did not reach the shell in ${TIMEOUT}s" >&2
    echo "--- serial log (tail) ---" >&2
    tail -60 "$SERIAL" >&2 || true
    echo "--- qemu log ---" >&2
    cat "$OUT/qemu.log" >&2 || true
    exit 1
fi

echo "Shell is ready. Waiting for the first full redraw..."
sleep 4

python3 "$REPO/scripts/test-quantumos.py" qmp "$QMP" \
    --screenshot "$OUT/home.ppm" --png "$OUT/home.png" --label "Home"

if grep -Eq "Kernel panic|Attempted to kill init|not syncing|quantum-shell: no 32-bit|no 32-bit framebuffer" "$SERIAL"; then
    echo "Kernel or framebuffer error found in the serial log" >&2
    tail -60 "$SERIAL" >&2
    exit 1
fi

tap() {
    python3 "$REPO/scripts/test-quantumos.py" click "$QMP" "$1" "$2"
    sleep 2
}

shot() {
    python3 "$REPO/scripts/test-quantumos.py" qmp "$QMP" \
        --screenshot "$OUT/$1.ppm" --png "$OUT/$1.png" --label "$1" \
        --compare "$OUT/$2.ppm"
}

back() {
    tap 58 66
}

# Home grid columns: 90, 240, 390. Rows: 315, 451, 587.
# Calculator (row 1, col 3), then Back to Home.
tap 390 315
shot calc home

back
tap 90 315
shot store home

# Store: install Focus, open it from the Store, and return Home.
tap 374 518
tap 176 518
shot focus store
back

# Store: install Orbit, open it from the Store, and return Home.
tap 90 315
shot store-installed home
tap 374 342
tap 176 342
shot orbit home
back

# Both add-ons stay installed: Home shows Orbit and Focus tiles.
shot home-addons home
tap 240 587
shot orbit-home home
back
tap 390 587
shot focus-home home
back

tap 240 315
shot notes home

back
tap 240 451
shot clock home

back
tap 90 451
shot files home

back
tap 390 451
shot gallery home

# Open the first Gallery picture.
tap 127 250
shot gallery-view gallery

back
tap 90 587
shot settings home

echo "QuantumOS boot and app touch test passed."
