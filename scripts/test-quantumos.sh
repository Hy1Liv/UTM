#!/usr/bin/env bash
# Boot QuantumOS in QEMU (TCG) with the same machine, display and input
# devices the ePhone app uses. The test passes only when the shell reports
# ready, serially, and a QMP screenshot shows the real GUI.
#
# Usage: bash scripts/test-quantumos.sh <package-dir> <test-out-dir>

set -euo pipefail

PKG=${1:?package directory with Image, initrd.img, system.img}
OUT=${2:?test output directory}
BIOS=${QEMU_BIOS:-/usr/share/AAVMF/AAVMF_CODE.fd}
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
test -f "$BIOS" || { echo "UEFI firmware not found at $BIOS" >&2; exit 1; }

qemu-system-aarch64 \
    -M virt -cpu cortex-a57 -m 1024 -smp 2 \
    -accel tcg,thread=multi \
    -bios "$BIOS" \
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

# Touch test: tap the Calculator tile on the home grid (center of col 3, row 1)
# and expect the screen to change. Coordinates are in 480x1040 guest pixels.
python3 "$REPO/scripts/test-quantumos.py" click "$QMP" 390 315
sleep 2
python3 "$REPO/scripts/test-quantumos.py" qmp "$QMP" \
    --screenshot "$OUT/calc.ppm" --png "$OUT/calc.png" --label "Calc" \
    --compare "$OUT/home.ppm"

echo "QuantumOS boot and touch test passed."
