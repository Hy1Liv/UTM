//
//  EmulatorScreenView.swift
//  ePhone
//
//  Full screen emulator: device bezel, live framebuffer, HUD and boot log.
//

import SwiftUI
import UIKit

struct EmulatorScreenView: View {
    @StateObject private var engine: QEMUEngineManager
    @Environment(\.presentationMode) private var presentationMode

    @State private var activeSheet: EmulatorSheet?
    @State private var hasGSI: Bool
    @State private var showGSIAlert = false
    @State private var gsiAlertText = ""
    @State private var isImportingGSI = false

    init(instance: VirtualPhoneInstance) {
        _engine = StateObject(wrappedValue: QEMUEngineManager(instance: instance))
        _hasGSI = State(initialValue: GSIImporter.hasImage(in: instance))
    }

    private var brand: PhoneBrand { engine.instance.brand }

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                topBar
                emulatorStage
                bottomBar
            }
        }
        .onAppear {
            engine.boot()
        }
        .onDisappear {
            engine.powerOff()
        }
        .sheet(item: $activeSheet, onDismiss: { engine.refreshJITStatus() }) { sheet in
            switch sheet {
            case .bootLog:
                BootLogSheet(engine: engine)
            case .jit:
                JITStatusSheet(status: engine.jitStatus, onChange: { _ in engine.refreshJITStatus() })
            case .core:
                CoreSetupSheet(brand: brand) {
                    activeSheet = nil
                    engine.refreshCoreStatus()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        engine.boot()
                    }
                }
            case .gsiPicker:
                DocumentPicker { url in
                    activeSheet = nil
                    importGSI(url)
                }
            }
        }
        .alert("System image", isPresented: $showGSIAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(gsiAlertText)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            engine.refreshJITStatus()
        }
    }

    private var background: some View {
        ZStack {
            Color(hex: "05070A")
            RadialGradient(colors: [
                BrandTheme.accent(brand).opacity(0.20),
                Color.clear
            ], center: .top, startRadius: 10, endRadius: 520)
            LinearGradient(colors: [
                Color.clear,
                Color.black.opacity(0.65)
            ], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: { presentationMode.wrappedValue.dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 2) {
                Text(engine.instance.name)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(stateColor)
                        .frame(width: 6, height: 6)
                    Text(engine.state.label)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                    Text("· \(engine.instance.presetName)")
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundColor(.white.opacity(0.35))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button(action: { engine.refreshJITStatus(); activeSheet = .jit }) {
                HStack(spacing: 4) {
                    Image(systemName: engine.jitStatus.isActive ? "bolt.fill" : "tortoise.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(engine.jitStatus.badgeText)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                }
                .foregroundColor(engine.jitStatus.isActive ? .green : .orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(PlainButtonStyle())

            Menu {
                Button(action: { activeSheet = .bootLog }) {
                    Label("Boot Log", systemImage: "text.alignleft")
                }
                if brand.isAndroidFamily {
                    Button(action: { activeSheet = .gsiPicker }) {
                        Label(hasGSI ? "Replace System Image (GSI)" : "Add System Image (GSI)",
                              systemImage: "internaldrive")
                    }
                    .disabled(isImportingGSI)
                    Button(action: { openSourcePage(RealSystemsCatalog.hyperOSGSIPage) }) {
                        Label("Open HyperOS 3 GSI page", systemImage: "sparkles")
                    }
                    Button(action: { openSourcePage(RealSystemsCatalog.oneUIGSIPage) }) {
                        Label("Open One UI GSI page", systemImage: "square.stack.3d.up.fill")
                    }
                }
                Button(action: { activeSheet = .jit }) {
                    Label("JIT Details", systemImage: "bolt.horizontal")
                }
                Button(action: { engine.saveSnapshot() }) {
                    Label("Save Snapshot", systemImage: "square.and.arrow.down")
                }
                Button(action: { engine.loadSnapshot() }) {
                    Label("Load Snapshot", systemImage: "arrow.counterclockwise")
                }
                Divider()
                Button(action: { restart() }) {
                    Label("Restart", systemImage: "arrow.triangle.2.circlepath")
                }
                Button(role: .destructive, action: { engine.powerOff() }) {
                    Label("Power Off", systemImage: "power")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var emulatorStage: some View {
        ZStack(alignment: .top) {
            DeviceBezelView(brand: brand, engine: engine, onButton: { button, isDown in
                engine.send(button: button, isDown: isDown)
            }) {
                EmulatorDisplayView(engine: engine)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            EmulatorHUDPill(engine: engine, onShowJIT: { engine.refreshJITStatus(); activeSheet = .jit })
                .padding(.top, -2)

            if let message = engine.state.errorText {
                bootFailureCard(message)
                    .padding(.horizontal, 22)
                    .frame(maxHeight: .infinity, alignment: .center)
            }

            if isImportingGSI {
                Text("Copying the system image. Keep ePhone open.")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.78)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            infoChip(icon: "memorychip", text: hasGSI ? "\(QEMUEngineManager.gsiMemoryMB()) MB" : "\(engine.instance.ramMB) MB")
            infoChip(icon: "internaldrive", text: "\(engine.instance.storageGB) GB")
            infoChip(icon: "cpu", text: hasGSI ? "\(QEMUEngineManager.gsiCPUCount) cores" : brand.architecture.displayName)
            Spacer(minLength: 4)

            if engine.state.isActive {
                Button(action: { engine.powerOff() }) {
                    Label("Power Off", systemImage: "power")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Color.red.opacity(0.65)))
                }
                .buttonStyle(PlainButtonStyle())
            } else {
                Button(action: { engine.boot() }) {
                    Label("Boot", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(BrandTheme.accent(brand)))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(engine.state == .preparing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func bootFailureCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.orange)
                Text("Boot stopped")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
            }
            Text(message)
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            if engine.instance.brand.hasShippedCore && message.localizedCaseInsensitiveContains("core") {
                Text("Needs \(engine.coreReport.expectedFileName)")
                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                    .foregroundColor(.orange.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if let note = engine.manifest.notes.first {
                Text(note)
                    .font(.system(size: 9, weight: .regular, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if engine.instance.brand.hasShippedCore {
                    failureButton("Core setup", tint: .orange) { activeSheet = .core }
                }
                failureButton("JIT status", tint: .white.opacity(0.8)) { activeSheet = .jit }
                failureButton("Log", tint: .white.opacity(0.8)) { activeSheet = .bootLog }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color(hex: "10151C").opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Color.white.opacity(0.12), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.5), radius: 18, x: 0, y: 8)
    }

    private func failureButton(_ title: String,
                               tint: Color,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var stateColor: Color {
        switch engine.state {
        case .running: return .green
        case .failed: return .red
        case .stopped, .idle: return .gray
        default: return .yellow
        }
    }

    private func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
            Text(text)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
        }
        .foregroundColor(.white.opacity(0.5))
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }

    private func restart() {
        engine.powerOff()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) {
            if !engine.state.isActive {
                engine.boot()
            }
        }
    }

    /// Opens a vendor source page in Safari.
    private func openSourcePage(_ string: String) {
        guard let url = URL(string: string) else { return }
        UIApplication.shared.open(url)
    }

    /// Copies a GSI into the phone and records it as the third disk. The next
    /// boot shows it in the LineageOS boot menu. No boot is claimed here.
    private func importGSI(_ url: URL) {
        guard !isImportingGSI else { return }
        guard !engine.state.isActive else {
            gsiAlertText = "Power off the phone first. Then add the system image."
            showGSIAlert = true
            return
        }
        isImportingGSI = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try GSIImporter.attach(from: url, to: engine.instance)
                DispatchQueue.main.async {
                    isImportingGSI = false
                    hasGSI = true
                    gsiAlertText = "The GSI is on the third disk. Tap Boot. In the LineageOS boot menu, open Settings and set SELinux to Permissive. Then open Advanced options and choose Boot GSI from /dev/block/vdc. This boot uses \(QEMUEngineManager.gsiMemoryMB()) MB of RAM and \(QEMUEngineManager.gsiCPUCount) cores. ePhone uses an interpreter, not JIT, so it can be slow or stop."
                    showGSIAlert = true
                }
            } catch {
                DispatchQueue.main.async {
                    isImportingGSI = false
                    gsiAlertText = error.localizedDescription
                    showGSIAlert = true
                }
            }
        }
    }
}

// MARK: - Boot log

private enum EmulatorSheet: String, Identifiable {
    case bootLog
    case jit
    case core
    case gsiPicker

    var id: String { rawValue }
}

struct BootLogSheet: View {
    @ObservedObject var engine: QEMUEngineManager
    @Environment(\.presentationMode) private var presentationMode

    init(engine: QEMUEngineManager) {
        _engine = ObservedObject(wrappedValue: engine)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if engine.logLines.isEmpty {
                            Text("No log lines yet.")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.white.opacity(0.4))
                        } else {
                            ForEach(Array(engine.logLines.indices), id: \.self) { index in
                                Text(engine.logLines[index])
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.75))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
            }
            .navigationTitle("Boot Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Copy") {
                        UIPasteboard.general.string = engine.logText
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
