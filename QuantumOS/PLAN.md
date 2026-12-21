# QuantumOS plan

QuantumOS is the ePhone project's own smartphone system. It is a real operating
system image with a real GUI, built-in apps and an app store. It has its own
tile in ePhone and installs in one tap. It is not a theme and not a
mock-up. This file describes the full phone and the build plan.

**Current state (v1.0, built):** `QuantumOS-1.0-arm64.zip` (16,168,932 bytes,
SHA-256 `5dda82be805852107d4fdf52cb6f1957f7917290c949f538f6a1b133e3c34b21`) is
on the `quantumos-v2` release, built by `scripts/build-quantumos.sh` and
`.github/workflows/build-quantumos.yml`. It is a Debian arm64 6.1
(`6.1.0-50-arm64`) kernel with an EFI stub, a BusyBox initramfs and a 512 MB ext4 root
disk with BusyBox, `/sbin/quantum-init` and the static shell `quantum-shell`.
The shell draws straight to `/dev/fb0` (32 bpp, no LVGL or other toolkit) and
reads evdev touch and keys. Built-in apps: Home, Store, Notes, Calculator,
Files, Clock, Gallery and Settings; the local Store installs the bundled Orbit
and Focus add-ons. The tile is in ePhone and installs in one tap (480 × 1040,
2 cores, 512–2048 MB RAM, offline with no NIC). CI boots it in QEMU TCG,
taps through every built-in app with screenshots, and installs and opens the
Orbit and Focus add-ons from Store. The published v1 asset is frozen against
rebuilds so its pinned SHA-256 always matches. An iPhone boot is not yet
observed. The sections below keep the original design and roadmap; where they
differ from v1.0 (toolkit, screen size, store signing, network and assistant),
v1.0 is the built state and the rest is planned.

## Free software freedoms

QuantumOS is free software. Free software gives four freedoms: run it for any
purpose, study the source, change it, and share copies.
It also means no lock-in:

- **Licence.** Our kernel-independent code (init, shell, apps, store, SDK) is
  released under GPL-3.0-or-later. The SDK headers and sample apps are under
  MIT so other people can build apps with them. Third-party parts keep their
  own free licences: the kernel is GPL-2.0, BusyBox is GPL-2.0, LVGL is MIT. All
  source and build scripts are public. Any change we make to GPL code is
  published under the same licence.
- **No locked bootloader.** The image runs in the ePhone virtual phone. The
  user can unpack it, change it or build it again. There is no activation,
  account, serial number or signature that ties the OS to one phone.
- **No tracking.** No telemetry, no ads, no analytics and no first-run login.
  Network access is off unless the user turns it on or grants an app the
  network permission.
- **Reproducible builds.** CI builds the image from tagged source, publishes
  its SHA-256 and a software bill of materials. The source commit is in
  `/etc/quantumos-release`.
- **The store is open too.** The store client and the package format are free
  software. A user can add other signed repositories or sideload a `.qapp`
  file without asking ePhone. Free apps, and only free apps, are in the
  default repository.
- **Name and look.** QuantumOS is an original name, logo, shell and set of
  icons. It does not copy another phone's UI, trade dress or trademarks.

## Does it have to use this kernel?

No. ePhone boots whatever image the manifest points at, so QuantumOS can be
fully our own: boot code, kernel, shell and apps. Nothing in ePhone requires
this kernel.

The cost is drivers. A different kernel needs its own code for QEMU devices:
display (virtio-gpu), touch (virtio-tablet), the disk (virtio block), network
(later), interrupts, timers and memory management. That is the slow part, and
it is not needed to prove the phone.

**v1 takes the short road:** our own init, shell, apps, store and look run on a
small arm64 kernel that already has the virtio drivers. The user sees and
uses QuantumOS code; no Debian, Phosh, systemd, X11, Wayland or login prompt is
exposed. If we write our own kernel later (M8), the shell and apps stay,
because they need only a small platform layer: draw, read input, read/write
files, get time, start a process and talk over a local socket.

## What "real smartphone" means here

QuantumOS is a real phone system in a virtual machine. It has its own GUI,
apps, settings, files, store and update path. Some hardware is not in the
ePhone virtual phone, so the plan does not pretend it exists:

