<p align="center">
  <img src="docs/assets/icon.png" alt="ePhone app icon" width="180" height="180">
</p>

# ePhone

ePhone is a SwiftUI iPhone app that creates and boots virtual smartphones inside
realistic hardware bezels. It supports 16 phone brands and platforms. The source tree includes
the QEMU cores (ARM64/ARM32 and x86), its own free phone system QuantumOS, a ready Debian 12 + Phosh
Linux phone image (ePhone Linux Phone 1.0) with an Ubuntu Touch files preset, one ready LineageOS 24 VM for the Pixel LineageOS tile and the GSI presets, an experimental one-tap OpenHarmony 7.0 QEMU phone preset on the Huawei Mate tile, and ePhone's own ARMv6 + Thumb engine. The iPhone tile runs the S5L8900 platform test and can load an
iPhone OS kernelcache; it does not finish an iPhone OS boot yet. Windows Phone has an experimental one-tap x86 preset for Microsoft's Windows 10 Mobile 14393 emulator disk, and still accepts
a prepared Windows 10 ARM32 VHD:

| Brand | Guest system | Guest architecture | Firmware |
| --- | --- | --- | --- |
| Compuxter | QuantumOS 1.0 (custom kernel and shell, apps and local store) | ARM64 | `.zip` image (16 MB), no UEFI |
| iPhone | ePhone platform test + kernel loader | ARMv6 + Thumb (built-in engine) | built-in test ROM, or a kernelcache you supply |
| Android | LineageOS 24 (Pixel body) | ARM64 | `.zip` QEMU VM |
| Linux | Debian 12 + Phosh (ePhone Linux Phone 1.0, one tap); Ubuntu Touch files preset | ARM64 | `.zip` image (direct kernel boot); `.tar.xz` plain files |
| Xiaomi | HyperOS 2.0.3.0 GSI (one-tap preset) | ARM64 | `.img` GSI over the base VM |
| Samsung | One UI 8 GSI (one-tap preset) | ARM64 | `.zip` GSI over the base VM |
| Huawei | OpenHarmony 7.0 (one-tap preset) | ARM64 | `.tar.gz` preset |
| Amazon | Fire OS (not available yet) | ARM64 | none yet |
| OnePlus | OxygenOS 16 GSI (one-tap preset) | ARM64 | `.zip` GSI over the base VM |
| OPPO | ColorOS 16 GSI (one-tap preset) | ARM64 | `.zip` GSI over the base VM |
| Tecno | HiOS 15 GSI (one-tap preset) | ARM64 | `.zip` GSI over the base VM |
| Infinix | XOS 14 GSI (one-tap preset) | ARM64 | `.zip` GSI over the base VM |
| Palm | webOS (LuneOS 2026, PinePhone) | ARM64 | `.wic.gz` → plain file |
| Alcatel | Firefox OS 1.3 (One Touch Fire stock firmware) | ARM | `.tar.xz` → plain files |
| BlackBerry | BlackBerry 10.3.1 Device Simulator | x86 simulator | `.bin` → plain file |
| Windows Phone | Lumia (Windows 10 Mobile 14393, or a Windows 10 ARM32 VHD you supply) | x86 or ARM32 | `.zip` with a VHD, or `.vhd` |

