//
//  JITStatusView.swift
//  ePhone
//
//  Explains the current acceleration mode, the get-task-allow entitlement and
//  how to attach StikDebug.
//

import SwiftUI
import UIKit

struct JITStatusSheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var status: JITStatus
    @State private var coreInstalled: Bool
    @State private var coreSummary: String
    @State private var coreIsJIT: Bool
    @State private var copied = false
    var onChange: ((JITStatus) -> Void)?

    init(status: JITStatus, onChange: ((JITStatus) -> Void)? = nil) {
        let loaded = Self.loadedCoreSummary()
        _status = State(initialValue: status)
        _coreInstalled = State(initialValue: QEMUCoreSupport.hasAnyCore())
        _coreSummary = State(initialValue: loaded.text)
        _coreIsJIT = State(initialValue: loaded.isJIT)
        self.onChange = onChange
    }

    /// Name and build type of the core the bridge currently holds.
    private static func loadedCoreSummary() -> (text: String, isJIT: Bool) {
        guard ephone_qemu_core_available() == 1 else {
            return ("No core loaded. Open Core setup and test a core before Boot.", false)
        }
        let path = String(cString: ephone_qemu_core_path())
        let name = path.isEmpty ? "QEMU core" : (path as NSString).lastPathComponent
        let isJIT = ephone_qemu_interpreter_core() != 1
        return ("Loaded: \(name) (\(isJIT ? "JIT build" : "interpreter build"))", isJIT)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        statusRows
                        if !status.signing.hasProvisioningProfile {
                            Text("This ad-hoc build has no provisioning profile. Re-sign with AltStore, SideStore, Sideloadly, Feather or Scarlet, install, then tap Check again.")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(.orange.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if status.isActive {
                            activeNote
                        } else {
                            enableSection
                        }
                        coreSection
                        stepsSection
                        probeSection
                        actions
                    }
                    .padding(20)
                }
            }
            .navigationTitle("JIT & Signing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
        .onAppear {
            refresh(notify: false)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((status.isActive ? Color.green : Color.orange).opacity(0.16))
                    .frame(width: 52, height: 52)
                Image(systemName: status.isActive ? "bolt.fill" : "tortoise.fill")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(status.isActive ? .green : .orange)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(status.titleText)
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Text(status.subtitleText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(status.isActive ? .green.opacity(0.9) : .orange.opacity(0.9))
            }
        }
    }

    private var statusRows: some View {
        VStack(spacing: 0) {
            row("Debugger attached", value: status.isDebugged ? "Yes" : "No",
                color: status.isDebugged ? .green : .white.opacity(0.45))
            divider
            row("JIT core in this build", value: status.hasJITCore ? "Yes" : "No",
                color: status.hasJITCore ? .green : .white.opacity(0.45))
            divider
            row("Executable memory writable",
                value: status.hasJitRegion ? "Ready for this session" : (status.hasExecutableMemory ? "Yes" : (status.usesStikDebugGrant ? "Granted by StikDebug at boot" : "No")),
                color: (status.hasJitRegion || status.hasExecutableMemory) ? .green : (status.usesStikDebugGrant ? .orange.opacity(0.9) : .white.opacity(0.45)))
            divider
            row("get-task-allow", value: status.signing.getTaskAllow.label,
                color: status.signing.getTaskAllow == .present ? .green : .orange)
            divider
            row("Provisioning profile", value: status.signing.profileSummary,
                color: status.signing.hasProvisioningProfile ? .white.opacity(0.8) : .orange.opacity(0.9))
            divider
            row("Secure kernel", value: status.secureKernelEnabled ? "On" : "Off",
                color: status.secureKernelEnabled ? .orange : .green)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.white.opacity(0.08), lineWidth: 0.7))
    }

    private var divider: some View {
        Divider().background(Color.white.opacity(0.08))
    }

    private var activeNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("JIT ON")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.green.opacity(0.8))
            Text(status.detailText)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var enableSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WHY JIT IS OFF")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            Text(status.detailText)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
            if status.signing.getTaskAllow != .present {
                Text(status.signing.entitlementDetail)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var coreSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("EMULATOR CORE")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            HStack(spacing: 6) {
                Image(systemName: coreInstalled ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(coreInstalled ? (coreIsJIT ? .green : .white.opacity(0.7)) : .orange)
                Text(coreInstalled ? coreSummary : "No matching core is loaded. Open Core setup and test a core before Boot.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("STIKDEBUG STEPS")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))

            if #available(iOS 17.4, *) {
                step(1, "Install ePhone with AltStore, SideStore, Sideloadly, Feather or Scarlet and a development certificate.")
                step(2, "Confirm get-task-allow shows Present above.")
                step(3, "Install StikDebug and its pairing file. Turn on LocalDevVPN.")
                step(4, "Tap Enable JIT in StikDebug below, or in StikDebug long-press ePhone, assign the universal.js script, and attach. Confirm the request and keep StikDebug open.")
                step(5, "Return to ePhone and tap Check again, then boot a phone. After the first JIT boot, StikDebug can be closed for this app session.")
            } else {
                Text("StikDebug needs iOS 17.4 or later. This device runs iOS \(UIDevice.current.systemVersion). Use Xcode or another debugger to attach to ePhone.")
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundColor(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("StikDebug can only attach to an app signed with a development certificate. A distribution or enterprise certificate never works.")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            Text("With JIT ON, the JIT core first tries its own executable mapping, which covers Xcode or another debugger without TXM. On TXM devices it asks StikDebug for a 128 MiB executable region through the universal.js script. StikDebug detaches once the region is ready, and ePhone reuses that region for later boots until the app restarts. If no mapping can be made, ePhone falls back to the interpreter core.")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index)")
                .font(.system(size: 8, weight: .heavy, design: .rounded))
                .foregroundColor(.black)
                .frame(width: 15, height: 15)
                .background(Circle().fill(Color.orange.opacity(0.9)))
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var probeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PROBE SUMMARY")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            Text(status.summary)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        VStack(spacing: 9) {
            Button(action: { refresh(notify: true) }) {
                Label("Check again", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.green.opacity(0.9)))
            }
            .buttonStyle(PlainButtonStyle())

            if canOpenStikDebug {
                Button(action: openStikDebug) {
                    Label("Enable JIT in StikDebug", systemImage: "arrow.up.forward.app")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.7))
                }
                .buttonStyle(PlainButtonStyle())
            }

            HStack(spacing: 9) {
                Button(action: copyReport) {
                    Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: openStikDebugPage) {
                    Label("StikDebug", systemImage: "safari")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    // MARK: - Actions

    private func row(_ title: String, value: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.75))
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(color)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func refresh(notify: Bool) {
        status = JITDetector.current()
        coreInstalled = QEMUCoreSupport.hasAnyCore()
        let loaded = Self.loadedCoreSummary()
        coreSummary = loaded.text
        coreIsJIT = loaded.isJIT
        if notify {
            onChange?(status)
        }
    }

    private var stikDebugURL: URL? {
        URL(string: "stikdebug://")
    }

    /// Asks StikDebug to attach to ePhone with universal.js. StikDebug only
    /// auto-assigns that script to known apps, so the request names it.
    private var stikDebugEnableJITURL: URL? {
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "pid", value: String(getpid())),
            URLQueryItem(name: "script-name", value: "universal.js"),
        ]
        return components.url
    }

    private var canOpenStikDebug: Bool {
        guard let url = stikDebugEnableJITURL ?? stikDebugURL else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    private func openStikDebug() {
        guard let url = stikDebugEnableJITURL ?? stikDebugURL else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    private func openStikDebugPage() {
        guard let url = URL(string: "https://github.com/StikDebug/StikDebug") else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    private func copyReport() {
        let path = String(cString: ephone_qemu_core_path())
        let loadedName = path.isEmpty ? "none" : (path as NSString).lastPathComponent
        let build = ephone_qemu_core_available() != 1 ? "none" : (coreIsJIT ? "JIT build" : "interpreter build")
        let text = """
        ePhone JIT report
        iOS: \(UIDevice.current.systemVersion)
        JIT on: \(status.isActive ? "yes" : "no")
        Debugger attached: \(status.isDebugged)
        Executable memory writable: \(status.hasExecutableMemory)
        JIT core in build: \(status.hasJITCore)
        JIT memory ready: \(status.hasJitRegion)
        get-task-allow: \(status.signing.getTaskAllow.label)
        Profile: \(status.signing.profileSummary)
        Core: \(loadedName) (\(build))
        Probe: \(status.summary)
        """
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }
}
