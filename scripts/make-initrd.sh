#!/bin/bash
# Build a small initramfs for the Linux phone without running initramfs-tools
# under qemu-user. The guest needs only enough to find /dev/vda and mount the
# ext4 root. Busybox is static, so the initramfs has no shared libraries and
# no udev. The real root filesystem loads the GPU, input and network drivers.
set -euo pipefail

R=${R:-/root/ephone-linux/rootfs}
KVER=$(basename "$(ls -1 "$R"/lib/modules | tail -1)")
OUT=${OUT:-$R/boot/initrd.img-$KVER}
BUSYBOX=${BUSYBOX:-$R/bin/busybox}

if [ ! -x "$BUSYBOX" ]; then
    echo "make-initrd: static busybox is missing at $BUSYBOX" >&2
    exit 1
fi
if [ ! -d "$R/lib/modules/$KVER" ]; then
    echo "make-initrd: kernel modules are missing at $R/lib/modules/$KVER" >&2
    exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP"/{bin,dev,proc,sys,root,tmp,run}
mkdir -p "$TMP/lib/modules/$KVER"
cp "$BUSYBOX" "$TMP/bin/busybox"
chmod 755 "$TMP/bin/busybox"

# Copy the small set of modules needed before switch-root. Dependencies are
# loaded explicitly in the init script; modules.dep makes modprobe work too.
for name in virtio virtio_ring virtio_mmio virtio_pci \
            virtio_pci_modern_dev virtio_pci_legacy_dev virtio_blk \
            ext4 jbd2 mbcache crc16 crc32c crc32c_generic; do
    while IFS= read -r -d '' file; do
        rel=${file#"$R"/}
        mkdir -p "$TMP/$(dirname "$rel")"
        cp "$file" "$TMP/$rel"
    done < <(find "$R/lib/modules/$KVER/kernel" -name "$name.ko*" -print0 2>/dev/null)
done
cp "$R/lib/modules/$KVER"/modules.* "$TMP/lib/modules/$KVER"/

cat > "$TMP/init" <<'EOF'
#!/bin/busybox sh
/bin/busybox mount -t proc proc /proc
/bin/busybox mount -t sysfs sys /sys
/bin/busybox mount -t devtmpfs dev /dev
for module in virtio virtio_ring virtio_mmio virtio_pci_modern_dev virtio_pci_legacy_dev virtio_pci virtio_blk jbd2 mbcache crc16 crc32c crc32c_generic ext4; do
    /bin/busybox modprobe "$module" 2>/dev/null || true
done
sleep 2
# QEMU does not guarantee that the boot disk is vda when a second disk is
# present. Try both virtio block names; the blank data disk fails to mount as
# ext4, so the real root is the one that succeeds.
for dev in /dev/vda /dev/vdb; do
    /bin/busybox mount -t ext4 -o rw "$dev" /root && break
done
exec /bin/busybox switch_root /root /sbin/init
EOF
chmod 755 "$TMP/init"

(cd "$TMP" && find . -print0 | cpio --null -o -H newc 2>/dev/null | gzip -9) > "$OUT"
ls -lh "$OUT"
