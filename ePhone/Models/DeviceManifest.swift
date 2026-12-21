//
//  DeviceManifest.swift
//  ePhone
//
//  Describes the files the provisioner prepared for a virtual phone. QEMU
//  arguments are derived from this manifest at boot time.
//

import Foundation
import CoreGraphics

/// One extra raw disk attached to the VM after the primary disk. OpenHarmony
/// needs six disks with fixed virtio serials, so the manifest names each file
/// and serial instead of hard-coding them in the argument builder.
struct ManifestDisk: Codable, Equatable {
    var file: String
    var serial: String
    var readOnly: Bool

    init(file: String, serial: String, readOnly: Bool = false) {
        self.file = file
        self.serial = serial
        self.readOnly = readOnly
    }
}

struct DeviceManifest: Codable {
    /// Relative to the device folder.
    var primaryDisk: String
    var userDataDisk: String?
    var snapshotDisk: String?
    var kernel: String?
    var ramdisk: String?
    var bios: String?
    /// Writable UEFI variable store for pflash unit 1, when the image needs it.
    var firmwareVars: String? = nil
    /// Optional raw ARM64 GSI, attached as the third virtio disk (`vdc`).
    var gsiDisk: String? = nil
    /// Extra raw disks with fixed virtio serials, in attach order.
    var extraDisks: [ManifestDisk]? = nil
    /// Optional guest machine profile. "quantumos" and "openharmony" select
    /// their network, input, RTC and memory rules in one place.
    var guestProfile: String? = nil
    var bootArguments: String?
    var machine: String
    var cpu: String
    var extraQEMUArgs: [String]
    var displayWidth: Int
    var displayHeight: Int
    var notes: [String]
    var installedAt: Date

    /// True for the x86 Windows 10 Mobile guest. This selects the x86 core,
    /// the q35 machine and the IDE/VGA device set.
    var usesWindowsX86: Bool { guestProfile == "windows-x86" }

    /// True for an Android VM that boots from UEFI with writable firmware
    /// variables. Only these phones can take a GSI on the third disk.
    var usesAndroidVM: Bool {
        guestProfile != "openharmony" && firmwareVars != nil
    }

    /// Guest architecture this manifest needs.
    func resolvedArchitecture(for brand: PhoneBrand) -> PhoneArchitecture {
        usesWindowsX86 ? .x86 : brand.architecture
    }

    /// Resolves a manifest path against the device folder.
    func url(for path: String?, directory: URL) -> URL? {
        guard let path = path, !path.isEmpty else { return nil }
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        return directory.appendingPathComponent(path)
    }

    /// Default manifest for a brand before any firmware is installed.
    static func placeholder(for brand: PhoneBrand) -> DeviceManifest {
        DeviceManifest(primaryDisk: "system.img",
                       userDataDisk: nil,
                       snapshotDisk: nil,
                       kernel: nil,
                       ramdisk: nil,
                       bios: nil,
                       firmwareVars: nil,
                       bootArguments: nil,
                       machine: brand.qemuMachine,
                       cpu: brand.architecture.defaultCPU,
                       extraQEMUArgs: [],
                       displayWidth: Int(brand.defaultDisplaySize.width),
                       displayHeight: Int(brand.defaultDisplaySize.height),
                       notes: [],
                       installedAt: Date())
    }

    /// Loads the manifest from the device folder, if it exists.
    static func load(from directory: URL) -> DeviceManifest? {
        let url = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DeviceManifest.self, from: data)
    }

    /// Writes the manifest into the device folder.
    func save(to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try AppPaths.ensureDirectory(directory)
        try data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
    }
}

/// Guest RAM limits for one phone, in MB. The upper limit is always capped
/// by the memory headroom iOS gives ePhone, so a large value cannot make iOS
/// stop the app when a phone boots.
struct GuestRAMLimits: Equatable {
    let minimumMB: Int
    let maximumMB: Int
    let preferredMB: Int
}

/// The VM memory and core count that QEMU really receives. One resolver serves
/// the argument builder, the emulator bottom bar, the library card and the
/// RAM editor.
struct GuestResources: Equatable {
    let ramMB: Int
    let cpuCount: Int
    let gsiAttached: Bool

    /// The published HyperOS 3 GSI boot used 4 GB of RAM and 8 cores.
    static let gsiMaxMemoryMB = 4096
    /// Room for QEMU itself, the framebuffer and the app.
    static let gsiOverheadMB = 512
    static let gsiCPUCount = 8
    /// Cap for the x86 Windows 10 Mobile disk, tested at 1536 MB.
    static let windowsX86MaxMemoryMB = 2048
    /// Cap for QuantumOS 1.0.
    static let quantumMaxMemoryMB = 2048

    /// CPU cores on this iPhone. Guest cores are never set higher than this.
    static var hostCPUCores: Int {
        max(1, ProcessInfo.processInfo.processorCount)
    }

