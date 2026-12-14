//
//  DeviceManifest.swift
//  ePhone
//
//  Describes the files the provisioner prepared for a virtual phone. QEMU
//  arguments are derived from this manifest at boot time.
//

import Foundation
import CoreGraphics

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
    var bootArguments: String?
    var machine: String
    var cpu: String
    var extraQEMUArgs: [String]
    var displayWidth: Int
    var displayHeight: Int
    var notes: [String]
    var installedAt: Date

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

/// Restore plan produced by the qemu-ios pipeline.
struct IPSWRestorePlan: Codable {
    var buildManifest: String?
    var identity: String?
    var components: [String: String]
    var rootFilesystemDMG: String?
    var notes: [String]
    var generatedAt: Date
}