> **One tap creates a phone.** The IPA embeds `libqemu-system-aarch64.dylib`,
> `libqemu-system-x86_64.dylib`, the `pcbios` ROMs and both UEFI firmware files,
> so it can boot x86 Windows 10 Mobile and 32-bit ARM Windows Phone. Ready
> images download on first use: Compuxter (QuantumOS, 16 MB), ePhone Linux Phone
> 1.0 (Debian 12 + Phosh, 606 MB), the LineageOS 24 VM (1.12 GB) for the Pixel
> tile and as the hidden base disk under the HyperOS 2, One UI 8, OxygenOS 16,
> ColorOS 16, HiOS 15 and XOS 14 GSI presets, OpenHarmony 7.0 (1.06 GB) and the
> Windows 10 Mobile 14393 x86 disk (2.2 GB). The app saves one verified archive
> and links it into the next phone, so only the first Android-family setup
> downloads 1 GB, and a second Windows x86 phone reuses the saved 2.2 GB ZIP.
> The boot menu steps for the GSI presets are still manual and no vendor GSI
> boot in ePhone has been seen. The Compuxter tile runs QuantumOS, the project's
> own free phone system, and downloads its 16 MB image, which CI boots in QEMU
> and taps through app by app. QuantumOS boots its own kernel directly with no
> UEFI firmware; ePhone shows a Compuxter boot screen while it starts. The Linux
> tile's default preset boots Debian 12 + Phosh directly with no UEFI, and a PC
> QEMU test reached the Phosh app grid; its second preset unpacks Ubuntu Touch
> by UBports as plain files. The bundled UEFI firmware loads the guests that
> need it, with no GRUB or disk boot menu. The
> iPhone tile runs the original ARMv6 + Thumb engine compiled into the app and
> does not need the QEMU core. Its platform test does not boot iPhone OS; its
> Kernelcache button loads an Apple kernel image into RAM and starts it. See
> [Original engine](#original-engine) and [QEMU core](#qemu-core).

The deployment target is iOS 15.0. The code uses `NavigationView`,
`ObservableObject`, `@StateObject`, `URLSession`, `FileManager`, Metal and a
small Objective-C bridge, so it builds with Xcode 15/16 and with the Swift 5.9
toolchain used by xtool.

## What works

- Device library with brand badges, boot, RAM editor, clone and delete. Every card has a **RAM** button and a **Change RAM** menu item: the RAM sheet sets guest RAM for that phone (capped by the iPhone headroom) and saves it to `instance.json`. Delete works: the card has a direct trash button, and the menu and long-press Delete items open one confirmation alert after the menu closes, remove the whole folder and show the reason if the folder cannot be removed. Clone uses the same alert.
- One-click creation pipeline with five live steps:
  1. isolated folder under `Documents/ePhones/<UUID>/`
  2. firmware download with percentage, transferred bytes and MB/s
  3. archive extraction (streaming ZIP/DEFLATE, XZ) and virtual disk creation
  4. brand boot files (IPSW restore plan, boot.img kernel + ramdisk, UEFI/VHD,
     or the two disks and UEFI variables of a ready Android VM)
  5. `instance.json` and `isProvisioned = true`
- Manual import of `.ipsw`, `.img`, `.vhd`, `.iso`, `.zip`, `.xz` or `.tar.gz` files. A streaming tar.gz extractor unpacks the OpenHarmony package without holding it in memory.
- Compuxter / QuantumOS 1.0 on the first tile: a real 16 MB image with its own custom kernel, initramfs and a 512 MB root disk with the project's own framebuffer shell (`quantum-shell`), built-in apps (Store, Notes, Calculator, Files, Clock, Gallery, Settings) and a local Store that installs the Orbit and Focus add-ons. It boots its kernel directly with no UEFI or Tianocore firmware, and ePhone shows a Compuxter boot screen until the shell draws Home. Fully offline. CI boots it in QEMU, taps through every built-in app and installs and opens the Store add-ons, with screenshots; an iPhone boot is not yet observed. The published `quantumos-v2` asset is frozen so its pinned SHA-256 does not change.
- Experimental OpenHarmony 7.0 preset on the Huawei Mate tile: downloads the upstream arm64 QEMU phone package from harmony-contrib/ohos-qemu, checks its SHA-256, sets up the kernel, ramdisk and six raw disks with serials, and boots it with the upstream TCG recipe. Upstream warns TCG can be too slow and ePhone is an interpreter; no phone boot is seen yet.
- Experimental HyperOS 2 GSI preset on the Xiaomi tile: one tap downloads the free LineageOS 24 VM (1.07 GB, SHA-256 checked) as the base and a raw 6.1 GB HyperOS 2.0.3.0 (Android 15, ARM64) system image from a community Internet Archive item (unofficial port by beyondgsi; ePhone links to it and does not host it; no open licence). The app checks the archive MD5, converts a sparse image if needed and attaches the GSI as the third disk (vdc). Setup needs about 9.5 GB free. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. With a GSI attached the VM uses up to 8 cores, never more than the iPhone has; RAM comes from the preset's Guest RAM slider (1 to 4 GB), capped by iOS headroom. No HyperOS boot in ePhone has been seen.
- Experimental One UI 8 GSI preset on the Samsung tile: one tap downloads the free LineageOS 24 VM (1.07 GB, SHA-256 checked) as the base and a 4.5 GB One UI 8 (Android 16, ARM64) GSI ZIP from a community Internet Archive copy of the MysticGSI build `Oneui-b6q-16-F741BXXU2CYD7-AB-20250415-MysticGSI.zip` (port from Galaxy Z Flip 6 F741B firmware; ePhone links to it, does not host it, no open licence). The app checks the MD5, unpacks the largest system image and attaches it as the third disk (vdc). Setup needs about 14 GB free. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. No One UI boot in ePhone has been seen.
- Experimental OxygenOS 16 GSI preset on the new OnePlus tile: one tap downloads the free LineageOS 24 VM as the base and the 5.0 GB `Oxygenos-OP595DL1-16-1763388908922-AB-20260104-MysticGSI.zip` from Mystic GSI on SourceForge (SHA-256 `6f346e32…b3210`, port from OnePlus OP595DL1 firmware), unpacks its 9.5 GB `system.img` and attaches it as the third disk. Setup needs about 18 GB free. No OxygenOS boot in ePhone has been seen. SourceForge can show a browser check to scripts; if the in-app download is refused, the Mystic GSI channel has a MysticCloud link.
- Experimental ePhone Linux Phone 1.0 preset on the Linux tile (default): one tap downloads the 606 MB ZIP (SHA-256 `a2ee2569…ed616`) from the `linux-phone-v1` release, unpacks the 6 GB root disk, arm64 kernel and initramfs, creates an 8 GB data disk and boots the kernel directly on QEMU virt with no UEFI and no GRUB. It runs Debian 12 ARM64 with GDM autologin and Phosh (user `ephone`, password `ephone`), a user-mode network card, virtio tablet and keyboard. A PC QEMU test on 20 December 2026 reached the Phosh app grid at 720 × 1440; an iPhone boot has not been seen yet, and the interpreter is slow. A second preset, **PinePhone / Ubuntu Touch (files only, experimental)**, downloads the UBports rootfs (362 MB), device package (30 MB) and keyring, checks all three SHA-256 values and unpacks plain files under `ubuntutouch/`; it does not boot because the PinePhone kernel targets Allwinner A64, not QEMU virt.
- Experimental ColorOS 16 GSI preset on the new OPPO tile: one tap downloads the free LineageOS 24 VM as the base and the 4.5 GB `Coloros-OP64DDL1-16-1769698117230-AB-20260315-MysticGSI.zip` from Mystic GSI on SourceForge (MD5 `4b77c93824bc1200d3ad1c11d60522d6`, contains one 8.3 GB `system.img`), checked and attached as the third disk. Real file downloaded and MD5 matched on this PC. No ColorOS boot seen.
- Experimental HiOS 15 GSI preset on the new Tecno tile: one tap downloads the free LineageOS 24 VM as the base and the 6.7 GB `Hios-TECNO-CM5-15-112074-AB-20261211-NOPSGSI.zip` from the free NOPSGSI project on SourceForge (MD5 `d8b98590b9da7bfb3fa34acd9e1c6995`). The app checks the MD5 and attaches the HiOS image as the third disk. The SourceForge download was too slow for this PC (about 0.4 MB/s), so the file was not downloaded here; no HiOS boot seen.
- Experimental XOS 14 GSI preset on the new Infinix tile: one tap downloads the free LineageOS 24 VM as the base and the 5.4 GB `xos-Infinix-X6882-14-260116V1721-AB-20261129-nopsgsi.zip` from NOPSGSI on SourceForge (MD5 `5e2451501fb0d3b7128f8b13b12bc797`). The app checks the MD5 and attaches the XOS image as the third disk. The SourceForge download was too slow for this PC, so the file was not downloaded here; no XOS boot seen.
- Experimental webOS (LuneOS) files preset on the new Palm tile: one tap downloads the LuneOS PinePhone arm64 wrynose build from December 2026 (`luneos-dev-image-pinephone.rootfs-wrynose-20260924170559.wic.gz`, 1.64 GB, SHA-256 `880cc10b4e402fc35d040c2ab773e279dbd5e34f11ada083bf99a5b89eb10f3e`), checks the SHA-256 and unpacks the disk to a plain file under `webos/`. The x86-64 LuneOS emulator package uses an x86 disk layout that ePhone's x86 path does not boot, so the PinePhone image is used. Real file downloaded and SHA-256 matched on this PC. No webOS boot in ePhone yet.
- Experimental Firefox OS files preset on the new Alcatel One Touch Fire tile: one tap downloads the real Firefox OS 1.3 stock firmware for the Alcatel One Touch Fire (`images-hamachi-20150201-1.3.0.0-stock-venezuela.tar.xz`, 114 MB, MD5 `c53131c02c7b02911ccb58a294e4c744`) from a community Internet Archive copy, checks the MD5 and unpacks plain files (`boot.img`, `recovery.img`, `userdata.img` and more) under `firefoxos/`. Real file downloaded and MD5 matched on this PC. No Firefox OS boot in ePhone yet.
- Experimental BlackBerry 10 files preset on the new BlackBerry tile: one tap downloads BlackBerry's own BlackBerry 10 Device Simulator for Linux (`BlackBerry10Simulator-Installer-BB10_3_1-2576-Linux-201503090030.bin`, 1.16 GB, MD5 `656be03a81498b498aeb759cc95e05d6`) from a community Internet Archive copy, checks the MD5 and keeps it as a plain file under `blackberry/`. No BlackBerry 10 boot in ePhone yet: the simulator is a VMware-style VM, not a QEMU virt image.
- Fire OS, not available yet: the Amazon tile shows Fire OS and offers no LineageOS stand-in. Amazon publishes only block update files; ePhone downloaded the real Fire HD 10 13th gen Fire OS 8 update (1.5 GB) and tried the community repack route, but no Fire OS image boots in ePhone's QEMU virt machine yet.
- Every tile is marked experimental until a boot on a real iPhone is confirmed. Only the Pixel tile keeps LineageOS 24 as a choice; on the Xiaomi, Samsung and OnePlus tiles the same VM is only the hidden base disk under the GSI.
- Experimental Windows 10 Mobile 14393 x86 preset on the Windows Phone tile: downloads a 2.2 GB community Internet Archive ZIP (outside source, not hosted by ePhone), checks its SHA-256, unpacks a 2.9 GB dynamic VHD (10 GB virtual size, grows as Windows writes) and boots it on the x86 core with q35, Core 2 Duo, 2 cores, 1536 MB RAM by default, an IDE disk, std VGA, USB tablet and an e1000 network card. Setup needs about 5.5 GB free; the saved ZIP is reused for the next Windows x86 phone. A PC QEMU test reached the Windows 10 Mobile Start screen at 1024 × 768; the app fits it into the portrait bezel with black bars. An iPhone boot has not been seen yet, and the interpreter will be much slower.
- Original ARMv6 + Thumb engine on the iPhone tile: 128 MB machine, 320 × 480
  framebuffer, UART, VIC, timer, NAND command/FIFO subset, CLCD registers and a
  built-in S5L8900 platform test.
- iPhone OS kernel loader in the same engine: IMG3 unwrap, LZSS decode, fat or
  thin ARM Mach-O segment load into RAM, XNU boot arguments and a minimal
  device tree in low RAM, then a start at the kernel entry with `r0` set. A
  full boot still needs more S5L8900 devices, so the kernel can stop early.
- One saved image cache: after a verified download, the app keeps the archive
  (LineageOS 24, 1.12 GB; the Windows 10 Mobile ZIP, 2.2 GB; or ePhone Linux
  Phone 1.0, 606 MB) in `Documents/FirmwareCache` and hard-links it into the
  next setup. One archive only, so the cache stays at or below about 2.2 GB.
- Image rules sheet: free images, owner downloads and user-supplied files are
  labelled separately. No proprietary image is bundled.
- JIT probe (`csops` CS_DEBUGGED, a W^X executable-memory test and a bundled
  JIT core check) with an automatic JIT / TCG-interpreter core choice. **JIT ON**
  needs a debugger attached and either executable memory writable or a bundled
  JIT core that can ask StikDebug for memory. It also stays on after StikDebug
  detaches while a prepared JIT region is held for the app session. A
  development-signed app that passes the W^X test without a debugger shows
  **JIT OFF**. The JIT panel also reads `get-task-allow` from the installed
  provisioning profile.
- A JIT & Signing panel with plain **JIT ON** / **JIT OFF** status, an **Enable
  JIT in StikDebug** button (`stikdebug://enable-jit` with `universal.js`), a
  loaded-core row, StikDebug steps and a re-check button. The IPA ships a TCG
  interpreter core and a TCG JIT core for ARM64 and x86. With JIT on, ePhone
  tries the JIT core first. The core first tries its own `MAP_JIT` or plain
  executable mapping, which works with Xcode or another debugger on systems
  without TXM. On TXM devices it takes a 128 MiB executable region from
  StikDebug, checks its prepared pages, makes a writable alias with `vm_remap`,
  detaches StikDebug and runs TCG JIT. Later boots in the same app session reuse
  that region. If no mapping can be made, ePhone falls back to the interpreter
  core.
- Guest RAM is configurable for every QEMU phone: pick it in Create ePhone
  (every QEMU preset has a slider, including GSI, OpenHarmony and the Linux
  phone; plain-files presets do not start QEMU and have no RAM slider) and
  change it later from the phone card's **RAM** button (or **Change RAM** in the
  menu and long-press menu). The value is capped by the memory headroom iOS reports for the app,
  minus room for QEMU and the app. The slider, the RAM editor, the QEMU
  arguments and the library card all use the same limits, so a large value
  cannot make iOS stop the app when a phone boots. A lower value leaves more
  memory for iOS.