| Real phone part | QuantumOS in ePhone |
| --- | --- |
| Display and multi-touch | Real: virtio-gpu and virtio-tablet, 720 × 1280 baseline |
| Storage and user data | Real: system disk plus a persistent data disk at `/home` |
| CPU, RAM and processes | Real: ARM64 guest with real processes and memory protection |
| GUI, apps and app store | Real: our own compositor, built-in apps and Quantum Store |
| Network and browser | Real in v2 with a virtio network card and a sandboxed browser |
| Calls and SMS | No cellular modem in the VM. Messages and voice calls over the network (SIP/Matrix account) are planned in M6. They are not cellular calling. |
| Camera, Bluetooth, NFC, GPS, sensors | Not in the virtual phone. Apps that need them show a clear "not available" state. |
| Battery, cellular signal | No fake signal bars or fake battery. The status bar shows only real state: time, network, storage and notifications. |
| Audio | ePhone's core has no audio backend today. Sound is planned for when a backend exists; v1 apps are silent and say so. |

This is honest and still a full phone experience: a home screen, apps, files,
settings, installing apps from a store, and updates that keep data.

## v1 target (smallest real phone)

| Item | Target |
| --- | --- |
| Download | 20 to 40 MB ZIP; add about 6 to 10 MB if a small store catalogue is included |
| RAM | 512 MB default, adjustable 512 to 2048 MB |
| Cores | 2 |
| Display | 720 × 1280, 32-bit colour; scales to 480 × 854 and 1080 × 2340 |
| Root filesystem | raw ext4, 64 MB with a built-in kernel (96 to 128 MB with Debian modules) |
| Data disk | qcow2, 2 to 8 GB, mounted at `/home` |
| Boot on the interpreter | home screen in under 60 s in the PC test; may be slower on a phone |
| Store | installed by default; one free signed repository plus local `.qapp` install |
| Network and audio | none in v1; virtio-net in v2 |

## Design pillars

1. **Phone first.** Every main action is reachable with one thumb and at most
   two taps. Buttons are at least 44 points tall. The system starts at the
   lock screen and home screen, never at a terminal.
2. **Light and quiet.** No heavy animation, no blur, no 3D. Flat shapes, text
   and a few icons. 2D only. This keeps it usable on an interpreter core.
3. **Small and self-contained.** One C shell binary holds the compositor and
   the built-in apps. One bundled font. No web engine in v1.
4. **Free and private.** Free licence, open source, no telemetry, offline by
   default, permission prompts that mean something.
5. **One tap from ePhone.** One tile, one download, one verified image, one
   boot. A system update replaces the system and keeps `/home`.

## GUI

The built v1.0 shell is `quantum-shell`, written in C in one file. It draws
directly to the framebuffer (`/dev/fb0`) and reads touch and hardware keys
from evdev; no LVGL or other toolkit is used. The original LVGL/DRM design is
kept below for later versions.
Every screen uses the same 8-point grid, rounded cards, one accent colour and
a true 1-bit-friendly palette so it stays readable on RGB565 if needed.

### Screens

1. **Lock screen.** Large clock, date, a short list of notifications and a
   swipe-up handle. No fake carrier name. An optional 4-digit PIN can be added
   after v1; v1 has no lock because there is no radio or cellular identity.
2. **Home screen.** 4 × 5 app grid, a four-app dock, page dots and a search
   pill. Pages slide horizontally with touch. The dock holds Store, Files,
   Notes and Settings in v1.
3. **Status bar.** Time, a notification dot, network state (when v2 adds
   networking), storage-full warning and the current app's title. No fake
   cellular or battery icons.
4. **Notification shade and quick settings.** Swipe down from the top: clock,
   notifications, Clear all, and four switches: Wi-Fi (v2), theme (light or
   dark), rotation lock and Do Not Disturb. A brightness slider.
5. **Recents.** Swipe up and hold, or press Recents: a vertical stack of app
   cards with app icon, title and a Close all button. Tap a card to resume;
   swipe a card up to close the app.
