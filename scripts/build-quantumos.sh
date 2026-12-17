#!/usr/bin/env bash
# Build the QuantumOS 1.0 image (kernel + initramfs + ext4 root disk).
#
# Runs on Ubuntu x86_64 with aarch64 cross tools. Downloads Debian bookworm's
# linux-image-arm64 and busybox-static packages, cross-compiles the Quantum
# shell, builds a small BusyBox initramfs and a 512 MB ext4 root disk, then
# zips Image, initrd.img, system.img and README.txt.
#
# Usage: bash scripts/build-quantumos.sh [build-dir]

set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
ROOT=${1:-"$REPO/build-quantumos"}
WORK="$ROOT/work"
OUT="$ROOT/out"
PKG="$ROOT/package"
MIRROR="https://deb.debian.org/debian"
SUITE="bookworm"
ARCH="arm64"
VERSION="1.0"

log() { echo "==> $*"; }

rm -rf "$ROOT"
mkdir -p "$WORK" "$OUT" "$PKG"

log "Fetching Debian $SUITE $ARCH package lists"
curl -fsSL --retry 3 "$MIRROR/dists/$SUITE/main/binary-$ARCH/Packages.gz" | gzip -dc > "$WORK/Packages"

python3 - "$WORK/Packages" > "$WORK/selected.txt" <<'PY'
import re
import sys

packages = {}
with open(sys.argv[1], encoding="utf-8", errors="replace") as handle:
    stanza = {}
    for line in handle:
        line = line.rstrip("\n")
        if not line:
            if "Package" in stanza:
                packages[stanza["Package"]] = stanza
            stanza = {}
            continue
        if line[0] in " \t" or ":" not in line:
            continue
        key, value = line.split(":", 1)
        stanza[key] = value.strip()
    if "Package" in stanza:
        packages[stanza["Package"]] = stanza

kernel_names = [name for name in packages
                if re.fullmatch(r"linux-image-[0-9][0-9A-Za-z.+~-]*-arm64", name)
                and not name.endswith("-dbg")]

def version_key(name):
    version = packages[name].get("Version", "")
    parts = re.findall(r"\d+|[^\d]+", version)
    return [(0, int(part)) if part.isdigit() else (1, part) for part in parts]

if not kernel_names:
    raise SystemExit("No linux-image-*-arm64 package found")
kernel = max(kernel_names, key=version_key)
busybox = "busybox-static"
if busybox not in packages:
    raise SystemExit("busybox-static package not found")

for name in (kernel, busybox):
    item = packages[name]
    print("\t".join([name, item["Filename"], item.get("SHA256", ""), item.get("Size", "")]))
PY

while IFS=$'\t' read -r name filename sha size; do
    target="$WORK/debs/$name.deb"
    mkdir -p "$WORK/debs"
    log "Downloading $name ($size bytes)"
    curl -fsSL --retry 3 -o "$target" "$MIRROR/$filename"
    if [ -n "$sha" ]; then
        echo "$sha  $target" | sha256sum -c -
    fi
    case "$name" in
        linux-image-*)
            KERNEL_DEB="$target"
            KERNEL_PKG="$name"
            ;;
        busybox-static)
            BUSYBOX_DEB="$target"
            ;;
    esac
done < "$WORK/selected.txt"

log "Extracting $KERNEL_PKG and busybox-static"
mkdir -p "$WORK/kernel-root" "$WORK/busybox-root"
dpkg-deb -x "$KERNEL_DEB" "$WORK/kernel-root"
dpkg-deb -x "$BUSYBOX_DEB" "$WORK/busybox-root"
VMLINUZ=$(ls -1 "$WORK/kernel-root"/boot/vmlinuz-* | tail -1)
KVER=$(basename "$VMLINUZ" | sed 's/^vmlinuz-//')
MODULE_ROOT="$WORK/kernel-root/lib/modules/$KVER"
BUSYBOX="$WORK/busybox-root/bin/busybox"
test -x "$BUSYBOX"
test -d "$MODULE_ROOT"
echo "$KVER" > "$WORK/kernel-version.txt"

log "Building gallery pictures"
mkdir -p "$WORK/gallery"
python3 - "$WORK/gallery" <<'PY'
import math
import os
import sys

out = sys.argv[1]

def write_ppm(path, width, height, pixel):
    with open(path, "wb") as handle:
        handle.write(b"P6\n%d %d\n255\n" % (width, height))
        data = bytearray()
        for y in range(height):
            for x in range(width):
                r, g, b = pixel(x, y, width, height)
                data.extend((max(0, min(255, int(r))),
                             max(0, min(255, int(g))),
                             max(0, min(255, int(b)))))
        handle.write(data)

W, H = 240, 180

def orbit(x, y, w, h):
    dx = x - w / 2
    dy = y - h / 2
    dist = math.hypot(dx * 0.85, dy)
    t = y / h
    r = 18 + 20 * (1 - t) + 20 * math.exp(-(dx * dx + dy * dy) / 1800)
    g = 8 + 10 * (1 - t) + 14 * math.exp(-(dx * dx + dy * dy) / 1800)
    b = 58 + 40 * (1 - t) + 40 * math.exp(-(dx * dx + dy * dy) / 1800)
    for radius, tight, col in ((48, 2.2, (139, 108, 255)), (32, 1.8, (56, 232, 208)), (18, 1.5, (139, 108, 255))):
        if abs(dist - radius) < tight:
            r, g, b = col
    if dist < 7:
        r, g, b = (244, 241, 255)
    return r, g, b

