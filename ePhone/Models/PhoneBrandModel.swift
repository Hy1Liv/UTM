//
//  PhoneBrandModel.swift
//  ePhone
//
//  Brand catalogue, virtual device model and the firmware download catalogue.
//

import Foundation
import CoreGraphics

// MARK: - Architecture

/// Guest CPU architecture and the QEMU system binary that runs it.
enum PhoneArchitecture: String, Codable, CaseIterable {
    case armQemuIOS = "arm-qemu-ios"
    case aarch64
    case arm32
    /// 32-bit x86 Windows guests. The host library is the x86_64 QEMU target,
    /// which runs both 32-bit and 64-bit x86 guests.
    case x86

    /// QEMU library base name for the QEMU-backed guests. The iPhone row uses
    /// the built-in ePhone engine and never loads a QEMU dylib.
    var qemuBinaryName: String {
        switch self {
        case .aarch64, .arm32:
            return "qemu-system-aarch64"
        case .x86:
            return "qemu-system-x86_64"
        case .armQemuIOS:
            return "ePhone ARMv6"
        }
    }

    /// Default QEMU machine for this architecture.
    var defaultMachine: String {
        switch self {
        case .armQemuIOS:
            return "ePhone"
        case .aarch64, .arm32:
            return "virt"
        case .x86:
            return "q35"
        }
    }

    /// Default guest CPU model.
    var defaultCPU: String {
        switch self {
        case .armQemuIOS:
            return "arm1176"
        case .aarch64:
            return "cortex-a57"
        case .arm32:
            return "cortex-a15"
        case .x86:
            return "core2duo"
        }
    }

    /// Human readable architecture label.
    var displayName: String {
        switch self {
        case .armQemuIOS:
            return "ARMv6 (ePhone engine)"
        case .aarch64:
            return "ARM64"
        case .arm32:
            return "ARM32"
        case .x86:
            return "x86"
        }
    }
}

// MARK: - Firmware format

/// The disk format a brand expects.
enum FirmwareFormat: String, Codable, CaseIterable {
    case ipsw
    case img
    case bin
    case vhd

    var displayName: String {
        rawValue.uppercased()
    }

    /// File types the document picker accepts for this format.
    var acceptedExtensions: [String] {
        switch self {
        case .ipsw:
            return ["ipsw"]
        case .img:
            return ["img", "qcow2", "zip", "xz", "tar", "gz", "tgz"]
        case .bin:
            return ["bin", "img", "zip", "xz"]
        case .vhd:
            return ["vhd", "vhdx", "zip", "xz"]
        }
    }
}

// MARK: - Brand

/// The nine supported smartphone platforms.
enum PhoneBrand: String, Codable, CaseIterable, Identifiable {
    case quantumOS
    case iphone
    case android
    case linux
    case xiaomi
    case samsung
    case huawei
    case amazon
    case windowsPhone

    var id: String { rawValue }

    /// Short name used on badges and cards.
    var displayName: String {
        switch self {
        case .quantumOS: return "QuantumOS"
        case .iphone: return "iPhone"
        case .android: return "Android"
        case .linux: return "Linux"
        case .xiaomi: return "Xiaomi"
        case .samsung: return "Samsung"
        case .huawei: return "Huawei"
        case .amazon: return "Amazon"
        case .windowsPhone: return "Windows Phone"
        }
    }

    /// Platform line shown under the brand name.
    var platformLine: String {
        switch self {
        case .quantumOS: return "QuantumOS 1.0"
        case .iphone: return "iPhone OS 3.1.3"
        case .android: return "Pixel / LineageOS"
        case .linux: return "Debian · Phosh"
        // The free image for these bodies is LineageOS. One UI, HyperOS,
        // HarmonyOS and Fire OS are proprietary, so the label says what boots.
        case .xiaomi: return "Redmi body · LineageOS"
        case .samsung: return "Galaxy body · LineageOS"
        case .huawei: return "Mate body · LineageOS"
        case .amazon: return "Fire body · LineageOS"
        case .windowsPhone: return "Lumia"
        }
    }

    /// Full title in the required "Brand — Platform" form.
    var menuTitle: String {
        "\(displayName) — \(platformLine)"
    }

