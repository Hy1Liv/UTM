//
//  DeviceProfile.swift
//  ePhone
//
//  Reads the iPhone model, CPU cores and memory, and recommends safe guest
//  RAM and CPU cores for this device.
//

import Foundation
import UIKit
import Darwin

/// What ePhone knows about the iPhone it runs on, and the guest resources
/// that fit that iPhone.
struct DeviceProfile {
    let modelIdentifier: String
    let modelName: String
    let chipName: String?
    let cpuCores: Int
    let deviceMemoryMB: Int
    /// Memory iOS reports as free for ePhone right now, or 0 when iOS does
    /// not report it.
    let availableToAppMB: Int
    /// Guest RAM that fits this iPhone now, after the cap and the room for
    /// QEMU, the framebuffer and the app.
    let safeGuestHeadroomMB: Int
    let systemVersion: String

    /// Public iPhone names and chips by model identifier. Unknown or future
    /// models fall back to the identifier, so a new phone never gets a wrong
    /// name or chip.
    private static let knownModels: [String: (name: String, chip: String)] = [
        "iPhone8,1": ("iPhone 6s", "Apple A9"),
        "iPhone8,2": ("iPhone 6s Plus", "Apple A9"),
        "iPhone8,4": ("iPhone SE (1st generation)", "Apple A9"),
        "iPhone9,1": ("iPhone 7", "Apple A10 Fusion"),
        "iPhone9,3": ("iPhone 7", "Apple A10 Fusion"),
        "iPhone9,2": ("iPhone 7 Plus", "Apple A10 Fusion"),
        "iPhone9,4": ("iPhone 7 Plus", "Apple A10 Fusion"),
        "iPhone10,1": ("iPhone 8", "Apple A11 Bionic"),
        "iPhone10,4": ("iPhone 8", "Apple A11 Bionic"),
        "iPhone10,2": ("iPhone 8 Plus", "Apple A11 Bionic"),
        "iPhone10,5": ("iPhone 8 Plus", "Apple A11 Bionic"),
        "iPhone10,3": ("iPhone X", "Apple A11 Bionic"),
        "iPhone10,6": ("iPhone X", "Apple A11 Bionic"),
        "iPhone11,2": ("iPhone XS", "Apple A12 Bionic"),
        "iPhone11,4": ("iPhone XS Max", "Apple A12 Bionic"),
        "iPhone11,6": ("iPhone XS Max", "Apple A12 Bionic"),
        "iPhone11,8": ("iPhone XR", "Apple A12 Bionic"),
        "iPhone12,1": ("iPhone 11", "Apple A13 Bionic"),
        "iPhone12,3": ("iPhone 11 Pro", "Apple A13 Bionic"),
        "iPhone12,5": ("iPhone 11 Pro Max", "Apple A13 Bionic"),
        "iPhone12,8": ("iPhone SE (2nd generation)", "Apple A13 Bionic"),
        "iPhone13,1": ("iPhone 12 mini", "Apple A14 Bionic"),
        "iPhone13,2": ("iPhone 12", "Apple A14 Bionic"),
        "iPhone13,3": ("iPhone 12 Pro", "Apple A14 Bionic"),
        "iPhone13,4": ("iPhone 12 Pro Max", "Apple A14 Bionic"),
        "iPhone14,4": ("iPhone 13 mini", "Apple A15 Bionic"),
        "iPhone14,5": ("iPhone 13", "Apple A15 Bionic"),
        "iPhone14,2": ("iPhone 13 Pro", "Apple A15 Bionic"),
        "iPhone14,3": ("iPhone 13 Pro Max", "Apple A15 Bionic"),
        "iPhone14,6": ("iPhone SE (3rd generation)", "Apple A15 Bionic"),
        "iPhone14,7": ("iPhone 14", "Apple A15 Bionic"),
        "iPhone14,8": ("iPhone 14 Plus", "Apple A15 Bionic"),
        "iPhone15,2": ("iPhone 14 Pro", "Apple A16 Bionic"),
        "iPhone15,3": ("iPhone 14 Pro Max", "Apple A16 Bionic"),
        "iPhone15,4": ("iPhone 15", "Apple A16 Bionic"),
        "iPhone15,5": ("iPhone 15 Plus", "Apple A16 Bionic"),
        "iPhone16,1": ("iPhone 15 Pro", "Apple A17 Pro"),
        "iPhone16,2": ("iPhone 15 Pro Max", "Apple A17 Pro"),
        "iPhone17,3": ("iPhone 16", "Apple A18"),
        "iPhone17,4": ("iPhone 16 Plus", "Apple A18"),
        "iPhone17,5": ("iPhone 16e", "Apple A18"),
        "iPhone17,1": ("iPhone 16 Pro", "Apple A18 Pro"),
        "iPhone17,2": ("iPhone 16 Pro Max", "Apple A18 Pro"),
        "iPhone18,3": ("iPhone 17", "Apple A19"),
        "iPhone18,4": ("iPhone Air", "Apple A19 Pro"),
        "iPhone18,1": ("iPhone 17 Pro", "Apple A19 Pro"),
        "iPhone18,2": ("iPhone 17 Pro Max", "Apple A19 Pro"),
        "iPhone18,5": ("iPhone 17e", "Apple A19"),
        "iPhone19,2": ("iPhone 18 Pro", "Apple A20 Pro"),
        "iPhone19,3": ("iPhone 18 Pro Max", "Apple A20 Pro"),
        "iPhone19,7": ("iPhone 18 Pro Max", "Apple A20 Pro"),
        "iPhone19,4": ("iPhone Duo", "Apple A20 Pro")
    ]

