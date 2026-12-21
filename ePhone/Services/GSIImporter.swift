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
    case notEnoughSpace(String)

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
        case .notEnoughSpace(let message):
            return message
        }
    }
}

enum GSIImporter {
    /// Fixed name so the manifest and QEMU always agree.
    static let fileName = "gsi.img"
    private static let minimumBytes: Int64 = 200 * 1_048_576

    /// Copies, unpacks and converts the image, then records it in the manifest.
    /// The old image and manifest stay valid until the new disk is complete.
    @discardableResult
    static func attach(from source: URL,
                       to instance: VirtualPhoneInstance,
                       log: (String) -> Void = { _ in }) throws -> String {
        let directory = instance.directoryURL
        guard var manifest = DeviceManifest.load(from: directory),
              manifest.firmwareVars != nil else {
            throw GSIImportError.notAndroidVM
        }

        let fileSize = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let sourceBytes = Int64(fileSize)
        guard sourceBytes > 0 else {
            throw GSIImportError.copyFailed("the file is empty or unreadable.")
        }
        // Peak use is the staging copy plus the unpacked image plus the final
        // disk. A ZIP is the worst case, so ask for three times the file size.
        if let message = freeSpaceMessage(needed: sourceBytes * 3, at: directory) {
            throw GSIImportError.notEnoughSpace(message)
        }

        let staging = directory.appendingPathComponent("gsi-staging")
        try? FileManager.default.removeItem(at: staging)
        try AppPaths.ensureDirectory(staging)
        defer { try? FileManager.default.removeItem(at: staging) }

        let copy = staging.appendingPathComponent(source.lastPathComponent)
        do {
            // A document picker copy lives in the app's temporary folder.
            // Move it when possible so a 6 GB image is not copied twice.
            try FileManager.default.moveItem(at: source, to: copy)
        } catch {
            do {
                try FileManager.default.copyItem(at: source, to: copy)
            } catch {
                throw GSIImportError.copyFailed(error.localizedDescription)
            }
        }
        log("Received \(source.lastPathComponent).")

        // Read the magic bytes, not the file name. A redirect or a CDN link
        // can serve a ZIP or XZ file with any extension. ArchiveExtractor
        // sniffs PK and XZ headers when the extension is not zip or xz.
        var image: URL?
        switch ArchiveExtractor.kind(for: copy) {
        case .raw:
            image = copy
        case .zip, .xz, .tarGz, .tarXz, .gz:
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
            image = images.first { $0.lastPathComponent.lowercased() == "system.img" } ?? images.first
            log("Unpacked the archive.")
        }

        guard let image = image else {
            throw GSIImportError.noImageFound
        }

        let temporary = directory.appendingPathComponent("gsi-new.img")
        try? FileManager.default.removeItem(at: temporary)
        // Any failure after this point removes the staged image, so a failed
        // GSI import never leaves gigabytes behind in the phone folder.
        var finished = false
        defer {
            if !finished {
                try? FileManager.default.removeItem(at: temporary)
            }
        }
        try FileManager.default.moveItem(at: image, to: temporary)

        if AndroidSparseImage.isSparse(temporary) {
            log("The image is sparse. Converting it to raw...")
            let raw = staging.appendingPathComponent("gsi-raw.img")
            try AndroidSparseImage.convert(temporary, to: raw)
            try? FileManager.default.removeItem(at: temporary)
            try FileManager.default.moveItem(at: raw, to: temporary)
            log("Sparse image converted to raw.")
        }

        let finalBytes = ArchiveExtractor.fileSize(temporary)
        guard finalBytes > minimumBytes else {
            try? FileManager.default.removeItem(at: temporary)
            throw GSIImportError.imageTooSmall(finalBytes)
        }
        log("System image: \(ByteCountFormatter.string(fromByteCount: finalBytes, countStyle: .file)).")

        let destination = directory.appendingPathComponent(fileName)
        let backup = directory.appendingPathComponent("gsi-old.img")
        try? FileManager.default.removeItem(at: backup)
        let hadOldImage = FileManager.default.fileExists(atPath: destination.path)
        if hadOldImage {
            do {
                try FileManager.default.moveItem(at: destination, to: backup)
            } catch {
                throw GSIImportError.copyFailed("the old system image could not be set aside. \(error.localizedDescription)")
            }
        }
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            // Put the previous image back, so a failed import never loses it.
            if hadOldImage {
                try? FileManager.default.moveItem(at: backup, to: destination)
            }
            throw GSIImportError.copyFailed(error.localizedDescription)
        }

        manifest.gsiDisk = fileName
        do {
            try manifest.save(to: directory)
        } catch {
            // Keep the manifest and the disk in agreement: restore the old
            // image when the new manifest could not be written.
            try? FileManager.default.removeItem(at: destination)
            if hadOldImage {
                try? FileManager.default.moveItem(at: backup, to: destination)
            }
            throw GSIImportError.copyFailed("the manifest could not be saved. \(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: backup)
        finished = true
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

    /// True for a vendor GSI preset phone, even when its image file is not on
    /// disk yet, or when a GSI image is already attached.
    static func isGSIPhone(_ instance: VirtualPhoneInstance) -> Bool {
        if hasImage(in: instance) { return true }
        if let manifest = DeviceManifest.load(from: instance.directoryURL),
           let name = manifest.gsiDisk, !name.isEmpty {
            return true
        }
        return instance.presetName.contains("GSI")
    }

    /// Returns a user message when the volume has less free space than
    /// `needed`. The download path calls this as soon as the server reports a
    /// size, so a large link is stopped before it fills the iPhone.
    static func freeSpaceMessage(needed: Int64, at directory: URL) -> String? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage,
              available > 0, available < needed else {
            return nil
        }
        return "This image needs about \(needed / 1_073_741_824) GB free. Only \(available / 1_073_741_824) GB is free. Free space, or use a smaller GSI."
    }
}