    var architecture: PhoneArchitecture {
        switch self {
        case .iphone: return .armQemuIOS
        case .android, .linux, .quantumOS, .xiaomi, .samsung, .huawei, .amazon: return .aarch64
        case .windowsPhone: return .arm32
        }
    }

    /// True when this build can boot the brand with the shipped QEMU core.
    /// The aarch64 core also runs 32-bit ARM guests, so Windows Phone is
    /// available. The iPhone row has no booting core.
    var hasShippedCore: Bool {
        architecture != .armQemuIOS
    }

    /// True for the iPhone tile. Its card opens ePhone's own ARMv6 platform
    /// test. That test is not an iPhone OS boot.
    var opensPlatformTest: Bool {
        self == .iphone
    }

    /// True for the brands that use an Android boot path.
    var isAndroidFamily: Bool {
        switch self {
        case .android, .xiaomi, .samsung, .huawei, .amazon: return true
        case .iphone, .linux, .quantumOS, .windowsPhone: return false
        }
    }

    /// Why the brand cannot boot in this build, when `hasShippedCore` is false.
    var coreUnavailableReason: String? {
        switch architecture {
        case .aarch64:
            return nil
        case .armQemuIOS:
            return "ePhone's own ARMv6 core runs a platform test and can load a kernelcache, but it cannot finish an iPhone OS boot in this build."
        case .arm32:
            return nil
        case .x86:
            return nil
        }
    }

    var firmwareFormat: FirmwareFormat {
        switch self {
        case .iphone: return .ipsw
        case .android, .linux, .quantumOS, .xiaomi, .samsung, .huawei, .amazon: return .img
        case .windowsPhone: return .vhd
        }
    }

    var defaultPresetName: String {
        switch self {
        case .quantumOS: return "QuantumOS 1.0 (Built-in)"
        case .iphone: return "ePhone Engine (original)"
        case .android: return "Pixel / LineageOS 24 (QEMU VM)"
        case .linux: return "ePhone Linux Phone (Phosh)"
        case .xiaomi: return "Redmi / LineageOS 24 (QEMU VM)"
        case .samsung: return "Galaxy / LineageOS 24 (QEMU VM)"
        case .huawei: return "Mate / LineageOS 24 (QEMU VM)"
        case .amazon: return "Fire / LineageOS 24 (QEMU VM)"
        case .windowsPhone: return "Windows 10 Mobile 14393 (x86, experimental)"
        }
    }

    /// SF Symbol used for the brand tile.
    var symbolName: String {
        switch self {
        case .quantumOS: return "atom"
        case .iphone: return "iphone.homebutton"
        case .android: return "circle.grid.2x2.fill"
        case .linux: return "terminal.fill"
        case .xiaomi: return "sparkles"
        case .samsung: return "square.stack.3d.up.fill"
        case .huawei: return "globe"
        case .amazon: return "cart.fill"
        case .windowsPhone: return "rectangle.on.rectangle"
        }
    }

    /// Accent colour as a hex string (kept as text so the model stays UI free).
    var accentHex: String {
        switch self {
        case .quantumOS: return "8B5CF6"
        case .iphone: return "A8B4C4"
        case .android: return "3DDC84"
        case .linux: return "0D597F"
        case .xiaomi: return "FF6900"
        case .samsung: return "4C8DFF"
        case .huawei: return "E63946"
        case .amazon: return "FF9900"
        case .windowsPhone: return "00A4EF"
        }
    }

    /// Wallpaper gradient used behind the device screen.
    var wallpaperTopHex: String {
        switch self {
        case .quantumOS: return "140B3A"
        case .iphone: return "1B2733"
        case .android: return "0B3D2E"
        case .linux: return "062A3A"
        case .xiaomi: return "3A1400"
        case .samsung: return "0E1E3F"
        case .huawei: return "2A0A0E"
        case .amazon: return "2A1B00"
        case .windowsPhone: return "00243D"
        }
    }

    var wallpaperBottomHex: String {
        switch self {
        case .quantumOS: return "03020A"
        case .iphone: return "05080C"
        case .android: return "02110C"
        case .linux: return "01070C"
        case .xiaomi: return "100600"
        case .samsung: return "030812"
        case .huawei: return "120306"
        case .amazon: return "120B00"
        case .windowsPhone: return "000B14"
        }
    }

