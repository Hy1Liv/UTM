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

    private let fileManager = FileManager.default

    init() {
        reload()
    }

    /// Scans the library folder and loads every instance.json.
    func reload() {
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
                guard let data = try? Data(contentsOf: instanceURL) else { continue }
                if let instance = try? JSONDecoder().decode(VirtualPhoneInstance.self, from: data) {
                    loaded.append(instance)
                }
            }
            instances = loaded.sorted { $0.createdAt > $1.createdAt }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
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

    /// Copies the device folder into a new UUID and renames it.
    func clone(_ instance: VirtualPhoneInstance) throws -> VirtualPhoneInstance {
        let newID = UUID()
        let destination = AppPaths.directory(for: newID)
        do {
            try AppPaths.ensureDirectory(AppPaths.ephonesRoot)
            try fileManager.copyItem(at: instance.directoryURL, to: destination)
        } catch {
            throw LibraryStoreError.cannotClone(error.localizedDescription)
        }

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

        save(clone)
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
