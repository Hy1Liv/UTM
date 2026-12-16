//
//  RealSystemSources.swift
//  ePhone
//
//  Where the real system of each brand lives, and what a phone virtual
//  machine can do with it. Links point at the page that publishes it.
//  Checked on 14 December 2026.
//

import Foundation

/// What a real system source provides.
enum RealSystemStatus: String {
    /// A free image that runs in QEMU, but needs a PC with hardware
    /// acceleration. The phone interpreter is too slow for it.
    case pcImage
    /// A PC installer for a Microsoft emulator. It is x86 and not a QEMU
    /// image.
    case pcInstaller
    /// Signed or built for one device model. It cannot start in a virtual
    /// machine.
    case deviceOnly
    /// A raw ARM64 system image that can be attached as the third disk of the
    /// LineageOS VM. Boot support depends on the image.
    case gsi
    /// The source publishes no system image at all.
    case noImage

    var label: String {
        switch self {
        case .pcImage: return "PC QEMU image"
        case .pcInstaller: return "PC installer"
        case .deviceOnly: return "Device only"
        case .gsi: return "GSI image"
        case .noImage: return "No image"
        }
    }

    var colorHex: String {
        switch self {
        case .pcImage: return "3DDC84"
        case .pcInstaller: return "00A4EF"
        case .deviceOnly: return "FFA53D"
        case .gsi: return "4C8DFF"
        case .noImage: return "8A94A6"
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

/// A vendor GSI download page with its own button in the app.
struct RealSystemPageLink: Identifiable {
    let id: String
    let title: String
    let source: String
    let urlString: String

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

    static let gsiPageLinks: [RealSystemPageLink] = [
        RealSystemPageLink(id: "hyperos-gsi",
                           title: "HyperOS 3 GSI page",
                           source: "Mystic GSI on Telegram",
                           urlString: hyperOSGSIPage),
        RealSystemPageLink(id: "oneui-gsi",
                           title: "One UI GSI page",
                           source: "Mystic GSI on SourceForge",
                           urlString: oneUIGSIPage)
    ]

    /// The brands this sheet covers, with the selected brand first.
    static func orderedBrands(selected: PhoneBrand) -> [PhoneBrand] {
        let covered: [PhoneBrand] = [.samsung, .xiaomi, .huawei, .amazon, .windowsPhone]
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
            headline: "One UI exists only on a Galaxy phone.",
            note: "Samsung signs One UI for each model. It needs Samsung's bootloader and chip. A third-party One UI GSI can be attached to the LineageOS VM, but no QEMU boot of One UI is documented."
        ),
        RealSystemBrandNote(
            brand: .xiaomi,
            headline: "HyperOS exists only on Xiaomi hardware.",
            note: "Xiaomi ships HyperOS as a fastboot package for one model. A third-party HyperOS GSI has been shown booting in QEMU on the LineageOS VM."
        ),
        RealSystemBrandNote(
            brand: .huawei,
            headline: "HarmonyOS has no public image. OpenHarmony does.",
            note: "OpenHarmony is the free base of HarmonyOS. It has ready QEMU images, but they need a PC with KVM or HVF. The Mate tile runs LineageOS."
        ),
        RealSystemBrandNote(
            brand: .amazon,
            headline: "Fire OS ships as an update file, not a disk.",
            note: "Amazon publishes block updates for Fire tablets. The Fire tile runs the free LineageOS image instead."
        ),
        RealSystemBrandNote(
            brand: .windowsPhone,
            headline: "Microsoft's phone emulator images are x86.",
            note: "The Microsoft emulator VHD uses a BIOS and an IDE disk on x86. This app's QEMU core is ARM only, so it cannot start one. Lumia firmware is also device-only. A 32-bit ARM Windows disk is the only Windows path in this build."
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
            detail: "An ARM64 system image. Download it from the button or the phone menu, then attach it to the LineageOS VM as the third disk. No One UI boot in QEMU is documented, so expect it to stop. ePhone does not host it."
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
            detail: "An ARM64 system image for the LineageOS VM. The SamuraiArtem project shows this GSI booting in QEMU. Open it from the button or the phone menu, save the image, then choose Add System Image (GSI) and Boot GSI from /dev/block/vdc. ePhone does not host it."
        ),

        RealSystemSource(
            id: "huawei-openharmony-qemu",
            brand: .huawei,
            system: "OpenHarmony 7.0 (arm64)",
            sourceName: "harmony-contrib/ohos-qemu",
            urlString: "https://github.com/harmony-contrib/ohos-qemu/releases",
            license: "MIT",
            status: .pcImage,
            detail: "A ready QEMU image of the free OpenHarmony phone system, about 1 GB. It needs a PC with KVM or HVF and 4 GB of RAM. Its own notes say a slow interpreter cannot boot it in good time."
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

        // MARK: Windows Phone
        RealSystemSource(
            id: "windowsphone-81-emulator",
            brand: .windowsPhone,
            system: "Windows Phone 8.1 emulator",
            sourceName: "Microsoft Download Center",
            urlString: "https://download.microsoft.com/download/b/b/5/bb55e3e7-6f82-400a-969f-9b5bb116ef3b/MobileTools_EmulatorWP81.exe",
            license: "Microsoft SDK licence",
            status: .pcInstaller,
            detail: "The real Windows Phone image for developers. It is x86 with a legacy BIOS and an IDE disk, and Microsoft ships it inside an installer. This app's core is ARM, so it cannot start it."
        ),
        RealSystemSource(
            id: "windowsphone-10-mobile-emulator",
            brand: .windowsPhone,
            system: "Windows 10 Mobile emulator",
            sourceName: "Microsoft Windows SDK archive",
            urlString: "https://download.microsoft.com/download/E/3/4/E347E8C5-BD79-49AF-941C-D08893A45268/emulator/EmulatorSetup.exe",
            license: "Microsoft SDK licence",
            status: .pcInstaller,
            detail: "The last Microsoft phone emulator, build 14393. It is x86 too, with a BIOS and an IDE disk. It runs on a PC. It cannot run on this app's ARM core."
        )
    ]
}