    /// Screen width / height ratio for the bezel.
    var screenAspect: CGFloat {
        switch self {
        case .quantumOS: return 480.0 / 1040.0
        case .iphone: return 2.0 / 3.0
        case .android, .linux, .xiaomi, .samsung, .huawei: return 9.0 / 19.5
        case .amazon: return 9.0 / 19.0
        case .windowsPhone: return 9.0 / 16.0
        }
    }

    /// Default guest RAM in megabytes.
    var defaultRAMMB: Int {
        switch self {
        case .quantumOS: return 1024
        case .iphone: return 64
        case .linux: return 2048
        case .windowsPhone: return 4096
        case .android, .xiaomi, .samsung, .huawei, .amazon: return 2048
        }
    }

    /// Default data disk size in gigabytes.
    var defaultStorageGB: Int {
        switch self {
        case .quantumOS: return 1
        case .iphone: return 8
        case .linux: return 8
        case .windowsPhone: return 16
        case .android, .xiaomi, .samsung, .huawei, .amazon: return 32
        }
    }

    /// Guest display size used before the first frame arrives.
    var defaultDisplaySize: CGSize {
        switch self {
        case .quantumOS: return CGSize(width: 480, height: 1040)
        case .iphone: return CGSize(width: 320, height: 480)
        case .linux: return CGSize(width: 720, height: 1280)
        case .android, .xiaomi, .samsung, .huawei: return CGSize(width: 1080, height: 2340)
        case .amazon: return CGSize(width: 1080, height: 2280)
        case .windowsPhone: return CGSize(width: 720, height: 1280)
        }
    }

    /// True for the Android-family launchers that show a navigation bar.
    var usesAndroidNavigationBar: Bool {
        switch self {
        case .android, .xiaomi, .samsung, .huawei, .amazon: return true
        case .iphone, .linux, .quantumOS, .windowsPhone: return false
        }
    }

    /// True when the bar's buttons are drawn by the system inside the screen.
    /// Pixel and Fire OS normally draw their own bar, the other brands use the
    /// floating bar provided by the bezel.
    var drawsOwnNavigationBar: Bool {
        switch self {
        case .android, .amazon: return true
        default: return false
        }
    }

    /// Target QEMU machine for this brand.
    var qemuMachine: String {
        switch self {
        case .iphone: return "iPhone"
        // Windows 10 ARM32 needs highmem off for its PCIe and USB devices.
        case .windowsPhone: return "virt,highmem=false"
        default: return "virt"
        }
    }
}

// MARK: - Instance

/// One created virtual phone.
struct VirtualPhoneInstance: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var brand: PhoneBrand
    var presetName: String
    var ramMB: Int
    var storageGB: Int
    /// Path relative to the app Documents directory, e.g. "ePhones/<uuid>/system.img".
    /// Relative paths survive app updates because the container path changes.
    var diskImagePath: String
    /// Path relative to Documents where QEMU stores snapshots.
    var snapshotPath: String
    var isProvisioned: Bool
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         brand: PhoneBrand,
         presetName: String,
         ramMB: Int,
         storageGB: Int,
         diskImagePath: String,
         snapshotPath: String,
         isProvisioned: Bool = false,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.brand = brand
        self.presetName = presetName
        self.ramMB = ramMB
        self.storageGB = storageGB
        self.diskImagePath = diskImagePath
        self.snapshotPath = snapshotPath
        self.isProvisioned = isProvisioned
        self.createdAt = createdAt
    }

    /// Absolute device folder.
    var directoryURL: URL {
        AppPaths.directory(for: id)
    }

    /// Absolute path of the boot disk.
    var diskURL: URL {
        AppPaths.absoluteURL(for: diskImagePath)
    }

    /// Absolute path of the snapshot container.
    var snapshotURL: URL {
        AppPaths.absoluteURL(for: snapshotPath)
    }

    /// PNG thumbnail written when a snapshot is saved.
    var snapshotThumbnailURL: URL {
        directoryURL.appendingPathComponent("snapshot.png")
    }

    /// JSON manifest with the boot files written by the provisioner.
    var manifestURL: URL {
        directoryURL.appendingPathComponent("manifest.json")
    }

    /// JSON with the restore plan for the iPhone pipeline.
    var restorePlanURL: URL {
        directoryURL.appendingPathComponent("restore-plan.json")
    }

    /// True when the image file exists on disk.
    var hasDiskImage: Bool {
        FileManager.default.fileExists(atPath: diskURL.path)
    }

    /// Short "4 GB / 32 GB" line for cards. It shows the memory the VM really
    /// gets, including the GSI boost when a GSI is attached.
    var resourceSummary: String {
        let manifest = DeviceManifest.load(from: directoryURL)
        let effective = GuestResources.resolve(for: self, manifest: manifest).ramMB
        let ram: String
        if effective >= 1024 {
            let gb = Double(effective) / 1024.0
            ram = gb == gb.rounded() ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
        } else {
            ram = "\(effective) MB"
        }
        let storage: String
        if manifest?.guestProfile == "quantumos" {
            storage = "512 MB disk"
        } else if manifest?.guestProfile == "openharmony" {
            storage = "6 disks"
        } else if manifest?.guestProfile == "windows-x86" {
            storage = "fixed VHD"
        } else if manifest?.gsiDisk != nil {
            storage = "LineageOS + GSI"
        } else {
            storage = "\(storageGB) GB"
        }
        return "\(ram) RAM · \(storage)"
    }
}

