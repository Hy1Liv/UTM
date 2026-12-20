#!/usr/bin/env bash
# Boot the built Linux phone image and capture the guest screen.
#
# Run inside WSL/Linux after scripts/build-linux-phone.sh image:
#   bash scripts/test-linux-phone.sh
#
# It boots the released image the way the app does: direct kernel boot on
# QEMU virt with no UEFI and no GRUB, virtio-blk-pci disks with serials.
# It starts QEMU with VNC as a headless display, uses QMP screendump, and
# leaves /root/ephone-linux/screen.png plus the serial log for inspection.

set -euo pipefail

ROOT=/root/ephone-linux
PKG=$ROOT/test
LOG=$ROOT/serial.log
MON=$ROOT/qmp.sock
OUT=$ROOT/screen
ZIP=$ROOT/ePhone-Linux-Phone-1.0.zip
DATA=$ROOT/userdata-phone.qcow2

[ -f "$ZIP" ] || { echo "missing $ZIP" >&2; exit 1; }
rm -rf "$PKG"
mkdir -p "$PKG"
unzip -q "$ZIP" -d "$PKG"
[ -f "$DATA" ] || qemu-img create -q -f qcow2 "$DATA" 1G
rm -f "$MON" "$LOG" "$OUT.ppm" "$OUT.png"

qemu-system-aarch64 \
    -snapshot \
    -name ePhone-Linux-Test \
    -M virt -cpu cortex-a57 -m 2048 -smp 2 \
    -accel tcg,thread=multi \
    -kernel "$PKG/Image" \
    -initrd "$PKG/initrd.img" \
    -append "root=/dev/vda rw console=ttyAMA0 console=tty0" \
    -drive "file=$PKG/linux-phone.img,format=raw,if=none,id=primary" \
    -device virtio-blk-pci,drive=primary,serial=ephone-root \
    -drive "file=$DATA,format=qcow2,if=none,id=userdata" \
    -device virtio-blk-pci,drive=userdata,serial=ephone-data \
    -device virtio-gpu-pci,xres=720,yres=1440 \
    -device virtio-tablet \
    -device virtio-keyboard \
    -device virtio-rng-pci \
    -nic none \
    -vnc 127.0.0.1:2 \
    -qmp "unix:$MON,server=on,wait=off" \
    -serial "file:$LOG" \
    -audiodev none,id=audio0 \
    -rtc base=utc \
    -no-reboot &
PID=$!
trap 'kill "$PID" 2>/dev/null || true' EXIT

for _ in $(seq 1 30); do
    [ -S "$MON" ] && break
    sleep 1
done
[ -S "$MON" ] || { echo "QMP socket did not appear" >&2; exit 1; }

qmp() {
    # Each socat call is a new QMP connection, and QEMU requires capability
    # negotiation on every connection before it accepts another command.
    printf '%s\n' '{"execute":"qmp_capabilities"}' "$@" | socat - UNIX-CONNECT:"$MON" >/dev/null
}

for seconds in 60 120 180 240 300 420 540; do
    sleep 60
    qmp '{"execute":"screendump","arguments":{"filename":"'"$OUT"'.ppm"}}'
    sleep 2
    if [ -f "$OUT.ppm" ]; then
        cp "$OUT.ppm" "$OUT-$seconds.ppm"
        echo "screenshot at ${seconds}s: $OUT-$seconds.ppm"
    fi
    echo "--- serial at ${seconds}s ---"
    tail -8 "$LOG" 2>/dev/null || true
    if grep -Eiq 'phosh|gnome-shell|reached target graphical' "$LOG" 2>/dev/null; then
        echo "graphical session marker found"
        break
    fi
done

qmp '{"execute":"screendump","arguments":{"filename":"'"$OUT"'.ppm"}}'
sleep 1
if [ -f "$OUT.ppm" ]; then
    if command -v pnmtopng >/dev/null; then
        pnmtopng "$OUT.ppm" > "$OUT.png"
    else
        echo "install netpbm to convert the PPM screenshot" >&2
    fi
fi

qmp '{"execute":"quit"}'
wait "$PID" 2>/dev/null || true
trap - EXIT
echo "serial log: $LOG"
ls -lh "$OUT"* 2>/dev/null || true
