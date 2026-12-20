//
//  RealSystemSources.swift
//  ePhone
//
//  Where the real system of each brand lives, and what a phone virtual
//  machine can do with it. Links point at the page that publishes it.
//  Checked on 19 December 2026.
//

import Foundation

/// What a real system source provides.
enum RealSystemStatus: String {
    /// A PC installer for a Microsoft emulator. It is x86 and not a QEMU
    /// image.
    case pcInstaller
    /// Signed or built for one device model. It cannot start in a virtual
    /// machine.
    case deviceOnly
    /// A raw ARM64 system image that can be attached as the third disk of the
    /// LineageOS VM. Boot support depends on the image.
    case gsi
    /// A free QEMU image with a one-tap preset in Create ePhone. It may be
    /// very slow on the interpreter and needs a device boot report.
    case qemuPreset
    /// The source publishes no system image at all.
    case noImage
    /// A guide for running the system on a PC, not a ready preset.
    case pcGuide

    var label: String {
        switch self {
        case .pcInstaller: return "PC installer"
        case .deviceOnly: return "Device only"
        case .gsi: return "GSI image"
        case .qemuPreset: return "One-tap preset"
        case .noImage: return "No image"
        case .pcGuide: return "PC guide"
        }
    }

    var colorHex: String {
        switch self {
        case .pcInstaller: return "00A4EF"
        case .deviceOnly: return "FFA53D"
        case .gsi: return "4C8DFF"
        case .qemuPreset: return "3DDC84"
        case .noImage: return "8A94A6"
        case .pcGuide: return "FFA53D"
        }
    }
}

/// One real system image and the page its owner publishes it on.
struct RealSystemSource: Identifiable {
    let id: String
    let brand: PhoneBrand
    /// Name of the system, for example "One UI".
    let system: String
    /// Name of the page, for example "SamMobile firmware archive".
    let sourceName: String
    let urlString: String
    let license: String
    let status: RealSystemStatus
    let detail: String

    var url: URL? {
        URL(string: urlString)
    }
}

/// Short honest summary for one brand.
struct RealSystemBrandNote: Identifiable {
    let brand: PhoneBrand
    let headline: String
    let note: String

    var id: String { brand.rawValue }
}

enum RealSystemsCatalog {
    /// Vendor GSI source pages opened by the buttons in the app.
    static let hyperOSGSIPage = "https://t.me/mysticgsi/3778"
    static let oneUIGSIPage = "https://sourceforge.net/projects/mystic-gsi-updates/files/OneUI/"
    static let hyperOSQEMUProof = "https://github.com/SamuraiArtem/android-lineage-emulator"
    static let hyperOSArchivePage = "https://archive.org/details/hyperos-unicorn-15-os-2.0.3.0.-vlecnxm-ab-20261113-beyond-gsi"
    static let oneUIArchivePage = "https://archive.org/details/oneui-b-6q-16-f-741-bxxu-2-cyd-7-ab-20250415-mystic-gsi"
    static let oxygenOSGSIPage = "https://sourceforge.net/projects/mystic-gsi-updates/files/Oxygen/"
    static let fireOSRepackPage = "https://github.com/worthdoingbadly/fireos-android-emulator-repack"
    static let ubuntuTouchPinePage = "https://system-image.ubports.com/16.04/arm64/mainline/devel/pinephone/index.json"
    static let windowsPhoneGuide = "https://betawiki.net/wiki/Guide:Windows_10_build_15035_Installation_on_QEMU"
    static let windowsPhoneThread = "https://www.betaarchive.com/forum/viewtopic.php?t=40522"

    /// The brands this sheet covers, with the selected brand first.
    static func orderedBrands(selected: PhoneBrand) -> [PhoneBrand] {
        let covered: [PhoneBrand] = [.samsung, .xiaomi, .huawei, .amazon, .oneplus, .oppo, .tecno, .infinix, .palm, .alcatel, .blackberry, .linux, .windowsPhone]
        guard covered.contains(selected) else { return covered }
        return [selected] + covered.filter { $0 != selected }
    }