6. **Navigation.** Edge swipe from the left or right is Back. Swipe up from the
   bottom is Home. Swipe up and hold is Recents. The ePhone bezel Back, Home and
   Recents keys send the same actions, so every phone body works.
7. **App switcher and launch animation.** A simple 120 ms slide between Home
   and an app; no blur or 3D.
8. **First-run welcome.** Three short cards: welcome, light/dark choice and which
   built-in apps are installed. No account.

### Look

- Two themes, **Daylight** (light) and **Midnight** (dark); system default is
  Midnight to match the ePhone shell. Each app uses the same colour tokens:
  surface, card, text, muted text, accent, danger, success.
- One icon family: 24 × 24 line glyphs drawn in code or small vector paths, so
  no icon font is needed. App icons are flat rounded squares with a glyph.
- One bundled font (Inter or Noto Sans Latin, OFL) with Latin glyphs. More
  scripts come later as optional font packs.
- Motion is limited to slides and fades under 150 ms and can be turned off in
  Settings. Text scales from 100% to 130% in Settings.
- Touch targets are at least 44 × 44 points, with a 48-point bottom bar for
  gestures. Landscape is allowed only in Gallery, Files preview and Browser
  (later).

## Built-in apps

Built-in apps are part of the system image and share the same SDK and look as
store apps. Each one is also a small example for app developers. The target is
about 12 built-in apps at M4.

| App | What it does | Milestone |
| --- | --- | --- |
| **Phone / Calls** | Shows a clear no-cellular message in v1. In M6 it places and answers calls over a SIP account when network is on, with Contacts and a call log. Never fakes a modem. | M1 stub, M6 real over SIP |
| **Messages** | Offline notes-to-self in v1 are not SMS. In M6 it sends and receives messages over Matrix/SMS gateway configured by the user, with threads and delivery state. | M6 (v1 shows setup message) |
| **Contacts** | Create, edit, search and delete contacts stored as vCard files in `/home/Contacts`. | M4 |
| **Clock** | World clock, alarm list (silent until audio exists), timer with a visible countdown and stopwatch. Alerts with a notification in v1. | M2 |
| **Calculator** | Basic arithmetic, percent, parentheses and a short history; a small unit converter (length, mass, temperature). | M2 |
| **Notes** | Create, edit, pin and delete notes as plain text files in `/home/Notes`, with a simple list, search and an on-screen keyboard. | M2 |
| **Calendar** | Month view, day view and simple events saved in `/home/Calendar`; a notification when an event starts. | M4 |
| **Files** | Browse `/home` and read-only system folders; copy, move, rename, delete, create folder, open a text or image preview; storage use view. | M4 |
| **Gallery** | View PNG, JPEG and PPM images from `/home/Pictures` and bundled samples in a grid, with zoom and swipe. No camera in the VM. | M4 |
| **Music** | Plays OGG and WAV from `/home/Music` when an audio backend is available. Hidden or disabled with a clear note until then. | M5+ (after audio) |
| **Settings** | Theme, text size, clock format, gestures, storage, apps and permissions, store repositories, updates, About QuantumOS, restart and power off. | M2, grows each milestone |
| **Quantum Store** | Browse, search, install, update and remove `.qapp` apps from signed repositories; manage permissions and sideload a local file. | M3 |
| **Browser** | A small sandboxed browser with tabs, back/forward, a URL bar and history built on a lightweight free HTML engine; loads pages slowly under the interpreter and says so. | M5, after network |

No Google services, no Play Store, no preinstalled third-party trackers.

## Quantum Store (the app store)

Quantum Store is how a QuantumOS phone gets new apps without a computer. It is
a normal built-in app with a system permission to install packages.

### Package format: `.qapp`

A `.qapp` file is a ZIP with a fixed layout:

```
manifest.json        app id, name, version, min OS version, permissions, icons
app                  ARM64 ELF executable
resources/           icons and bundled files
signature.ed25519    detached signature of manifest.json + app + resources hashes
```

`manifest.json` example:

```json
{
  "id": "dev.quantum.calculator",
  "name": "Calculator",
  "version": "1.0.0",
  "min_system": "1.0",
  "entry": "app",
  "permissions": [],
  "description": "A simple calculator.",
  "icon": "resources/icon.png"
}
```