def dawn(x, y, w, h):
    t = y / h
    r = 255 - 70 * t
    g = 150 - 40 * t + 35 * math.exp(-((x - 100) ** 2 + (y - 120) ** 2) / 9000)
    b = 120 + 90 * t
    sun = math.hypot(x - 150, y - 105)
    if sun < 34:
        r, g, b = 255, 224, 150
    if sun < 27:
        r, g, b = 255, 244, 210
    hill = 128 + 14 * math.sin(x / 23) + 8 * math.sin(x / 9)
    if y > hill:
        r, g, b = 32 + 20 * (y - hill) / h, 22, 68 + 40 * (y - hill) / h
    return r, g, b

def grid(x, y, w, h):
    t = y / h
    r = 6 + 10 * (1 - t)
    g = 28 + 24 * (1 - t)
    b = 42 + 30 * (1 - t)
    if x % 24 == 0 or x % 24 == 23 or y % 24 == 0 or y % 24 == 23:
        r, g, b = 38, 120, 150
    if abs((x - 60) - (y - 20) * 0.9) < 2 and 20 < y < 160:
        r, g, b = 56, 232, 208
    if (x - 178) ** 2 + (y - 58) ** 2 < 22 ** 2:
        r, g, b = 139, 108, 255
    return r, g, b

write_ppm(os.path.join(out, "01-orbit.ppm"), W, H, orbit)
write_ppm(os.path.join(out, "02-dawn.ppm"), W, H, dawn)
write_ppm(os.path.join(out, "03-grid.ppm"), W, H, grid)
PY

log "Cross-compiling quantum-shell"
aarch64-linux-gnu-gcc -O2 -std=c11 -static -Wall -Wextra \
    -Wno-unused-parameter -D_GNU_SOURCE \
    -o "$OUT/quantum-shell" "$REPO/QuantumOS/src/quantum-shell.c" -lm
aarch64-linux-gnu-strip "$OUT/quantum-shell" || true
ls -lh "$OUT/quantum-shell"

log "Building root disk tree"
ROOTFS="$WORK/rootfs"
mkdir -p "$ROOTFS"/bin "$ROOTFS"/sbin "$ROOTFS"/etc "$ROOTFS"/usr/bin \
         "$ROOTFS"/usr/share/quantum/gallery "$ROOTFS"/home/.quantum \
         "$ROOTFS"/home/Notes "$ROOTFS"/home/Pictures "$ROOTFS"/var/log \
         "$ROOTFS"/dev "$ROOTFS"/proc "$ROOTFS"/sys "$ROOTFS"/tmp "$ROOTFS"/root
