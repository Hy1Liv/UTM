//
//  OneClickProvisioner.swift
//  ePhone
//
//  Runs the five-step one-click pipeline:
//    1. create the device folder
//    2. download the firmware with live progress
//    3. extract the archive and create virtual disks
//    4. install the brand specific boot files
//    5. write instance.json and mark the device provisioned
//

import Foundation
import CryptoKit

enum ProvisionError: LocalizedError {
    case checksumMismatch(expected: String, actual: String)

    var errorDescription: String? {
        switch self {
        case .checksumMismatch(let expected, let actual):
            return "The image checksum does not match. Expected \(expected), got \(actual). Delete the download and try again."
        }
    }
}

final class OneClickProvisioner: NSObject, ObservableObject {

    enum Phase: String, Equatable {
        case idle
        case preparing
        case downloading
        case extracting
        case installing
        case finalizing
        case completed
        case failed

        var stepNumber: Int {
            switch self {
            case .idle: return 0
            case .preparing: return 1
            case .downloading: return 2
            case .extracting: return 3
            case .installing: return 4
            case .finalizing, .completed: return 5
            case .failed: return 0
            }
        }

        var title: String {
            switch self {
            case .idle: return "Ready"
            case .preparing: return "Step 1 of 5 · Device folder"
            case .downloading: return "Step 2 of 5 · Downloading firmware"
            case .extracting: return "Step 3 of 5 · Extracting and building disks"
            case .installing: return "Step 4 of 5 · Installing boot files"
            case .finalizing: return "Step 5 of 5 · Finalizing"
            case .completed: return "Setup finished"
            case .failed: return "Setup failed"
            }
        }