Rules:

- App ids are reverse-DNS style and unique. The package name is
  `<id>-<version>.qapp`.
- Every package is signed with an Ed25519 key. The store checks the signature,
  the SHA-256 of every file, the app id/version and the minimum system version
  before it installs anything.
- The first repository key is built into the image. A repository is a signed
  `index.json` with a list of apps, versions, download URLs, sizes, hashes and
  icons. The default repository lives on the ePhone GitHub Pages site under
  `/quantumos/store/`; it has no tracking and no account.
- A user can add another repository by pasting its signed index URL. Adding a
  repository shows its key fingerprint and asks for confirmation.
- **Sideload:** a `.qapp` file from Files or a direct link can be installed
  after the same signature check. Unknown keys show a clear warning and need a
  developer-mode switch in Settings.

### Store app

- Home lists categories (All, Tools, Games, Reading, Utilities, Developer),
  a featured list of free apps and a search field.
- App page shows icon, name, developer, version, size, description, a list of
  permissions in plain words, and Install / Update / Open / Remove buttons.
- Installed apps list shows size, version, permissions and a Remove button.
  Removing deletes the app's data only after a confirmation.
- Downloads show progress and can be cancelled. A failed or modified download
  is deleted and never installed.
- Updates check the repository index and update one app or all apps. User data
  stays.
- No payments, ads or ratings in v1. The default repository has only free
  software with source links.
- Offline: the store opens and shows installed apps; downloads wait until a
  network is on.

### Permissions and safety

Each third-party app runs in its own process under its own user id. It
gets its own storage folder under `/home/Apps/<id>` and no access to other
apps' data unless the user grants a permission:

| Permission | What it allows |
| --- | --- |
| `notifications` | Post notifications |
| `files.read` / `files.write` | Read or change shared folders in `/home` |
| `network` | Open network sockets (v2) |
| `assistant` | Register actions the optional assistant can call |
| `background` | Keep running after another app opens (rarely granted) |

The system shows a permission dialog with plain words when an app first asks,
and Settings shows a per-app toggle. Denied permissions return a normal error
to the app; nothing crashes. The shell never grants root. The store app may
only install, update and remove packages.

## App SDK and developer tools

- **Language:** C11 first, against `libquantum` headers. C++ is allowed by
  linking a C shim. Rust and Python bindings can come later.
- **`libquantum` API:** app lifecycle (`init`, `ui`, `pause`, `resume`,
  `shutdown`), LVGL widget set and theme tokens, surface size and safe areas,
  touch and key events, timers, files in the app folder, preferences,
  notifications, permission checks, network (v2), and intent registration for
  the assistant.
- **Template:** `quantum-app new myapp` creates a folder with `main.c`,
  `manifest.json`, an icon and a Makefile. `make` builds a `.qapp` with a test
  key; release builds use the developer's key.
- **Host testing:** apps build and run on a desktop PC with a small SDL or X11
  backend using the same API. CI compiles every sample app and checks its
  package manifest and signature.
- **Documentation:** a developer guide in `QuantumOS/docs/`; a `quantum`
  command-line tool on a PC makes keys, builds `.qapp` files and signs a
  repository index.
- **Sample store apps:** Notes Plus (tabs and searching), Unit Converter,
  Stopwatch, Colour Picker, a small 2048 game and a live theme preview. These
  prove the store and the SDK and are written under MIT.

The store client also ships with a "Developer mode" switch in Settings that
allows ADB-like local install through a file pick from ePhone's Files app.
There is no hidden backdoor.

## Virtual assistant (later)

The user said the assistant will be sorted out later. The plan is to make room
for it now without shipping a fake assistant:

1. **Intent bus in v1 core.** `quantum-intentd` is a small service in the
   shell process that lets apps register named actions with typed arguments and
   a plain-language description, for example `notes.create` (text),
   `clock.set_timer` (seconds), `settings.set_theme` (light or dark),
   `app.open` (app id), `contacts.find` (query). Core apps register their
   intents from M2 onward.
2. **Assistant slot in M7.** An optional Assistant app and service call the
   intent bus. It can be off, on-device or connected to a provider the user
   chooses. No microphone is required in v1; text input works. Voice needs a
   microphone permission, which the ePhone core does not expose yet.
