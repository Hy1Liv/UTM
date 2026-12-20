//
//  ArchiveExtractor.swift
//  ePhone
//
//  Extracts firmware archives. ZIP is handled natively with a streaming
//  zlib inflate, XZ is handled by SWCompression, plain images are copied.
//

import Foundation
import SWCompression

enum ArchiveError: LocalizedError {
    case unreadableArchive(String)
    case unsupportedArchive(String)
    case corruptArchive(String)
    case unsafePath(String)
    case encryptionUnsupported
    case noSpaceNeeded(requiredBytes: Int64, freeBytes: Int64)
    case decompressionFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive(let detail):
            return "Cannot read the archive: \(detail)"
        case .unsupportedArchive(let detail):
            return "Unsupported archive: \(detail)"
        case .corruptArchive(let detail):
            return "The archive is damaged: \(detail)"
        case .unsafePath(let path):
            return "The archive contains an unsafe path: \(path)"
        case .encryptionUnsupported:
            return "Encrypted archives are not supported. Use an unencrypted firmware file."
        case .noSpaceNeeded(let required, let free):
            return "Not enough free space. Need \(ByteCountFormatter.string(fromByteCount: required, countStyle: .file)), have \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))."
        case .decompressionFailed(let detail):
            return "Decompression failed: \(detail)"
        }
    }
}

enum ArchiveKind: String {
    case zip
    case xz
    case tarGz
    case tarXz
    case gz
    case raw
}

