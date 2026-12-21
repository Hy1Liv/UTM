//
//  QEMUCoreSupport.swift
//  ePhone
//
//  Reports where the app looks for a QEMU core, imports a core the user picks
//  from Files, and asks the bridge to load it.
//
//  iOS rejects executable code that is not signed with the app's certificate.
//  The in-app import is for devices that allow it (for example TrollStore);
//  a normal install needs the core inside the signed app bundle.
//

import Foundation

/// One core search result for a brand.
struct QEMUCoreReport: Equatable {
    let brand: PhoneBrand
    let binaryName: String
    let jitEnabled: Bool
    let expectedFileName: String
    let fallbackFileName: String
    let searchDirectories: [URL]
    let foundFileName: String?
    let foundPath: String?
    let loadedCorePath: String
    let bridgeReportsCore: Bool
    let foundInBundle: Bool
    let loadedMatchesBrand: Bool

    var isFileFound: Bool {
        foundPath != nil
    }

    /// A core can boot this brand only after it has loaded successfully.
    /// A file in the app bundle is a candidate until the app tests it.
    var isAvailable: Bool {
        loadedMatchesBrand
    }

    var expectedFileNames: [String] {
        expectedFileName == fallbackFileName ? [expectedFileName] : [expectedFileName, fallbackFileName]
    }

    var statusTitle: String {
        if !brand.hasShippedCore {
            return "Core not in this build"
        }
        if loadedMatchesBrand {
            return "Core loaded"
        }
        if bridgeReportsCore {
            return "Core loaded for another mode"
        }
        if foundInBundle {
            return "Core in app bundle"
        }
        if isFileFound {
            return "Core file found — not loaded"
        }
        return "Core not found"
    }

    var statusDetail: String {
        if !brand.hasShippedCore {
            return brand.coreUnavailableReason ?? "This build has no core for \(brand.displayName)."
        }
        if loadedMatchesBrand {
            return loadedCorePath.isEmpty ? (foundPath ?? "") : loadedCorePath
        }
        if bridgeReportsCore {
            return "A core is loaded, but it does not match this brand and JIT state. Tap Test the core to reload it."
        }
        if foundInBundle {
            return foundPath ?? "A core is inside the app bundle. Tap Test the core."
        }
        if isFileFound {
            return "A core file exists, but it is not loaded. Tap Test the core to see why."
        }
        return "This app bundle has no QEMU engine. Boot cannot start until a core is added."
    }

    var jitLabel: String {
        if !brand.hasShippedCore {
            return "not shipped"
        }
        if loadedMatchesBrand {
            return ephone_qemu_interpreter_core() == 1 ? "interpreter build" : "JIT build"
        }
        if let foundFileName = foundFileName {
            return foundFileName.contains("-jit") ? "JIT build" : "interpreter build"
        }
        return "not loaded"
    }
}

enum QEMUCoreError: LocalizedError {
    case notACore(String)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notACore(let name):
            return "\(name) is not a QEMU core. Choose a file whose name starts with libqemu-system- and ends with .dylib."
        case .copyFailed(let detail):
            return "The core file could not be copied: \(detail)"
        }
    }
}

enum QEMUCoreSupport {
    /// The name the bridge tries first for the current JIT state.
    static func expectedFileName(for brand: PhoneBrand,
                                 architecture: PhoneArchitecture? = nil,
                                 jitEnabled: Bool = JITDetector.current().isActive) -> String {
        let base = (architecture ?? brand.architecture).qemuBinaryName
        return "lib\(base)\(jitEnabled ? "-jit" : "-interp").dylib"
    }

    /// The shared name the bridge tries after the JIT-specific name.
    static func fallbackFileName(for brand: PhoneBrand,
                                 architecture: PhoneArchitecture? = nil) -> String {
        "lib\((architecture ?? brand.architecture).qemuBinaryName).dylib"
    }

    /// Strips a bundled-copy suffix (-copy2, -copy3, ...) so a core loaded
    /// from a fresh copy still matches the brand and JIT state.
    static func baseCoreFileName(_ name: String) -> String {
        let suffix = ".dylib"
        guard name.hasSuffix(suffix) else { return name }
        let stem = String(name.dropLast(suffix.count))
        if let range = stem.range(of: "-copy", options: .backwards) {
            let number = stem[range.upperBound...]
            if !number.isEmpty, number.allSatisfy({ $0.isNumber }) {
                return String(stem[..<range.lowerBound]) + suffix
            }
        }
        return name
    }