3. **Privacy rules.** Off by default. The user sees exactly which intent will
   be called before a sensitive action runs (send message, delete files,
   change settings). No background listening, no always-on wake word.
4. **No fake assistant.** Until an assistant build exists, Settings shows
   "Assistant: not installed" and no app pretends to answer.

The intent registry and permission prompt are real work in M2/M3; the
assistant itself is deliberately last.

## System architecture

```
+---------------------------------------------------------------+
| QuantumOS apps (built-in + store)                             |
|  home  phone  messages  contacts  notes  files  store ...     |
+-----------------------------+---------------------------------+
| libquantum SDK   |  quantum-intentd (later assistant bus)     |
+-----------------------------+---------------------------------+
| quantum-shell: compositor, surfaces, input, notifications,     |
| theme, launcher, permission prompts, app lifecycle             |
+-----------------------------+---------------------------------+
| quantum-store (package verify, install, update, repo index)    |
| quantum-init  (mount, start shell, restart, clean power off)   |
+-----------------------------+---------------------------------+
| arm64 kernel (virtio-gpu, virtio-tablet, virtio-blk, ext4,    |
| evdev, net) + initramfs                                        |
+---------------------------------------------------------------+
```

- **Processes.** Built-in apps run as modules inside the shell at first, for
  size and speed. The SDK is designed as a separate-process client from the
  start; store apps always run as separate processes with their own user ids
  and shared-memory surfaces. Moving built-ins out is optional and does not
  change the API.
- **Data layout.** `/home/Notes`, `/home/Pictures`, `/home/Music`,
  `/home/Documents`, `/home/Downloads`, `/home/Contacts`, `/home/Calendar`,
  `/home/Apps/<app-id>`, `/home/.config/quantum`. `/home` is the qcow2 data
  disk and survives system updates.
- **Settings and state.** Plain text or JSON files in `/home/.config/quantum`;
  no binary registry. Apps use the same format for their own preferences.
- **Clock and power.** Time comes from the kernel and QEMU RTC, not a fake
  carrier clock. Power off asks `quantum-init` to sync the data disk, stop
  apps and call `poweroff`.
- **Logs.** The kernel console goes to `serial.log` as today. QuantumOS
  writes its own log to `/home/.config/quantum/log.txt`, capped at 1 MB, with
  no passwords.

## Boot chain and image layout

1. ePhone starts the QuantumOS kernel `Image` directly with `-kernel Image
   -initrd initrd.img`, with no UEFI or other firmware (the old `bios` field in
   a manifest is ignored). ePhone draws a Compuxter boot screen until the shell
   draws its first frame.
2. The initramfs loads the storage, display and input drivers, mounts the root
   disk (`/dev/vda`, `virtio-blk-pci`) and switches to `/sbin/quantum-init`.
3. `quantum-init` mounts `/proc`, `/sys`, `/dev` and `/tmp`, sets hostname
   `quantum`, starts `quantum-shell` with a respawn limit of 3 in 60 seconds,
   and handles restart and power off.
4. `quantum-shell` starts the compositor, the intent bus, the store service and
   the built-in apps, then shows the lock screen, then Home.

| File in `quantum-os-1.0.zip` | Role |
| --- | --- |
| `Image` | arm64 kernel with virtio, DRM framebuffer, evdev and ext4 built in; booted directly, no UEFI |
| `initrd.img` | small initramfs that loads the drivers and mounts the root disk |
| `system.img` | raw ext4 root disk (64 MB release target) with `/init`, `/usr/bin/quantum-shell`, `/usr/lib/quantum-store`, `/usr/share/quantum` |
| `VERSION` | plain text `1.0` plus build date |

ePhone's plain-file installer path (`installLinux`) already copies the kernel,
initramfs and disk, creates the qcow2 data disk and writes the manifest. For
kernel + initrd images it now boots directly on QEMU virt with no UEFI firmware
and no GRUB (the same path the other kernel presets use). The tile needs
a catalogue entry and a brand row, not a new installer.

## ePhone tile and one-tap install

