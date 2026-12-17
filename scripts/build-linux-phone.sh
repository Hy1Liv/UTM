#!/usr/bin/env bash
# Build the ePhone Linux Phone image.
#
# This runs on a Debian/Ubuntu x86_64 host with qemu-user-static. It creates a
# Debian 12 ARM64 root filesystem with Phosh, turns it into a single ext4 disk,
# and packages the disk with its EFI-stub kernel, initramfs and data-disk
# contract for the app's UEFI boot.
#
# Usage:
#   sudo bash scripts/build-linux-phone.sh stage2
#   sudo bash scripts/build-linux-phone.sh packages
#   sudo bash scripts/build-linux-phone.sh configure
#   sudo bash scripts/build-linux-phone.sh image
#
# The result is /root/ephone-linux/ePhone-Linux-Phone-1.0.zip.

set -euo pipefail

ROOT=/root/ephone-linux
R=$ROOT/rootfs
IMAGE=$ROOT/linux-phone.img
ZIP=$ROOT/ePhone-Linux-Phone-1.0.zip
STAGE=${1:-all}
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

ensure_binfmt() {
    # WSL loses binfmt registrations when its virtual machine stops. Register
    # qemu-aarch64 before every chroot so a long build can resume safely.
    mountpoint -q /proc/sys/fs/binfmt_misc || \
        mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
    if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
        update-binfmts --enable qemu-aarch64 2>/dev/null || true
    fi
    test -e /proc/sys/fs/binfmt_misc/qemu-aarch64 || {
        echo "qemu-aarch64 binfmt is not registered" >&2
        exit 1
    }
}

bootstrap() {
    ensure_binfmt
    umount_chroot || true
    rm -rf "$ROOT"
    mkdir -p "$R"
    debootstrap --arch=arm64 --foreign bookworm "$R" http://deb.debian.org/debian
}

mount_chroot() {
    mkdir -p "$R/dev" "$R/dev/pts" "$R/proc" "$R/sys"
    mountpoint -q "$R/dev" || mount --bind /dev "$R/dev"
    mountpoint -q "$R/dev/pts" || mount -t devpts devpts "$R/dev/pts"
    mountpoint -q "$R/proc" || mount -t proc proc "$R/proc"
    mountpoint -q "$R/sys" || mount -t sysfs sysfs "$R/sys"
}

umount_chroot() {
    mountpoint -q "$R/dev/pts" && umount "$R/dev/pts" || true
    mountpoint -q "$R/dev" && umount "$R/dev" || true
    mountpoint -q "$R/proc" && umount "$R/proc" || true
    mountpoint -q "$R/sys" && umount "$R/sys" || true
}

stage2() {
    ensure_binfmt
    cp /usr/bin/qemu-aarch64-static "$R/usr/bin/"
    cp /etc/resolv.conf "$R/etc/resolv.conf"
    mount_chroot
    chroot "$R" /debootstrap/debootstrap --second-stage
    chroot "$R" /bin/echo "chroot works"
}

packages() {
    ensure_binfmt
    cp /etc/resolv.conf "$R/etc/resolv.conf"
    cat > "$R/etc/apt/sources.list" <<'EOF'
deb http://deb.debian.org/debian bookworm main contrib non-free-firmware
deb http://deb.debian.org/debian bookworm-updates main contrib non-free-firmware
deb http://security.debian.org/debian-security bookworm-security main contrib non-free-firmware
EOF
    # Do not start daemons while the packages are installed in a chroot.
    cat > "$R/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
    chmod +x "$R/usr/sbin/policy-rc.d"

    mount_chroot
    chroot "$R" apt-get update
    chroot "$R" env DEBIAN_FRONTEND=noninteractive \
        apt-get -o Acquire::Retries=5 -y --no-install-recommends install \
        systemd systemd-sysv dbus dbus-user-session \
        linux-image-arm64 \
        phosh phosh-mobile-settings squeekboard \
        gdm3 \
        network-manager \
        sudo ca-certificates curl nano \
        gnome-console gnome-text-editor gnome-calculator gnome-clocks \
        epiphany-browser nautilus \
        fonts-dejavu-core locales
    chroot "$R" locale-gen en_US.UTF-8
}