    static func notes(for brand: PhoneBrand) -> RealSystemBrandNote? {
        brandNotes.first { $0.brand == brand }
    }

    static func sources(for brand: PhoneBrand) -> [RealSystemSource] {
        sources.filter { $0.brand == brand }
    }

    static let brandNotes: [RealSystemBrandNote] = [
        RealSystemBrandNote(
            brand: .samsung,
            headline: "One UI 8 has an experimental one-tap GSI preset.",
            note: "Samsung ships One UI only for Galaxy phones. The Samsung tile no longer offers LineageOS. Its one preset downloads the free LineageOS 24 VM as the base disk and a 4.5 GB One UI 8 GSI (an unofficial Mystic GSI port from Galaxy Z Flip 6 F741B firmware, from a community Internet Archive copy), checks the MD5 and attaches it as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the image, no licence is granted, and no One UI boot in ePhone has been seen. Another report says a One UI 9 GSI stops on the boot animation."
        ),
        RealSystemBrandNote(
            brand: .xiaomi,
            headline: "HyperOS exists only on Xiaomi hardware. A one-tap GSI preset is experimental.",
            note: "Xiaomi ships HyperOS as a fastboot package for one model. The Redmi tile has a one-tap HyperOS preset: it downloads the free LineageOS 24 VM as the base and a 6.1 GB raw HyperOS 2 GSI (an unofficial port by beyondgsi, from a community Internet Archive item), checks the copies and attaches the GSI as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the GSI, no licence is granted, and no HyperOS boot in ePhone has been seen. A third-party HyperOS 3 GSI has a QEMU boot report from the SamuraiArtem project (2026); the preset uses a different copy."
        ),
        RealSystemBrandNote(
            brand: .huawei,
            headline: "HarmonyOS has no public image. OpenHarmony does.",
            note: "OpenHarmony is the free base of HarmonyOS. The Huawei tile no longer offers LineageOS. Its only preset is the experimental, unproven OpenHarmony 7.0 one-tap QEMU phone package: it downloads the upstream arm64 archive, checks the SHA-256 and sets up its own kernel, ramdisk and six disks. Upstream warns TCG can be too slow for a reliable boot, and ePhone uses an interpreter. No phone boot has been seen yet. Real HarmonyOS is proprietary and device-only."
        ),
        RealSystemBrandNote(
            brand: .amazon,
            headline: "Fire OS, not available yet.",
            note: "Amazon publishes Fire OS only as block update files for Fire tablets, not as a disk image. The Fire tile offers no LineageOS and no stand-in. A Fire OS preset is not available yet: ePhone has downloaded Amazon's Fire HD 10 firmware and tried the community repack route (worthdoingbadly/fireos-android-emulator-repack), but no Fire OS image boots in ePhone's QEMU virt machine yet."
        ),
        RealSystemBrandNote(
            brand: .oneplus,
            headline: "OxygenOS 16 has an experimental one-tap GSI preset.",
            note: "OnePlus ships OxygenOS only for OnePlus phones. The OnePlus tile has one preset: it downloads the free LineageOS 24 VM (1.07 GB) as the base disk and a 5.0 GB OxygenOS 16 GSI (an unofficial Mystic GSI port from OnePlus OP595DL1 firmware, from the project's SourceForge folder), checks the SHA-256 and attaches the image as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the image, no licence is granted, and no OxygenOS boot in ePhone has been seen."
        ),
        RealSystemBrandNote(
            brand: .oppo,
            headline: "ColorOS has an experimental one-tap GSI preset.",
            note: "OPPO ships ColorOS only for its phones. The OPPO tile has one preset: it downloads the free LineageOS 24 VM (1.07 GB) as the base disk and a 4.5 GB ColorOS 16 GSI (an unofficial Mystic GSI port from OPPO/OnePlus ColorOS firmware, build OP64DDL1, from the project's SourceForge folder), checks the MD5 and attaches the image as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the image, no licence is granted, and no ColorOS boot in ePhone has been seen."
        ),
        RealSystemBrandNote(
            brand: .tecno,
            headline: "HiOS has an experimental one-tap GSI preset.",
            note: "TECNO ships HiOS only for its phones. The Tecno tile has one preset: it downloads the free LineageOS 24 VM (1.07 GB) as the base disk and the 6.7 GB HiOS 15 GSI for TECNO CM5 (build 112074, December 2026) from the free community NOPSGSI project on SourceForge, checks the MD5 and attaches the image as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the image, no licence is granted, and no HiOS boot in ePhone has been seen."
        ),
        RealSystemBrandNote(
            brand: .infinix,
            headline: "XOS has an experimental one-tap GSI preset.",
            note: "Infinix ships XOS only for its phones. The Infinix tile has one preset: it downloads the free LineageOS 24 VM (1.07 GB) as the base disk and the 5.4 GB XOS 14 GSI for Infinix X6882 (build 260116V1721, November 2026) from the free community NOPSGSI project on SourceForge, checks the MD5 and attaches the image as the third disk. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the image, no licence is granted, and no XOS boot in ePhone has been seen."
        ),
        RealSystemBrandNote(
            brand: .palm,
            headline: "webOS continues as LuneOS, unpacked as plain files.",
            note: "Palm webOS lives on as LuneOS from the webOS-ports community. The Palm tile has one preset: it downloads the LuneOS PinePhone arm64 image (December 2026 wrynose build, a 1.6 GB .wic.gz) from the webOS-ports GitHub release, checks the SHA-256 and unpacks the disk to a plain file under webos/ in the device folder. Nothing is locked and every system file stays editable. The x86-64 LuneOS emulator package uses an x86 disk layout that ePhone's x86 path does not boot, so the PinePhone image is used. No webOS boot in ePhone yet: the PinePhone kernel targets its Allwinner A64 hardware, not the QEMU virt board. Experimental and unproven."
        ),
        RealSystemBrandNote(
            brand: .alcatel,
            headline: "Firefox OS stock firmware, unpacked as plain files.",
            note: "Firefox OS (Boot2Gecko) is discontinued, but real builds survive. The Alcatel One Touch Fire tile has one preset: it downloads the real Firefox OS 1.3 stock firmware for the Alcatel One Touch Fire (hamachi, 2015 Venezuela ROM, 114 MB tar.xz) from a community Internet Archive copy, checks the MD5 and unpacks it to plain files under firefoxos/ in the device folder. Nothing is wrapped. No Firefox OS boot in ePhone yet: the build targets the phone's ARM hardware, not the QEMU virt board. Mozilla discontinued Firefox OS and the vendor's firmware terms apply. Experimental and unproven."
        ),
        RealSystemBrandNote(
            brand: .blackberry,
            headline: "BlackBerry 10 Simulator, kept as a plain file.",
            note: "BlackBerry 10 is discontinued, but BlackBerry's own BlackBerry 10 Device Simulator for Linux (BB10 10.3.1 build 2576, 2015) is the real OS image the company released for app testing. The BlackBerry tile has one preset: it downloads that 1.1 GB simulator installer from a community Internet Archive copy, checks the MD5 and keeps it as a plain file under blackberry/ in the device folder. No BlackBerry 10 boot in ePhone yet: the simulator is a VMware-style VM, not a QEMU virt image. The vendor's terms apply. Experimental and unproven."
        ),
        RealSystemBrandNote(
            brand: .linux,
            headline: "Debian 12 + Phosh boots on QEMU virt from one tap.",
            note: "The Linux tile has two presets. The default one-tap preset is ePhone Linux Phone 1.0, a real Debian 12 ARM64 + Phosh image built in this repository and hosted on its own GitHub release: it downloads a 606 MB ZIP (SHA-256 checked), unpacks a 6 GB root disk, the kernel and the initramfs, creates a data disk for /home, and boots its kernel directly on QEMU virt with no UEFI and no GRUB (login ephone / ephone). A PC QEMU test on 20 December 2026 reached the Phosh app grid at 720 × 1440; an iPhone boot has not been seen yet, and the interpreter is slow. The second preset is Ubuntu Touch by UBports for the PinePhone as plain files: rootfs (362 MB), device package (30 MB) and keyring, each SHA-256 checked, unpacked under ubuntutouch/ with the OpenStore for apps. It does not boot: the PinePhone kernel targets Allwinner A64, not the QEMU virt board. Experimental and unproven."
        ),
        RealSystemBrandNote(
            brand: .windowsPhone,
            headline: "Windows 10 Mobile 14393 is x86 and has a one-tap preset.",
            note: "The Windows Phone tile has a one-tap x86 preset for Microsoft's Windows 10 Mobile 14393 emulator disk. It downloads a 2.2 GB community Internet Archive ZIP, checks its SHA-256, unpacks a 2.9 GB VHD and runs it on the x86 core with q35, Core 2 Duo, 2 cores and an IDE disk. A PC QEMU test reached the Windows 10 Mobile Start screen. An iPhone boot has not been seen yet, and the interpreter will be much slower than a PC. Microsoft's 8.1 image is older and stalled at the loading spinner in a PC test; Windows Phone 7 uses an XDE ROM, not a QEMU disk. A 32-bit ARM Windows 10 build 15035 VHD is still a bring-your-own path: PC guides need Linaro 32-bit ARM UEFI, an ARM32 virtio-blk driver and a TrustZone-forced QEMU build, so ePhone does not claim a boot from a VHD alone. Lumia firmware is device-only."
        )
    ]

