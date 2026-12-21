//
//  LibraryStore.swift
//  ePhone
//
//  Persists the virtual phone library under Documents/ePhones.
//

import Foundation

enum LibraryStoreError: LocalizedError {
    case cannotClone(String)

    var errorDescription: String? {
        switch self {
        case .cannotClone(let detail):
            return "Cannot clone the device: \(detail)"
        }
    }
}

/// Counts from one tap RAM optimisation across the library.
struct RAMOptimisationSummary {
    var updated = 0
    var unchanged = 0
    var skipped = 0
    var failed = 0
    var firstError: String?
}

final class LibraryStore: ObservableObject {
    @Published private(set) var instances: [VirtualPhoneInstance] = []
    @Published private(set) var lastError: String?
    /// Message for the one-time RAM tuning banner shown after an update.
    @Published var autotuneNotice: String?

    private let fileManager = FileManager.default
    private static let ramAutotuneKey = "ephone.ramAutotuneBuild"

    init() {
        reload(cleanupOrphans: true)
    }

    /// Scans the library folder and loads every instance.json. On app launch
    /// (`cleanupOrphans`) it also removes device folders that never got an
    /// instance.json (an interrupted setup) and old download temp files, so a
    /// failed download cannot hold storage.
    func reload(cleanupOrphans: Bool = false) {
        do {
            try AppPaths.ensureDirectory(AppPaths.ephonesRoot)
            let folders = try fileManager.contentsOfDirectory(at: AppPaths.ephonesRoot,
                                                              includingPropertiesForKeys: [.isDirectoryKey],
                                                              options: [.skipsHiddenFiles])
            var loaded: [VirtualPhoneInstance] = []
            for folder in folders {
                let values = try? folder.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory == true else { continue }
                let instanceURL = folder.appendingPathComponent("instance.json")
                let hasManifest = fileManager.fileExists(atPath: instanceURL.path)
                let decoded = (try? Data(contentsOf: instanceURL)).flatMap {
                    try? JSONDecoder().decode(VirtualPhoneInstance.self, from: $0)
                }
                guard let instance = decoded else {
                    // Remove only a folder that never got a manifest or was
                    // still being set up (.inprogress marker). A manifest that
                    // exists but cannot be read is kept, because the folder
                    // may hold a phone's disks and data.
                    let marker = folder.appendingPathComponent(".inprogress")
                    if cleanupOrphans, !hasManifest || fileManager.fileExists(atPath: marker.path) {
                        try? fileManager.removeItem(at: folder)
                    }
                    continue
                }
                // A completed phone should not keep the in-progress marker.
                let marker = folder.appendingPathComponent(".inprogress")
                if fileManager.fileExists(atPath: marker.path) {
                    try? fileManager.removeItem(at: marker)
                }
                loaded.append(instance)
            }
            if cleanupOrphans {
                sweepDownloadTemps()
            }
            instances = loaded.sorted { $0.createdAt > $1.createdAt }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Removes leftover URLSession download files (CFNetworkDownload_*) that
    /// an interrupted download left in the temp folder. Files newer than one
    /// hour are kept because a download that is still running may use them.
    private func sweepDownloadTemps() {
        let tmp = fileManager.temporaryDirectory
        guard let entries = try? fileManager.contentsOfDirectory(at: tmp,
                                                                 includingPropertiesForKeys: [.contentModificationDateKey],
                                                                 options: []) else {
            return
        }
        let cutoff = Date().addingTimeInterval(-3600)
        for entry in entries {
            let name = entry.lastPathComponent
            guard name.hasPrefix("CFNetworkDownload_") || entry.pathExtension.lowercased() == "download" else {
                continue
            }
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
            if let modified = values?.contentModificationDate, modified < cutoff {
                try? fileManager.removeItem(at: entry)
            }
        }
    }

    /// Adds or replaces an instance and writes instance.json.
    func save(_ instance: VirtualPhoneInstance) {
        do {
            try AppPaths.ensureDirectory(instance.directoryURL)
            let data = try JSONEncoder().encode(instance)
            try data.write(to: instance.directoryURL.appendingPathComponent("instance.json"), options: .atomic)
            if let index = instances.firstIndex(where: { $0.id == instance.id }) {
                instances[index] = instance
            } else {
                instances.insert(instance, at: 0)
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Deletes the instance and its folder. Returns true when the folder is
    /// gone. On failure the item stays in the list and `lastError` says why.
    @discardableResult
    func delete(_ instance: VirtualPhoneInstance) -> Bool {
        lastError = nil
        do {
            if fileManager.fileExists(atPath: instance.directoryURL.path) {
                try fileManager.removeItem(at: instance.directoryURL)
            }
            instances.removeAll { $0.id == instance.id }
            return true
        } catch {
            // Keep the item only when the folder is really still on disk.
            if !fileManager.fileExists(atPath: instance.directoryURL.path) {
                instances.removeAll { $0.id == instance.id }
            }
            lastError = error.localizedDescription
            return false
        }
    }

    /// Copies the device folder into a new UUID and renames it. When the copy
    /// or the manifest write fails, the partial folder is removed and the
    /// error is thrown so the UI never shows a clone that does not exist.
    func clone(_ instance: VirtualPhoneInstance) throws -> VirtualPhoneInstance {
        let newID = UUID()
        let destination = AppPaths.directory(for: newID)
        do {
            try AppPaths.ensureDirectory(AppPaths.ephonesRoot)
            try fileManager.copyItem(at: instance.directoryURL, to: destination)
        } catch {
            // copyItem can fail partway (for example when the disk is full),
            // so remove anything it created before reporting the error.
            try? fileManager.removeItem(at: destination)
            throw LibraryStoreError.cannotClone(error.localizedDescription)
        }
        // A clone is complete, so it must not carry the source's in-progress
        // marker. Remove it before the manifest exists, so a launch sweep can
        // still clean up a clone that was interrupted.
        try? fileManager.removeItem(at: destination.appendingPathComponent(".inprogress"))

        let newDiskRelative = instance.diskImagePath.replacingOccurrences(of: instance.id.uuidString,
                                                                          with: newID.uuidString)
        let newSnapshotRelative = instance.snapshotPath.replacingOccurrences(of: instance.id.uuidString,
                                                                            with: newID.uuidString)

        var clone = instance
        clone.id = newID
        clone.name = uniqueName(for: "\(instance.name) Copy")
        clone.diskImagePath = newDiskRelative
        clone.snapshotPath = newSnapshotRelative
        clone.createdAt = Date()

        do {
            let data = try JSONEncoder().encode(clone)
            try data.write(to: destination.appendingPathComponent("instance.json"), options: .atomic)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw LibraryStoreError.cannotClone(error.localizedDescription)
        }
        instances.insert(clone, at: 0)
        lastError = nil
        return clone
    }

    /// Renames an instance and persists it.
    func rename(_ instance: VirtualPhoneInstance, to newName: String) {
        var updated = instance
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.name = trimmed.isEmpty ? instance.name : trimmed
        save(updated)
    }

    /// Marks the instance as provisioned after the pipeline finishes.
    func markProvisioned(_ instance: VirtualPhoneInstance) {
        var updated = instance
        updated.isProvisioned = true
        save(updated)
    }

    /// Changes the guest RAM of an existing phone and writes instance.json.
    /// Returns true when the new value was saved. The value is clamped to the
    /// profile limits and the iOS headroom by GuestResources at boot time.
    @discardableResult
    func setRAM(_ ramMB: Int, for instance: VirtualPhoneInstance) -> Bool {
        var updated = instance
        updated.ramMB = max(256, ramMB)
        save(updated)
        return lastError == nil
    }

    /// Sets every QEMU phone to the RAM recommended for this iPhone. Plain
    /// files presets are skipped because they do not start QEMU.
    @discardableResult
    func optimiseRAM(using profile: DeviceProfile) -> RAMOptimisationSummary {
        var summary = RAMOptimisationSummary()
        for instance in instances {
            let manifest = DeviceManifest.load(from: instance.directoryURL)
            if manifest?.guestProfile == "ubuntutouch" || manifest?.guestProfile == "plainfiles" {
                summary.skipped += 1
                continue
            }
            let limits = GuestResources.ramLimits(brand: instance.brand,
                                                  manifest: manifest,
                                                  gsiAttached: GSIImporter.isGSIPhone(instance))
            let target = profile.recommendedRAM(for: limits)
            if target == instance.ramMB {
                summary.unchanged += 1
                continue
            }
            if setRAM(target, for: instance) {
                summary.updated += 1
            } else {
                summary.failed += 1
                if summary.firstError == nil { summary.firstError = lastError }
            }
        }
        return summary
    }

    /// Applies the recommended guest RAM once per installed build. Phones
    /// made with an older build get the new recommendation without a tap, and
    /// the "Optimise all phones" button stays available for later.
    func applyRecommendedRAMOnce() {
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.ramAutotuneKey) != build else { return }
        // No phones loaded (for example a failed first reload): try again
        // next launch instead of marking this build as done.
        guard !instances.isEmpty else { return }
        defaults.set(build, forKey: Self.ramAutotuneKey)

        let summary = optimiseRAM(using: DeviceProfile.current())
        var parts: [String] = []
        if summary.updated > 0 {
            parts.append("updated \(summary.updated) phone\(summary.updated == 1 ? "" : "s")")
        }
        if summary.unchanged > 0 {
            parts.append("\(summary.unchanged) already at the recommended RAM")
        }
        if summary.skipped > 0 {
            parts.append("skipped \(summary.skipped) plain-files phone\(summary.skipped == 1 ? "" : "s")")
        }
        if summary.failed > 0 {
            parts.append("\(summary.failed) could not be saved")
        }
        var text = ""
        if summary.updated > 0 || summary.failed > 0, !parts.isEmpty {
            text = "RAM tuned for this iPhone: " + parts.joined(separator: ", ") + "."
            if summary.failed > 0, let error = summary.firstError {
                text += " \(error)"
            }
        }
        // Compuxter phones made before build 52 keep the old QuantumOS image:
        // its disk is a downloaded file, not a link to the catalogue entry.
        if instances.contains(where: { $0.brand == .quantumOS }) {
            if !text.isEmpty {
                text += " "
            }
            text += "Compuxter phones made before this update keep the old QuantumOS image. Delete that phone and create Compuxter again to get the new screens."
        }
        if !text.isEmpty {
            autotuneNotice = text
        }
    }

    /// Hides the RAM tuning banner until the next build.
    func dismissAutotuneNotice() {
        autotuneNotice = nil
    }

    /// A name that does not collide with an existing device.
    func uniqueName(for base: String) -> String {
        let existing = Set(instances.map { $0.name })
        if !existing.contains(base) {
            return base
        }
        var index = 2
        while existing.contains("\(base) \(index)") {
            index += 1
        }
        return "\(base) \(index)"
    }
}
