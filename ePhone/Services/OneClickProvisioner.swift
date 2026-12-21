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
    /// Numbers each pipeline run. reset() and a new run bump it, so old work
    /// can never publish into the fresh sheet or reuse a cancelled run.
    private var runID = 0
    /// Token of the pipeline that is allowed to publish updates.
    private var publishingToken: Int?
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
        let token = beginRun()
        publishIdleState()

        var item = preset
        var link = preset.downloadURL
        if let override = overrideURL?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            link = override
            // A custom file is not the catalogue file. Its checksum cannot
            // match, and a mismatch must not drop a good saved image.
            item.sha256 = nil
            item.md5 = nil
        }

        workQueue.async { [weak self] in
            self?.runPipeline(name: name,
                              brand: brand,
                              preset: item,
                              ramMB: ramMB,
                              storageGB: storageGB,
                              downloadLink: link,
                              localFile: nil,
                              token: token)
        }
    }

    /// Starts the pipeline with a local firmware file picked by the user.
    func importLocalFile(_ sourceURL: URL,
                         name: String,
                         brand: PhoneBrand,
                         preset: FirmwareCatalogItem,
                         ramMB: Int,
                         storageGB: Int) {
        let token = beginRun()
        publishIdleState()

        workQueue.async { [weak self] in
            self?.runPipeline(name: name,
                              brand: brand,
                              preset: preset,
                              ramMB: ramMB,
                              storageGB: storageGB,
                              downloadLink: nil,
                              localFile: sourceURL,
                              token: token)
        }
    }

    /// Cancels the running pipeline.
    func cancel() {
        setCancelled(true)
        cancelDownloader()
        publishCurrent {
            self.statusText = "Cancelling..."
        }
    }

    /// Clears the result and returns the sheet to its initial state. Any
    /// pipeline that is still running is cancelled and its late updates are
    /// dropped, so an old run can never write into the fresh sheet.
    func reset() {
        stateLock.lock()
        runID += 1
        cancelled = true
        publishingToken = nil
        stateLock.unlock()
        cancelDownloader()
        publishIdleState()
    }

    /// Starts a new run token. Old work from a previous token is ignored.
    private func beginRun() -> Int {
        stateLock.lock()
        runID += 1
        cancelled = false
        publishingToken = nil
        let token = runID
        stateLock.unlock()
        return token
    }

    // MARK: - Downloader ownership

    // `downloader` is read on the main thread (cancel, reset) and written on
    // the work queue, so every access goes through stateLock.

    /// Stores the active downloader under the lock and cancels any older one.
    private func setDownloader(_ newValue: FirmwareDownloader?) {
        stateLock.lock()
        let old = downloader
        downloader = newValue
        stateLock.unlock()
        if old !== newValue {
            old?.cancel()
        }
    }

    /// Clears the stored downloader without cancelling it.
    private func clearDownloader(_ expected: FirmwareDownloader? = nil) {
        stateLock.lock()
        if expected == nil || downloader === expected {
            downloader = nil
        }
        stateLock.unlock()
    }

    /// Stops and clears the active downloader.
    private func cancelDownloader() {
        stateLock.lock()
        let active = downloader
        downloader = nil
        stateLock.unlock()
        active?.cancel()
    }

    private func publishIdleState() {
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
                             localFile: URL?,
                             token: Int) {
        stateLock.lock()
        publishingToken = token
        stateLock.unlock()

        let id = UUID()
        let directory = AppPaths.directory(for: id)
        // The cache is written only after the whole setup succeeds. Until
        // then these hold the verified archives that stay device-local, so a
        // failure deletes every byte the attempt downloaded.
        var baseCache: (url: URL, preset: FirmwareCatalogItem, ext: String)?
        var payloadCacheURL: URL?
        var payloadCachePreset: FirmwareCatalogItem?
        var payloadCacheExt = ""

        do {
            // Step 1: folder.
            setPhase(.preparing, progress: 0.02,
                     status: "Creating an isolated device folder",
                     detail: "ePhones/\(id.uuidString)")
            appendLog("Created device folder for \(name).")
            try AppPaths.ensureDirectory(directory)
            try checkCancelled(token: token)
            // Marker for a folder that is still being set up. A launch sweep
            // removes marker folders left behind by a killed app.
            try? Data().write(to: directory.appendingPathComponent(".inprogress"), options: .atomic)

            // Every profile now reads the guest RAM from the instance through
            // GuestResources, capped by the iPhone headroom, so the library
            // card, the RAM editor and the QEMU arguments all agree.
            var instance = VirtualPhoneInstance(id: id,
                                                name: name,
                                                brand: brand,
                                                presetName: preset.title,
                                                ramMB: ramMB,
                                                storageGB: storageGB,
                                                diskImagePath: AppPaths.relativePath(for: directory.appendingPathComponent("system.img")),
                                                snapshotPath: AppPaths.relativePath(for: directory.appendingPathComponent("userdata.qcow2")),
                                                isProvisioned: false,
                                                createdAt: Date())

            // Step 2: obtain the firmware.
            // The x86 Windows ZIP (2.2 GB) is unpacked beside the download
            // into a 2.9 GB VHD. Check the peak usage plus a 256 MB margin
            // before the download starts. When the ZIP is already cached, the
            // hard link costs no extra space, so the check stays conservative.
            if let expandedMB = preset.expandedSizeMB {
                // The Windows x86 ZIP and its VHD, or the LineageOS base and
                // the raw HyperOS GSI, exist together during setup.
                let peakMB = Int64(preset.sizeMB) + Int64(expandedMB)
                let needed = peakMB * 1_048_576 + 268_435_456
                let free = AppPaths.freeSpaceBytes()
                if free > 0, free < needed {
                    throw ArchiveError.noSpaceNeeded(requiredBytes: needed, freeBytes: free)
                }
            }
            // A preset with a base VM downloads two files: the base archive
            // (the free LineageOS VM, cached and SHA-256 checked) and its own
            // payload. The one-tap HyperOS preset uses this to attach the GSI
            // to the VM. Other presets have no base and keep one download.
            let basePreset = preset.basePresetID.flatMap { FirmwareCatalog.item(withID: $0) }
            var baseFirmwareURL: URL?
            var firmwareURL: URL
            var shouldVerifyChecksum = false
            var extraURLs: [URL] = []
            if let basePreset = basePreset {
                guard let baseURL = URL(string: basePreset.downloadURL),
                      let baseScheme = baseURL.scheme?.lowercased(),
                      baseScheme == "https" || baseScheme == "http" else {
                    throw DownloadError.invalidURL(basePreset.downloadURL)
                }
                let baseExtension = Self.fileExtension(for: basePreset, url: baseURL)
                let baseDestination = directory.appendingPathComponent("base.\(baseExtension)")
                setPhase(.downloading, progress: 0.04,
                         status: "Downloading the base \(basePreset.title)",
                         detail: basePreset.displayLabel)
                if let cached = FirmwareCache.archive(for: basePreset, extension: baseExtension) {
                    try FirmwareCache.link(cached, to: baseDestination)
                    appendLog("Using the saved \(basePreset.title) image. No new download.")
                } else {
                    appendLog("Downloading the base \(basePreset.displayLabel) (\(basePreset.sizeText)).")
                    _ = try downloadFirmware(url: baseURL,
                                             destination: baseDestination,
                                             expectedBytes: Int64(basePreset.sizeMB) * 1_048_576,
                                             progressBase: 0.04,
                                             progressSpan: 0.16,
                                             token: token)
                }
                if let expected = basePreset.sha256?.lowercased(), !expected.isEmpty {
                    let actual = try Self.sha256(of: baseDestination)
                    guard actual == expected else {
                        FirmwareCache.clear()
                        throw ProvisionError.checksumMismatch(expected: expected, actual: actual)
                    }
                    appendLog("Verified the base image SHA-256.")
                    baseCache = (baseDestination, basePreset, baseExtension)
                }
                baseFirmwareURL = baseDestination
                try checkCancelled(token: token)
            }

            let payloadProgressBase = basePreset == nil ? 0.04 : 0.20
            let payloadProgressSpan = basePreset == nil ? 0.52 : 0.40
            if let localFile = localFile {
                setPhase(.downloading, progress: payloadProgressBase,
                         status: "Copying the selected firmware file",
                         detail: localFile.lastPathComponent)
                firmwareURL = try copyLocalFirmware(localFile, into: directory)
                setPhase(.downloading, progress: payloadProgressBase + 0.08,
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
                setPhase(.downloading, progress: payloadProgressBase,
                         status: basePreset == nil ? "Contacting \(url.host ?? "the server")" : "Downloading the \(preset.title) image",
                         detail: preset.displayLabel)
                // The big Android images are the same file for five brands.
                // A saved copy turns the next brand into a local link instead
                // of a second 1 GB download. The Windows x86 ZIP is cached the
                // same way: only the archive is reused, while the extracted
                // VHD is a separate file that QEMU can write. A GSI without a
                // SHA-256 (the Internet Archive copy) has no cache entry.
                if let cached = FirmwareCache.archive(for: preset, extension: extensionName) {
                    try FirmwareCache.link(cached, to: destination)
                    appendLog("Using the saved \(preset.title) image. No new download.")
                } else {
                    appendLog("Downloading \(preset.displayLabel) (\(preset.sizeText)).")
                    _ = try downloadFirmware(url: url,
                                             destination: destination,
                                             expectedBytes: Int64(preset.sizeMB) * 1_048_576,
                                             progressBase: payloadProgressBase,
                                             progressSpan: payloadProgressSpan,
                                             token: token)
                }
                firmwareURL = destination
                shouldVerifyChecksum = true
            }
            if shouldVerifyChecksum {
                if let expected = preset.sha256?.lowercased(), !expected.isEmpty {
                    let actual = try Self.sha256(of: firmwareURL)
                    guard actual == expected else {
                        // A saved copy with a bad checksum can only fail again.
                        FirmwareCache.clear()
                        throw ProvisionError.checksumMismatch(expected: expected, actual: actual)
                    }
                    appendLog("Verified the SHA-256 checksum.")
                    payloadCacheURL = firmwareURL
                    payloadCachePreset = preset
                    payloadCacheExt = firmwareURL.pathExtension
                } else if let expected = preset.md5?.lowercased(), !expected.isEmpty {
                    // The Internet Archive item publishes an MD5, not a
                    // SHA-256. The downloaded file must match it.
                    let actual = try Self.md5(of: firmwareURL)
                    guard actual == expected else {
                        throw ProvisionError.checksumMismatch(expected: expected, actual: actual)
                    }
                    appendLog("Verified the MD5 checksum.")
                }
            }
            // Extra files for presets that need more than one download
            // (Ubuntu Touch: the device package and the keyring). Each file
            // is checked against its own SHA-256 before use.
            if localFile == nil, !preset.extraFiles.isEmpty {
                for (index, extra) in preset.extraFiles.enumerated() {
                    guard let extraURL = URL(string: extra.url),
                          let scheme = extraURL.scheme?.lowercased(),
                          scheme == "https" || scheme == "http" else {
                        throw DownloadError.invalidURL(extra.url)
                    }
                    let extraDestination = directory.appendingPathComponent("extra-\(extra.fileName)")
                    let start = payloadProgressBase + payloadProgressSpan + Double(index) * 0.012
                    setPhase(.downloading, progress: start,
                             status: "Downloading \(extra.fileName)",
                             detail: preset.displayLabel)
                    appendLog("Downloading \(extra.fileName) (\(extra.sizeMB) MB).")
                    _ = try downloadFirmware(url: extraURL,
                                             destination: extraDestination,
                                             expectedBytes: Int64(extra.sizeMB) * 1_048_576,
                                             progressBase: start,
                                             progressSpan: 0.012,
                                             token: token)
                    let actual = try Self.sha256(of: extraDestination)
                    guard actual == extra.sha256.lowercased() else {
                        throw ProvisionError.checksumMismatch(expected: extra.sha256, actual: actual)
                    }
                    appendLog("Verified the SHA-256 of \(extra.fileName).")
                    extraURLs.append(extraDestination)
                }
            }
            try checkCancelled(token: token)

            // Step 3: extract. A base archive unpacks into vda.qcow2,
            // vdb.qcow2 and efi_vars.fd. A raw payload (an .img GSI) is kept
            // as the downloaded file and moved later, so a 6 GB image is not
            // copied a second time on the phone.
            var extracted: [URL] = []
            let hasBase = baseFirmwareURL != nil
            if let baseFirmwareURL = baseFirmwareURL {
                setPhase(.extracting, progress: 0.60,
                         status: "Extracting the base \(baseFirmwareURL.lastPathComponent)",
                         detail: "Reading the archive with a streaming decoder")
                appendLog("Extracting the base VM archive...")
                let baseFiles = try ArchiveExtractor.extract(archive: baseFirmwareURL, to: directory) { [weak self] fraction in
                    let mapped = 0.60 + (fraction * 0.08)
                    self?.updateProgress(mapped, detail: "Extracted base \(Int(fraction * 100))%")
                }
                extracted += baseFiles
                appendLog("Extracted \(baseFiles.count) base file(s).")
                // Keep the archive until the setup succeeds; then it becomes
                // the cache entry and the device copy is removed.
                try checkCancelled(token: token)
            }
            let payloadExtractStart = hasBase ? 0.68 : 0.58
            let payloadExtractSpan = hasBase ? 0.10 : 0.16
            // Plain-file presets (Ubuntu Touch, LuneOS, Firefox OS, BlackBerry 10)
            // keep everything under their own sub-folder as editable files.
            let payloadDir = preset.plainFolder.isEmpty ? directory : directory.appendingPathComponent(preset.plainFolder)
            setPhase(.extracting, progress: payloadExtractStart,
                     status: "Extracting \(firmwareURL.lastPathComponent)",
                     detail: "Reading the archive with a streaming decoder")
            appendLog("Extracting firmware archive...")
            if ArchiveExtractor.kind(for: firmwareURL) == .raw {
                if preset.plainFolder.isEmpty {
                    extracted += [firmwareURL]
                } else {
                    try AppPaths.ensureDirectory(payloadDir)
                    let moved = payloadDir.appendingPathComponent(firmwareURL.lastPathComponent)
                    if firmwareURL.standardizedFileURL != moved.standardizedFileURL {
                        if FileManager.default.fileExists(atPath: moved.path) {
                            try FileManager.default.removeItem(at: moved)
                        }
                        try FileManager.default.moveItem(at: firmwareURL, to: moved)
                    }
                    extracted += [moved]
                    if let cachedURL = payloadCacheURL,
                       cachedURL.standardizedFileURL == firmwareURL.standardizedFileURL {
                        payloadCacheURL = moved
                    }
                }
                appendLog("Kept the raw image \(firmwareURL.lastPathComponent).")
            } else {
                let payloadFiles = try ArchiveExtractor.extract(archive: firmwareURL, to: payloadDir) { [weak self] fraction in
                    let mapped = payloadExtractStart + (fraction * payloadExtractSpan)
                    self?.updateProgress(mapped, detail: "Extracted \(Int(fraction * 100))%")
                }
                extracted += payloadFiles
                appendLog("Extracted \(payloadFiles.count) file(s).")
            }
            for (index, extraURL) in extraURLs.enumerated() {
                let folder = preset.extraFiles.indices.contains(index) ? preset.extraFiles[index].folder : "extra"
                let destinationDir = directory.appendingPathComponent(folder)
                setPhase(.extracting, progress: payloadExtractStart + payloadExtractSpan,
                         status: "Unpacking \(extraURL.lastPathComponent)",
                         detail: "Plain files")
                let extraFiles = try ArchiveExtractor.extract(archive: extraURL, to: destinationDir) { _ in }
                extracted += extraFiles
                appendLog("Unpacked \(extraFiles.count) file(s) from \(extraURL.lastPathComponent).")
                try? FileManager.default.removeItem(at: extraURL)
            }
            try checkCancelled(token: token)

            // Step 4: brand specific installation.
            setPhase(.installing, progress: 0.78,
                     status: "Preparing the \(brand.displayName) boot chain",
                     detail: "Creating virtual disks and boot arguments")
            var manifest = try FirmwareInstaller.install(instance: instance,
                                                         catalogItem: preset,
                                                         directory: directory,
                                                         extracted: extracted,
                                                         log: { [weak self] message in
                                                             self?.appendLog(message)
                                                         })
            if hasBase {
                // Attach the payload as the third disk (vdc). The LineageOS
                // boot menu offers it there. Use the biggest .img from the
                // payload, never the base disks.
                let baseNames: Set<String> = ["vda.qcow2", "vdb.qcow2", "efi_vars.fd"]
                let payloadFiles = extracted.filter {
                    !baseNames.contains($0.lastPathComponent.lowercased())
                }
                var gsi = payloadFiles
                    .filter { $0.pathExtension.lowercased() == "img" && !$0.hasDirectoryPath }
                    .sorted { ArchiveExtractor.fileSize($0) > ArchiveExtractor.fileSize($1) }
                    .first
                if gsi == nil,
                   firmwareURL.pathExtension.lowercased() == "img",
                   FileManager.default.fileExists(atPath: firmwareURL.path) {
                    gsi = firmwareURL
                }
                guard var gsiURL = gsi else {
                    throw GSIImportError.noImageFound
                }
                let finalGSI = directory.appendingPathComponent(GSIImporter.fileName)
                let movedGSI = gsiURL
                if gsiURL.standardizedFileURL != finalGSI.standardizedFileURL {
                    if FileManager.default.fileExists(atPath: finalGSI.path) {
                        try FileManager.default.removeItem(at: finalGSI)
                    }
                    // Move, not copy: the image is several gigabytes.
                    try FileManager.default.moveItem(at: gsiURL, to: finalGSI)
                }
                gsiURL = finalGSI
                if let cachedURL = payloadCacheURL,
                   cachedURL.standardizedFileURL == movedGSI.standardizedFileURL {
                    payloadCacheURL = finalGSI
                }
                if AndroidSparseImage.isSparse(gsiURL) {
                    appendLog("The GSI is sparse. Converting it to raw...")
                    let raw = directory.appendingPathComponent("gsi-raw.img")
                    try? FileManager.default.removeItem(at: raw)
                    try AndroidSparseImage.convert(gsiURL, to: raw)
                    try? FileManager.default.removeItem(at: gsiURL)
                    try FileManager.default.moveItem(at: raw, to: gsiURL)
                    // The converted file has new bytes, so it is not the
                    // catalogue download and must not be cached under its SHA.
                    payloadCacheURL = nil
                    payloadCachePreset = nil
                }
                let gsiBytes = ArchiveExtractor.fileSize(gsiURL)
                guard gsiBytes > 200 * 1_048_576 else {
                    throw GSIImportError.imageTooSmall(gsiBytes)
                }
                appendLog("System image: \(ByteCountFormatter.string(fromByteCount: gsiBytes, countStyle: .file)).")
                manifest.gsiDisk = GSIImporter.fileName
                let systemName = preset.guestSystem ?? "Android GSI"
                let gsiNotes = [
                    "The guest system is \(systemName), an unofficial community GSI port. ePhone links to it and does not host it. The vendor's firmware terms apply and no open licence is granted.",
                    "The base is the free LineageOS 24 VM, which supplies the kernel, the two disks and the boot menu. The \(systemName) image is attached as the third disk (vdc).",
                    "Tap Boot. In the LineageOS boot menu, open Settings and set SELinux to Permissive. Then open Advanced options and choose Boot GSI from /dev/block/vdc. With a GSI attached, the VM uses up to 8 cores, never more than the iPhone has. Its RAM comes from the phone's Guest RAM setting (up to 4 GB), capped by the memory headroom iOS reports for the app. Change it from the phone card.",
                    "No \(systemName) boot in ePhone has been seen. The ePhone core is an interpreter, not JIT, so it can be very slow or stop. This preset is experimental and unproven."
                ]
                manifest.notes.insert(contentsOf: gsiNotes, at: 0)
                appendLog("Attached the \(systemName) GSI as the third disk (vdc).")
            }
            try manifest.save(to: directory)

            instance.diskImagePath = AppPaths.relativePath(for: directory.appendingPathComponent(manifest.primaryDisk))
            if let snapshotDisk = manifest.snapshotDisk {
                instance.snapshotPath = AppPaths.relativePath(for: directory.appendingPathComponent(snapshotDisk))
            } else if let userData = manifest.userDataDisk {
                instance.snapshotPath = AppPaths.relativePath(for: directory.appendingPathComponent(userData))
            }
            appendLog("Boot manifest written.")
            try checkCancelled(token: token)

            // Step 5: finalize.
            setPhase(.finalizing, progress: 0.95,
                     status: "Saving the device",
                     detail: "Writing instance.json")
            instance.isProvisioned = true
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(instance)
            try data.write(to: directory.appendingPathComponent("instance.json"), options: .atomic)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(".inprogress"))

            // Setup succeeded. Only now save the verified archives for the
            // next phone, then drop the device-folder copies.
            if let base = baseCache, FileManager.default.fileExists(atPath: base.url.path) {
                FirmwareCache.adopt(base.url, preset: base.preset, extension: base.ext,
                                    log: { [weak self] message in self?.appendLog(message) })
                try? FileManager.default.removeItem(at: base.url)
            }
            if let cachedURL = payloadCacheURL, let cachedPreset = payloadCachePreset,
               FileManager.default.fileExists(atPath: cachedURL.path) {
                let ext = payloadCacheExt.isEmpty ? cachedURL.pathExtension : payloadCacheExt
                FirmwareCache.adopt(cachedURL, preset: cachedPreset, extension: ext,
                                    log: { [weak self] message in self?.appendLog(message) })
            }
            try? FileManager.default.removeItem(at: firmwareURL)
            appendLog("Setup finished. Boot needs a compatible QEMU core and a bootable image.")

            publishCurrent {
                self.phase = .completed
                self.progress = 1.0
                self.statusText = "\(instance.name) setup finished"
                self.detailText = "Boot needs a compatible QEMU core and a bootable image."
                self.speedText = ""
                self.createdInstance = instance
                self.clearDownloader()
            }
        } catch {
            if isCurrent(token: token) {
                cancelDownloader()
            }
            // A failed, cancelled or superseded setup leaves nothing behind:
            // no device folder, no cached archive and no partial download.
            removeDirectory(directory)

            let message = error.localizedDescription
            publishCurrent {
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

    /// Removes a failed device folder and retries briefly so a file that was
    /// just closed cannot leave the folder behind.
    private func removeDirectory(_ url: URL) {
        let fm = FileManager.default
        for attempt in 0..<3 {
            if !fm.fileExists(atPath: url.path) {
                return
            }
            do {
                try fm.removeItem(at: url)
                return
            } catch {
                if attempt == 2 {
                    appendLog("Could not remove the unfinished phone folder: \(error.localizedDescription)")
                } else {
                    usleep(150_000)
                }
            }
        }
    }

    // MARK: - Download

    private func downloadFirmware(url: URL,
                                  destination: URL,
                                  expectedBytes: Int64,
                                  progressBase: Double = 0.04,
                                  progressSpan: Double = 0.52,
                                  token: Int) throws -> URL {
        try AppPaths.ensureDirectory(destination.deletingLastPathComponent())

        let downloader = FirmwareDownloader()
        setDownloader(downloader)
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<URL, Error>?

        downloader.download(from: url, to: destination, progress: { [weak self] received, expected, bytesPerSecond in
            let total = expected > 0 ? expected : expectedBytes
            let fraction = total > 0 ? min(1.0, Double(received) / Double(total)) : 0
            let mapped = progressBase + (fraction * progressSpan)
            let speed = bytesPerSecond > 0
                ? String(format: "%.2f MB/s", bytesPerSecond / 1_048_576)
                : "Receiving..."
            let sizeText = "\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) of \(total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "unknown size")"
            let status = "Downloading \(url.lastPathComponent)"
            DispatchQueue.main.async {
                guard let self = self, self.isCurrent(token: token) else { return }
                self.updateProgressLocked(mapped, status: status, detail: sizeText, speed: speed)
            }
        }, completion: { downloadResult in
            result = downloadResult
            semaphore.signal()
        })

        while semaphore.wait(timeout: .now() + 0.5) == .timedOut {
            if isCancelled(token: token) {
                downloader.cancel()
                semaphore.wait()
                break
            }
        }

        clearDownloader(downloader)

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

    private static func md5(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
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
        case .tarXz:
            return "tar.xz"
        case .gz:
            return "gz"
        case .raw:
            return preset.brand.firmwareFormat.rawValue
        }
    }

    // MARK: - State helpers

    private func publish(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    /// Publishes a pipeline update only while its run is still the current
    /// one. The token is checked again on the main thread, so a reset or a
    /// new run cannot be overwritten by late work from an older pipeline.
    private func publishCurrent(_ block: @escaping () -> Void) {
        stateLock.lock()
        let token = publishingToken
        stateLock.unlock()
        // No run owns the sheet (after reset or before a run starts): drop
        // the update. The work queue is serial, so an older pipeline's catch
        // block always runs before the next pipeline can claim the token.
        guard let activeToken = token else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let stillCurrent = (activeToken == self.runID)
            self.stateLock.unlock()
            guard stillCurrent else { return }
            block()
        }
    }

    private func setPhase(_ phase: Phase,
                          progress: Double,
                          status: String,
                          detail: String,
                          speed: String = "") {
        publishCurrent {
            self.phase = phase
            self.progress = progress
            self.statusText = status
            self.detailText = detail
            self.speedText = speed
        }
    }

    private func updateProgress(_ progress: Double, detail: String) {
        publishCurrent {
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
        publishCurrent {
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

    private func isCancelled(token: Int) -> Bool {
        stateLock.lock()
        let value = cancelled || token != runID
        stateLock.unlock()
        return value
    }

    private func isCurrent(token: Int) -> Bool {
        stateLock.lock()
        let current = (token == runID) && !cancelled
        stateLock.unlock()
        return current
    }

    private func checkCancelled(token: Int) throws {
        if isCancelled(token: token) {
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