configure() {
    ensure_binfmt
    mount_chroot
    chroot "$R" groupadd -f sudo
    if ! chroot "$R" id ephone >/dev/null 2>&1; then
        chroot "$R" useradd -m -s /bin/bash -G sudo ephone
    fi
    echo 'ephone:ephone' | chroot "$R" chpasswd

    echo 'ephone-linux' > "$R/etc/hostname"
    grep -q 'ephone-linux' "$R/etc/hosts" || echo '127.0.1.1 ephone-linux' >> "$R/etc/hosts"

    # The data disk is named by its QEMU serial, not by vda/vdb. Linux does
    # not guarantee the order that virtio block devices receive. The app and
    # the test commands set these serial numbers on the two drives.
    cat > "$R/etc/fstab" <<'EOF'
/dev/disk/by-id/virtio-ephone-data /home ext4 defaults,noatime,x-systemd.makefs,nofail 0 2
EOF
    cat > "$R/etc/systemd/system/ephone-home.service" <<'EOF'
[Unit]
Description=Create the ephone home directory
After=home.mount
Requires=home.mount
Before=gdm.service display-manager.service

[Service]
Type=oneshot
ExecStart=/usr/bin/install -d -o ephone -g ephone -m 700 /home/ephone
RemainAfterExit=yes

[Install]
WantedBy=graphical.target
EOF
    mkdir -p "$R/etc/systemd/system/graphical.target.wants"
    ln -sf /etc/systemd/system/ephone-home.service \
        "$R/etc/systemd/system/graphical.target.wants/ephone-home.service"

    for group in video render input audio netdev bluetooth; do
        if chroot "$R" getent group "$group" >/dev/null; then
            chroot "$R" usermod -aG "$group" ephone
        fi
    done

    # GDM starts Phosh for the default user. The guest has no keyboard, so
    # autologin is the only way to reach the shell. The package also pulls
    # GNOME Shell in as a dependency, so name Phosh explicitly in
    # AccountsService; otherwise GDM could start a desktop session.
    mkdir -p "$R/etc/gdm3"
    cat > "$R/etc/gdm3/daemon.conf" <<'EOF'
[daemon]
WaylandEnable=true
AutomaticLoginEnable=true
AutomaticLogin=ephone
DefaultSession=phosh
EOF
    install -d -m 0700 "$R/var/lib/AccountsService/users"
    cat > "$R/var/lib/AccountsService/users/ephone" <<'EOF'
[User]
Language=en_US.UTF-8
Session=phosh
XSession=phosh
SystemAccount=false
EOF
    chmod 0600 "$R/var/lib/AccountsService/users/ephone"
    chown root:root "$R/var/lib/AccountsService/users/ephone"

    # The app gives the Linux phone a QEMU user-mode network card. Write a
    # keyfile so NetworkManager brings the link up on every boot without a
    # desktop click. DHCP gives 10.0.2.15 and the host is 10.0.2.2, so apt,
    # curl and git work in the terminal. No port is forwarded to the phone.
    install -d -m 0755 "$R/etc/NetworkManager/system-connections"
    cat > "$R/etc/NetworkManager/system-connections/ephone-usb.nmconnection" <<'EOF'
[connection]
id=ephone-net
type=ethernet
autoconnect=true
autoconnect-priority=100

[ethernet]

[ipv4]
method=auto

[ipv6]
method=auto
EOF
    chmod 0600 "$R/etc/NetworkManager/system-connections/ephone-usb.nmconnection"

    # A 720x1280 panel needs a 2x UI scale to look like a phone, not a tablet
    # with tiny controls. Phosh and its GTK apps read this at login. The
    # guards make configure safe to run again after a package change.
    for entry in GDK_SCALE=2 QT_SCALE_FACTOR=2 WLR_RENDERER=pixman WLR_NO_HARDWARE_CURSORS=1; do
        grep -qxF "$entry" "$R/etc/environment" || echo "$entry" >> "$R/etc/environment"
    done

    # The app boots through UEFI and a PCI virtio disk. The initramfs needs
    # only enough to find the ext4 root and switch to systemd; the GPU, input
    # and network drivers load from the root filesystem after switch-root.
    # Build a small, static-busybox initramfs on the host instead of running
    # initramfs-tools under qemu-user.
    if [ ! -x "$R/bin/busybox" ]; then
        local deb=/tmp/ephone-busybox-static.deb
        curl -fL -o "$deb" \
            https://deb.debian.org/debian/pool/main/b/busybox/busybox-static_1.35.0-4+deb12u1+b1_arm64.deb
        rm -rf /tmp/ephone-busybox-static
        mkdir -p /tmp/ephone-busybox-static
        dpkg-deb -x "$deb" /tmp/ephone-busybox-static
        install -m 0755 /tmp/ephone-busybox-static/bin/busybox "$R/bin/busybox"
    fi
    R="$R" bash "$SCRIPT_DIR/make-initrd.sh"

    chroot "$R" systemctl enable gdm3
    chroot "$R" systemctl set-default graphical.target
    chroot "$R" systemd-machine-id-setup
    chroot "$R" passwd -l root

    rm -f "$R/usr/sbin/policy-rc.d"
    rm -f "$R/usr/bin/qemu-aarch64-static"
    rm -rf "$R/var/cache/apt/archives"/*.deb
    rm -rf "$R/var/lib/apt/lists"/*
    rm -rf "$R/tmp"/* "$R/root/.bash_history"
    umount_chroot
}

image() {
    umount_chroot
    rm -f "$IMAGE" "$ZIP"
    # One partitionless ext4 volume. QEMU exposes it as /dev/vda.
    mke2fs -q -t ext4 -F -L ephone-root -d "$R" "$IMAGE" 6G
    mkdir -p "$ROOT/package"
    rm -rf "$ROOT/package"/*
    # Hardlink the disk instead of copying 6 GB. The ZIP is built from the
    # same bytes; the source image stays in place for the test scripts.
    ln -f "$IMAGE" "$ROOT/package/linux-phone.img"
    cp "$(ls -1 "$R"/boot/vmlinuz-* | tail -1)" "$ROOT/package/Image"
    cp "$(ls -1 "$R"/boot/initrd.img-* | tail -1)" "$ROOT/package/initrd.img"
    cat > "$ROOT/package/README.txt" <<'EOF'
ePhone Linux Phone
==================

Debian 12 ARM64 with Phosh.

Create the data disk, then boot with the app's edk2-aarch64-code.fd
firmware and the EFI-stub kernel in this ZIP:
  qemu-img create -f qcow2 userdata.qcow2 8G
  qemu-system-aarch64 -M virt -cpu cortex-a57 -m 2048 -smp 2 \
    -bios edk2-aarch64-code.fd \
    -kernel Image -initrd initrd.img \
    -append "root=/dev/vda rw console=ttyAMA0 console=tty0" \
    -drive file=linux-phone.img,format=raw,if=none,id=primary \
    -device virtio-blk-pci,drive=primary,serial=ephone-root \
    -drive file=userdata.qcow2,format=qcow2,if=none,id=userdata \
    -device virtio-blk-pci,drive=userdata,serial=ephone-data \
    -netdev user,id=net0 \
    -device virtio-net-pci,netdev=net0 \
    -device virtio-gpu-pci,xres=720,yres=1280 \
    -device virtio-tablet -device virtio-keyboard \
    -device virtio-rng-pci

The default user is ephone, password ephone. GDM logs in automatically.
A second disk is mounted at /home and is created on first boot.
This is a full Debian 12 system: use Terminal for sudo (password ephone),
apt, and kernel package installs. NetworkManager autoconnects eth0 by DHCP
(10.0.2.15, host 10.0.2.2). /boot and the kernel files in this ZIP are yours
to replace; nothing is signed or locked.
EOF
    (cd "$ROOT/package" && zip -9 -q -r "$ZIP" .)
    sha256sum "$ZIP" > "$ZIP.sha256"
    ls -lh "$ZIP"
    cat "$ZIP.sha256"
}

case "$STAGE" in
    bootstrap) bootstrap ;;
    stage2) stage2 ;;
    packages) packages ;;
    configure) configure ;;
    image) image ;;
    all) bootstrap; stage2; packages; configure; image ;;
    *) echo "unknown stage: $STAGE" >&2; exit 2 ;;
esac