        var isBusy: Bool {
            switch self {
            case .preparing, .downloading, .extracting, .installing, .finalizing:
                return true
            default:
                return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusText = "Choose a brand and preset to create an ePhone."
    @Published private(set) var detailText = ""
    @Published private(set) var speedText = ""
    @Published private(set) var logLines: [String] = []
    @Published private(set) var createdInstance: VirtualPhoneInstance?
    @Published private(set) var errorMessage: String?

    private let workQueue = DispatchQueue(label: "com.ephone.provisioner", qos: .userInitiated)
    private let stateLock = NSLock()
    private var cancelled = false
    private var downloader: FirmwareDownloader?

    var isBusy: Bool { phase.isBusy }

    // MARK: - Public API

    /// Starts the one-click pipeline for a new device.
    func createPhone(name: String,
                     brand: PhoneBrand,
                     preset: FirmwareCatalogItem,
                     ramMB: Int,
                     storageGB: Int,
                     overrideURL: String?) {
        reset()
        setCancelled(false)

        var item = preset
        var link = preset.downloadURL
        if let override = overrideURL?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            link = override
            // A custom file is not the catalogue file. Its checksum cannot
            // match, and a mismatch must not drop a good saved image.
            item.sha256 = nil
        }

        workQueue.async { [weak self] in
            self?.runPipeline(name: name,
                              brand: brand,
                              preset: item,
                              ramMB: ramMB,
                              storageGB: storageGB,
                              downloadLink: link,
                              localFile: nil)
        }
    }

    /// Starts the pipeline with a local firmware file picked by the user.
    func importLocalFile(_ sourceURL: URL,
                         name: String,
                         brand: PhoneBrand,
                         preset: FirmwareCatalogItem,
                         ramMB: Int,
                         storageGB: Int) {
        reset()
        setCancelled(false)

        workQueue.async { [weak self] in
            self?.runPipeline(name: name,
                              brand: brand,
                              preset: preset,
                              ramMB: ramMB,
                              storageGB: storageGB,
                              downloadLink: nil,
                              localFile: sourceURL)
        }
    }

    /// Cancels the running pipeline.
    func cancel() {
        setCancelled(true)
        downloader?.cancel()
        publish {
            self.statusText = "Cancelling..."
        }
    }

    /// Clears the result and returns the sheet to its initial state.
    func reset() {
        downloader?.cancel()
        downloader = nil
        setCancelled(false)
        publish {
            self.phase = .idle
            self.progress = 0
            self.statusText = "Choose a brand and preset to create an ePhone."
            self.detailText = ""
            self.speedText = ""
            self.logLines = []
            self.createdInstance = nil
            self.errorMessage = nil
        }
    }

    // MARK: - Pipeline

    private func runPipeline(name: String,
                             brand: PhoneBrand,
                             preset: FirmwareCatalogItem,
                             ramMB: Int,
                             storageGB: Int,
                             downloadLink: String?,
                             localFile: URL?) {
        let id = UUID()
        let directory = AppPaths.directory(for: id)

        do {
            // Step 1: folder.
            setPhase(.preparing, progress: 0.02,
                     status: "Creating an isolated device folder",
                     detail: "ePhones/\(id.uuidString)")
            appendLog("Created device folder for \(name).")
            try AppPaths.ensureDirectory(directory)
            try checkCancelled()

            // A ready VM has a fixed memory size. Store the value the guest
            // really gets, so the library card does not show a larger one.
            let storedRAM = preset.shipsOwnDisks ? min(ramMB, 2048) : ramMB
            var instance = VirtualPhoneInstance(id: id,
                                                name: name,
                                                brand: brand,
                                                presetName: preset.title,
                                                ramMB: storedRAM,
                                                storageGB: storageGB,
                                                diskImagePath: AppPaths.relativePath(for: directory.appendingPathComponent("system.img")),
                                                snapshotPath: AppPaths.relativePath(for: directory.appendingPathComponent("userdata.qcow2")),
                                                isProvisioned: false,
                                                createdAt: Date())

            // Step 2: obtain the firmware.
            // The x86 Windows ZIP (2.2 GB) is unpacked beside the download
            // into a 2.9 GB VHD. Check the peak usage plus a 256 MB margin
            // before the download starts.
            if preset.guestArchitecture == .x86 {
                let peakMB = Int64(preset.sizeMB) + Int64(preset.expandedSizeMB ?? 0)
                let needed = peakMB * 1_048_576 + 268_435_456
                let free = AppPaths.freeSpaceBytes()
                if free > 0, free < needed {
                    throw ArchiveError.noSpaceNeeded(requiredBytes: needed, freeBytes: free)
                }
            }
            let firmwareURL: URL
            var shouldVerifyChecksum = false
            if let localFile = localFile {
                setPhase(.downloading, progress: 0.10,
                         status: "Copying the selected firmware file",
                         detail: localFile.lastPathComponent)
                firmwareURL = try copyLocalFirmware(localFile, into: directory)
                setPhase(.downloading, progress: 0.55,
                         status: "Firmware file ready",
                         detail: firmwareURL.lastPathComponent)
                appendLog("Imported \(firmwareURL.lastPathComponent).")
            } else {
                guard let link = downloadLink, let url = URL(string: link),
                      let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                    throw DownloadError.invalidURL(downloadLink ?? "empty")
                }
                let extensionName = Self.fileExtension(for: preset, url: url)
                let destination = directory.appendingPathComponent("firmware.\(extensionName)")
                setPhase(.downloading, progress: 0.04,
                         status: "Contacting \(url.host ?? "the server")",
                         detail: preset.displayLabel)
                // The big Android images are the same file for five brands.
                // A saved copy turns the next brand into a local link instead
                // of a second 1 GB download. A raw x86 Windows VHD is not
                // cached: QEMU writes to it, so a hard link would mutate the
                // saved copy.
                let canCache = preset.guestArchitecture != .x86
                if canCache, let cached = FirmwareCache.archive(for: preset, extension: extensionName) {
                    try FirmwareCache.link(cached, to: destination)
                    appendLog("Using the saved \(preset.title) image. No new download.")
                } else {
                    appendLog("Downloading \(preset.displayLabel) (\(preset.sizeText)).")
                    _ = try downloadFirmware(url: url,
                                             destination: destination,
                                             expectedBytes: Int64(preset.sizeMB) * 1_048_576)
                }
                firmwareURL = destination
                shouldVerifyChecksum = true
            }
            if shouldVerifyChecksum, let expected = preset.sha256?.lowercased(), !expected.isEmpty {
                let actual = try Self.sha256(of: firmwareURL)
                guard actual == expected else {
                    // A saved copy with a bad checksum can only fail again.
                    FirmwareCache.clear()
                    throw ProvisionError.checksumMismatch(expected: expected, actual: actual)
                }
                appendLog("Verified the SHA-256 checksum.")
                if preset.guestArchitecture != .x86 {
                    FirmwareCache.adopt(firmwareURL,
                                        preset: preset,
                                        extension: firmwareURL.pathExtension,
                                        log: { [weak self] message in self?.appendLog(message) })
                }
            }
            try checkCancelled()

            // Step 3: extract.
            setPhase(.extracting, progress: 0.58,
                     status: "Extracting \(firmwareURL.lastPathComponent)",
                     detail: "Reading the archive with a streaming decoder")
            appendLog("Extracting firmware archive...")
            let extracted = try ArchiveExtractor.extract(archive: firmwareURL, to: directory) { [weak self] fraction in
                let mapped = 0.58 + (fraction * 0.16)
                self?.updateProgress(mapped, detail: "Extracted \(Int(fraction * 100))%")
            }
            appendLog("Extracted \(extracted.count) file(s).")
            try checkCancelled()

            // Step 4: brand specific installation.
            setPhase(.installing, progress: 0.78,
                     status: "Preparing the \(brand.displayName) boot chain",
                     detail: "Creating virtual disks and boot arguments")
            let manifest = try FirmwareInstaller.install(instance: instance,
                                                         catalogItem: preset,
                                                         directory: directory,
                                                         extracted: extracted,
                                                         log: { [weak self] message in
                                                             self?.appendLog(message)
                                                         })
            try manifest.save(to: directory)

            instance.diskImagePath = AppPaths.relativePath(for: directory.appendingPathComponent(manifest.primaryDisk))
            if let snapshotDisk = manifest.snapshotDisk {
                instance.snapshotPath = AppPaths.relativePath(for: directory.appendingPathComponent(snapshotDisk))
            } else if let userData = manifest.userDataDisk {
                instance.snapshotPath = AppPaths.relativePath(for: directory.appendingPathComponent(userData))
            }
            appendLog("Boot manifest written.")
            try checkCancelled()

            // Step 5: finalize.
            setPhase(.finalizing, progress: 0.95,
                     status: "Saving the device",
                     detail: "Writing instance.json")
            instance.isProvisioned = true
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(instance)
            try data.write(to: directory.appendingPathComponent("instance.json"), options: .atomic)

            try? FileManager.default.removeItem(at: firmwareURL)
            appendLog("Setup finished. Boot needs a compatible QEMU core and a bootable image.")

            publish {
                self.phase = .completed
                self.progress = 1.0
                self.statusText = "\(instance.name) setup finished"
                self.detailText = "Boot needs a compatible QEMU core and a bootable image."
                self.speedText = ""
                self.createdInstance = instance
                self.downloader = nil
            }
        } catch {
            downloader?.cancel()
            downloader = nil
            try? FileManager.default.removeItem(at: directory)

            let message = error.localizedDescription
            publish {
                self.phase = .failed
                self.progress = 0
                self.statusText = "Setup stopped"
                self.detailText = message
                self.speedText = ""
                self.errorMessage = message
                self.logLines.append("Error: \(message)")
            }
        }
    }

