# ePhone

ePhone is a SwiftUI iPhone app that creates and boots virtual smartphones inside
realistic hardware bezels. It supports eight platforms. The source tree includes
a QEMU core, a ready Debian 12 + Phosh Linux phone image, the MIT-licensed
S5LBox iPhone 3G engine and ePhone's own ARMv6 + Thumb engine. The iPhone tile
opens S5LBox for iPhone OS 3.1.3. Windows Phone uses the same QEMU core in
32-bit ARM mode and can boot a prepared Windows 10 ARM32 VHD:

| Brand | Platform | Guest architecture | Firmware |
| --- | --- | --- | --- |
| iPhone 3G | iPhone OS 3.1.3 (7E18) | ARMv6 (S5LBox) | `.ipsw` |
| Android | Pixel / LineageOS | ARM64 | `.img` |
| Linux | Debian 12 + Phosh | ARM64 | `.img` + kernel / initramfs |
| Xiaomi | HyperOS | ARM64 | `.img` |
| Samsung | One UI | ARM64 | `.img` |
| Huawei | HarmonyOS / OpenHarmony | ARM64 | `.img` |
| Amazon | Fire OS | ARM64 | `.bin` |
| Windows Phone | Lumia | ARM32 | `.vhd` |

> **One tap creates a phone.** The IPA embeds `libqemu-system-aarch64.dylib`, both
> UEFI firmware files and the S5LBox iPhone 3G engine. The ready Debian 12 +
> Phosh phone image downloads on first use. The iPhone tile opens S5LBox, which
> downloads or imports iPhone OS 3.1.3 and boots it. Apple firmware is not in the
> IPA. The original ARMv6 + Thumb engine remains on its own test card. See
> [iPhone OS](#iphone-os), [Original engine](#original-engine) and [QEMU core](#qemu-core).

The deployment target is iOS 15.0. The code uses `NavigationView`,
`ObservableObject`, `@StateObject`, `URLSession`, `FileManager`, Metal and a
small Objective-C bridge, so it builds with Xcode 15/16 and with the Swift 5.9
toolchain used by xtool.

## What works

- Device library with brand badges, boot, clone and delete.
- One-click creation pipeline with five live steps:
  1. isolated folder under `Documents/ePhones/<UUID>/`
  2. firmware download with percentage, transferred bytes and MB/s
  3. archive extraction (streaming ZIP/DEFLATE, XZ) and virtual disk creation
  4. brand boot files (IPSW restore plan, boot.img kernel + ramdisk, UEFI/VHD)
  5. `instance.json` and `isProvisioned = true`
- Manual import of `.ipsw`, `.img`, `.vhd`, `.iso`, `.zip` or `.xz` files.
- S5LBox iPhone 3G engine on the iPhone tile: iPhone OS 3.1.3, ARMv6 machine,
  display, touch, audio and firmware download/import. MIT licensed; needs the
  iPhone1,2 3.1.3 IPSW and several GB of storage. Apple firmware is not bundled.
- Original ARMv6 + Thumb engine on a separate card: 128 MB machine, 320 × 480
  framebuffer, UART, VIC, timer, NAND command/FIFO subset, CLCD registers and a
  built-in S5L8900 platform test. It is not the iPhone OS path.
- Image rules sheet: free images, owner downloads and user-supplied files are
  labelled separately. No proprietary image is bundled.
- JIT probe (`csops` CS_DEBUGGED plus a W^X executable-memory test) with an
  automatic JIT / TCG-interpreter core choice. **JIT READY** means the W^X test
  passed; a debugger alone still shows JIT OFF. The JIT panel also reads
  `get-task-allow` from the installed provisioning profile.
- A JIT & Signing panel with plain **JIT READY** / **JIT OFF** status, StikDebug
  steps and a re-check button.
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
mkdir -p S5LBox/Generated
python3 S5LBox/tools/gen_a64_static.py S5LBox/Generated/a64_static_handlers.S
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

### GitHub Actions IPA

`.github/workflows/build-ipa.yml` runs on the development branch and on manual
dispatch. A Linux job runs the CPU, bus and engine tests with ASan and UBSan
first. Only then does the macOS job archive the app, ad-hoc sign it with
`get-task-allow`, verify the entitlement, and upload `ePhone-adhoc-ipa`. A developer-signed `.ipa`
cannot be produced without your certificate, so re-sign the download with
AltStore, SideStore, Sideloadly or Xcode before installing. Use a **development
certificate**: StikDebug needs the `get-task-allow` entitlement, and
distribution or enterprise certificates do not include it.

## QEMU core

The app loads a core with `dlopen`. No QEMU binary is committed. The IPA
workflow downloads the latest successful `qemu-ios-core` artifact and embeds
`libqemu-system-aarch64.dylib` (33.5 MB, TCG interpreter),
`edk2-aarch64-code.fd` (64 MB) and `edk2-arm-code.fd` (64 MB) into
`ePhone.app`. The IPA linked from the docs contains all three. **An app-only
build cannot boot Linux or Windows Phone.** The iPhone path uses S5LBox, which
is compiled into the app and does not load this QEMU core. The in-app **Core
Setup** sheet
lists the exact names and folders, imports a `.dylib` from Files and tests it.

This is UTM's QEMU 10.0.12 build, cross-compiled for arm64 iOS 15.0 by
`Core/build-core-ios.sh` with the Husk recipe. It uses the shared fallback name
(`libqemu-system-aarch64.dylib`) because it is an interpreter build, not a JIT
build.
A core picked from Files only loads on a device that allows unsigned code (for
example TrollStore); a normal install needs the core inside the signed app
bundle. Add a core built with these hooks to the app target's **Frameworks**
phase, or copy it into the app bundle's `Frameworks` directory:

```
libqemu-system-aarch64-jit.dylib     (used when JIT is active)
libqemu-system-aarch64-interp.dylib  (used without JIT)
libqemu-system-arm-jit.dylib
libqemu-system-arm-interp.dylib
```

The `arm` QEMU names are legacy. This build has no separate `libqemu-system-arm`
core: the aarch64 core also emulates 32-bit ARM with `-M virt,highmem=false -cpu
cortex-a15`, which is the Windows Phone path. The iPhone tile does not use these
files: it runs S5LBox, compiled into the app.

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
guest. The shipped core has no HMP hook, so snapshots are not available, and the
engine adds no network device and no audio backend.

## iPhone OS

The iPhone tile opens S5LBox, an MIT-licensed iPhone 3G emulator vendored in
`S5LBox/`. It boots iPhone OS 3.1.3 (7E18) from an iPhone1,2 IPSW. The S5LBox
screen can download the firmware or import an IPSW from Files. The first boot
needs several GB of free space. S5LBox enters XNU with patches; it does not run
the stock SecureROM or iBoot chain. Its source and MIT notice are kept with the
vendored tree. Apple firmware is never downloaded into the repository or the
IPA; the app fetches it only when the user asks.

## Original engine

ePhone's own ARMv6 + Thumb engine is on the separate **ePhone Engine** card, not
the iPhone tile. The core is in `Engine/`; it is compiled into the app and needs
no QEMU dylib, JIT, jailbreak or Apple firmware. It has ARM and Thumb-1
interpreters, 128 MB of RAM, a 320 × 480 RGB565 framebuffer, a UART, a
PL192-style VIC, a timer, a NAND command/FIFO subset, CLCD registers, touch
registers and a basic short-descriptor MMU.

The built-in platform test starts at address zero. It reads the NAND ID and page
zero, runs a Thumb checksum, waits on the timer, takes a VIC software interrupt,
writes `ePhone S5L8900 platform`, `NAND OK`, `Thumb OK`, `Timer OK`, `IRQ OK` and
`Test ROM OK` to UART0, draws four dark bands and an orange tile, then stops. The
app shows the framebuffer and the UART text, and reports `halted` with the
instruction count. It does not pretend this is an iPhone boot.

This card is not an iPhone OS boot. The engine has no iBoot, LLB, Apple kernel,
NAND FTL/HFS, SPI, I2C/PMU, USB, GPU, AES/SHA or DMA model. It does not parse an
IPSW or decrypt an Apple image. The old iPhone IPSW path still writes
`restore-plan.json` and `nand.img` in the provisioner, but the iPhone tile opens
S5LBox instead. No Apple firmware is downloaded or bundled.

## Linux and Windows

The Linux phone is Debian 12 ARM64 with Phosh. `scripts/build-linux-phone.sh`
builds the image reproducibly. The app downloads the ZIP, keeps the kernel and
initramfs, and boots `system.img` as `/dev/vda` with 2 GB of RAM and 8 GB of
data. GDM logs in the `ephone` user and starts Phosh.

Windows Phone uses the same QEMU core in 32-bit ARM mode. ePhone bundles the
ARM32 UEFI firmware and sets `virt,highmem=false` with VGA and USB input. It
prefers a supplied `QEMU_EFI.fd`/`QEMU_EFI_1512.fd` from the import ZIP and
falls back to the bundled AAVMF32 firmware. The app does not ship a Windows
image: build a prepared Windows 10 ARM32 15035 VHD with the
[QEMU 15035 pack](https://archive.org/details/qemu-15035-pack), then import it.
No Lumia image is verified, and this path is not device-tested.

## JIT and StikDebug

ePhone shows **JIT READY** or **JIT OFF** in the library and in the emulator. Tap
the badge to open **JIT & Signing**. The panel reports:

- whether a debugger is attached (`CS_DEBUGGED`);
- whether executable memory is available (the W^X test);
- whether `get-task-allow` is present in the installed provisioning profile;
- the profile name, team and expiry date;
- whether a QEMU core is loaded.

**JIT READY** means executable memory is open. It can come from LiveContainer or
StikDebug, not from a switch in the app, and the shipped interpreter core does
not use it. A debugger can be attached while JIT is still off; the panel shows
the debugger and W^X rows separately.

The app declares `get-task-allow` in `project.yml`, and the CI build ad-hoc
signs the app with it. The entitlement only reaches the device when your
signing tool keeps it. AltStore, SideStore and Sideloadly sign with a
development certificate and keep it; distribution certificates do not.

To enable JIT with [StikDebug](https://github.com/StikDebug/StikDebug):

1. Install ePhone with AltStore, SideStore or Sideloadly and a development
   certificate. Open **JIT & Signing** and confirm `get-task-allow` shows
   **Present**.
2. Install StikDebug and its pairing file, and turn on LocalDevVPN.
3. In StikDebug, choose ePhone and attach the debugger. Keep StikDebug running.
4. Return to ePhone and tap **Check again**. The badge turns to
   **JIT READY**.

StikDebug needs iOS 17.4 or later. On an older iOS version, use Xcode or another
debugger to attach. JIT only speeds up a QEMU core; it cannot boot a machine
when no core is installed.

Snapshots use the HMP `savevm` / `loadvm` commands, so the core must provide the
monitor hook. Audio uses `-audiodev none` because iOS has no CoreAudio backend
for QEMU; the argument is present so a build with a backend can replace it.

## Documentation

The docs are in `docs/` and publish to GitHub Pages with
`.github/workflows/pages.yml`: <https://runcontainer-7.github.io/ePhone/>. The
current app version is 1.4.0, build 21. The IPA in `docs/download/` and its
SHA-256 are replaced by the build-21 artifact after CI. Preview locally with
`python3 -m http.server 8123 --directory docs`. Rebuild the search index and
check links with `python3 scripts/docs-tool.py index` and `python3
scripts/docs-tool.py check`.

## Firmware

Firmware is not bundled. The catalogue in `PhoneBrandModel.swift` marks every
image with one of three rules: **Free image** (the project or the owner hosts
it), **Owner download** (the app opens the owner's server or page and does not
mirror it), or **Bring your own** (a Windows VHD you are licensed to use). The
create sheet and the **Image rules** sheet show the rule. See `docs/images.html`.

XZ archives are decompressed in memory and limited to 1.5 GB compressed. ZIP
extraction streams to disk and supports ZIP64.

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
S5LBox/                    vendored MIT iPhone 3G engine and its licence
Engine/                    original ARMv6 core, test ROM and host tests
Core/                      QEMU build recipe, adapter and firmware extractor
docs/                      static documentation site and IPA download
scripts/docs-tool.py       docs search index and link/hash checks
project.yml                XcodeGen spec
.github/workflows/         core, IPA and Pages builds
```

## Limits

- The app target does not link an emulator binary or firmware at build time.
  The release IPA in `docs/download/` embeds both. A local build without them
  can create a phone but cannot boot it.
- The Linux phone is tested in QEMU; Windows Phone is built but not
  device-tested. The iPhone tile opens S5LBox for iPhone OS 3.1.3 and needs the
  iPhone1,2 IPSW; the integration is new and not yet device-tested. The original
  ARMv6 platform test is a separate card. Windows Phone needs a prepared Windows
  10 ARM32 VHD; no Windows image ships. Android-family guests need a matching
  boot image.
- The current engine has no network device, no audio and no HMP snapshots. The
  app has no host on-screen keyboard; Phosh has its own on-screen keyboard.
- JIT needs a debugger attach (StikDebug, Xcode or a sideload tool that lifts
  W^X). Without it the app must use the TCG interpreter core. JIT also needs a
  development signature with `get-task-allow`.
  - The original engine is an ARMv6 + Thumb interpreter with an S5L8900 platform
  test, not an iPhone OS emulator. It needs no JIT and no special entitlement.
  The old qemu-ios brand path only prepares restore files and is not bootable;
  the iPhone tile opens S5LBox instead. S5LBox uses Apple firmware that the user
  downloads or imports; it is not in the IPA.
- Always-on background emulation is not supported by iOS; the engine stops when
  the emulator view closes.