// MARK: - Firmware catalogue

/// How a downloaded payload is packed.
enum FirmwareArchiveType: String, Codable, CaseIterable {
    case zip
    case xz
    case tarGz
    case raw

    var displayName: String {
        switch self {
        case .zip: return "ZIP"
        case .xz: return "XZ"
        case .tarGz: return "TAR.GZ"
        case .raw: return "RAW"
        }
    }
}

/// How ePhone may lawfully provide an image.
///
/// `freeHosted` means the project can host the file itself because the image
/// and every part needed to run it are free software. `ownerDownload` means
/// the file comes from the vendor's own server or page and ePhone must not
/// mirror it. `userImport` means the user must supply a file they are licensed
/// to use; the app only reads the local copy.
enum FirmwareAvailability: String, Codable, CaseIterable, Hashable {
    case freeHosted
    case ownerDownload
    case outsideDownload
    case userImport

    var displayName: String {
        switch self {
        case .freeHosted: return "Free image"
        case .ownerDownload: return "Owner download"
        case .outsideDownload: return "Outside source"
        case .userImport: return "Bring your own"
        }
    }

    /// Short label that fits in a preset row.
    var shortLabel: String {
        switch self {
        case .freeHosted: return "FREE"
        case .ownerDownload: return "OWNER"
        case .outsideDownload: return "OUTSIDE"
        case .userImport: return "YOUR FILE"
        }
    }

    var defaultNote: String {
        switch self {
        case .freeHosted:
            return "Hosted by ePhone under a free licence."
        case .ownerDownload:
            return "Downloaded from the owner's server or linked page. Not mirrored by ePhone."
        case .outsideDownload:
            return "Downloaded from an outside archive, not from the owner. ePhone does not mirror the file."
        case .userImport:
            return "Supplied by you. The file stays on this device; ePhone does not redistribute it."
        }
    }
}

/// One downloadable firmware / GSI / IPSW / VHD entry.
struct FirmwareCatalogItem: Identifiable, Codable, Hashable {
    var id: String
    var brand: PhoneBrand
    var title: String
    var version: String
    var downloadURL: String
    var archiveType: FirmwareArchiveType
    var sizeMB: Int
    var qemuArgs: [String]
    /// Optional SHA-256 of the downloaded archive. The provisioner checks it
    /// before extraction when it is present.
    var sha256: String? = nil
    /// How the app may provide this image. The default is conservative.
    var availability: FirmwareAvailability = .ownerDownload
    /// A one-line reason shown next to the image in the rules sheet.
    var availabilityNote: String? = nil
    /// True when the archive is a complete QEMU VM: its own disks, UEFI
    /// variables and kernel. The storage slider cannot resize such an image.
    var shipsOwnDisks: Bool = false
    /// Size of the unpacked disk in MB when the archive must be unpacked beside
    /// the download. Nil means the archive is the disk or fits a small margin.
    var expandedSizeMB: Int? = nil
    /// Guest architecture this preset needs. Nil means the brand default.
    /// The Windows x86 preset sets this to .x86 so the app loads the x86 core.
    var guestArchitecture: PhoneArchitecture? = nil
    /// Optional MD5 of the downloaded file, for an outside copy that publishes
    /// only an MD5 (Internet Archive). Checked when `sha256` is nil.
    var md5: String? = nil
    /// Identifier of a base preset whose archive is installed first. The
    /// one-tap HyperOS preset uses the LineageOS VM as its base and attaches
    /// the HyperOS GSI as the third disk (vdc).
    var basePresetID: String? = nil