    static let sources: [RealSystemSource] = [
        // MARK: Samsung
        RealSystemSource(
            id: "samsung-oneui-firmware",
            brand: .samsung,
            system: "One UI (Galaxy firmware)",
            sourceName: "SamMobile firmware archive",
            urlString: "https://www.sammobile.com/firmwares/archive/",
            license: "Samsung proprietary",
            status: .deviceOnly,
            detail: "Signed firmware for a real Galaxy model: AP, BL, CP and CSC files. It needs the phone's bootloader and chip. A virtual machine cannot start it."
        ),
        RealSystemSource(
            id: "samsung-emulator-skin",
            brand: .samsung,
            system: "Galaxy Emulator Skin",
            sourceName: "Samsung Developer",
            urlString: "https://developer.samsung.com/galaxy-emulator-skin",
            license: "Samsung developer terms",
            status: .noImage,
            detail: "Samsung publishes a frame and a screen size for Android Studio. The system inside is Google's, not One UI. ePhone draws its own Galaxy body."
        ),
        RealSystemSource(
            id: "samsung-oneui-gsi",
            brand: .samsung,
            system: "One UI GSI",
            sourceName: "Mystic GSI One UI folder",
            urlString: oneUIGSIPage,
            license: "Samsung firmware port, no open licence",
            status: .gsi,
            detail: "An ARM64 system image ported from Samsung firmware. The Samsung tile has a one-tap One UI 8 preset that downloads the free LineageOS 24 VM as the base and attaches the One UI image as the third disk. No One UI boot in QEMU is documented; a One UI 9 GSI is reported to stop on the boot animation, so expect it to stop. ePhone does not host it."
        ),

        // MARK: Xiaomi
        RealSystemSource(
            id: "xiaomi-hyperos-rom",
            brand: .xiaomi,
            system: "HyperOS fastboot ROM",
            sourceName: "Xiaomi ROM download",
            urlString: "https://c.mi.com/global/miuidownload/index",
            license: "Xiaomi proprietary",
            status: .deviceOnly,
            detail: "A 2 GB to 11 GB package for one Xiaomi model. It carries that phone's bootloader, modem and vendor files. It does not boot on a generic machine."
        ),

        // MARK: Huawei
        RealSystemSource(
            id: "xiaomi-hyperos-gsi",
            brand: .xiaomi,
            system: "HyperOS 3 GSI",
            sourceName: "Mystic GSI",
            urlString: hyperOSGSIPage,
            license: "Xiaomi firmware port, no open licence",
            status: .gsi,
            detail: "An ARM64 system image for the LineageOS VM. The SamuraiArtem project shows a HyperOS 3 GSI booting in QEMU. The Redmi tile also has a one-tap HyperOS preset that uses a different copy (HyperOS 2.0.3.0, from the Internet Archive). You can still save this image yourself and choose Add System Image (GSI) and Boot GSI from /dev/block/vdc. The image is a proprietary port with no open licence; ePhone does not host it."
        ),
        RealSystemSource(
            id: "xiaomi-hyperos-archive-gsi",
            brand: .xiaomi,
            system: "HyperOS 2 GSI (one tap preset)",
            sourceName: "Internet Archive item by beyondgsi",
            urlString: hyperOSArchivePage,
            license: "Xiaomi firmware port, no open licence",
            status: .gsi,
            detail: "HyperOS 2.0.3.0 (Android 15, ARM64) ported from Xiaomi 12S Ultra firmware by beyondgsi. The Redmi / HyperOS 2 GSI preset downloads this raw 6.1 GB image and the free LineageOS 24 VM as the base, checks the archive MD5 and attaches the GSI as the third disk. No QEMU boot report is known for this copy and no HyperOS boot in ePhone has been seen. ePhone links to the item and does not host it."
        ),
        RealSystemSource(
            id: "xiaomi-hyperos-qemu-recipe",
            brand: .xiaomi,
            system: "HyperOS 3 GSI in QEMU",
            sourceName: "SamuraiArtem/android-lineage-emulator",
            urlString: hyperOSQEMUProof,
            license: "Third-party project (LineageOS tooling, GPL)",
            status: .gsi,
            detail: "QEMU VM recipe and boot evidence for a HyperOS 3 GSI on the LineageOS VM, last updated March 2026. Use it with the Mystic GSI above. The recipe is PC QEMU; ePhone attaches the same GSI on its third virtio disk."
        ),

        RealSystemSource(
            id: "huawei-openharmony-qemu",
            brand: .huawei,
            system: "OpenHarmony 7.0 (arm64)",
            sourceName: "harmony-contrib/ohos-qemu",
            urlString: "https://github.com/harmony-contrib/ohos-qemu/releases",
            license: "MIT packaging · OpenHarmony 7.0",
            status: .qemuPreset,
            detail: "OpenHarmony 7.0 arm64 phone package, 1.06 GB, from harmony-contrib/ohos-qemu. Pick Mate, choose the OpenHarmony 7.0 preset, then tap Create ePhone. ePhone verifies the SHA-256, unpacks the tar.gz and uses the upstream kernel, ramdisk, six disks and command line. Upstream warns TCG can be too slow for a reliable boot; the phone interpreter is slower, so no boot is claimed yet. ePhone uses up to 4 cores, never more than the iPhone has, and recommends RAM for this iPhone (up to 4 GB, set from 1 to 4 GB)."
        ),
        RealSystemSource(
            id: "huawei-harmonyos",
            brand: .huawei,
            system: "HarmonyOS / EMUI",
            sourceName: "Huawei HiSuite",
            urlString: "https://consumer.huawei.com/en/support/hisuite/",
            license: "Huawei proprietary",
            status: .deviceOnly,
            detail: "Huawei updates real phones through HiSuite and the on-device updater. It publishes no system image and no emulator image that another app can use."
        ),

        // MARK: Amazon
        RealSystemSource(
            id: "amazon-fireos-update",
            brand: .amazon,
            system: "Fire OS update",
            sourceName: "Amazon Fire tablet software updates",
            urlString: "https://www.amazon.com/gp/help/customer/display.html?nodeId=G2JXLC4L34GX73TE",
            license: "Amazon proprietary",
            status: .deviceOnly,
            detail: "An update file that patches blocks on a Fire tablet. It is not a disk image. Amazon has no Fire OS virtual machine."
        ),
        RealSystemSource(
            id: "amazon-fireos-repack",
            brand: .amazon,
            system: "Fire OS (repack experiment)",
            sourceName: "worthdoingbadly/fireos-android-emulator-repack",
            urlString: fireOSRepackPage,
            license: "Amazon proprietary · community scripts",
            status: .pcGuide,
            detail: "A 2024 community project that repacks the Fire HD 10 (13th gen, Fire OS 8, Android 11, arm64) factory update to boot in the Android Emulator. ePhone downloaded the real Amazon update file (1.5 GB) and tried the repack route, but the Android Emulator image does not boot in ePhone's QEMU virt machine yet. Fire OS stays 'not available yet'. No LineageOS stand-in is offered on the Fire tile."
        ),
        RealSystemSource(
            id: "oneplus-oxygenos-gsi",
            brand: .oneplus,
            system: "OxygenOS 16 GSI (one tap preset)",
            sourceName: "Mystic GSI Oxygen folder",
            urlString: oxygenOSGSIPage,
            license: "OnePlus firmware port, no open licence",
            status: .gsi,
            detail: "OxygenOS 16 (Android 16, ARM64) ported from OnePlus OP595DL1 firmware by Mystic GSI. The OnePlus / OxygenOS 16 GSI preset downloads the free LineageOS 24 VM as the base and this 5.0 GB ZIP (one 9.5 GB system.img inside), checks its SHA-256 and attaches it as the third disk. No QEMU boot report is known for this copy and no OxygenOS boot in ePhone has been seen. ePhone links to it and does not host it."
        ),
        RealSystemSource(
            id: "samsung-oneui-archive-gsi",
            brand: .samsung,
            system: "One UI 8 GSI (one tap preset)",
            sourceName: "Internet Archive copy of the MysticGSI ZIP",
            urlString: oneUIArchivePage,
            license: "Samsung firmware port, no open licence",
            status: .gsi,
            detail: "One UI 8 (Android 16, ARM64) ported from Samsung Galaxy Z Flip 6 (F741B) firmware by Mystic GSI. SourceForge shows a browser check to scripts here, so the preset links to a community Internet Archive copy of the same MysticGSI ZIP (4.5 GB, MD5 checked). The Samsung / One UI 8 GSI preset downloads the free LineageOS 24 VM as the base and attaches this image as the third disk. No One UI boot in ePhone has been seen. ePhone does not host the file."
        ),
        RealSystemSource(
            id: "linux-phone-phosh-arm64",
            brand: .linux,
            system: "Debian 12 + Phosh (one tap preset)",
            sourceName: "ePhone Linux Phone 1.0 release",
            urlString: "https://github.com/RunContainer-7/ePhone/releases/tag/linux-phone-v1",
            license: "Free software (Debian, Phosh and other free licences)",
            status: .qemuPreset,
            detail: "Debian 12 ARM64 with Phosh and GDM autologin, built in this repository and hosted on the ePhone release page. The Linux tile downloads the 606 MB ZIP in one tap, checks its SHA-256, unpacks the 6 GB root disk, kernel and initramfs, creates the /home data disk and boots the kernel directly on QEMU virt with no UEFI and no GRUB. A PC QEMU test on 20 December 2026 reached the Phosh app grid at 720 × 1440. An iPhone boot has not been seen yet; the interpreter is slow. Experimental and unproven."
        ),
        RealSystemSource(
            id: "linux-ubuntutouch-pinephone",
            brand: .linux,
            system: "Ubuntu Touch (one tap files preset)",
            sourceName: "UBports system-image server (PinePhone)",
            urlString: ubuntuTouchPinePage,
            license: "Free software (UBports, Ubuntu Touch)",
            status: .qemuPreset,
            detail: "Ubuntu Touch 16.04 (arm64) for the PinePhone from UBports' own server: rootfs (362 MB), device package (30 MB) and keyring. The Linux / Ubuntu Touch preset checks all three SHA-256 values and unpacks them to plain files under ubuntutouch/. Nothing is wrapped and Ubuntu Touch includes the OpenStore for apps. No boot in ePhone yet: the PinePhone kernel targets its Allwinner A64 hardware, not the QEMU virt board. Experimental and unproven."
        ),

        // MARK: Windows Phone
        RealSystemSource(
            id: "windowsphone-81-emulator",
            brand: .windowsPhone,
            system: "Windows Phone 8.1 emulator",
            sourceName: "Microsoft Download Center",
            urlString: "https://download.microsoft.com/download/b/b/5/bb55e3e7-6f82-400a-969f-9b5bb116ef3b/MobileTools_EmulatorWP81.exe",
            license: "Microsoft SDK licence",
            status: .pcInstaller,
            detail: "The real Windows Phone 8.1 image for developers. It is x86 with a legacy BIOS and an IDE disk, and Microsoft ships it inside an installer. ePhone's x86 core exists, but this image has no preset: a PC test of the unpacked 8.1 disk stopped at the loading spinner. ePhone hosts no Microsoft files."
        ),
        RealSystemSource(
            id: "windowsphone-10-mobile-emulator",
            brand: .windowsPhone,
            system: "Windows 10 Mobile emulator installer",
            sourceName: "Microsoft Windows SDK archive",
            urlString: "https://download.microsoft.com/download/E/3/4/E347E8C5-BD79-49AF-941C-D08893A45268/emulator/EmulatorSetup.exe",
            license: "Microsoft SDK licence",
            status: .pcInstaller,
            detail: "Microsoft's Windows 10 Mobile emulator setup, build 14393. It is x86, with a BIOS and an IDE disk. On a PC it needs Windows Hyper-V or VirtualBox. ePhone does not use this installer: its x86 preset downloads a community Internet Archive copy of the 14393 disk."
        ),
        RealSystemSource(
            id: "windowsphone-10-14393-archive",
            brand: .windowsPhone,
            system: "Windows 10 Mobile 14393 (x86 emulator disk)",
            sourceName: "Internet Archive community ZIP",
            urlString: "https://archive.org/details/Windows10MobileBuild14393",
            license: "Microsoft SDK licence (community upload; ePhone does not host it)",
            status: .qemuPreset,
            detail: "A community Internet Archive ZIP (2.2 GB) with one 2.9 GB VHD for the Windows 10 Mobile 14393 emulator. Pick Windows Phone and the 14393 x86 preset, then tap Create ePhone. ePhone verifies the SHA-256, unpacks the ZIP and boots the VHD on the x86 core with q35, Core 2 Duo, 2 cores, 1536 MB RAM and an IDE disk. A PC QEMU test reached the Start screen. An iPhone boot has not been seen yet, and the interpreter is much slower than a PC. This is an outside copy, not Microsoft's server. Microsoft's licence applies."
        ),
        RealSystemSource(
            id: "windowsphone-10-arm32-guide",
            brand: .windowsPhone,
            system: "Windows 10 ARM32 build 15035 on QEMU",
            sourceName: "BetaWiki installation guide",
            urlString: windowsPhoneGuide,
            license: "Microsoft proprietary (bring your VHD) · guide CC BY-SA",
            status: .pcGuide,
            detail: "The PC QEMU recipe for a licensed build 15035 VHD. It needs a prepared VHD, Linaro 32-bit ARM UEFI 15.10/15.12, an ARM32 virtio-blk (viostor) driver and a TrustZone-forced QEMU build. The stock ePhone core is not patched for TrustZone, so importing a VHD alone is not claimed to boot yet. ePhone hosts no Windows files."
        ),
        RealSystemSource(
            id: "windowsphone-10-arm32-thread",
            brand: .windowsPhone,
            system: "Windows 10 ARM32 build 15035 (BetaArchive)",
            sourceName: "BetaArchive install thread",
            urlString: windowsPhoneThread,
            license: "Microsoft proprietary (bring your VHD)",
            status: .pcGuide,
            detail: "Long-running community thread with the original QEMU/ARM32 steps and driver notes for build 15035. It is a manual PC recipe, not a one-tap image. Use a VHD you are licensed to run."
        )        ,
        RealSystemSource(
            id: "oppo-coloros-gsi", brand: .oppo, system: "ColorOS 16",
            sourceName: "Mystic GSI folder on SourceForge",
            urlString: "https://sourceforge.net/projects/mystic-gsi-updates/files/ColorOS/",
            license: "Proprietary port (no open licence; ePhone does not host it)",
            status: .qemuPreset,
            detail: "Unofficial ColorOS 16 GSI port by Mystic GSI (OP64DDL1, March 2026, 4.5 GB ZIP, MD5 4b77c93824bc1200d3ad1c11d60522d6). The OPPO tile preset downloads it with the free LineageOS 24 VM as the base and attaches it as the third disk. No boot in ePhone has been seen yet."
        ),
        RealSystemSource(
            id: "tecno-hios-gsi", brand: .tecno, system: "HiOS 15",
            sourceName: "NOPSGSI folder on SourceForge",
            urlString: "https://sourceforge.net/projects/nopsgsi/files/",
            license: "Proprietary port (no open licence; ePhone does not host it)",
            status: .qemuPreset,
            detail: "Unofficial HiOS 15 GSI port for TECNO CM5 (build 112074, December 2026, 6.7 GB ZIP, MD5 d8b98590b9da7bfb3fa34acd9e1c6995) from the free community NOPSGSI project. The Tecno tile preset downloads it with the free LineageOS 24 VM as the base. No boot in ePhone has been seen yet."
        ),
        RealSystemSource(
            id: "infinix-xos-gsi", brand: .infinix, system: "XOS 14",
            sourceName: "NOPSGSI folder on SourceForge",
            urlString: "https://sourceforge.net/projects/nopsgsi/files/",
            license: "Proprietary port (no open licence; ePhone does not host it)",
            status: .qemuPreset,
            detail: "Unofficial XOS 14 GSI port for Infinix X6882 (build 260116V1721, November 2026, 5.4 GB ZIP, MD5 5e2451501fb0d3b7128f8b13b12bc797) from the free community NOPSGSI project. The Infinix tile preset downloads it with the free LineageOS 24 VM as the base. No boot in ePhone has been seen yet."
        ),
        RealSystemSource(
            id: "palm-luneos", brand: .palm, system: "webOS (LuneOS)",
            sourceName: "webOS-ports LuneOS testing release",
            urlString: "https://github.com/webOS-ports/luneos-testing/releases",
            license: "Free software (LuneOS / webOS-ports)",
            status: .qemuPreset,
            detail: "LuneOS PinePhone arm64 wrynose build (December 2026, 1.6 GB .wic.gz, SHA-256 880cc10b4e402fc35d040c2ab773e279dbd5e34f11ada083bf99a5b89eb10f3e). The Palm tile preset checks the SHA-256 and unpacks it to a plain file under webos/. The x86-64 emulator package uses an x86 disk layout ePhone does not boot. No boot in ePhone yet."
        ),
        RealSystemSource(
            id: "alcatel-firefoxos", brand: .alcatel, system: "Firefox OS",
            sourceName: "Alcatel One Touch Fire stock firmware (Internet Archive)",
            urlString: "https://archive.org/details/images-hamachi-1.3.0.0-venezuela",
            license: "Proprietary firmware (community upload; ePhone does not host it)",
            status: .qemuPreset,
            detail: "Real Firefox OS 1.3 stock firmware for the Alcatel One Touch Fire (hamachi), 114 MB tar.xz, MD5 c53131c02c7b02911ccb58a294e4c744. The Alcatel tile preset checks the MD5 and unpacks plain files under firefoxos/. No boot in ePhone yet."
        ),
        RealSystemSource(
            id: "blackberry-10-simulator", brand: .blackberry, system: "BlackBerry 10",
            sourceName: "BlackBerry 10 Device Simulator (Internet Archive)",
            urlString: "https://archive.org/details/blackberry10-device-simulator",
            license: "Proprietary (BlackBerry; community upload; ePhone does not host it)",
            status: .qemuPreset,
            detail: "BlackBerry 10 Device Simulator for Linux, BB10 10.3.1 build 2576 (2015), 1.1 GB, MD5 656be03a81498b498aeb759cc95e05d6. The BlackBerry tile preset checks the MD5 and keeps the plain file under blackberry/. The simulator is a VMware-style VM, not a QEMU virt image. No boot in ePhone yet."
        )
    ]
}
