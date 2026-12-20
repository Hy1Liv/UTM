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
    @State private var copied = false
    var onChange: ((JITStatus) -> Void)?

    init(status: JITStatus, onChange: ((JITStatus) -> Void)? = nil) {
        _status = State(initialValue: status)
        _coreInstalled = State(initialValue: QEMUCoreSupport.hasAnyCore())
        self.onChange = onChange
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
            row("Executable memory writable", value: status.hasExecutableMemory ? "Yes" : "No",
                color: status.hasExecutableMemory ? .green : .white.opacity(0.45))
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
            Text("A debugger is attached and executable memory is writable. The shipped QEMU core is an interpreter build, so ePhone still does not use JIT.")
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
                    .foregroundColor(coreInstalled ? .green : .orange)
                Text(coreInstalled ? "A QEMU core is loaded." : "No core is loaded. Open Core setup and test a core before Boot.")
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
                step(4, "In StikDebug, choose ePhone and attach the debugger. Keep StikDebug running.")
                step(5, "Return to ePhone and tap Check again.")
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
                    Label("Open StikDebug", systemImage: "arrow.up.forward.app")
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
        if notify {
            onChange?(status)
        }
    }

    private var stikDebugURL: URL? {
        URL(string: "stikdebug://")
    }

    private var canOpenStikDebug: Bool {
        guard let url = stikDebugURL else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    private func openStikDebug() {
        guard let url = stikDebugURL else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    private func openStikDebugPage() {
        guard let url = URL(string: "https://github.com/StikDebug/StikDebug") else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    private func copyReport() {
        let text = """
        ePhone JIT report
        iOS: \(UIDevice.current.systemVersion)
        JIT on: \(status.isActive ? "yes" : "no")
        Debugger attached: \(status.isDebugged)
        Executable memory writable: \(status.hasExecutableMemory)
        get-task-allow: \(status.signing.getTaskAllow.label)
        Profile: \(status.signing.profileSummary)
        Core: \(coreInstalled ? "loaded" : "not loaded")
        Probe: \(status.summary)
        """
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }
}