    /// Note to show, falling back to the policy for this class.
    var resolvedAvailabilityNote: String {
        availabilityNote ?? availability.defaultNote
    }

    /// True when the URL looks like a file the downloader can stream.
    /// Source pages are shown as "Source page" and need a local file or a
    /// direct link from the user.
    var isDirectFileURL: Bool {
        guard let url = URL(string: downloadURL) else { return false }
        let extensionName = url.pathExtension.lowercased()
        let known = ["zip", "ipsw", "xz", "img", "bin", "qcow2", "iso", "vhd", "vhdx", "tar", "gz"]
        return known.contains(extensionName)
    }

    /// Human readable size.
    var sizeText: String {
        if sizeMB >= 1024 {
            return String(format: "%.1f GB", Double(sizeMB) / 1024.0)
        }
        return "\(sizeMB) MB"
    }

    /// A stable identifier for the download progress log.
    var displayLabel: String {
        "\(title) · \(version)"
    }
}

/// Built-in catalogue for normal create paths. The iPhone row does not offer
/// an Apple image in this sheet. Entries flag source pages so the UI can ask
/// for a direct file when the vendor does not expose one.
enum FirmwareCatalog {
    /// QuantumOS is the project's own free phone: Linux 6.1 with the Quantum
    /// shell, built-in apps and a local store. The image carries its own
    /// 512 MB ext4 disk, kernel and initramfs. The SHA-256 and size come from
    /// the Build QuantumOS CI run that booted it in QEMU.
    static let quantumOS = FirmwareCatalogItem(
        id: "quantumos-arm64",
        brand: .quantumOS,
        title: "QuantumOS 1.0 (Free phone)",
        version: "QuantumOS 1.0 · Linux 6.1 · ARM64",
        downloadURL: "https://github.com/RunContainer-7/ePhone/releases/download/quantumos-v1/QuantumOS-1.0-arm64.zip",
        archiveType: .zip,
        sizeMB: 16,
        qemuArgs: [],
        sha256: "5dda82be805852107d4fdf52cb6f1957f7917290c949f538f6a1b133e3c34b21",
        availability: .freeHosted,
        availabilityNote: "Built in the ePhone repository from a Debian arm64 Linux 6.1 kernel, BusyBox and the Quantum shell. GPL-3.0-or-later. CI boots it in QEMU and taps through the built-in apps; an iPhone boot is not observed yet. Offline v1: no network or audio.",
        shipsOwnDisks: true
    )

    static let linuxPhone = FirmwareCatalogItem(
        id: "linux-phone-phosh-arm64",
        brand: .linux,
        title: "ePhone Linux Phone (Phosh)",
        version: "Debian 12 · Phosh",
        downloadURL: "https://github.com/RunContainer-7/ePhone/releases/download/linux-phone-v1/ePhone-Linux-Phone-1.0.zip",
        archiveType: .zip,
        sizeMB: 606,
        qemuArgs: [],
        sha256: "a2ee2569dc5e9e816210275f8700ef040afabaeeae828628a97eeae39dfed616",
        availability: .freeHosted,
        availabilityNote: "Built here from Debian 12 and Phosh. The project hosts this ZIP."
    )

    static let linuxDebian = FirmwareCatalogItem(
        id: "linux-debian-arm64",
        brand: .linux,
        title: "Debian 12 ARM64 (server)",
        version: "Bookworm cloud image",
        downloadURL: "https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-arm64.qcow2",
        archiveType: .raw,
        sizeMB: 350,
        qemuArgs: [],
        availability: .freeHosted,
        availabilityNote: "Debian's own ARM64 cloud image. Free software, downloaded from Debian."
    )

