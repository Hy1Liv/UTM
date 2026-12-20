//
//  SystemMetrics.swift
//  ePhone
//
//  App-level memory statistics for the emulator HUD.
//

import Foundation
import Darwin

enum SystemMetrics {
    /// Resident memory footprint of the app in megabytes.
    static func residentMemoryMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return 0
        }
        return Int(info.phys_footprint / 1_048_576)
    }

    /// Guest RAM text in MB as GB when 1 GB or more: 4096 -> "4 GB",
    /// 3584 -> "3.5 GB", 1280 -> "1.25 GB", 768 -> "768 MB".
    static func ramText(_ mb: Int) -> String {
        if mb >= 1024 {
            if mb % 1024 == 0 { return "\(mb / 1024) GB" }
            let gb = Double(mb) / 1024.0
            let exactOneDecimal = (gb * 10).rounded() == gb * 10
            return String(format: exactOneDecimal ? "%.1f GB" : "%.2f GB", gb)
        }
        return "\(mb) MB"
    }

    /// Formats a megabyte value as a short string.
    static func memoryText(_ megabytes: Int) -> String {
        if megabytes >= 1024 {
            let gigabytes = Double(megabytes) / 1024.0
            return String(format: "%.1f GB", gigabytes)
        }
        return "\(megabytes) MB"
    }
}