    /// Every folder QEMUBridge.m searches, in the same order.
    static func searchDirectories() -> [URL] {
        let bundle = Bundle.main
        var directories: [URL] = []

        if let privateFrameworks = bundle.privateFrameworksPath {
            directories.append(URL(fileURLWithPath: privateFrameworks, isDirectory: true))
        }
        directories.append(bundle.bundleURL.appendingPathComponent("Frameworks", isDirectory: true))
        if let resources = bundle.resourceURL {
            directories.append(resources)
            directories.append(resources.appendingPathComponent("qemu", isDirectory: true))
        }
        directories.append(URL(fileURLWithPath: "/usr/lib", isDirectory: true))
        directories.append(URL(fileURLWithPath: "/usr/local/lib", isDirectory: true))
        directories.append(AppPaths.documents.appendingPathComponent("cores", isDirectory: true))
        directories.append(AppPaths.documents)

        var seen = Set<String>()
        return directories.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func report(for brand: PhoneBrand,
                       architecture: PhoneArchitecture? = nil,
                       jitEnabled: Bool? = nil) -> QEMUCoreReport {
        let jit = jitEnabled ?? JITDetector.current().isActive
        let arch = architecture ?? brand.architecture
        let expected = expectedFileName(for: brand, architecture: arch, jitEnabled: jit)
        let fallback = fallbackFileName(for: brand, architecture: arch)
        let directories = searchDirectories()
        let loaded = String(cString: ephone_qemu_core_path())
        let bridgeCore = ephone_qemu_core_available() == 1

        var foundName: String?
        var foundPath: String?
        for name in [expected, fallback] where foundPath == nil {
            for directory in directories {
                let candidate = directory.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    foundName = name
                    foundPath = candidate.path
                    break
                }
            }
        }
        let loadedName = (loaded as NSString).lastPathComponent
        let loadedBaseName = baseCoreFileName(loadedName)
        if foundPath == nil, !loaded.isEmpty, [expected, fallback].contains(loadedBaseName) {
            foundPath = loaded
            foundName = loadedName
        }

        let loadedMatchesBrand = bridgeCore && [expected, fallback].contains(loadedBaseName)
        let bundlePath = Bundle.main.bundleURL.standardizedFileURL.path
        let foundNameMatches = foundName.map { [expected, fallback].contains(baseCoreFileName($0)) } ?? false
        let foundInBundle = foundNameMatches && (foundPath?.hasPrefix(bundlePath) ?? false)

        return QEMUCoreReport(brand: brand,
                              binaryName: arch.qemuBinaryName,
                              jitEnabled: jit,
                              expectedFileName: expected,
                              fallbackFileName: fallback,
                              searchDirectories: directories,
                              foundFileName: foundName,
                              foundPath: foundPath,
                              loadedCorePath: loaded,
                              bridgeReportsCore: bridgeCore,
                              foundInBundle: foundInBundle,
                              loadedMatchesBrand: loadedMatchesBrand)
    }

    /// True when a core for the active JIT state can serve a brand.
    static func hasAnyCore(jitEnabled: Bool? = nil) -> Bool {
        let jit = jitEnabled ?? JITDetector.current().isActive
        for brand in [PhoneBrand.android, .linux, .windowsPhone] {
            let architectures: [PhoneArchitecture] = brand == .windowsPhone ? [.arm32, .x86] : [brand.architecture]
            for architecture in architectures {
                if report(for: brand, architecture: architecture, jitEnabled: jit).isAvailable {
                    return true
                }
            }
        }
        return false
    }

    /// Copies a user-picked dylib into Documents/cores so the bridge can find it.
    @discardableResult
    static func importCore(from source: URL, for brand: PhoneBrand) throws -> URL {
        let name = source.lastPathComponent
        guard name.hasSuffix(".dylib"), name.hasPrefix("libqemu-system-") else {
            throw QEMUCoreError.notACore(name)
        }

        let didAccess = source.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                source.stopAccessingSecurityScopedResource()
            }
        }

        let directory = AppPaths.documents.appendingPathComponent("cores", isDirectory: true)
        do {
            try AppPaths.ensureDirectory(directory)
            let destination = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            throw QEMUCoreError.copyFailed(error.localizedDescription)
        }
    }

    /// Asks the bridge to dlopen the matching core from its search paths.
    static func loadCore(for brand: PhoneBrand,
                         architecture: PhoneArchitecture? = nil) -> (success: Bool, message: String) {
        let jit = JITDetector.current().isActive
        let binaryName = (architecture ?? brand.architecture).qemuBinaryName
        let loaded = binaryName.withCString { ephone_qemu_load_core($0, jit ? 1 : 0) }
        let message = String(cString: ephone_qemu_last_error())
        guard loaded == 1 else {
            return (false, message)
        }
        guard ephone_qemu_has_framebuffer() == 1 else {
            ephone_qemu_unload_core()
            return (false, "Core loaded, but it has no framebuffer hook. ePhone cannot show its screen. The core was unloaded. \(message)")
        }
        return (true, message)
    }
}
