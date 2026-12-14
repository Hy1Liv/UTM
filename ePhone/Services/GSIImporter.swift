//
//  GSIImporter.swift
//  ePhone
//
//  Attaches a raw ARM64 Generic System Image to a ready LineageOS VM as the
//  third virtio disk. The LineageOS boot menu then offers it on /dev/block/vdc.
//

import Foundation

enum GSIImportError: LocalizedError {
    case notAndroidVM
    case noImageFound
    case imageTooSmall(Int64)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notAndroidVM:
            return "This phone has no LineageOS VM. Create a Pixel, Galaxy, Redmi, Mate or Fire phone first."
        case .noImageFound:
            return "No .img system image was found. Unzip the GSI and pick the raw system image."
        case .imageTooSmall(let bytes):
            return "The image is only \(bytes / 1_048_576) MB. A GSI must be a full system image, usually several GB."
        case .copyFailed(let detail):
            return "The system image could not be copied: \(detail)"
        }
    }
}

enum GSIImporter {
    /// Fixed name so the manifest and QEMU always agree.
    static let fileName = "gsi.img"

    /// Copies, unpacks and converts the image, then records it in the manifest.
    /// Returns the file name written to the device folder.
    @discardableResult
    static func attach(from source: URL,
                       to instance: VirtualPhoneInstance,
                       log: (String) -> Void = { _ in }) throws -> String {
        let directory = instance.directoryURL
        guard var manifest = DeviceManifest.load(from: directory),
              manifest.firmwareVars != nil else {
            throw GSIImportError.notAndroidVM
        }

        let staging = directory.appendingPathComponent("gsi-staging")
        try? FileManager.default.removeItem(at: staging)
        try AppPaths.ensureDirectory(staging)

        let copy = staging.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            throw GSIImportError.copyFailed(error.localizedDescription)
        }
        log("Copied \(source.lastPathComponent).")

        var image: URL?
        let extensionName = copy.pathExtension.lowercased()
        if extensionName == "img" {
            image = copy
        } else if extensionName == "zip" || extensionName == "xz" {
            let unpacked = staging.appendingPathComponent("unpacked")
            do {
                _ = try ArchiveExtractor.extract(archive: copy,
                                                 to: unpacked,
                                                 progress: { _ in })
            } catch {
                throw GSIImportError.copyFailed("the archive did not open. \(error.localizedDescription)")
            }
            let images = ArchiveExtractor.files(in: unpacked)
                .filter { $0.pathExtension.lowercased() == "img" }
                .sorted { ArchiveExtractor.fileSize($0) > ArchiveExtractor.fileSize($1) }
            image = images.first
            log("Unpacked the archive.")
        }

        guard let image = image else {
            try? FileManager.default.removeItem(at: staging)
            throw GSIImportError.noImageFound
        }

        let size = ArchiveExtractor.fileSize(image)
        guard size > 200 * 1_048_576 else {
            try? FileManager.default.removeItem(at: staging)
            throw GSIImportError.imageTooSmall(size)
        }

        let destination = directory.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        // Move, not copy: a GSI is several GB.
        try FileManager.default.moveItem(at: image, to: destination)
        log("System image: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).")

        if AndroidSparseImage.isSparse(destination) {
            log("The image is sparse. Converting it to raw...")
            let raw = directory.appendingPathComponent("gsi-raw.img")
            try? FileManager.default.removeItem(at: raw)
            try AndroidSparseImage.convert(destination, to: raw)
            try FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: raw, to: destination)
            log("Sparse image converted to raw.")
        }

        try? FileManager.default.removeItem(at: staging)
        manifest.gsiDisk = fileName
        try manifest.save(to: directory)
        log("Added the GSI as the third disk (vdc).")
        return fileName
    }

    /// True when the phone already has a GSI attached.
    static func hasImage(in instance: VirtualPhoneInstance) -> Bool {
        guard let manifest = DeviceManifest.load(from: instance.directoryURL),
              let name = manifest.gsiDisk else { return false }
        return FileManager.default.fileExists(atPath:
            instance.directoryURL.appendingPathComponent(name).path)
    }
}