    // MARK: - Download

    private func downloadFirmware(url: URL,
                                  destination: URL,
                                  expectedBytes: Int64) throws -> URL {
        try AppPaths.ensureDirectory(destination.deletingLastPathComponent())

        let downloader = FirmwareDownloader()
        self.downloader = downloader
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<URL, Error>?

        downloader.download(from: url, to: destination, progress: { [weak self] received, expected, bytesPerSecond in
            let total = expected > 0 ? expected : expectedBytes
            let fraction = total > 0 ? min(1.0, Double(received) / Double(total)) : 0
            let mapped = 0.04 + (fraction * 0.52)
            let speed = bytesPerSecond > 0
                ? String(format: "%.2f MB/s", bytesPerSecond / 1_048_576)
                : "Receiving..."
            let sizeText = "\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) of \(total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "unknown size")"
            let status = "Downloading \(url.lastPathComponent)"
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.updateProgressLocked(mapped, status: status, detail: sizeText, speed: speed)
            }
        }, completion: { downloadResult in
            result = downloadResult
            semaphore.signal()
        })

        while semaphore.wait(timeout: .now() + 0.5) == .timedOut {
            if isCancelled() {
                downloader.cancel()
                semaphore.wait()
                break
            }
        }

        self.downloader = nil

        guard let finalResult = result else {
            throw DownloadError.cancelled
        }
        switch finalResult {
        case .success(let file):
            let size = ArchiveExtractor.fileSize(file)
            appendLog("Download finished (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))).")
            return file
        case .failure(let error):
            throw error
        }
    }