- Add `PhoneBrand.quantum` with display name "QuantumOS". ARM64, 720 × 1280,
  default 512 MB RAM, 4 GB data disk, its own accent (`7C5CFF`), original
  glyph and a plain dark body. `PhoneBrand` is switched exhaustively in several
  files, so this step touches `PhoneBrandModel.swift` (all brand properties),
  `BrandTheme.swift`, `DeviceBezelView.swift`, `CreatePhoneSheetView.swift`
  (tile and defaults), `FirmwareInstaller.swift` (`install`: route `.quantum`
  to `installLinux`) and `HomeLibraryView.swift` (card). Budget one day for
  these edits and a build.
- Add a catalogue entry `quantumos-arm64`: title "QuantumOS 1.0", download URL
  on the ePhone GitHub release `quantumos-v1`, SHA-256, about 32 MB,
  availability `.freeHosted`.
- The one-tap flow is the existing pipeline: download or use a saved copy ->
  verify SHA-256 -> extract -> install kernel, initramfs and disk -> write the
  manifest -> library card. Opening the phone boots it.
- Add a QuantumOS docs page, brand matrix row and README section. Say plainly
  that it is an ePhone project and that no phone boot has been seen until one
  is recorded.

## Store hosting and updates

- **Default repository.** `docs/quantumos/store/index.json` on the ePhone
  GitHub Pages site, plus `.qapp` files on the `quantumos-store` GitHub
  release. Index, packages and their hashes are signed with the QuantumOS
  store key. The private key lives offline; CI only has the public key.
  Mirrors are allowed and the user can add them.
- **System updates.** A signed `quantum-update.json` lists the new system
  version, `system.img` hash, kernel hash and compatible data version. The
  Settings app checks it when network is available, downloads to
  `/home/Downloads/Updates`, verifies every hash and replaces the system disk
  on the next restart. It keeps the previous `system.img` as `system.prev`
  for one-step rollback and never touches `/home`. In v1 updates can also be
  applied from ePhone by installing the new ZIP.
- **Data migration.** Each system image has a data schema version. A small
  migration script in the image upgrades `/home/.config/quantum` before the
  shell starts; a backup copy stays for rollback.

## Build and test pipeline

New workflow `.github/workflows/build-quantumos.yml` on `ubuntu-latest`:

1. Install the `aarch64` cross compiler, `e2fsprogs`, `qemu-system-arm`, `busybox-static`,
   `openssl` and `python3`; fetch LVGL at a pinned tag, verify its archive hash.
2. Build `quantum-init`, `quantum-shell` (with built-in apps, store client and
   intent bus) and `libquantum` clients for aarch64. Build host tests for
   Calculator, Notes storage, store signature checks and the intent registry
   with gcc and run them.
3. Build the root tree `/init`, `/usr/bin/quantum-shell`, `/usr/bin/quantum-store`,
   `/usr/lib`, `/usr/share/quantum` (icons, font, default config, sample
   `.qapp` packages) and `/home` mount point.
4. Build `initrd.img`: a small BusyBox init that finds the root disk by serial,
   mounts it and switches to `/init`.
5. Create `system.img` with `mke2fs -t ext4 -d rootfs` at 64 MB (or the smallest
   size that fits), and set its label `quantum-root`.
6. Kernel: for the M1 proof, use Debian bookworm's arm64 kernel package and its
   initramfs package (pinned URL and SHA-256). For the release image, install
   the `aarch64` cross compiler, `flex`, `bison`, `libssl-dev` and `bc`, fetch a
   pinned 6.x arm64 source, enable the built-in drivers in `.config`
   with `scripts/config` (`virtio_pci`, `virtio_blk`, `virtio_gpu`,
   `DRM_FBDEV_EMULATION` or `simpledrm`, `evdev`, `virtio_input`, `ext4`), and
   build `Image`.
7. QEMU smoke test, TCG only: `qemu-system-aarch64 -M virt -cpu cortex-a57
   -m 512 -smp 2 -display none`, serial to a file, direct kernel boot (`-kernel`
   and `-initrd`, no UEFI firmware). Add `-qmp unix:qmp.sock,server=on,wait=off`. The
   job passes only if the serial log shows `QUANTUMOS_READY` and
   `QUANTUMOS_UI_OK` within 180 s. Then send `qmp_capabilities` and
   `screendump` on the QMP socket to save `screen.ppm` as a screenshot
   artifact for review.