- **My iPhone** banner in the library: ePhone reads the iPhone model, chip,
  CPU cores and memory, shows how much memory iOS lets ePhone use now, and
  lists the recommended RAM and CPU cores for every preset. **Optimise all
  phones** sets the recommended RAM on every QEMU phone in one tap; plain-files
  phones are skipped. New phones start at the recommended RAM and the RAM sheet
  has a **Use recommended** button. When a preset would take the whole safe
  headroom, the recommendation keeps 512 MB more free for iOS. Guest CPU cores
  are never set higher than the iPhone has. After you install build 52, ePhone
  applies the recommended RAM once to existing QEMU phones and shows a banner
  with the result; **Optimise all phones** stays for later. The **My iPhone**
  sheet has a **Your phones** card with each phone's stored RAM, the RAM QEMU
  really receives at boot and the recommended value.
- Build 56 ships real TCG JIT cores (`libqemu-system-aarch64-jit.dylib` and
  `libqemu-system-x86_64-jit.dylib`) beside the interpreter cores. QEMU's TCG
  code buffer uses a split W^X dual mapping: an executable region (a local
  mapping when a debugger allows it, or a StikDebug region prepared from the
  `universal.js` script on TXM devices), plus a local writable alias. The
  app keeps one 128 MiB region per app session and reuses it for later JIT
  boots. The interpreter core stays the default fallback. JIT speed on a
  physical iPhone has not been measured yet.