    private func copyLocalFirmware(_ source: URL, into directory: URL) throws -> URL {
        let didAccess = source.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                source.stopAccessingSecurityScopedResource()
            }
        }

        let extensionName = source.pathExtension.isEmpty ? "img" : source.pathExtension.lowercased()
        let destination = directory.appendingPathComponent("firmware.\(extensionName)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func fileExtension(for preset: FirmwareCatalogItem, url: URL) -> String {
        let extensionName = url.pathExtension.lowercased()
        let known = ["zip", "ipsw", "xz", "img", "bin", "qcow2", "iso", "vhd", "vhdx", "tar", "gz"]
        if known.contains(extensionName) {
            return extensionName
        }
        switch preset.archiveType {
        case .zip:
            return "zip"
        case .xz:
            return "xz"
        case .tarGz:
            return "tar.gz"
        case .raw:
            return preset.brand.firmwareFormat.rawValue
        }
    }

    // MARK: - State helpers

    private func publish(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    private func setPhase(_ phase: Phase,
                          progress: Double,
                          status: String,
                          detail: String,
                          speed: String = "") {
        publish {
            self.phase = phase
            self.progress = progress
            self.statusText = status
            self.detailText = detail
            self.speedText = speed
        }
    }

    private func updateProgress(_ progress: Double, detail: String) {
        publish {
            self.progress = min(1.0, max(0.0, progress))
            self.detailText = detail
        }
    }

    private func updateProgressLocked(_ progress: Double,
                                      status: String,
                                      detail: String,
                                      speed: String) {
        self.progress = min(1.0, max(0.0, progress))
        self.statusText = status
        self.detailText = detail
        self.speedText = speed
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        publish {
            self.logLines.append(line)
            if self.logLines.count > 250 {
                self.logLines.removeFirst(self.logLines.count - 250)
            }
        }
    }

    private func setCancelled(_ value: Bool) {
        stateLock.lock()
        cancelled = value
        stateLock.unlock()
    }

    private func isCancelled() -> Bool {
        stateLock.lock()
        let value = cancelled
        stateLock.unlock()
        return value
    }

    private func checkCancelled() throws {
        if isCancelled() {
            throw DownloadError.cancelled
        }
    }
}

// MARK: - Image cache

/// Keeps one verified firmware archive between device setups.
///
/// The Pixel, Galaxy, Redmi, Huawei and Fire tiles all use the same LineageOS
/// image. Without this cache each new brand downloads another 1 GB. With it the
/// next phone links the saved file, which costs no extra space.
enum FirmwareCache {
    /// Folder that holds the saved archive.
    static var directory: URL {
        AppPaths.documents.appendingPathComponent("FirmwareCache", isDirectory: true)
    }

    /// Saved archive for a preset, when a complete copy exists.
    static func archive(for preset: FirmwareCatalogItem, extension ext: String) -> URL? {
        guard let url = url(for: preset, extension: ext),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let size = ArchiveExtractor.fileSize(url)
        let expected = Int64(preset.sizeMB) * 1_048_576
        let tolerance = max(Int64(4) * 1_048_576, expected / 50)
        guard size > 0, abs(size - expected) <= tolerance else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }

    /// Path of the saved archive. Nil when the preset has no checksum, because
    /// an unchecked file must not be reused.
    static func url(for preset: FirmwareCatalogItem, extension ext: String) -> URL? {
        guard let sha = preset.sha256?.lowercased(), !sha.isEmpty, !ext.isEmpty else { return nil }
        return directory.appendingPathComponent("\(sha).\(ext.lowercased())")
    }

    /// Links a saved archive into the device folder. A hard link shares the
    /// data, so the copy costs no space. A copy is the fallback.
    static func link(_ source: URL, to destination: URL) throws {
        try AppPaths.ensureDirectory(destination.deletingLastPathComponent())
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        do {
            try FileManager.default.linkItem(at: source, to: destination)
        } catch {
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    /// Keeps a fresh, verified download for the next brand, so the setup does
    /// not download the same 1 GB again. The device file stays in place.
    static func adopt(_ archive: URL,
                      preset: FirmwareCatalogItem,
                      extension ext: String,
                      log: (String) -> Void) {
        guard let target = url(for: preset, extension: ext) else { return }
        guard archive.standardizedFileURL != target.standardizedFileURL else { return }
        do {
            try AppPaths.ensureDirectory(directory)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.linkItem(at: archive, to: target)
            prune(keeping: target)
            log("Saved the image for the next brand. It is not downloaded again.")
        } catch {
            // The setup still works from the device folder. A failed cache
            // write must not stop it.
        }
    }

    /// Deletes every saved archive, after a checksum mismatch.
    static func clear() {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                       includingPropertiesForKeys: nil) else {
            return
        }
        for entry in entries {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// Keeps one archive only, so the cache has a clear size limit.
    private static func prune(keeping keep: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                       includingPropertiesForKeys: nil) else {
            return
        }
        for entry in entries where entry.standardizedFileURL != keep.standardizedFileURL {
            try? FileManager.default.removeItem(at: entry)
        }
    }
}
