# QuantumOS plan

QuantumOS is the ePhone project's own phone system. It will be a real operating
system image, not a theme or a mock-up. It gets its own tile in ePhone and
installs in one tap. This file is the v1 plan. No image and no tile exist yet.

## Does it have to be Linux?

No. ePhone boots whatever image the manifest points at, so QuantumOS can be
fully our own: our boot code, kernel, shell and apps. Nothing in ePhone requires
Linux.

The cost is drivers. A non-Linux kernel needs its own code for the QEMU devices:
the display (virtio-gpu), touch (virtio-tablet), the disk (virtio block),
interrupts, timers and memory management. That is the slow part.

v1 takes the short road: our own shell, own apps, own init and own look on a
small Linux kernel, which already has the virtio drivers. Users see only
QuantumOS code. If we later write our own kernel, the shell and apps can stay,
because they need only three calls: draw, read touch, read and write files.

## v1 target (smallest real phone)

| Item | Target |
| --- | --- |
| Download | 20 to 40 MB ZIP |
| RAM | 512 MB default, adjustable 512 to 2048 MB |
| Cores | 2 |
| Display | 720 x 1280, 32-bit colour |
| Root filesystem | raw ext4, 64 MB with a built-in kernel (96 to 128 MB with Debian's modules) |
| Data disk | qcow2, 2 to 8 GB, mounted at `/home` |
| Boot on the interpreter | home screen in under 60 s in the PC test; may be slower on a phone |
| Network and audio | none in v1 |

## Parts

1. **Kernel and initramfs.** Debian's arm64 kernel ships virtio-gpu, virtio-blk,
   ext4 and evdev as loadable modules, not built in. A BusyBox-only initramfs
   therefore cannot mount the root disk or find `/dev/fb0` with it. Two steps:
   - M1 quick proof: use Debian's own initramfs and modules with the Debian
     kernel. It is larger (about 30 to 60 MB with modules) but needs no kernel
     build. Keep the modules in the root disk for the GPU and input drivers.
   - M2 and the release image: build our own arm64 kernel in CI with
     `virtio_pci`, `virtio_blk`, `virtio_gpu`, `DRM_FBDEV_EMULATION` (or
     `simpledrm`), `evdev`, `virtio_input` and `ext4` built in, no modules. Our
     BusyBox or C initramfs then mounts the root disk, mounts the data disk by
     its virtio serial `ephone-data` at `/home`, and starts `/init`. No systemd,
     no X11, no Wayland, no GDM and no login prompt.
2. **`quantum-init` (C).** Mounts `/proc`, `/sys`, `/dev` and `/tmp`, starts
   `quantum-shell`, restarts it if it exits, and powers off cleanly.
3. **`quantum-shell` (C, LVGL 9).** LVGL (MIT licence) draws to the Linux
   framebuffer or a DRM buffer and reads touch from `/dev/input/event*`. M1
   checks the backend; a direct framebuffer path is the fallback. One binary
   holds the shell and all apps, so the image stays small and starts fast.
   Bundle one LVGL font with Latin glyphs (about 0.5 to 1 MB); no system fonts
   are installed.
   Screens: lock screen with time, home grid, status bar (clock, data disk
   state), app switcher, and Back and Home buttons.
4. **Apps in v1 (our own, in the same binary).**
   - Clock: time, date and a simple timer. No sound.
   - Notes: create, edit and delete text notes, saved as files on the data disk.
   - Calculator: basic arithmetic.
   - Settings: light or dark theme, 12 or 24 hour clock, storage use, About
     QuantumOS, power off and restart.
   - A simple on-screen text keyboard for Notes.
5. **Data disk.** ePhone's existing `DiskImageFactory` creates the qcow2 disk.
   QuantumOS finds it by the virtio serial `ephone-data` and mounts it at
   `/home`. Notes and settings live there, so a system update keeps user data.
6. **Image layout.** `quantum-os-1.0.zip` holds `Image` (Linux EFI-stub kernel),
   `initrd.img`, `system.img` (raw ext4) and a small `VERSION` file. These are
   the same names the ePhone Linux Phone ZIP uses. The existing Linux installer
   path already copies the kernel, initramfs and disk, creates the data disk and
   sets the boot arguments. The tile needs a catalogue entry and a brand row,
   not a new installer.

## Boot path

Reuse the Linux phone recipe: `virt` machine, `cortex-a57`, UEFI firmware
`edk2-aarch64-code.fd`, EFI-stub `Image`, `initrd.img`, append
`root=/dev/vda rw console=ttyAMA0 console=tty0`, raw `system.img` as `/dev/vda`
with serial `ephone-root`, `userdata.qcow2` as `/dev/vdb` with serial
`ephone-data`, `virtio-gpu-pci,xres=720,yres=1280`, `virtio-tablet`, no network
device and no audio device. Kernel output goes to `serial.log`, as today.

An own QuantumOS kernel can later be loaded directly with `-kernel` if the app
adds that option to the Linux manifest path.

## One-tap tile in ePhone

- Add `PhoneBrand.quantum` (name "QuantumOS"): ARM64, 720 x 1280, `.img`,
  default 512 MB RAM, 4 GB data disk, its own accent, symbol and a generic body.
  `PhoneBrand` is switched exhaustively in several files, so this step touches
  `PhoneBrandModel.swift` (all brand properties), `BrandTheme.swift`,
  `DeviceBezelView.swift`, `CreatePhoneSheetView.swift` (tile and defaults),
  `FirmwareInstaller.swift` (`install`: route `.quantum` to `installLinux`) and
  `HomeLibraryView.swift` (card). Budget one day for these edits and a build.
- Add a catalogue entry `quantumos-arm64`: title "QuantumOS 1.0", download URL
  on the ePhone GitHub release `quantumos-v1`, SHA-256, about 40 MB,
  availability `.freeHosted`.
- Route `.quantum` to `FirmwareInstaller.installLinux`. The flow is the existing
  one-tap pipeline: download (or use a saved copy) -> verify SHA-256 -> extract
  -> install kernel, initramfs and disk -> write the manifest -> library card.
  Opening the phone boots it.
- Update the docs (brands, images, download, a new `quantumos.html` page) and
  the README. Say plainly that it is an ePhone project.

## Build and test pipeline

New workflow `.github/workflows/build-quantumos.yml` on `ubuntu-latest`:

1. Install `gcc-aarch64-linux-gnu`, `e2fsprogs`, `qemu-system-arm` and
   `busybox-static`, and fetch LVGL at a pinned commit.
2. Compile `quantum-init` and `quantum-shell` for aarch64 and build the root
   filesystem tree: `/init`, `/usr/bin/quantum-shell`, `/home` mount point.
3. Build `initrd.img`: a small BusyBox init that finds the root disk by serial,
   mounts it and switches to `/init`.
4. Create `system.img` with `mke2fs -t ext4 -d rootfs` at 64 MB (or the smallest
   size that fits).
5. Kernel: for the M1 proof, take Debian bookworm's `linux-image-arm64` and its
   initramfs package (pinned URL and SHA-256). For the release image, install
   `gcc-aarch64-linux-gnu`, `flex`, `bison`, `libssl-dev` and `bc`, fetch a
   pinned Linux 6.x arm64 source, enable the built-in drivers in `.config` with
   `scripts/config`, and build `Image`.
6. QEMU smoke test, TCG only:
   `qemu-system-aarch64 -M virt -cpu cortex-a57 -m 512 -smp 2 -display none`,
   serial to a file, the image disks by serial, UEFI firmware and the kernel.
   Add `-qmp unix:qmp.sock,server=on,wait=off`. The job passes only if the
   serial log shows `QUANTUMOS_READY` and `QUANTUMOS_UI_OK` within 180 s.
   Then send `qmp_capabilities` and `screendump` on the QMP socket to save
   `screen.ppm` as a screenshot artifact for review.
7. Zip the image, print SHA-256, upload the artifact. A release job attaches
   `quantum-os-1.0.zip` and `SHA256.txt` to the GitHub Release.

Host tests: unit tests for Notes storage and Calculator run on gcc without QEMU.

## Milestones

- **M0 Plan and name** (this file). No image and no tile yet.
- **M1 Boot skeleton:** kernel, initramfs and `quantum-init` print
  `QUANTUMOS_READY` in CI, and a solid test colour reaches the framebuffer.
- **M2 Shell:** LVGL home screen, status bar, touch input, Clock and Calculator;
  QMP screenshot artifact; release ZIP with SHA-256.
- **M3 ePhone tile:** `quantum` brand, catalogue entry, Linux install path, docs
  page and live site. First one-tap install; a phone boot must be reported
  before the docs say it boots.
- **M4 Apps and polish:** Notes, Settings, Files, on-screen keyboard, and an
  update that keeps the data disk.
- **M5 (optional, later):** replace the Linux kernel with our own QuantumOS
  kernel and boot it with `-kernel`.

## Risks and rules

- The ePhone core is an interpreter. Keep the UI light: 2D shapes and text, no
  high frame rate animation. 30 fps is not a goal.
- No claim before a boot is seen. The CI marker and screenshot prove only the
  PC QEMU test. The docs must not say "boots on iPhone" until a person reports it.
- Licensing: our code gets a clear free licence (MIT or Apache-2.0). LVGL is
  MIT. Linux is GPL-2.0 and BusyBox is GPL-2.0, so publish their source and
  config. Keep all sources public.
- No network and no app installer in v1. Any later download must be checked
  with SHA-256.
- Do not copy another phone's UI, name or trademarks.