    /// A ready LineageOS image for the QEMU virt machine. It brings its own
    /// kernel, both disks and a UEFI variable store, so the tile sets up with
    /// one download. It is a third-party build; ePhone links to it. One free
    /// image serves every Android-family tile. The installer keeps one verified
    /// archive and links it for the next brand, so a second phone does not
    /// download the same 1 GB again.
    static let lineageVMURL = "https://github.com/jqssun/android-lineage-qemu/releases/download/v2026.11.29/UTM-VM-lineage-24.0-20261129-jqssun-virtio_arm64only.zip"
    static let lineageVMSHA256 = "a3f70a6fb2b354fe15a18daeaaeae55617d0436c5e4a1e40b710adf51fcc2480"
    static let lineageVMSizeMB = 1071

    static let androidLineageVM = FirmwareCatalogItem(
        id: "android-lineage-qemu-arm64",
        brand: .android,
        title: "Pixel / LineageOS 24 (QEMU VM)",
        version: "LineageOS 24 · Android 17 · ARM64",
        downloadURL: lineageVMURL,
        archiveType: .zip,
        sizeMB: lineageVMSizeMB,
        qemuArgs: [],
        sha256: lineageVMSHA256,
        availability: .ownerDownload,
        availabilityNote: "Built by the jqssun project from LineageOS. Downloaded from its GitHub release; ePhone does not mirror it. No Google apps.",
        shipsOwnDisks: true
    )

    static let samsungLineageVM = FirmwareCatalogItem(
        id: "samsung-lineage-qemu-arm64",
        brand: .samsung,
        title: "Galaxy / LineageOS 24 (QEMU VM)",
        version: "LineageOS 24 · Android 17 · ARM64",
        downloadURL: lineageVMURL,
        archiveType: .zip,
        sizeMB: lineageVMSizeMB,
        qemuArgs: [],
        sha256: lineageVMSHA256,
        availability: .ownerDownload,
        availabilityNote: "The same free LineageOS image as the Pixel tile. Samsung's One UI is proprietary, so it does not ship.",
        shipsOwnDisks: true
    )

    static let xiaomiLineageVM = FirmwareCatalogItem(
        id: "xiaomi-lineage-qemu-arm64",
        brand: .xiaomi,
        title: "Redmi / LineageOS 24 (QEMU VM)",
        version: "LineageOS 24 · Android 17 · ARM64",
        downloadURL: lineageVMURL,
        archiveType: .zip,
        sizeMB: lineageVMSizeMB,
        qemuArgs: [],
        sha256: lineageVMSHA256,
        availability: .ownerDownload,
        availabilityNote: "The same free LineageOS image as the Pixel tile. Xiaomi's HyperOS is proprietary, so it does not ship.",
        shipsOwnDisks: true
    )

    static let amazonLineageVM = FirmwareCatalogItem(
        id: "amazon-lineage-qemu-arm64",
        brand: .amazon,
        title: "Fire / LineageOS 24 (QEMU VM)",
        version: "LineageOS 24 · Android 17 · ARM64",
        downloadURL: lineageVMURL,
        archiveType: .zip,
        sizeMB: lineageVMSizeMB,
        qemuArgs: [],
        sha256: lineageVMSHA256,
        availability: .ownerDownload,
        availabilityNote: "The same free LineageOS image as the Pixel tile. Amazon's Fire OS is proprietary, so it does not ship.",
        shipsOwnDisks: true
    )

    static let huaweiLineageVM = FirmwareCatalogItem(
        id: "huawei-lineage-qemu-arm64",
        brand: .huawei,
        title: "Mate / LineageOS 24 (QEMU VM)",
        version: "LineageOS 24 · Android 17 · ARM64",
        downloadURL: lineageVMURL,
        archiveType: .zip,
        sizeMB: lineageVMSizeMB,
        qemuArgs: [],
        sha256: lineageVMSHA256,
        availability: .ownerDownload,
        availabilityNote: "The same free LineageOS image as the Pixel tile. Huawei's HarmonyOS is proprietary, so it does not ship.",
        shipsOwnDisks: true
    )