    /// Reads the current iPhone. Call again when the sheet opens because the
    /// free memory value changes while the app runs.
    static func current() -> DeviceProfile {
        let identifier = machineIdentifier()
        let known = knownModels[identifier]
        let name: String
        let chip: String?
        if let known = known {
            name = known.name
            chip = known.chip
        } else if identifier.hasPrefix("iPhone") {
            name = "iPhone (\(identifier))"
            chip = nil
        } else if identifier.hasPrefix("iPad") {
            name = "iPad (\(identifier))"
            chip = nil
        } else {
            name = "\(UIDevice.current.model) (\(identifier))"
            chip = nil
        }
        let memoryMB = Int(ProcessInfo.processInfo.physicalMemory / 1_048_576)
        let availableMB = Int(ephone_available_memory() / 1_048_576)
        return DeviceProfile(modelIdentifier: identifier,
                             modelName: name,
                             chipName: chip,
                             cpuCores: GuestResources.hostCPUCores,
                             deviceMemoryMB: memoryMB,
                             availableToAppMB: availableMB,
                             safeGuestHeadroomMB: GuestResources.headroomAvailableMB(),
                             systemVersion: UIDevice.current.systemVersion)
    }

    /// Hardware model identifier, for example "iPhone16,1".
    private static func machineIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        let identifier = mirror.children.reduce("") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return result }
            return result + String(UnicodeScalar(UInt8(bitPattern: value)))
        }
        return identifier.isEmpty ? "Unknown" : identifier
    }

    /// Guest RAM that fits this iPhone for one profile. When a profile would
    /// take the whole safe headroom, keep another 512 MB free for iOS.
    /// Otherwise use the profile's own tested default. The result is always
    /// inside the profile limits.
    func recommendedRAM(for limits: GuestRAMLimits) -> Int {
        var value = limits.preferredMB
        if value >= limits.maximumMB {
            value -= 512
        }
        return min(max(value, limits.minimumMB), limits.maximumMB)
    }

    /// Guest CPU cores for a profile, never more than this iPhone has.
    func recommendedCores(_ presetCores: Int) -> Int {
        max(1, min(presetCores, max(1, cpuCores)))
    }
}
