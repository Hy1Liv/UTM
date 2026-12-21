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
    @StateObject private var gsiDownload = GSIDownloadHandle()
    @Environment(\.presentationMode) private var presentationMode

    @State private var activeSheet: EmulatorSheet?
    @State private var hasGSI: Bool
    @State private var showGSIAlert = false
    @State private var gsiAlertText = ""
    @State private var isImportingGSI = false
    @State private var isDownloadingGSI = false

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
                CoreSetupSheet(brand: brand, architecture: engine.guestArchitecture) {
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
            case .gsiURL:
                GSIURLSheet { link in
                    activeSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        downloadAndImportGSI(link)
                    }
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
                if brand.isAndroidFamily && engine.manifest.usesAndroidVM {
                    Button(action: { activeSheet = .gsiPicker }) {
                        Label(hasGSI ? "Replace System Image (GSI)" : "Add System Image (GSI)",
                              systemImage: "internaldrive")
                    }
                    .disabled(isImportingGSI)
                    Button(action: { activeSheet = .gsiURL }) {
                        Label("Add System Image from URL", systemImage: "link")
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
                HStack(spacing: 10) {
                    Text("Adding the system image. Keep ePhone open.")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    if isDownloadingGSI {
                        Button("Cancel") { gsiDownload.cancel() }
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundColor(.orange)
                            .buttonStyle(PlainButtonStyle())
                    }
                }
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
        let resources = GuestResources.resolve(for: engine.instance)
        return HStack(spacing: 8) {
            infoChip(icon: "memorychip", text: ramLabel(resources.ramMB))
            infoChip(icon: "internaldrive", text: engine.isQuantumOS ? "512 MB disk" : (engine.isOpenHarmony ? "6 disks" : (engine.isWindowsX86 ? "fixed VHD" : "\(engine.instance.storageGB) GB")))
            infoChip(icon: "cpu", text: (hasGSI || engine.isOpenHarmony) ? "\(resources.cpuCount) cores" : engine.guestArchitecture.displayName)
            Spacer(minLength: 4)

            // A failed state can still own a live QEMU machine (for example
            // when an earlier stop timed out), so offer Power Off while the
            // core runs, not only while the UI state is active.
            let coreRunning = engine.state.isActive || ephone_qemu_is_running() == 1
            if coreRunning {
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

    private func ramLabel(_ mb: Int) -> String {
        if mb >= 1024 {
            let gb = Double(mb) / 1024.0
            return gb == gb.rounded() ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
        }
        return "\(mb) MB"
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
        // Up to 16 seconds: a core that is still inside qemu_init() stops as
        // soon as init returns and its pending quit is applied.
        waitForStopAndBoot(attemptsLeft: 80)
    }

    /// Waits until the core has really stopped, then boots a fresh core copy.
    private func waitForStopAndBoot(attemptsLeft: Int) {
        if engine.state.isActive {
            guard attemptsLeft > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                waitForStopAndBoot(attemptsLeft: attemptsLeft - 1)
            }
        } else if engine.state == .stopped || engine.state == .idle {
            engine.boot()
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
        let instance = engine.instance
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try GSIImporter.attach(from: url, to: instance)
                DispatchQueue.main.async { finishGSI(nil) }
            } catch {
                DispatchQueue.main.async { finishGSI(error.localizedDescription) }
            }
        }
    }

    /// One end for both import paths: close the busy state and show the result.
    private func finishGSI(_ error: String?) {
        isImportingGSI = false
        isDownloadingGSI = false
        gsiDownload.downloader = nil
        if error == nil {
            hasGSI = true
        }
        gsiAlertText = error ?? gsiReadyMessage
        showGSIAlert = true
    }

    /// Downloads a GSI from a direct link, then attaches it like a local file.
    private func downloadAndImportGSI(_ link: String) {
        guard !isImportingGSI else { return }
        guard !engine.state.isActive else {
            gsiAlertText = "Power off the phone first. Then add the system image."
            showGSIAlert = true
            return
        }
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            gsiAlertText = "Paste a full http or https link to a GSI file."
            showGSIAlert = true
            return
        }
        let instance = engine.instance
        // A neutral extension makes GSIImporter read the magic bytes.
        let destination = instance.directoryURL.appendingPathComponent("gsi-download.bin")
        let downloader = FirmwareDownloader()
        gsiDownload.downloader = downloader
        isDownloadingGSI = true
        isImportingGSI = true
        DispatchQueue.global(qos: .userInitiated).async {
            let semaphore = DispatchSemaphore(value: 0)
            var result: Result<URL, Error>?
            var spaceMessage: String?
            var checkedSpace = false
            downloader.download(from: url, to: destination, progress: { _, expected, _ in
                guard !checkedSpace, expected > 0 else { return }
                checkedSpace = true
                if let message = GSIImporter.freeSpaceMessage(needed: expected * 3, at: instance.directoryURL) {
                    spaceMessage = message
                    downloader.cancel()
                }
            }, completion: { downloadResult in
                result = downloadResult
                semaphore.signal()
            })
            semaphore.wait()

            var failure: String?
            switch result {
            case .success(let file):
                do {
                    try GSIImporter.attach(from: file, to: instance)
                } catch {
                    try? FileManager.default.removeItem(at: file)
                    failure = error.localizedDescription
                }
            case .failure(let error):
                try? FileManager.default.removeItem(at: destination)
                failure = spaceMessage ?? error.localizedDescription
            case .none:
                failure = "The download did not start."
            }

            DispatchQueue.main.async { finishGSI(failure) }
        }
    }

    private var gsiReadyMessage: String {
        let resolved = GuestResources.resolve(for: engine.instance)
        return "The GSI is on the third disk. Tap Boot. In the LineageOS boot menu, open Settings and set SELinux to Permissive. Then open Advanced options and choose Boot GSI from /dev/block/vdc. This boot uses \(resolved.ramMB) MB of RAM and \(resolved.cpuCount) core\(resolved.cpuCount == 1 ? "" : "s"). You can change the RAM from the phone card. ePhone uses the interpreter core when JIT is off, so it can be slow or stop."
    }
}

// MARK: - GSI URL sheet

/// Holds the active GSI downloader so the Cancel button can stop it.
private final class GSIDownloadHandle: ObservableObject {
    weak var downloader: FirmwareDownloader?

    func cancel() {
        downloader?.cancel()
    }
}

private struct GSIURLSheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var link = ""
    let onDownload: (String) -> Void

    private var trimmedLink: String {
        link.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Paste a direct link to a raw ARM64 GSI. The link must point at a file, not a page. Power off the phone before you add it.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("https://example.com/system.img.xz", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundColor(.white)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                    Text("ePhone downloads the file, unpacks .xz or .zip, and attaches the image as the third disk. .img, .img.xz and .zip are accepted.")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(action: {
                        onDownload(trimmedLink)
                    }) {
                        Text("Download and add")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(Color.cyan.opacity(trimmedLink.isEmpty ? 0.35 : 1)))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(trimmedLink.isEmpty)
                }
                .padding(18)
            }
            .navigationTitle("System image URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
    }
}

// MARK: - Boot log

private enum EmulatorSheet: String, Identifiable {
    case bootLog
    case jit
    case core
    case gsiPicker
    case gsiURL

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