    // HyperOS 2.0.3.0 (Android 15, ARM64) is an unofficial GSI port from Xiaomi
    // 12S Ultra (unicorn) firmware by beyondgsi, kept in a community Internet
    // Archive item. It is a raw 6.1 GB image, so one tap also downloads the
    // free LineageOS VM (the base with the kernel and boot menu) and attaches
    // HyperOS as the third disk. ePhone links to it and does not host it.
    static let hyperOSGSIID = "xiaomi-hyperos-gsi"
    static let hyperOSGSIURL = "https://archive.org/download/hyperos-unicorn-15-os-2.0.3.0.-vlecnxm-ab-20261113-beyond-gsi/Hyperos-unicorn-15-OS2.0.3.0.VLECNXM-AB-20261113-BeyondGSI.img"
    static let hyperOSGSIMD5 = "38dcae470365d30b6a1ae1aa161d5a6a"
    static let hyperOSGSISizeMB = 6272
    /// LineageOS ZIP (when not cached) plus its unpacked disks, in MB.
    static let hyperOSGSIBaseMB = 2800

    static let xiaomiHyperOSGSI = FirmwareCatalogItem(
        id: hyperOSGSIID,
        brand: .xiaomi,
        title: "Redmi / HyperOS 2 GSI (one tap setup)",
        version: "HyperOS 2.0.3.0 · Android 15 · ARM64 · experimental",
        downloadURL: hyperOSGSIURL,
        archiveType: .raw,
        sizeMB: hyperOSGSISizeMB,
        qemuArgs: [],
        md5: hyperOSGSIMD5,
        availability: .outsideDownload,
        availabilityNote: "An unofficial HyperOS 2 GSI port from Xiaomi 12S Ultra firmware by beyondgsi, from a community Internet Archive item. ePhone links to it and does not host it; Xiaomi's firmware terms apply and no open licence is granted. One tap also downloads the free LineageOS 24 VM (1.07 GB) as the base and attaches the 6.1 GB raw image as the third disk. Setup needs about 9.5 GB free. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. A QEMU boot report exists for a different HyperOS 3 GSI; no HyperOS boot in ePhone has been seen.",
        shipsOwnDisks: true,
        expandedSizeMB: hyperOSGSIBaseMB,
        basePresetID: "android-lineage-qemu-arm64"
    )

    // OpenHarmony is the free base of HarmonyOS. The harmony-contrib project
    // publishes a ready arm64 QEMU phone package built from OpenHarmony 7.0.
    // ePhone links to that GitHub release, checks its SHA-256, unpacks the
    // tar.gz and sets up the six disks from the upstream boot profile.
    static let openHarmonyID = "huawei-openharmony-qemu-arm64"
    static let openHarmonyURL = "https://github.com/harmony-contrib/ohos-qemu/releases/download/v20261117/openharmony-qemu-arm64-arm64_virt-phone.tar.gz"
    static let openHarmonySHA256 = "15fc2ce08fd2a8f1fc370de9c6e916f003f8db2e9a5346ddc882be5c74e5664c"

    static let huaweiOpenHarmony = FirmwareCatalogItem(
        id: openHarmonyID,
        brand: .huawei,
        title: "Mate / OpenHarmony 7.0 (QEMU phone)",
        version: "OpenHarmony 7.0 · ARM64 · TCG",
        downloadURL: openHarmonyURL,
        archiveType: .tarGz,
        sizeMB: 1006,
        qemuArgs: [],
        sha256: openHarmonySHA256,
        availability: .ownerDownload,
        availabilityNote: "OpenHarmony 7.0 arm64 phone image from the harmony-contrib/ohos-qemu release. ePhone checks the SHA-256 and sets up the upstream six-disk boot recipe with 4 cores. It gets 4 GB of RAM when iPhone headroom allows, with a 2 GB floor. Upstream warns that TCG can be too slow for a reliable boot and the ePhone core is an interpreter, so no phone boot is claimed yet. The archive is 1.06 GB and needs several GB free to unpack."
    )

    static let androidGSI = FirmwareCatalogItem(
        id: "android-aosp-arm64",
        brand: .android,
        title: "AOSP GSI (bring a boot image)",
        version: "Android 17 AOSP GSI (ARM64)",
        downloadURL: "https://dl.google.com/developers/android/cinnamonbun/images/gsi/aosp_arm64-exp-DP11.261109.008-17035420-a06d64a4.zip",
        archiveType: .zip,
        sizeMB: 1900,
        qemuArgs: [
            "-device", "virtio-tablet",
            "-device", "virtio-keyboard",
            "-append", "console=ttyAMA0 androidboot.hardware=ranchu androidboot.selinux=permissive"
        ],
        availability: .ownerDownload,
        availabilityNote: "A GSI is not a full phone. You must add a matching kernel and boot image."
    )

