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

/// The VM memory and core count that QEMU really receives. One resolver serves
/// the argument builder, the emulator bottom bar and the library card.
struct GuestResources: Equatable {
    let ramMB: Int
    let cpuCount: Int
    let gsiAttached: Bool

    /// The published HyperOS 3 GSI boot used 4 GB of RAM and 8 cores.
    static let gsiMaxMemoryMB = 4096
    /// Room for QEMU itself, the framebuffer and the app.
    static let gsiOverheadMB = 512
    static let gsiCPUCount = 8

    /// Guest RAM for a GSI boot. The value comes from the memory headroom
    /// iOS reports for this app, minus overhead, rounded down to 256 MB.
    /// It reaches 4 GB only when iOS reports at least 4.5 GB of headroom.
    /// iOS can still stop the app if the guest uses too much memory.
    static func gsiMemoryMB() -> Int {
        headroomMemoryMB()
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
        return (usable / 256) * 256
    }

    /// Guest RAM sized from the memory headroom iOS reports for this app,
    /// up to 4 GB and never more than the headroom. Shared by the GSI path
    /// and OpenHarmony. A guest sized above the headroom can make iOS stop
    /// the app as soon as Boot starts.
    static func headroomMemoryMB() -> Int {
        max(256, min(gsiMaxMemoryMB, headroomAvailableMB()))
    }

    /// Clamps a guest RAM request to the headroom iOS gives this app. A guest
    /// sized above it can make iOS stop the app as soon as Boot starts.
    static func safeMemoryMB(requested: Int, minimum: Int = 512) -> Int {
        let cap = max(256, headroomAvailableMB())
        let lower = min(max(minimum, 256), cap)
        return min(max(requested, lower), cap)
    }

    /// Resolves the memory and cores for one phone from its manifest.
    static func resolve(for instance: VirtualPhoneInstance,
                        manifest loaded: DeviceManifest? = nil) -> GuestResources {
        let manifest = loaded ?? DeviceManifest.load(from: instance.directoryURL)
        // OpenHarmony's upstream profile asks for 4 GB of RAM and 4 cores.
        // Use the same iOS headroom rule as a GSI: 4 GB when headroom allows,
        // never more than iOS reports, so iOS will not stop the app.
        if manifest?.guestProfile == "openharmony" {
            return GuestResources(ramMB: headroomMemoryMB(), cpuCount: 4, gsiAttached: false)
        }
        // QuantumOS uses a fixed 2-core profile and 512 MB to 2 GB of RAM,
        // capped by the memory headroom iOS gives the app.
        if instance.brand == .quantumOS || manifest?.guestProfile == "quantumos" {
            return GuestResources(ramMB: safeMemoryMB(requested: min(max(instance.ramMB, 512), 2048), minimum: 512),
                                  cpuCount: 2, gsiAttached: false)
        }
        // The x86 Windows 10 Mobile disk was tested with 1536 MB and 2 cores.
        // Keep it at 1 to 2 GB, capped by the iOS headroom.
        if manifest?.guestProfile == "windows-x86" {
            return GuestResources(ramMB: safeMemoryMB(requested: min(max(instance.ramMB, 1024), 2048), minimum: 512),
                                  cpuCount: 2, gsiAttached: false)
        }
        let usesAndroidVM = instance.brand.isAndroidFamily && manifest?.firmwareVars != nil
        let gsiURL = manifest.flatMap { $0.url(for: $0.gsiDisk, directory: instance.directoryURL) }
        let gsiAttached = usesAndroidVM && (gsiURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
        if usesAndroidVM {
            if gsiAttached {
                return GuestResources(ramMB: gsiMemoryMB(),
                                      cpuCount: gsiCPUCount,
                                      gsiAttached: true)
            }
            // The LineageOS VM alone expects 2 GB and iOS limits app memory.
            return GuestResources(ramMB: safeMemoryMB(requested: 2048, minimum: 1024),
                                  cpuCount: 2, gsiAttached: false)
        }
        // Every other QEMU guest is capped by the memory headroom too, so a
        // large RAM setting cannot make iOS stop the app when Boot starts.
        let requested = instance.brand == .windowsPhone ? min(instance.ramMB, 4096) : instance.ramMB
        let ram = safeMemoryMB(requested: requested, minimum: 512)
        let cores: Int
        if instance.brand == .windowsPhone || instance.brand == .linux || instance.brand == .quantumOS {
            cores = 2
        } else {
            cores = instance.brand.architecture == .aarch64 ? 4 : 1
        }
        return GuestResources(ramMB: ram, cpuCount: cores, gsiAttached: false)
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