/// Stateless archive reader used by the provisioning pipeline.
struct ArchiveExtractor {
    /// Detects an archive from its extension and then from its magic bytes.
    static func kind(for url: URL) -> ArchiveKind {
        let extensionName = url.pathExtension.lowercased()
        if ["zip", "ipsw"].contains(extensionName) {
            return .zip
        }
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".tar.xz") || extensionName == "txz" {
            return .tarXz
        }
        if ["xz"].contains(extensionName) {
            return .xz
        }
        if lowerName.hasSuffix(".tar.gz") || extensionName == "tgz" {
            return .tarGz
        }
        if extensionName == "gz" {
            return .gz
        }

        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let header = try? handle.read(upToCount: 6), header.count == 6 {
                let bytes = [UInt8](header)
                if bytes[0] == 0x50, bytes[1] == 0x4B {
                    return .zip
                }
                if bytes[0] == 0xFD, bytes[1] == 0x37, bytes[2] == 0x7A,
                   bytes[3] == 0x58, bytes[4] == 0x5A, bytes[5] == 0x00 {
                    return .xz
                }
                // gzip magic: the only gzip file ePhone accepts is a tar.gz.
                if bytes[0] == 0x1F, bytes[1] == 0x8B {
                    return .tarGz
                }
            }
        }
        return .raw
    }

    /// Extracts `archive` into `directory` and returns the extracted files.
    @discardableResult
    static func extract(archive: URL,
                        to directory: URL,
                        progress: @escaping (Double) -> Void) throws -> [URL] {
        try AppPaths.ensureDirectory(directory)

        switch kind(for: archive) {
        case .raw:
            progress(0.1)
            let destination = directory.appendingPathComponent(archive.lastPathComponent)
            if archive.standardizedFileURL != destination.standardizedFileURL {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: archive, to: destination)
            }
            progress(1.0)
            return [destination]
        case .zip:
            return try unzip(archive: archive, to: directory, progress: progress)
        case .xz:
            return try unxz(archive: archive, to: directory, progress: progress)
        case .tarGz:
            return try untarGz(archive: archive, to: directory, progress: progress)
        case .tarXz:
            return try untarXz(archive: archive, to: directory, progress: progress)
        case .gz:
            return try gunzip(archive: archive, to: directory, progress: progress)
        }
    }

    /// Returns the largest file with one of the expected extensions.
    static func primaryPayload(in files: [URL], preferredExtensions: [String]) -> URL? {
        let preferred = files.filter { preferredExtensions.contains($0.pathExtension.lowercased()) }
        let candidates = preferred.isEmpty ? files : preferred
        return candidates
            .filter { !$0.hasDirectoryPath }
            .sorted { fileSize($0) > fileSize($1) }
            .first
    }

    /// File size in bytes, zero when unavailable.
    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    /// Recursively lists the files in a folder.
    static func files(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory,
                                                              includingPropertiesForKeys: [.isRegularFileKey],
                                                              options: [.skipsHiddenFiles]) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                result.append(url)
            }
        }
        return result
    }

    // MARK: - ZIP

    private struct ZipEntry {
        let name: String
        let method: UInt16
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
        let isDirectory: Bool
    }

    private static func unzip(archive: URL,
                              to directory: URL,
                              progress: @escaping (Double) -> Void) throws -> [URL] {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }

        let fileSize = ArchiveExtractor.fileSize(archive)
        guard fileSize >= 22 else {
            throw ArchiveError.corruptArchive("The ZIP file is too small.")
        }

        let tailLength = Int(min(fileSize, 22 + 65_535))
        let tail = try read(handle: handle, offset: fileSize - Int64(tailLength), length: tailLength)
        guard let eocdIndex = findEndOfCentralDirectory(in: tail) else {
            throw ArchiveError.corruptArchive("The ZIP end record is missing.")
        }

        var entryCount = UInt64(readUInt16(tail, eocdIndex + 10))
        var centralDirectorySize = UInt64(readUInt32(tail, eocdIndex + 12))
        var centralDirectoryOffset = UInt64(readUInt32(tail, eocdIndex + 16))

        if entryCount == 0xFFFF || centralDirectorySize == 0xFFFFFFFF || centralDirectoryOffset == 0xFFFFFFFF {
            guard eocdIndex >= 20, readUInt32(tail, eocdIndex - 20) == 0x07064B50 else {
                throw ArchiveError.corruptArchive("The ZIP64 locator is missing.")
            }
            let zip64Offset = readUInt64(tail, eocdIndex - 20 + 8)
            let record = try read(handle: handle, offset: Int64(zip64Offset), length: 56)
            guard record.count >= 56, readUInt32(record, 0) == 0x06064B50 else {
                throw ArchiveError.corruptArchive("The ZIP64 end record is damaged.")
            }
            entryCount = readUInt64(record, 32)
            centralDirectorySize = readUInt64(record, 40)
            centralDirectoryOffset = readUInt64(record, 48)
        }

        guard centralDirectorySize > 0, centralDirectorySize < 512 * 1024 * 1024 else {
            throw ArchiveError.corruptArchive("The central directory size is not valid.")
        }

        let centralDirectory = try read(handle: handle,
                                        offset: Int64(centralDirectoryOffset),
                                        length: Int(centralDirectorySize))

        var entries: [ZipEntry] = []
        var cursor = 0
        var index: UInt64 = 0
        while index < entryCount && cursor + 46 <= centralDirectory.count {
            guard readUInt32(centralDirectory, cursor) == 0x02014B50 else {
                throw ArchiveError.corruptArchive("The central directory entry \(index) is damaged.")
            }

            let flags = readUInt16(centralDirectory, cursor + 8)
            let method = readUInt16(centralDirectory, cursor + 10)
            var compressedSize = UInt64(readUInt32(centralDirectory, cursor + 20))
            var uncompressedSize = UInt64(readUInt32(centralDirectory, cursor + 24))
            let nameLength = Int(readUInt16(centralDirectory, cursor + 28))
            let extraLength = Int(readUInt16(centralDirectory, cursor + 30))
            let commentLength = Int(readUInt16(centralDirectory, cursor + 32))
            var localOffset = UInt64(readUInt32(centralDirectory, cursor + 42))

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLength
            let entryEnd = extraStart + extraLength + commentLength
            guard extraStart <= centralDirectory.count, entryEnd <= centralDirectory.count else {
                throw ArchiveError.corruptArchive("The central directory entry \(index) is truncated.")
            }

            let nameData = centralDirectory.subdata(in: nameStart..<extraStart)
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? "entry-\(index)"

            // ZIP64 extended information.
            var extraCursor = extraStart
            while extraCursor + 4 <= extraStart + extraLength {
                let fieldID = readUInt16(centralDirectory, extraCursor)
                let fieldSize = Int(readUInt16(centralDirectory, extraCursor + 2))
                var valueCursor = extraCursor + 4
                if fieldID == 0x0001 {
                    if uncompressedSize == 0xFFFFFFFF, valueCursor + 8 <= extraCursor + 4 + fieldSize {
                        uncompressedSize = readUInt64(centralDirectory, valueCursor)
                        valueCursor += 8
                    }
                    if compressedSize == 0xFFFFFFFF, valueCursor + 8 <= extraCursor + 4 + fieldSize {
                        compressedSize = readUInt64(centralDirectory, valueCursor)
                        valueCursor += 8
                    }
                    if localOffset == 0xFFFFFFFF, valueCursor + 8 <= extraCursor + 4 + fieldSize {
                        localOffset = readUInt64(centralDirectory, valueCursor)
                        valueCursor += 8
                    }
                }
                extraCursor += 4 + fieldSize
            }

            if flags & 0x0001 != 0 {
                throw ArchiveError.encryptionUnsupported
            }

            let isDirectory = name.hasSuffix("/") || name.hasSuffix("\\")
            entries.append(ZipEntry(name: name,
                                    method: method,
                                    compressedSize: compressedSize,
                                    uncompressedSize: uncompressedSize,
                                    localHeaderOffset: localOffset,
                                    isDirectory: isDirectory))

            cursor = entryEnd
            index += 1
        }

        guard !entries.isEmpty else {
            throw ArchiveError.corruptArchive("The archive has no entries.")
        }

        let totalBytes = entries.reduce(UInt64(0)) { $0 + ($1.isDirectory ? 0 : $1.uncompressedSize) }
        let freeSpace = AppPaths.freeSpaceBytes()
        if totalBytes > 0 && freeSpace > 0 && Int64(totalBytes) > freeSpace {
            throw ArchiveError.noSpaceNeeded(requiredBytes: Int64(totalBytes), freeBytes: freeSpace)
        }

        var extracted: [URL] = []
        var completedBytes: UInt64 = 0
        let totalForProgress = max(totalBytes, 1)

        for entry in entries {
            let relativePath = try safeRelativePath(entry.name)
            let destination = directory.appendingPathComponent(relativePath)

            if entry.isDirectory {
                try AppPaths.ensureDirectory(destination)
                continue
            }

            if relativePath.hasPrefix("__MACOSX/") {
                completedBytes += entry.uncompressedSize
                continue
            }

            try AppPaths.ensureDirectory(destination.deletingLastPathComponent())
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }

            let header = try read(handle: handle,
                                  offset: Int64(entry.localHeaderOffset),
                                  length: 30)
            guard header.count == 30, readUInt32(header, 0) == 0x04034B50 else {
                throw ArchiveError.corruptArchive("The local header for \(entry.name) is damaged.")
            }
            let localNameLength = Int(readUInt16(header, 26))
            let localExtraLength = Int(readUInt16(header, 28))
            let dataOffset = entry.localHeaderOffset + 30 + UInt64(localNameLength) + UInt64(localExtraLength)

            switch entry.method {
            case 0:
                try copyRange(from: handle,
                              offset: Int64(dataOffset),
                              length: Int64(entry.compressedSize),
                              to: destination)
            case 8:
                try inflateEntry(sourcePath: archive.path,
                                 sourceOffset: dataOffset,
                                 compressedSize: entry.compressedSize,
                                 destinationPath: destination.path,
                                 expectedSize: entry.uncompressedSize)
            default:
                throw ArchiveError.unsupportedArchive("ZIP compression method \(entry.method) is not supported.")
            }

            extracted.append(destination)
            completedBytes += entry.uncompressedSize > 0 ? entry.uncompressedSize : 1
            progress(min(1.0, Double(completedBytes) / Double(totalForProgress)))
        }

        progress(1.0)
        return extracted
    }

    private static func inflateEntry(sourcePath: String,
                                     sourceOffset: UInt64,
                                     compressedSize: UInt64,
                                     destinationPath: String,
                                     expectedSize: UInt64) throws {
        var errorBuffer = [CChar](repeating: 0, count: 512)
        let written = sourcePath.withCString { source in
            destinationPath.withCString { destination in
                ephone_inflate_raw(source,
                                   sourceOffset,
                                   compressedSize,
                                   destination,
                                   expectedSize,
                                   &errorBuffer,
                                   errorBuffer.count)
            }
        }
        if written < 0 {
            let message = String(cString: errorBuffer)
            throw ArchiveError.decompressionFailed(message.isEmpty ? "The DEFLATE stream is damaged." : message)
        }
    }

    private static func copyRange(from handle: FileHandle,
                                  offset: Int64,
                                  length: Int64,
                                  to destination: URL) throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try handle.seek(toOffset: UInt64(offset))

        var remaining = length
        let chunkSize = 1_048_576
        while remaining > 0 {
            let wanted = Int(min(Int64(chunkSize), remaining))
            guard let chunk = try handle.read(upToCount: wanted), !chunk.isEmpty else {
                throw ArchiveError.corruptArchive("The archive ended early.")
            }
            try output.write(contentsOf: chunk)
            remaining -= Int64(chunk.count)
        }
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        var index = data.count - 22
        while index >= 0 {
            if readUInt32(data, index) == 0x06054B50 {
                return index
            }
            index -= 1
        }
        return nil
    }

    // MARK: - XZ

    private static func unxz(archive: URL,
                             to directory: URL,
                             progress: @escaping (Double) -> Void) throws -> [URL] {
        let compressedSize = ArchiveExtractor.fileSize(archive)
        guard compressedSize > 0, compressedSize < 1_500_000_000 else {
            throw ArchiveError.unsupportedArchive("XZ archives larger than 1.5 GB are not supported in memory. Unpack the file on a computer and import the image.")
        }

        progress(0.1)
        let data: Data
        do {
            data = try Data(contentsOf: archive, options: .mappedIfSafe)
        } catch {
            throw ArchiveError.unreadableArchive(error.localizedDescription)
        }

        let output: Data
        do {
            output = try XZArchive.unarchive(archive: data)
        } catch {
            throw ArchiveError.decompressionFailed("\(error)")
        }

        var name = archive.deletingPathExtension().lastPathComponent
        if name.isEmpty || name == archive.lastPathComponent {
            name = "payload.img"
        }
        let destination = directory.appendingPathComponent(name)
        do {
            try output.write(to: destination, options: .atomic)
        } catch {
            throw ArchiveError.unreadableArchive(error.localizedDescription)
        }

        progress(1.0)
        return [destination]
    }

    // MARK: - TAR.GZ

    private static func untarGz(archive: URL,
                                to directory: URL,
                                progress: @escaping (Double) -> Void) throws -> [URL] {
        progress(0.05)
        var errorBuffer = [CChar](repeating: 0, count: 512)
        let count = archive.path.withCString { source in
            directory.path.withCString { destination in
                ephone_extract_tar_gz(source, destination, &errorBuffer, errorBuffer.count)
            }
        }
        if count < 0 {
            let message = String(cString: errorBuffer)
            throw ArchiveError.decompressionFailed(message.isEmpty ? "The tar.gz archive could not be unpacked." : message)
        }
        progress(1.0)
        let archiveURL = archive.standardizedFileURL
        return files(in: directory).filter { $0.standardizedFileURL != archiveURL }
    }

    // MARK: - GZIP (single file)

    /// Decompresses a single gzip file such as a LuneOS .wic.gz disk image and
    /// writes the plain uncompressed file beside it.
    private static func gunzip(archive: URL,
                               to directory: URL,
                               progress: @escaping (Double) -> Void) throws -> [URL] {
        progress(0.05)
        let compressed: Data
        do {
            compressed = try Data(contentsOf: archive, options: .mappedIfSafe)
        } catch {
            throw ArchiveError.unreadableArchive(error.localizedDescription)
        }
        let unpacked: Data
        do {
            unpacked = try GzipArchive.unarchive(archive: compressed)
        } catch {
            throw ArchiveError.decompressionFailed("The gzip file could not be unpacked: \(error.localizedDescription)")
        }
        progress(0.9)
        let name = archive.lastPathComponent.lowercased().hasSuffix(".gz")
            ? String(archive.lastPathComponent.dropLast(3))
            : archive.lastPathComponent + ".out"
        let destination = directory.appendingPathComponent(name)
        do {
            try unpacked.write(to: destination, options: .atomic)
        } catch {
            throw ArchiveError.decompressionFailed(error.localizedDescription)
        }
        progress(1.0)
        return [destination]
    }

    // MARK: - TAR.XZ

    /// Unpacks a POSIX tar.xz (for example the UBports Ubuntu Touch rootfs)
    /// into plain files. XZ is decoded by SWCompression, then the tar stream
    /// is split into normal files. Symlinks and links are skipped so the
    /// result stays plain files that the user can edit.
    private static func untarXz(archive: URL,
                                to directory: URL,
                                progress: @escaping (Double) -> Void) throws -> [URL] {
        let compressedSize = ArchiveExtractor.fileSize(archive)
        guard compressedSize > 0, compressedSize < 1_500_000_000 else {
            throw ArchiveError.unsupportedArchive("tar.xz archives larger than 1.5 GB are not supported in memory. Unpack the file on a computer and import the files.")
        }
        progress(0.1)
        let data: Data
        do {
            data = try Data(contentsOf: archive, options: .mappedIfSafe)
        } catch {
            throw ArchiveError.unreadableArchive(error.localizedDescription)
        }
        let tarData: Data
        do {
            tarData = try XZArchive.unarchive(archive: data)
        } catch {
            throw ArchiveError.decompressionFailed("\(error)")
        }
        let entries: [TarEntry]
        do {
            entries = try TarContainer.open(container: tarData)
        } catch {
            throw ArchiveError.corruptArchive("\(error)")
        }
        progress(0.4)
        var result: [URL] = []
        for entry in entries {
            let path = try safeRelativePath(entry.info.name)
            let destination = directory.appendingPathComponent(path)
            if entry.info.type == .directory {
                try AppPaths.ensureDirectory(destination)
                continue
            }
            guard let contents = entry.data else { continue }
            try AppPaths.ensureDirectory(destination.deletingLastPathComponent())
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try contents.write(to: destination, options: .atomic)
            result.append(destination)
            if result.count % 500 == 0 {
                progress(min(0.95, 0.4 + Double(result.count) / Double(max(entries.count, 1)) * 0.55))
            }
        }
        progress(1.0)
        return result
    }

    // MARK: - Helpers

    private static func safeRelativePath(_ name: String) throws -> String {
        let normalized = name.replacingOccurrences(of: "\\", with: "/")
        var components: [String] = []
        for component in normalized.split(separator: "/", omittingEmptySubsequences: true) {
            let part = String(component)
            if part == ".." {
                throw ArchiveError.unsafePath(name)
            }
            if part == "." || part.isEmpty {
                continue
            }
            components.append(part)
        }
        guard !components.isEmpty else {
            throw ArchiveError.unsafePath(name)
        }
        return components.joined(separator: "/")
    }

    private static func read(handle: FileHandle, offset: Int64, length: Int) throws -> Data {
        guard length > 0 else { return Data() }
        try handle.seek(toOffset: UInt64(offset))
        guard let data = try handle.read(upToCount: length), data.count == length else {
            throw ArchiveError.corruptArchive("The file ended at offset \(offset).")
        }
        return data
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return data.withUnsafeBytes { buffer -> UInt16 in
            let value = buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
            return UInt16(littleEndian: value)
        }
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return data.withUnsafeBytes { buffer -> UInt32 in
            let value = buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            return UInt32(littleEndian: value)
        }
    }

    private static func readUInt64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        return data.withUnsafeBytes { buffer -> UInt64 in
            let value = buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            return UInt64(littleEndian: value)
        }
    }
}