8. Store test: build the six sample `.qapp` packages, sign the test index,
   install one into a test root, verify a tampered package is rejected, and
   check that an update keeps a test file in `/home`.
9. Zip the image, print SHA-256, upload the artifact. A release job attaches
   `quantum-os-1.0.zip` and `SHA256.txt` to the GitHub Release and publishes
   the signed store index.

Host tests run on every change; QEMU smoke tests run on every image change.
No test claims a physical iPhone boot; that needs a device report.

## Milestones

- **M0 Plan and name (done).** This document. v1.0 now exists; see Current state above.
- **M1 Boot skeleton.** Kernel, initramfs and `quantum-init` print
  `QUANTUMOS_READY` in CI, mount `/home`, and a solid test colour reaches the
  framebuffer with `QUANTUMOS_UI_OK`. QMP screenshot artifact.
- **M2 Shell and core apps.** LVGL lock screen, Home grid, status bar, quick
  settings, recents, touch gestures, Settings, Clock, Calculator, Notes with
  on-screen keyboard. Release ZIP `quantum-os-1.0.zip` with SHA-256.
- **M3 App store foundation.** `.qapp` format and verifier, `libquantum` SDK
  client, store service and Quantum Store UI, signed test repository, six
  sample apps, permission dialogs. Host signature and install tests pass.
- **M4 Full built-in set and ePhone tile.** Contacts, Calendar, Files,
  Gallery; add `quantum` brand, catalogue entry, plain-file install path, docs page
  and live site. First one-tap install. A phone boot must be reported before
  the docs say it boots. Store repository goes live on Pages.
- **M5 Network and updates.** virtio-net, Wi-Fi/status UI, Browser with a free
  engine, signed system updates with rollback and data migration, Music if an
  audio backend exists.
- **M6 Communications.** SIP calling and Matrix/SMS-gateway messaging over a
  user account, Contacts and call/message logs. Clearly not cellular.
- **M7 Assistant API.** Intent bus used by core apps, Assistant permission and
  settings slot, optional assistant app (text first, voice only if a
  microphone is available). Assistant remains off by default.
- **M8 (optional, later).** Replace the arm64 kernel with our own QuantumOS
  kernel and boot it with `-kernel`; keep the shell, apps, store and SDK.

## Planned repository layout

```
QuantumOS/
  PLAN.md                 this file
  LICENSE                 GPL-3.0-or-later for our code
  init/                   quantum-init
  shell/                  quantum-shell, compositor, built-in apps, theme, icons
  store/                  quantum-store client, package verifier, repo tools
  sdk/                    libquantum headers, MIT license, docs, templates
  apps/                   sample store apps (MIT)
  image/                  initramfs, rootfs overlay, build scripts, QEMU smoke test
  store-repo/             default index template and release script
  tests/                  host tests and fixtures
.github/workflows/build-quantumos.yml
```

## Risks and rules

- The ePhone core is an interpreter. Keep the UI light: 2D shapes and text, no
  high frame rate animation. 30 fps is not a goal; a responsive home screen at
  5 to 15 fps under the interpreter is acceptable.
- No claim before a boot is seen. The CI marker and screenshot prove only the
  PC QEMU test. Docs must not say "boots on iPhone" until a person reports it.
- The image must stay small. Every megabyte in the download is data removed
  from a phone. Built-in assets are vector or tiny PNG; the store repository is
  not inside the image.
- Store security is real: no unsigned install in normal mode, no silent
  permission grant, no background self-update of store apps, no root for apps.
  Signatures are verified before extraction writes anything executable.
- Licensing: our code is GPL-3.0-or-later, SDK and samples are MIT, LVGL is
  MIT; the kernel and BusyBox are GPL-2.0. Publish their source, config and notices.
  No proprietary fonts, icons, code or vendor images.
- Keep all sources public. Release builds come from tagged commits only.
- Do not copy another phone's UI, name or trademarks.
