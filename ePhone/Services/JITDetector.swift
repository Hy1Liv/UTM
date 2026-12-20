//
//  JITDetector.swift
//  ePhone
//
//  Detects whether executable memory (JIT) is available for the QEMU core and
//  reads the signature state that StikDebug needs.
//

import Foundation

/// A snapshot of the process debug, JIT and signing state.
struct JITStatus: Equatable {
    let isActive: Bool
    let isDebugged: Bool
    let hasExecutableMemory: Bool
    let secureKernelEnabled: Bool
    let summary: String
    let signing: SigningInfo

    /// Short badge shown in the library and the HUD. JIT is "on" only when a
    /// debugger is attached and executable memory is writable. The shipped
    /// core is an interpreter, so JIT OFF is the normal and correct state.
    var badgeText: String {
        isActive ? "JIT ON" : "JIT OFF"
    }

    /// Plain heading used by the JIT sheet.
    var titleText: String {
        isActive ? "JIT is on" : "JIT is off"
    }

    var subtitleText: String {
        if isActive {
            return "Debugger attached. Executable memory is open."
        }
        if isDebugged {
            return "Debugger attached — W^X still enforced"
        }
        return "JIT off — no debugger attached."
    }

    /// Longer explanation shown in the info panel.
    var detailText: String {
        if isActive {
            return "A debugger is attached and executable memory is writable. The shipped QEMU core is an interpreter build, so ePhone still does not use JIT."
        }
        if isDebugged {
            return "A debugger is attached, but W^X is still enforced. In StikDebug, turn on JIT for ePhone, then tap Check again. The shipped core is an interpreter and does not need JIT."
        }
        if hasExecutableMemory {
            return "The executable-memory test passed, but no debugger is attached, so JIT is off. This test alone does not mean JIT is on. The shipped QEMU core is an interpreter and does not use JIT."
        }
        return "No debugger is attached and the system blocks executable memory. The shipped QEMU core is an interpreter, so it runs without JIT."
    }
}

/// Reads the probe implemented in QEMUBridge.m.
enum JITDetector {
    static func current() -> JITStatus {
        let raw = ephone_check_jit()
        let summaryPointer = ephone_jit_summary()
        let summary = String(cString: summaryPointer)

        // JIT needs both a debugger and executable memory. The bridge already
        // applies this rule; repeat it here so an older core cannot show JIT ON.
        let debugged = raw.cs_debugged != 0
        let executable = raw.executable_memory != 0
        return JITStatus(
            isActive: raw.jit_active != 0 && debugged && executable,
            isDebugged: debugged,
            hasExecutableMemory: executable,
            secureKernelEnabled: raw.secure_kernel != 0,
            summary: summary,
            signing: SigningInfo.current()
        )
    }
}
