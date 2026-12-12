#!/usr/bin/env bash
# Development test: boot Debian's EFI-stub vmlinuz through AAVMF firmware.
# Keep the raw disk and a blank data disk so this matches the app's Linux path.

set -euo pipefail

ROOT=/root/ephone-linux
DISK=$ROOT/linux-phone.img
KERNEL=$ROOT/rootfs/boot/vmlinuz-6.1.0-58-arm64
INITRD=$ROOT/rootfs/boot/initrd.img-6.1.0-58-arm64
DATA=$ROOT/userdata-uefi.qcow2
FW=/usr/share/AAVMF/AAVMF_CODE.fd
LOG=$ROOT/serial-uefi.log
MON=$ROOT/qmp-uefi.sock
OUT=$ROOT/screen-uefi

[ -f "$DISK" ] || { echo "missing $DISK" >&2; exit 1; }
[ -f "$KERNEL" ] || { echo "missing $KERNEL" >&2; exit 1; }
[ -f "$INITRD" ] || { echo "missing $INITRD" >&2; exit 1; }
[ -f "$FW" ] || { echo "missing $FW" >&2; exit 1; }
[ -f "$DATA" ] || qemu-img create -q -f qcow2 "$DATA" 1G
rm -f "$MON" "$LOG" "$OUT.ppm" "$OUT.png"

qemu-system-aarch64 \
    -snapshot \
    -name ePhone-Linux-UEFI \
    -M virt -cpu cortex-a57 -m 2048 -smp 2 \
    -accel tcg,thread=multi \
    -bios "$FW" \
    -kernel "$KERNEL" \
    -initrd "$INITRD" \
    -append "root=/dev/vda rw console=ttyAMA0 console=tty0" \
    -drive "file=$DISK,format=raw,if=none,id=primary" \
    -device virtio-blk-pci,drive=primary,serial=ephone-root \
    -drive "file=$DATA,format=qcow2,if=none,id=userdata" \
    -device virtio-blk-pci,drive=userdata,serial=ephone-data \
    -device virtio-gpu-pci,xres=720,yres=1280 \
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
    printf '%s\n' '{"execute":"qmp_capabilities"}' "$@" | socat - UNIX-CONNECT:"$MON" >/dev/null
}

for step in 60 120 180 240 300; do
    sleep 60
    qmp '{"execute":"screendump","arguments":{"filename":"'"$OUT"'.ppm"}}'
    sleep 2
    if [ -f "$OUT.ppm" ]; then
        cp "$OUT.ppm" "$OUT-$step.ppm"
        echo "screenshot at ${step}s: $OUT-$step.ppm"
    fi
    echo "--- serial at ${step}s ---"
    tail -n 16 "$LOG" 2>/dev/null || true
    if grep -Eiq 'phosh|gnome-shell|reached target graphical' "$LOG" 2>/dev/null; then
        echo "graphical session marker found"
        break
    fi
done

qmp '{"execute":"screendump","arguments":{"filename":"'"$OUT"'.ppm"}}'
sleep 1
if [ -f "$OUT.ppm" ]; then
    pnmtopng "$OUT.ppm" > "$OUT.png" 2>/dev/null || true
fi

qmp '{"execute":"quit"}'
wait "$PID" 2>/dev/null || true
trap - EXIT
echo "serial log: $LOG"
ls -lh "$OUT"* 2>/dev/null || true