    // Windows 10 Mobile build 14393 is the oldest Microsoft phone emulator
    // image with a direct x86 disk. It is x86, so ePhone uses its x86 core.
    // The Internet Archive item is a community ZIP that holds one stored VHD;
    // ePhone links to it and does not host the file.
    static let windowsPhoneX86ID = "windowsphone-10-x86"
    static let windowsPhoneX86URL = "https://archive.org/download/Windows10MobileBuild14393/Windows10MobileBuild14393.zip"
    static let windowsPhoneX86SHA256 = "e0e10ffdec1f0faefa68cd53d23efdaeee407b2c06e828091134477e13c243c0"
    static let windowsPhoneX86SizeMB = 2265
    static let windowsPhoneX86ExpandedMB = 2981

    static let windowsPhoneX86 = FirmwareCatalogItem(
        id: windowsPhoneX86ID,
        brand: .windowsPhone,
        title: "Windows 10 Mobile 14393 (x86, very slow)",
        version: "Windows 10 Mobile 14393 · x86 · experimental",
        downloadURL: windowsPhoneX86URL,
        archiveType: .zip,
        sizeMB: windowsPhoneX86SizeMB,
        qemuArgs: [],
        sha256: windowsPhoneX86SHA256,
        availability: .outsideDownload,
        availabilityNote: "Microsoft's Windows 10 Mobile 14393 x86 emulator disk, from a community Internet Archive ZIP. ePhone links to it and does not host it. The ZIP is about 2.2 GB and holds a 2.9 GB VHD; setup needs about 5.5 GB free. It runs on the x86 core with software emulation. No iPhone boot has been seen yet, and it is much slower than a PC.",
        shipsOwnDisks: true,
        expandedSizeMB: windowsPhoneX86ExpandedMB,
        guestArchitecture: .x86
    )

    static let windowsPhoneVHD = FirmwareCatalogItem(
        id: "windowsphone-10-arm32",
        brand: .windowsPhone,
        title: "Windows disk (bring an ARM32 VHD)",
        version: "32-bit ARM Windows · experimental",
        downloadURL: "https://betawiki.net/wiki/Windows_10_build_15035",
        archiveType: .raw,
        sizeMB: 3200,
        qemuArgs: [],
        availability: .userImport,
        availabilityNote: "A licensed 32-bit ARM Windows VHD must come from you. Microsoft's phone emulator images are x86; use the x86 preset for those. On a PC, build 15035 needs a prepared VHD, Linaro 32-bit ARM UEFI 15.10/15.12, an ARM32 virtio-blk driver and a TrustZone-forced QEMU build. The stock ePhone core is not patched, so importing a VHD alone is not claimed to boot."
    )

    /// Entries offered as normal create paths. The iPhone row does not offer an
    /// Apple image in this sheet.
    static let defaultItems: [FirmwareCatalogItem] = [
        quantumOS,
        androidLineageVM,
        samsungLineageVM,
        xiaomiLineageVM,
        xiaomiHyperOSGSI,
        amazonLineageVM,
        huaweiLineageVM,
        huaweiOpenHarmony,
        androidGSI,
        linuxPhone,
        linuxDebian,
        windowsPhoneX86,
        windowsPhoneVHD
    ]

    /// Every catalogue entry. Kept separate from the create list so a policy
    /// view can show the full set without enabling a boot path.
    static let allItems: [FirmwareCatalogItem] = defaultItems

    /// Entries for one brand.
    static func items(for brand: PhoneBrand) -> [FirmwareCatalogItem] {
        defaultItems.filter { $0.brand == brand }
    }

    /// The entry chosen by default for a brand.
    static func defaultItem(for brand: PhoneBrand) -> FirmwareCatalogItem? {
        items(for: brand).first
    }

    /// Lookup by identifier.
    static func item(withID id: String?) -> FirmwareCatalogItem? {
        guard let id = id else { return nil }
        return defaultItems.first { $0.id == id }
    }
}