    /// Memory the app may still allocate, in MB, minus room for QEMU, the
    /// framebuffer and the app. Rounded down to 256 MB.
    static func headroomAvailableMB(overheadMB: Int = gsiOverheadMB) -> Int {
        let availableMB = Int(ephone_available_memory() / 1_048_576)
        let headroomMB: Int
        if availableMB > 0 {
            headroomMB = availableMB
        } else {
            // No headroom value: use half of the device memory as a guess.
            headroomMB = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 2)
        }
        let usable = headroomMB - overheadMB
        return max(0, (usable / 256) * 256)
    }

    /// RAM limits for one profile before and after the headroom cap. Every
    /// RAM slider, the RAM editor, the QEMU arguments and the library card
    /// read the same limits. `presetID` is passed when a new phone is being
    /// created; existing phones use the manifest profile and brand.
    static func ramLimits(brand: PhoneBrand,
                          presetID: String? = nil,
                          manifest: DeviceManifest? = nil,
                          gsiAttached: Bool = false) -> GuestRAMLimits {
        let profile = manifest?.guestProfile
        let preset = presetID.flatMap { FirmwareCatalog.item(withID: $0) }
        let isGSIPreset = preset?.basePresetID != nil
        let rawMin: Int
        let rawMax: Int
        var preferred: Int?
        if brand == .quantumOS || profile == "quantumos" || preset?.id == FirmwareCatalog.quantumOS.id {
            rawMin = 512
            rawMax = quantumMaxMemoryMB
        } else if profile == "windows-x86" || preset?.guestArchitecture == .x86 {
            rawMin = 1024
            rawMax = windowsX86MaxMemoryMB
            preferred = 1536
        } else if profile == "openharmony" || preset?.id == FirmwareCatalog.openHarmonyID {
            rawMin = 1024
            rawMax = gsiMaxMemoryMB
            preferred = gsiMaxMemoryMB
        } else if brand == .linux {
            rawMin = 1024
            rawMax = gsiMaxMemoryMB
        } else if brand.isAndroidFamily {
            // The plain LineageOS VM stops below 2 GB; GSI presets and an
            // attached GSI take 1 GB as the new floor.
            rawMin = (isGSIPreset || gsiAttached) ? 1024 : 2048
            rawMax = gsiMaxMemoryMB
            if isGSIPreset || gsiAttached {
                // GSI boots ask for 4 GB. Default to the highest value the
                // headroom allows; the slider can lower it.
                preferred = gsiMaxMemoryMB
            }
        } else if brand == .windowsPhone {
            rawMin = 1024
            rawMax = gsiMaxMemoryMB
        } else {
            rawMin = 512
            rawMax = gsiMaxMemoryMB
        }
        let cap = max(512, min(rawMax, headroomAvailableMB()))
        // When the headroom cap is below the profile floor the limits
        // collapse to one value. The sliders hide themselves in that case
        // and the UI shows a fixed value, so no zero-width Slider is built.
        let minimum = min(rawMin, cap)
        let wanted = preferred ?? brand.defaultRAMMB
        return GuestRAMLimits(minimumMB: minimum,
                              maximumMB: cap,
                              preferredMB: min(max(wanted, minimum), cap))
    }

    /// Clamps a guest RAM request to the headroom iOS gives this app. A guest
    /// sized above it can make iOS stop the app as soon as Boot starts.
    static func safeMemoryMB(requested: Int, minimum: Int = 512) -> Int {
        let cap = max(256, headroomAvailableMB())
        let lower = min(max(minimum, 256), cap)
        return max(256, min(max(requested, lower), cap))
    }

    /// CPU cores a guest profile asks for, before the iPhone core cap. One
    /// function serves QEMU arguments and the My iPhone recommendation list.
    static func requestedCoreCount(brand: PhoneBrand,
                                   guestProfile: String?,
                                   usesAndroidVM: Bool,
                                   gsiAttached: Bool) -> Int {
        if brand == .quantumOS || guestProfile == "quantumos" {
            return 2
        } else if guestProfile == "openharmony" {
            return 4
        } else if guestProfile == "windows-x86" {
            return 2
        } else if usesAndroidVM {
            return gsiAttached ? gsiCPUCount : 2
        } else if brand == .windowsPhone || brand == .linux {
            return 2
        }
        return brand.architecture == .aarch64 ? 4 : 1
    }

    /// Resolves the memory and cores for one phone from its manifest. The
    /// Guest RAM value stored on the phone is respected for every profile,
    /// clamped to the profile limits and the iOS headroom.
    static func resolve(for instance: VirtualPhoneInstance,
                        manifest loaded: DeviceManifest? = nil) -> GuestResources {
        let manifest = loaded ?? DeviceManifest.load(from: instance.directoryURL)
        let profile = manifest?.guestProfile
        let usesAndroidVM = instance.brand.isAndroidFamily && manifest?.firmwareVars != nil
        let gsiURL = manifest.flatMap { $0.url(for: $0.gsiDisk, directory: instance.directoryURL) }
        let gsiAttached = usesAndroidVM && (gsiURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        let limits = ramLimits(brand: instance.brand,
                               manifest: manifest,
                               gsiAttached: gsiAttached)
        let requested = min(max(instance.ramMB, limits.minimumMB), limits.maximumMB)
        let ram = safeMemoryMB(requested: requested, minimum: 512)
        let requestedCores = requestedCoreCount(brand: instance.brand,
                                               guestProfile: profile,
                                               usesAndroidVM: usesAndroidVM,
                                               gsiAttached: gsiAttached)
        // Never give the guest more CPU cores than this iPhone has.
        return GuestResources(ramMB: ram, cpuCount: min(requestedCores, hostCPUCores), gsiAttached: gsiAttached)
    }
}

/// Restore plan produced by the qemu-ios pipeline.
struct IPSWRestorePlan: Codable {
    var buildManifest: String?
    var identity: String?
    var components: [String: String]
    var rootFilesystemDMG: String?
    var notes: [String]
    var generatedAt: Date
}