cp "$BUSYBOX" "$ROOTFS/bin/busybox"
chmod 0755 "$ROOTFS/bin/busybox"
cp "$OUT/quantum-shell" "$ROOTFS/usr/bin/quantum-shell"
chmod 0755 "$ROOTFS/usr/bin/quantum-shell"
cp "$REPO/QuantumOS/rootfs-init" "$ROOTFS/sbin/quantum-init"
chmod 0755 "$ROOTFS/sbin/quantum-init"
cp "$WORK/gallery"/*.ppm "$ROOTFS/usr/share/quantum/gallery/"

cat > "$ROOTFS/etc/quantumos-release" <<EOF
NAME="QuantumOS"
VERSION="$VERSION"
KERNEL="$KVER"
ARCH="aarch64"
LICENCE="GPL-3.0-or-later"
SOURCE="https://github.com/RunContainer-7/ePhone"
BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
COMMIT="${GITHUB_SHA:-local}"
EOF

cat > "$ROOTFS/home/Welcome.txt" <<'EOF'
Welcome to QuantumOS 1.0
========================

This is a real, free Linux phone image. The Quantum shell is the whole phone
UI: home screen, Store, Notes, Calculator, Files, Clock, Gallery, Settings and
the optional Orbit and Focus add-ons from the local Store.

Every file here is yours:
  /home/notes.txt       your Notes text
  /home/.quantum/state  theme and installed add-ons
  /usr/bin/quantum-shell  the shell and apps (source: QuantumOS/src)
  /sbin/quantum-init     the PID 1 init script
  /etc/quantumos-release

The Linux kernel is the "Image" file in the ePhone device folder and the
initramfs is "initrd.img". They are normal Linux files. You can replace them
with a kernel you build, add modules, or unpack system.img (ext4) and change
anything inside it. There is no locked bootloader.

QuantumOS is free software under GPL-3.0-or-later. Linux is GPL-2.0 and
BusyBox is GPL-2.0. The source and build scripts live in the ePhone repository.
EOF

cat > "$ROOTFS/home/Notes/hello.txt" <<'EOF'
QuantumOS notes live in /home/notes.txt.
This file is a sample in /home/Notes. Open Files to read it.
EOF

log "Building initramfs"
# Generate modules.dep in the kernel module tree first.
depmod -b "$WORK/kernel-root" "$KVER"
IR="$WORK/initrd"
mkdir -p "$IR/bin" "$IR/sbin" "$IR/proc" "$IR/sys" "$IR/dev" "$IR/newroot" \
         "$IR/lib/modules/$KVER"
cp "$BUSYBOX" "$IR/bin/busybox"
chmod 0755 "$IR/bin/busybox"
cp "$REPO/QuantumOS/initramfs-init" "$IR/init"
chmod 0755 "$IR/init"

: > "$WORK/module-paths.txt"
for module in virtio_pci virtio_blk virtio_gpu virtio_input evdev ext4; do
    modprobe --show-depends -d "$WORK/kernel-root" -S "$KVER" "$module" 2>/dev/null || true
done | awk '$1 == "insmod" { print $2 }' | awk '!seen[$0]++' > "$WORK/module-paths.txt"

: > "$IR/modules.list"
count=0
while IFS= read -r path; do
    [ -n "$path" ] || continue
    rel="lib/modules/${path#*lib/modules/}"
    src="$WORK/kernel-root/$rel"
    if [ ! -f "$src" ]; then
        if [ -f "$path" ]; then
            src="$path"
        else
            echo "warning: module $path not found" >&2
            continue
        fi
    fi
    dest="$IR/$rel"
    mkdir -p "$(dirname "$dest")"
    case "$src" in
        *.ko.xz) dest="${dest%.xz}"; xz -dc "$src" > "$dest" ;;
        *.ko.gz) dest="${dest%.gz}"; gzip -dc "$src" > "$dest" ;;
        *.ko.zst) dest="${dest%.zst}"; zstd -dc "$src" > "$dest" ;;
        *) cp "$src" "$dest" ;;
    esac
    echo "/${dest#$IR/}" >> "$IR/modules.list"
    count=$((count + 1))
done < "$WORK/module-paths.txt"
echo "initramfs modules copied: $count"
test "$count" -gt 0
cat "$IR/modules.list" | head -20
# Rebuild modules.dep for only the copied modules (a fallback for modprobe).
depmod -b "$IR" "$KVER" 2>/dev/null || true

(cd "$IR" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9) > "$PKG/initrd.img"

log "Installing the boot modules in the root disk too"
mkdir -p "$ROOTFS/lib/modules"
cp -a "$IR/lib/modules/$KVER" "$ROOTFS/lib/modules/"
depmod -b "$ROOTFS" "$KVER" 2>/dev/null || true

log "Creating ext4 root disk (512 MB)"
cp "$VMLINUZ" "$PKG/Image"
truncate -s 512M "$PKG/system.img"
mke2fs -q -t ext4 -F -L quantumos-root -d "$ROOTFS" "$PKG/system.img"

cat > "$PKG/README.txt" <<EOF
QuantumOS $VERSION (ARM64)
=========================

Files in this ZIP:
  Image        Linux $KVER EFI-stub kernel (Debian linux-image-arm64)
  initrd.img   BusyBox initramfs with virtio, evdev and ext4 modules
  system.img   512 MB ext4 root disk with /sbin/quantum-init, BusyBox and quantum-shell

The ePhone app installs these files into the device folder and boots them
with the bundled edk2-aarch64-code.fd UEFI firmware:

  qemu-system-aarch64 -M virt -cpu cortex-a57 -m 1024 -smp 2 \\
    -bios edk2-aarch64-code.fd \\
    -kernel Image -initrd initrd.img \\
    -append "root=/dev/vda rw console=ttyAMA0 loglevel=3" \\
    -drive file=system.img,format=raw,if=none,id=primary \\
    -device virtio-blk-pci,drive=primary,if=none? no: just drive=primary \\
    -device virtio-gpu-pci,xres=480,yres=1040 \\
    -device virtio-tablet -device virtio-keyboard \\
    -device virtio-rng-pci -nic none

With ePhone: tap Create ePhone, pick QuantumOS, then tap Create ePhone.
The first boot takes a while because the ePhone core runs the interpreter.

QuantumOS is free software (GPL-3.0-or-later). Linux is GPL-2.0 and BusyBox
is GPL-2.0. Source: https://github.com/RunContainer-7/ePhone
EOF

# Remove the accidental note line in README from the command example above.
python3 - "$PKG/README.txt" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = text.replace("    -device virtio-blk-pci,drive=primary,if=none? no: just drive=primary \\\n",
                    "    -device virtio-blk-pci,drive=primary \\\n")
open(path, "w", encoding="utf-8").write(text)
PY

log "Writing ZIP and checksums"
(cd "$PKG" && zip -9 -q "$OUT/QuantumOS-$VERSION-arm64.zip" Image initrd.img system.img README.txt)
(cd "$OUT" && sha256sum "QuantumOS-$VERSION-arm64.zip" | tee SHA256.txt)
stat -c%s "$OUT/QuantumOS-$VERSION-arm64.zip" > "$OUT/size.txt"
ls -lh "$OUT"
echo "==> QuantumOS build complete"
