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
    /// True when a JIT QEMU core (-jit.dylib) is bundled with the app.
    let hasJITCore: Bool
    /// True when this app session already holds a prepared JIT region. The
    /// region stays usable after StikDebug detaches, so later boots use JIT.
    let hasJitRegion: Bool
    let secureKernelEnabled: Bool
    let summary: String
    let signing: SigningInfo

    /// Short badge shown in the library and the HUD. JIT is "on" when a
    /// debugger is attached and ePhone can try its JIT core (either direct
    /// executable memory works, or StikDebug can grant it to the JIT core).
    var badgeText: String {
        isActive ? "JIT ON" : "JIT OFF"
    }

    /// True when the JIT core has to ask StikDebug for its executable region.
    var usesStikDebugGrant: Bool {
        isActive && !hasExecutableMemory && !hasJitRegion
    }

    /// Plain heading used by the JIT sheet.
    var titleText: String {
        isActive ? "JIT is on" : "JIT is off"
    }

    var subtitleText: String {
        if isActive {
            if hasJitRegion && !isDebugged {
                return "JIT memory ready for this app session."
            }
            if isDebugged {
                return "Debugger attached — ePhone will try the JIT core."
            }
            return "JIT memory ready for this app session."
        }
        if isDebugged {
            return "Debugger attached — no JIT core in this build"
        }
        return "JIT off — no debugger attached."
    }

    /// Longer explanation shown in the info panel.
    var detailText: String {
        if isActive {
            if hasJitRegion {
                return "A prepared JIT memory region is ready for this app session. ePhone loads the JIT QEMU core and runs TCG JIT, and later boots reuse the same region even after StikDebug detaches. After a full app restart, enable JIT again. If the JIT core cannot start, ePhone falls back to the interpreter core."
            }
            if hasExecutableMemory {
                return "A debugger is attached and executable memory is writable. ePhone loads the JIT QEMU core and runs TCG JIT. If the JIT core cannot start, ePhone falls back to the interpreter core."
            }
            return "A debugger is attached and this build has a JIT QEMU core. With Xcode or another debugger on a device without TXM, the core makes its own executable mapping. On TXM devices it asks StikDebug for executable memory through the universal.js script: tap Enable JIT in StikDebug below (or assign universal.js to ePhone in StikDebug), keep StikDebug open, and return to ePhone. StikDebug detaches once the region is ready; ePhone reuses that region for later boots. If no mapping can be made, the JIT core falls back to the interpreter core."
        }
        if isDebugged {
            return "A debugger is attached, but this build has no JIT QEMU core. ePhone uses the interpreter core."
        }
        if hasExecutableMemory {
            return "The executable-memory test passed, but no debugger is attached, so JIT is off. Without a debugger ePhone uses the interpreter core."
        }
        return "No debugger is attached and the system blocks executable memory. ePhone uses the interpreter core, which does not need JIT."
    }
}

/// Reads the probe implemented in QEMUBridge.m.
enum JITDetector {
    static func current() -> JITStatus {
        let raw = ephone_check_jit()
        let summaryPointer = ephone_jit_summary()
        let summary = String(cString: summaryPointer)

        // JIT needs a debugger, unless this app session already holds a
        // prepared JIT region. The bridge sets jit_active when the direct
        // executable-memory test passes, when a bundled JIT core can ask
        // StikDebug for executable memory, or when the session region is ready.
        // Repeat the debugger check here so an older core cannot show JIT ON.
        let debugged = raw.cs_debugged != 0
        let executable = raw.executable_memory != 0
        let jitRegionReady = raw.jit_region_ready != 0
        let hasJITCore = raw.jit_core_bundled != 0
        return JITStatus(
            isActive: raw.jit_active != 0 && (debugged || jitRegionReady),
            isDebugged: debugged,
            hasExecutableMemory: executable,
            hasJITCore: hasJITCore,
            hasJitRegion: jitRegionReady && hasJITCore,
            secureKernelEnabled: raw.secure_kernel != 0,
            summary: summary,
            signing: SigningInfo.current()
        )
    }
}