- Stability fixes in build 53: a boot now loads the core and builds its arguments
  from the same manifest it validated, so a GSI or profile change always gets
  the right core and disk layout; Boot is blocked with a clear message while an
  old core is still running, and Power off also stops a core left in a failed
  state; a missing GSI or extra disk is reported before QEMU starts; the device
  name is cleaned for QEMU. The Android Home button now sends the real Android
  HOME key (`KEY_HOMEPAGE`), and the Recents button is removed because the stock
  QEMU core has no key code for it. Guest frames are capped at 64 MB and 8192
  pixels in the core, the bridge and the app. All downloader state is locked
  and Cancel is safe from any thread; a failed GSI import keeps the old image; a
  failed clone leaves no folder; Android boot image v3/v4 headers and sparse
  images are validated, free space is checked before conversion and the raw
  file is padded to its declared size; large system images are moved instead of
  copied.
- Stability fixes in build 52: the Android tile no longer crashes (RAM sliders are
  hidden when a limit range has only one value, and brand and preset selection
  updates in one step); a failed download, checksum check or unpack deletes the
  partial file, the temporary archive and the half-created phone folder, and the
  app clears leftover temporary download files at launch; each boot loads a fresh
  signed copy of its QEMU core (3 ARM64 copies, 2 x86 copies per app launch,
  never unloaded) so a relaunch no longer re-initialises a used core; the app
  checks boot files before loading a core, cancels a boot whose screen closed
  and reports a QEMU fatal error as a normal screen state.
