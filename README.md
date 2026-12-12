# ePhone

ePhone is a SwiftUI iPhone app that creates and boots virtual smartphones inside
realistic hardware bezels. It supports eight platforms. Build 17 includes a
QEMU core, a ready Debian 12 + Phosh Linux phone image and an iPhone 3G engine.
The iPhone tile opens the engine. Windows Phone uses the same QEMU core in
32-bit ARM mode and can boot a prepared Windows 10 ARM32 VHD:

| Brand | Platform | Guest architecture | Firmware |
| --- | --- | --- | --- |
| iPhone | iPhone OS / Classic iOS | ARMv6 (built-in engine) | `.ipsw` |
| Android | Pixel / LineageOS | ARM64 | `.img` |
| Linux | Debian 12 + Phosh | ARM64 | `.img` + kernel / initramfs |
| Xiaomi | HyperOS | ARM64 | `.img` |
| Samsung | One UI | ARM64 | `.img` |
| Huawei | HarmonyOS / OpenHarmony | ARM64 | `.img` |
| Amazon | Fire OS | ARM64 | `.bin` |
| Windows Phone | Lumia | ARM32 | `.vhd` |

> **One tap creates a phone.** The IPA embeds `libqemu-system-aarch64.dylib` and
> both UEFI firmware files, so it can boot 32-bit ARM Windows Phone. The ready
> Debian 12 + Phosh phone image downloads on first use. The bundled UEFI
> firmware loads Debian's EFI-stub kernel, with no GRUB or disk boot menu. The iPhone OS path uses the engine compiled
> into the app and does not need the QEMU core. An app-only build can open
> iPhone OS, but Linux still stops with "The QEMU core did not load". See
> [QEMU core](#qemu-core).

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
mkdir -p S5LBox/Generated
python3 S5LBox/tools/gen_a64_static.py S5LBox/Generated/a64_static_handlers.S
xcodegen generate
xcodebuild -project ePhone.xcodeproj -scheme ePhone \
  -sdk iphoneos -configuration Release build
```

### GitHub Actions IPA

`.github/workflows/build-ipa.yml` runs on every push to `main` and on manual
dispatch. It archives the app, ad-hoc signs it with `get-task-allow`, verifies
the entitlement, and uploads `ePhone-adhoc-ipa`. A developer-signed `.ipa`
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
build cannot boot Linux or Windows Phone.** The iPhone OS path uses the engine
compiled into the app. The in-app **Core Setup** sheet
lists the exact names and folders, imports a `.dylib` from Files and tests it.

This is UTM's QEMU 10.0.12 fork, cross-compiled for arm64 iOS 15.0 by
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
core: the aarch64 core also emulates 32-bit ARM with `-M virt -cpu cortex-a15`,
which is the Windows Phone path. iPhone OS does not use these files: it runs on
the built-in engine compiled into the app.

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

The iPhone setup writes `restore-plan.json` and a blank `nand.img`. That is a
record of the IPSW contents, not a bootable restore. A real IPSW restore is
still required before an iPhone can start.

For iPhone OS 3.1.3, ePhone includes a free MIT-licensed iPhone 3G engine based
on [S5LBox](https://github.com/j0shua-SYSON/S5LBox), with no jailbreak. The
engine is compiled into the app and uses ePhone's screens; open **Create ePhone**
and tap the **iPhone** tile or the **iPhone OS 3.1.3** card. It downloads Apple's
iPhone 3G firmware (about 239 MB), checks its SHA-256 and boots it. It is
experimental and slow, and this merged build is not yet device-tested. The normal
IPSW path still only prepares restore files; the tile routes to the engine
instead.

The Linux phone is Debian 12 ARM64 with Phosh. `scripts/build-linux-phone.sh`
builds the image reproducibly. The app downloads the ZIP, keeps the kernel and
initramfs, and boots `system.img` as `/dev/vda` with 2 GB of RAM and 8 GB of
data. GDM logs in the `ephone` user and starts Phosh.

Windows Phone uses the same QEMU core in 32-bit ARM mode. ePhone bundles the
ARM32 UEFI firmware and sets `virt,highmem=false` with VGA and USB input. The app
does not ship a Windows image: import a prepared Windows 10 ARM32 VHD. No Lumia
image is verified, and this path is not device-tested.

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

Snapshots use the HMP `savevm` / `loadvm` commands, so the fork must provide the
monitor hook. Audio uses `-audiodev none` because iOS has no CoreAudio backend
for QEMU; the argument is present so a fork with a backend can replace it.

## Documentation

The docs are in `docs/` and publish to GitHub Pages with
`.github/workflows/pages.yml`: <https://runcontainer-7.github.io/ePhone/>. The current IPA is `docs/download/ePhone-1.1.1-adhoc.ipa`, with its SHA-256 beside
it. Build 17 is the current file. Preview locally with `python3 -m http.server 8123 --directory docs`. Rebuild
the search index and check links with `python3 scripts/docs-tool.py index` and
`python3 scripts/docs-tool.py check`.

## Firmware

Firmware is not bundled. The catalogue in `PhoneBrandModel.swift` contains the
official download pages and two verified direct files (iPhone OS 3.1.3 and an
AOSP ARM64 GSI). Vendor pages that do not expose a direct file are marked
**SOURCE PAGE** in the create sheet: paste a direct `.zip`, `.xz`, `.img` or
`.vhd` link in **Custom URL**, or use **Manual Import**.

XZ archives are decompressed in memory and limited to 1.5 GB compressed. ZIP
extraction streams to disk and supports ZIP64.

Apple IPSWs and vendor firmware are subject to their owners' licences. Use them
only where you have the right to do so.

## Project layout

```
ePhone/
  App/                     app entry point
  Models/                  brand model, instance, manifest, library store
  Services/                QEMU bridge, engine, provisioner, extractors, disks
  Views/                   library, create sheet, bezels, display, HUD
  Utilities/               paths, metrics, colours
  Assets.xcassets          app icon and accent colour
Core/                      QEMU build recipe, adapter and firmware extractor
docs/                      static documentation site and IPA download
scripts/docs-tool.py       docs search index and link/hash checks
project.yml                XcodeGen spec
.github/workflows/         core, IPA and Pages builds
```

## Limits

- The source tree does not commit an emulator binary or firmware. The IPA from
  the workflow embeds both. A build without them can create a phone but cannot
  boot it.
- The Linux phone is tested in QEMU; the iPhone OS engine and Windows Phone are
  built but not device-tested. The iPhone tile opens the built-in engine; the
  normal IPSW provisioner cannot make a bootable iPhone. Windows Phone needs a
  prepared Windows 10 ARM32 VHD; no Windows image ships. Android-family guests
  need a matching boot image.
- The current engine has no network device, no audio and no HMP snapshots. The
  app has no host on-screen keyboard; Phosh has its own on-screen keyboard.
- JIT needs a debugger attach (StikDebug, Xcode or a sideload tool that lifts
  W^X). Without it the app must use the TCG interpreter core. JIT also needs a
  development signature with `get-task-allow`.
- The iPhone OS path is a pure interpreter based on S5LBox. It needs no JIT and
  no special entitlement, and it runs Apple's iPhone OS 3.1.3 firmware in the app
  sandbox. The old qemu-ios brand path only prepares restore files and is not
  bootable; the iPhone tile opens the engine instead.
- Always-on background emulation is not supported by iOS; the engine stops when
  the emulator view closes.