- Core Setup: lists the exact core names and folders, imports a `.dylib`,
  tests it with `dlopen` and checks for the framebuffer hook. See
  [QEMU core](#qemu-core).
- Dynamic QEMU loading. No QEMU symbol is linked at build time. The source tree
  does not commit a core; the IPA workflow embeds one.
- Live 60 fps Metal framebuffer, multi-touch injection, hardware keys,
  and a floating HUD with FPS, app RAM and JIT state. Snapshots need an HMP
  hook, which the shipped core does not export.
- Brand bezels: classic iPhone home button, punch-hole Android frames with a
  collapsible navigation bar, and Lumia capacitive Back / Start / Search keys.

## Build

The repository uses [XcodeGen](https://github.com/yonaskolb/XcodeGen), so the
`.xcodeproj` is generated and not committed.

```sh
brew install xcodegen
xcodegen generate
open ePhone.xcodeproj
```

Or from the command line:

```sh
xcodegen generate
xcodebuild -project ePhone.xcodeproj -scheme ePhone \
  -sdk iphoneos -configuration Release build
```

### Test the original engine

The engine is plain C11. Its host tests need no Apple SDK:

```sh
bash scripts/test-engine.sh
```

The script builds and runs the CPU, bus/device and full-engine tests with
AddressSanitizer and UndefinedBehaviorSanitizer. If your host has no sanitizer
runtime, turn them off:

```sh
SANITIZE=0 CC=gcc bash scripts/test-engine.sh
```

### Test the tar.gz extractor

The tar.gz reader is pure C and can be tested on Linux or macOS:

```sh
python3 scripts/test_tar_gz.py
```

The CI test compiles it with zlib and checks a valid archive with a long PAX
path, an unsafe `..` path and a truncated gzip stream.

### GitHub Actions IPA

`.github/workflows/build-ipa.yml` runs on the development branch and on manual
dispatch. A Linux job runs the CPU, bus and engine tests with ASan and UBSan
first. Only then does the macOS job archive the app, ad-hoc sign it with
`get-task-allow`, verify the entitlement, and upload `ePhone-adhoc-ipa`. A developer-signed `.ipa`
cannot be produced without your certificate, so before installing, re-sign the
download with AltStore, SideStore, Sideloadly, Feather, Scarlet or Xcode, or
install it with TrollStore or LiveContainer. Use a **development
certificate**: StikDebug needs the `get-task-allow` entitlement, and
distribution or enterprise certificates do not include it.

## QEMU core

The app loads a core with `dlopen`. No QEMU binary is committed. The IPA
workflow downloads the latest successful `qemu-ios-core` artifact and embeds
the two interpreter cores and the two JIT cores, their spare copies, the
`pcbios/` BIOS, VGA and e1000 ROMs, `edk2-aarch64-code.fd` (64 MB) and
`edk2-arm-code.fd` (64 MB) into `ePhone.app`:

```
libqemu-system-aarch64.dylib         33.5 MB  TCG interpreter (default fallback)
libqemu-system-aarch64-jit.dylib     33.6 MB  TCG JIT (StikDebug allocator)
libqemu-system-x86_64.dylib          28.1 MB  TCG interpreter (x86 fallback)
libqemu-system-x86_64-jit.dylib      28.2 MB  TCG JIT (x86)
```

The IPA also carries `-copy2` and `-copy3` ARM64 copies and `-copy2` x86
copies of both core types. The IPA linked from the docs contains all of these.
**An app-only build cannot boot Linux or Windows Phone.** The iPhone path uses
the original engine compiled into the app and does not load this core. The
in-app **Core Setup** sheet lists the exact names and folders, imports a
`.dylib` from Files and tests it.

This is UTM's QEMU 10.0.12 build, cross-compiled for arm64 iOS 15.0 by
`Core/build-core-ios.sh` with the Husk recipe. The script builds the same
source twice: once with `--enable-tcg-interpreter` for the interpreter core,
and once with the stock TCG backend for the JIT core. The interpreter core
uses the base name (`libqemu-system-aarch64.dylib`) and stays the default
fallback; the JIT core uses the `-jit` name.
A core picked from Files only loads on a device that allows unsigned code (for
example TrollStore); a normal install needs the core inside the signed app
bundle. Add a core built with these hooks to the app target's **Frameworks**
phase, or copy it into the app bundle's `Frameworks` directory:

```
libqemu-system-aarch64-jit.dylib     (used when JIT is active)
libqemu-system-aarch64.dylib         (interpreter, default fallback)
libqemu-system-x86_64-jit.dylib      (x86 Windows preset, JIT active)
libqemu-system-x86_64.dylib          (x86 interpreter fallback)
```

The `arm` QEMU names are legacy. This build has no separate `libqemu-system-arm`
core: the aarch64 core also emulates 32-bit ARM with `-M virt -cpu cortex-a15`,
which is the ARM32 Windows Phone path. The x86 core runs the Windows 10 Mobile
14393 x86 preset with `-M q35 -cpu core2duo`. The iPhone tile does not use these
files: it runs the original ARMv6 + Thumb engine compiled into the app.

The core must export one main entry and the framebuffer hook:

```c
int qemu_main(int argc, const char *argv[]);        /* or */
int ephone_qemu_main(int argc, const char *argv[]);
int ephone_qemu_framebuffer(EPhoneFrame *frame);
```

Optional hooks used when present:

```c
void ephone_qemu_touch(int slot, int down, int x, int y);
void ephone_qemu_key(int linuxKeyCode, int down);
void ephone_qemu_hmp(const char *command);
```

A stock qemu-ios build uses a different loader interface (`qemu_ios_*`) and a
different library name. It will not load unless it is built with these hooks.

See `ePhone/Services/QEMUBridge.h` for the frame layout and the loader order.
Without a core the UI, library, provisioner, file manager and JIT detector still
run; the screen shows a clear "The QEMU core did not load" message instead of a fake
guest. The shipped core has no HMP hook, so snapshots are not available. The
Linux guest gets a QEMU user-mode network card, and the ready LineageOS Android
VM and OpenHarmony preset get one too. QuantumOS stays offline in v1. Audio
is disabled. The core ignores QEMU's placeholder surface ("Display output is
not active."), so the waiting overlay stays until the guest draws.

## Original engine

The iPhone tile opens ePhone's own ARMv6 + Thumb engine, not a finished iPhone
OS. The core is in `Engine/`; it is compiled into the app and needs no QEMU
dylib, JIT, jailbreak or Apple firmware. It has ARM and Thumb-1 interpreters,
128 MB of RAM,
a 320 × 480 RGB565 framebuffer, a UART, a PL192-style VIC, a timer, a NAND
command/FIFO subset, CLCD registers, touch registers and a basic short-descriptor
MMU.

The built-in platform test starts at address zero. It reads the NAND ID and page
zero, runs a Thumb checksum, waits on the timer, takes a VIC software interrupt,
writes `ePhone S5L8900 platform`, `NAND OK`, `Thumb OK`, `Timer OK`, `IRQ OK` and
`Test ROM OK` to UART0, draws four dark bands and an orange tile, then stops. The
app shows the framebuffer and the UART text, and reports `halted` with the
instruction count. It does not pretend this is an iPhone boot.

The **Kernelcache** button on that screen loads a real iPhone OS kernel with the
engine's own C loader (`Engine/src/ep_ios_boot.c`). It accepts an optional IMG3
container, an optional `complzss` stream, a fat Mach-O with one ARM slice and a
32-bit little-endian ARM Mach-O. It checks every size and maps each segment into
the 128 MB RAM window. It writes an XNU `boot_args` copy and a minimal flattened
device tree at the bottom of RAM, then sets the program counter, the stack and
`r0` from the kernel thread state and the handoff. Host tests cover the formats,
the fail-closed paths, the handoff fields and the engine entry.

This is the first stages of a real boot, not a finished iPhone OS boot. The
kernel now gets boot arguments and a minimal device tree, but the engine has no
iBoot or LLB chain, NAND FTL/HFS, interrupt controller, PMU, USB, GPU, AES/SHA,
DMA or VFP model. It does not parse an IPSW container or decrypt an Apple image.
The old iPhone IPSW path still writes `restore-plan.json` and `nand.img` in the
provisioner, but the tile does not call it. No Apple firmware is downloaded or
bundled.

## Compuxter / QuantumOS

Compuxter is the brand of the first tile; QuantumOS is ePhone's own free phone
system. `scripts/build-quantumos.sh` and `.github/workflows/build-quantumos.yml`
build `QuantumOS-1.0-arm64.zip`: its own custom arm64 kernel, its own initramfs
and a 512 MB root disk with the static `quantum-shell`, built-in apps and a
local store. QuantumOS boots its own kernel directly: the app passes `-kernel`
and `-initrd` with no UEFI firmware, keeps `virtio-blk-pci`, and shows a
Compuxter boot screen until the shell draws its first frame. CI boots it in
QEMU TCG, takes screenshots and taps through every built-in app; the
`quantumos-v2` release holds the image and screenshots. QuantumOS v2 has no Linux word in its screens or text. Compuxter phones made before build 52 keep the old image: delete the phone and create Compuxter again. The first tile in
ePhone installs it in one tap. Guest RAM is adjustable from 512 MB to 2 GB but
capped by iPhone memory headroom. No network, audio or iPhone boot yet.
The `quantumos-v2` image replaces every Linux word in the QuantumOS screens and
text. Phones made with build 51 or earlier keep the old image until you delete
them and create Compuxter again.

## Linux and Windows

The Linux tile's default preset is **ePhone Linux Phone 1.0**, a 606 MB ZIP from the `linux-phone-v1` release. One tap downloads it, checks the SHA-256, unpacks the 6 GB Debian 12 ARM64 + Phosh root disk, the arm64 `Image` and `initrd.img`, and creates an 8 GB data disk. ePhone boots the kernel directly on QEMU `virt` with no UEFI and no GRUB: `-kernel Image -initrd initrd.img`, `root=/dev/vda rw console=ttyAMA0 console=tty0`, `virtio-blk-pci` disks with serials `ephone-root` and `ephone-data`, 2 cores, 2 GB RAM by default (adjustable from 1 to 4 GB, capped by iPhone headroom) and a 720 × 1440 display. GDM logs in as `ephone` (password `ephone`) and starts Phosh with Squeekboard. A PC QEMU (TCG) test on 20 December 2026 reached the Phosh app grid in about 200 seconds; an iPhone boot has not been seen yet. The second preset, **PinePhone / Ubuntu Touch (files only)**, downloads the UBports rootfs, device package and keyring, checks their SHA-256 values and unpacks them under `ubuntutouch/` as plain files. It is experimental and does not boot: the PinePhone kernel targets Allwinner A64, not QEMU `virt`, so ePhone starts no QEMU machine for it.

Windows Phone has two experimental paths. The first is a one-tap x86 preset for
Windows 10 Mobile build 14393. The app downloads a 2.2 GB community Internet
Archive ZIP (an outside source; ePhone does not host it), checks its SHA-256,
unpacks the 2.9 GB VHD and runs it on `libqemu-system-x86_64.dylib` with q35,
Core 2 Duo, 2 cores, 1536 MB RAM by default, an IDE disk, std VGA, USB tablet,
an e1000 network card and the bundled `pcbios` ROMs. A PC QEMU test reached the
Windows 10 Mobile Start screen at 1024 × 768; the app fits the frame into the
portrait bezel with black bars, without stretching it. An iPhone boot has not
been seen yet, and without JIT the interpreter will be much slower than a PC. The file is
Microsoft's emulator disk from a community archive, so Microsoft's licence
applies. The VHD is dynamic: the 2.9 GB file has a 10 GB virtual size and grows
as Windows writes.

The second path uses the aarch64 core in 32-bit ARM mode. ePhone bundles the
ARM32 UEFI firmware and sets `virt,highmem=false` with VGA and USB input. Import
a prepared Windows 10 ARM32 VHD. On a PC, the BetaWiki build 15035 guide and the
BetaArchive QEMU thread need Linaro 32-bit ARM UEFI, an ARM32 virtio-blk driver
and a TrustZone-forced QEMU build. The stock ePhone core is not patched for
TrustZone. No Lumia image is verified, and this path is not device-tested.
Microsoft's Windows Phone 8.1 image is older, but a PC test stopped at the
loading spinner. Windows Phone 7 uses an XDE ROM, not a QEMU disk.

A 2.2 GB archive needs about 5.5 GB free so the ZIP and the unpacked VHD can
coexist. The ZIP stays in the one-file cache and is reused for the next Windows
x86 phone. The VHD is not resized by the storage slider; keep free space for
its growth as Windows writes.

## JIT and StikDebug

ePhone shows **JIT ON** or **JIT OFF** in the library and in the emulator. Tap
the badge to open **JIT & Signing**. The panel reports:

- whether a debugger is attached (`CS_DEBUGGED`);
- whether executable memory is available (the W^X test);
- whether a JIT core is in this build and whether JIT memory is ready for this
  app session;
- whether `get-task-allow` is present in the installed provisioning profile;
- the profile name, team and expiry date;
- the loaded core and whether it is a JIT build or an interpreter build.

**JIT ON** means a debugger is attached (`CS_DEBUGGED`) and either executable
memory is writable or the bundled JIT core can ask StikDebug for memory. It also
stays on after StikDebug detaches while ePhone holds a prepared JIT region for
the app session. JIT can come from StikDebug or Xcode, not from a switch in the
app. A development-signed app often passes the W^X test without a debugger; the
badge then stays **JIT OFF**, and the panel shows the debugger and W^X rows
separately.

With JIT on, ePhone loads the JIT core first. The core first tries a local
`MAP_JIT` or plain mapping of its own; this works with Xcode or another debugger
on devices without TXM and never sends a trap to a debugger that does not expect
one. If that fails (for example on TXM), on the first JIT boot the core calls
StikDebug's breakpoint allocator (`brk #0xf00d`, `x16 = 1`) through the
`universal.js` script. StikDebug maps a 128 MiB executable region and prepares
every 16 KiB page. The core checks every page, makes a writable alias with
`vm_remap`, runs a short self-test, and sends `x16 = 0` so StikDebug detaches.
TCG then writes translated code through the writable alias and runs it through
the executable alias, with multi-threaded TCG (`tcg,thread=multi,tb-size=128`).
ePhone keeps that region for the app session and passes it to each later JIT
core copy, so later boots reuse it without StikDebug. If no region can be
obtained, the app loads the interpreter core instead and says so in the log.
JIT speed on a physical iPhone has not been measured yet.

The app declares `get-task-allow` in `project.yml`, and the CI build ad-hoc
signs the app with it. The entitlement only reaches the device when your
signing tool keeps it. AltStore, SideStore, Sideloadly, Feather and Scarlet (with
your own development certificate) and Xcode sign with a development certificate
and keep it; distribution and enterprise certificates do not.

To enable JIT with [StikDebug](https://github.com/StikDebug/StikDebug):

1. Install ePhone with AltStore, SideStore, Sideloadly, Feather, Scarlet or
   Xcode and a development certificate. Open **JIT & Signing** and confirm
   `get-task-allow` shows **Present**.
2. Install StikDebug and its pairing file, and turn on LocalDevVPN.
3. Tap **Enable JIT in StikDebug** in the JIT panel. It opens
   `stikdebug://enable-jit` with ePhone's bundle ID, process ID and
   `script-name=universal.js`. StikDebug shows a request to confirm. If that
   does not work, open StikDebug, long-press ePhone, assign the `universal.js`
   script and attach. StikDebug does not assign `universal.js` to ePhone by
   default.
4. Keep StikDebug open, return to ePhone, tap **Check again** and boot a phone.
   StikDebug detaches as soon as it has prepared the JIT region. Later boots in
   the same app session reuse that region. After a full app restart, enable JIT
   again.

StikDebug needs iOS 17.4 or later. On an older iOS version, use Xcode or another
debugger to attach, or build and install your own JIT core. JIT only speeds up
a QEMU core; it cannot boot a machine when no core is installed.

Snapshots use the HMP `savevm` / `loadvm` commands, so the core must provide the
monitor hook. Audio uses `-audiodev none` because iOS has no CoreAudio backend
for QEMU; the argument is present so a build with a backend can replace it.

## Documentation

The docs are in `docs/` and publish to GitHub Pages with
`.github/workflows/pages.yml`: <https://ephone-ios.github.io/ePhone/>. The current app version is 2.2.6, build 56. The IPA in `docs/download/` and its SHA-256 are replaced by the CI
artifact after each build. Preview locally with
`python3 -m http.server 8123 --directory docs`. Rebuild the search index and
check links with `python3 scripts/docs-tool.py index` and `python3
scripts/docs-tool.py check`.

## Firmware

Firmware is not bundled. The catalogue in `PhoneBrandModel.swift` marks every
image with one of four rules: **Free image** (the project or the owner hosts
it), **Owner download** (the app opens the owner's server or page and does not
mirror it), **Outside source** (the app downloads from a community archive and
does not mirror it), or **Bring your own** (a Windows VHD you are licensed to
use). The create sheet and the **Image rules** sheet show the rule. A second sheet,
**Real systems**, covers One UI, HyperOS, Fire OS, HarmonyOS, OpenHarmony and
Windows Phone. It opens the source page for each and gives the status: a
one-tap preset, a PC installer, a device-only package, a GSI or no image. See
`docs/images.html`.

One free LineageOS 24 image serves the Pixel tile and the hidden base disk of
the GSI presets. It is a third-party build from the jqssun/android-lineage-qemu
project, and the app links to its GitHub release. After the first verified
download the app keeps the archive in `Documents/FirmwareCache` and hard-links it
into the next phone folder, so only one 1 GB download is needed. The cache keeps
one archive (LineageOS 1.12 GB, the Windows 10 Mobile ZIP 2.2 GB or the
ePhone Linux Phone 1.0 ZIP 606 MB); a new image replaces it. Only the Pixel tile ships the LineageOS 24 VM as its guest. The
Xiaomi, Samsung, OnePlus, OPPO, Tecno and Infinix tiles use the same free VM only
as the hidden base disk under their own GSI preset (HyperOS 2, One UI 8,
OxygenOS 16, ColorOS 16, HiOS 15, XOS 14). The Huawei
tile shows OpenHarmony 7.0, the Linux tile defaults to ePhone Linux Phone 1.0
(Debian 12 + Phosh) and also offers Ubuntu Touch (UBports) as plain files,
Amazon shows Fire OS as not available yet, and every tile is experimental.
The vendor entries that used to point at dead or misleading pages are removed.
Microsoft's Windows 10 Mobile 14393 emulator disk is x86, so it uses the x86
core and a one-tap preset that downloads a community Internet Archive ZIP.
The Xiaomi tile's HyperOS preset downloads a community Internet Archive raw
HyperOS 2 GSI copy and attaches it to the free LineageOS VM as the third disk;
ePhone does not host it, no open licence is granted, and the boot menu steps
are still manual.
ePhone does not host the file and Microsoft's licence applies. The preset is
experimental: the PC QEMU test reached the Start screen, but no iPhone boot has
been seen yet. Lumia firmware is device-only. The Windows Phone tile still
accepts a 32-bit ARM VHD from you.

OpenHarmony is the free, open-source base of HarmonyOS. The Huawei Mate tile
has a second preset, **Mate / OpenHarmony 7.0 (QEMU phone)**, which downloads the
1.06 GB upstream arm64 package from the harmony-contrib/ohos-qemu release,
verifies its SHA-256 and unpacks it with a streaming tar.gz extractor. The
installer adopts the package's five images plus userdata and writes a manifest
for its own kernel, ramdisk and six serial-labelled disks. QEMU starts it with
the upstream kernel command line, a virtio user-mode network card and PCI
tablet and keyboard. The upstream project warns that TCG can be too slow for a
reliable standard-system boot, and without JIT ePhone's core is an interpreter;
no phone boot is claimed yet. The app uses up to 4 cores, never more than the iPhone has, and sizes RAM from the iPhone's
memory headroom: up to 4 GB, never more than iOS reports, and the Guest RAM slider sets it from 1 to 4 GB. The same RAM value can be changed later from the phone card. The archive expands
to several gigabytes.

XZ archives are decompressed in memory and limited to 1.5 GB compressed. ZIP
extraction streams to disk and supports ZIP64. TAR.GZ extraction streams to
disk too, checks tar header checksums, rejects unsafe paths and checks free
space before each file.

Android-family phones accept a raw ARM64 GSI in the phone menu (**Add System
Image (GSI)**). QEMU attaches it as the third disk (`vdc`). In the LineageOS boot
menu, set SELinux to **Permissive** and choose **Boot GSI from /dev/block/vdc**.
With a GSI attached the VM uses up to 8 cores, never more than the iPhone has; RAM comes from the phone's Guest RAM
setting (1 to 4 GB), capped by the memory headroom iOS reports for the app, and
can be changed from the phone card. The phone menu has buttons that open the HyperOS 3 GSI page and the One UI GSI
page, and **Add System Image from URL** downloads a GSI from a direct `.img`,
`.img.xz` or `.zip` link. The file stays on the device. No vendor image is
hosted.

Apple IPSWs and vendor firmware are subject to their owners' licences. Use them
only where you have the right to do so. A file being online does not give the
project the right to redistribute it.

## Project layout

```
ePhone/
  App/                     app entry point
  Models/                  brand model, instance, manifest, library store
  Services/                QEMU bridge, engine, provisioner, extractors, disks
  Views/                   library, create sheet, bezels, display, HUD
  Utilities/               paths, metrics, colours
  Assets.xcassets          app icon and accent colour
Engine/                    original ARMv6 core, test ROM and host tests
Core/                      QEMU build recipe, adapter and firmware extractor
QuantumOS/                 QuantumOS shell, init, build plan and roadmap (16 MB image built by CI)
docs/                      static documentation site and IPA download
scripts/docs-tool.py       docs search index and link/hash checks
project.yml                XcodeGen spec
.github/workflows/         core, IPA and Pages builds
```

## Limits

- The app target does not link an emulator binary or firmware at build time.
  The release IPA in `docs/download/` embeds the interpreter and JIT QEMU cores
  for ARM64 and x86, their spare copies, the `pcbios` ROMs and the UEFI
  firmware. A local build without them can create a phone but cannot boot it.
- Compuxter (QuantumOS) is tested in QEMU with app taps. The Linux phone reached
  the Phosh app grid in a PC QEMU test; network setup inside the image is not
  verified until it is rebuilt, and no iPhone boot has been seen. The Windows 10 Mobile 14393
  x86 path reached the Start screen in a PC QEMU test, but no iPhone boot has
  been seen. The ARM32 Windows Phone path is built but not device-tested. An
  iPhone boot of any guest is not observed yet. The iPhone tile opens the original ARMv6 + Thumb platform test; it does not
boot iPhone OS, and the normal IPSW provisioner cannot make a bootable iPhone.
No Windows image ships: the x86 preset links to a community archive copy of
Microsoft's Windows 10 Mobile 14393 disk, and the ARM32 path needs a prepared
32-bit ARM Windows VHD from you.
The Pixel tile downloads one ready LineageOS 24 VM. The GSI presets use the same
VM as a hidden base disk and attach their own system image as a third disk; no
vendor GSI boot is recorded yet. The Huawei Mate tile also offers the experimental OpenHarmony
7.0 preset. It is one-tap download and setup, but no phone boot has been seen;
upstream warns TCG is slow, and without JIT ePhone uses a slower interpreter. A raw
ARM64 GSI can be attached as the third disk of any
Android-family VM: a third-party HyperOS 3 GSI has a QEMU boot report, and no
One UI QEMU boot is documented. An iPhone app cannot host the signed One UI,
HyperOS, HarmonyOS or Fire OS system itself.
- The current engine has no audio and no HMP snapshots. Linux, the
  Android-family VM and the OpenHarmony preset get a QEMU user-mode network
  card; QuantumOS v1 stays offline. The app has no host on-screen keyboard;
  ePhone Linux Phone 1.0 (Phosh) and Ubuntu Touch include their own on-screen keyboards, and QuantumOS Notes has its own on-screen keyboard.
- JIT needs a debugger attach (StikDebug, Xcode or a sideload tool that lifts
  W^X). With StikDebug, use the **Enable JIT in StikDebug** button so the
  `universal.js` script is loaded. Without JIT the app uses the TCG interpreter
  core, which is much slower. JIT also needs a development signature with
  `get-task-allow`. JIT speed on a physical iPhone has not been measured yet.
  - The original engine is an ARMv6 + Thumb interpreter with an S5L8900 platform
  test, not an iPhone OS emulator. It needs no JIT and no special entitlement.
  The old qemu-ios brand path only prepares restore files and is not bootable;
  the iPhone tile opens the platform test instead. No Apple firmware is used.
- Always-on background emulation is not supported by iOS; the engine stops when
  the emulator view closes.
