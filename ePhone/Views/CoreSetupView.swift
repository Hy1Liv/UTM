//
//  CoreSetupView.swift
//  ePhone
//
//  Shows whether this build has a usable QEMU engine, where the app looks for
//  one, and lets the user import and test a core file.
//

import SwiftUI
import UIKit

struct CoreSetupSheet: View {
    private enum Sheet: String, Identifiable {
        case picker
        case jit

        var id: String { rawValue }
    }

    let brand: PhoneBrand
    let architecture: PhoneArchitecture
    var onCoreLoaded: (() -> Void)?

    @Environment(\.presentationMode) private var presentationMode
    @State private var report: QEMUCoreReport
    @State private var activeSheet: Sheet?
    @State private var showPaths = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var isTesting = false

    init(brand: PhoneBrand, architecture: PhoneArchitecture? = nil, onCoreLoaded: (() -> Void)? = nil) {
        self.brand = brand
        let resolved = architecture ?? brand.architecture
        self.architecture = resolved
        self.onCoreLoaded = onCoreLoaded
        _report = State(initialValue: QEMUCoreSupport.report(for: brand, architecture: resolved))
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        if let message = message {
                            messageBanner(message)
                        }
                        explanation
                        if brand.hasShippedCore {
                            expectedFiles
                            actions
                        }
                        searchPaths
                        notes
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Emulator Core")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                DocumentPicker { url in
                    activeSheet = nil
                    importCore(url)
                }
            case .jit:
                JITStatusSheet(status: JITDetector.current())
            }
        }
        .onAppear { refresh() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((report.isAvailable ? Color.green : Color.orange).opacity(0.16))
                    .frame(width: 52, height: 52)
                Image(systemName: report.isAvailable ? "checkmark.seal.fill" : "cpu")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(report.isAvailable ? .green : .orange)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(report.statusTitle)
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Text(report.isFileFound
                     ? (report.foundFileName ?? "Core file found")
                     : (!brand.hasShippedCore
                        ? "No \(architecture.displayName) core in this build"
                        : (report.bridgeReportsCore
                           ? "A core for another mode is loaded"
                           : "This IPA has no QEMU engine")))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(report.isAvailable ? .green.opacity(0.85) : .orange.opacity(0.9))
                    .lineLimit(2)
            }
        }
    }

    private func messageBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(messageIsError ? .orange : .green)
            Text(text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill((messageIsError ? Color.orange : Color.green).opacity(0.10)))
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CORE STATUS")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            Text(coreExplanation)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
            Text(coreExplanationDetail)
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var coreExplanation: String {
        if !brand.hasShippedCore {
            return "This build does not include a core for \(brand.displayName). It has only the ARM64 core for Linux and Android."
        }
        if report.isAvailable {
            return "The QEMU core is loaded. Boot can start this phone."
        }
        if report.bridgeReportsCore {
            return "A QEMU core is loaded for another brand or JIT mode. Tap Test the core to reload it for this phone."
        }
        if report.foundInBundle {
            return "The QEMU core is in this app bundle, but it is not loaded yet. Tap Test the core. If iOS refuses it, the loader error appears here."
        }
        if report.isFileFound {
            return "A QEMU core file is on this device, but it is not loaded. Tap Test the core to see the loader error."
        }
        return "This app bundle has no QEMU core. Boot stops until a compatible core is added."
    }

    private var coreExplanationDetail: String {
        if !brand.hasShippedCore {
            return brand.coreUnavailableReason ?? "Create a Linux phone to use the shipped core."
        }
        if report.isAvailable {
            return "The core is signed and loaded. Close this screen and tap Boot."
        }
        if report.bridgeReportsCore {
            return "The loaded core does not match this phone. Stop any running phone, then tap Test the core to load the right one."
        }
        if report.foundInBundle {
            return "A normal install can load only code signed with the app certificate. If you re-signed the IPA, keep the Frameworks folder and let the signing tool sign the dylib too."
        }
        return "iOS does not let an app download new executable code and load it. A normal install needs the core inside the signed app. The import below only works on a device that allows unsigned code, for example TrollStore."
    }

    private var expectedFiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("FILES ePhone LOOKS FOR")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            ForEach(Array(report.expectedFileNames.indices), id: \.self) { index in
                expectedFileRow(name: report.expectedFileNames[index], index: index)
            }
            Text("The \(brand.displayName) build uses \(report.binaryName). JIT is \(report.jitEnabled ? "ON" : "OFF") right now. When JIT is ON, ePhone tries the JIT core first (reusing this session's JIT memory after StikDebug grants it) and falls back to the interpreter core if no JIT memory is available. When JIT is OFF, it uses the interpreter core.")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.35))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func expectedFileRow(name: String, index: Int) -> some View {
        HStack(spacing: 7) {
            Text(name)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Text(index == 0 ? report.jitLabel : "fallback")
                .font(.system(size: 7, weight: .heavy, design: .rounded))
                .foregroundColor(.orange.opacity(0.9))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.orange.opacity(0.12)))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(0.04)))
    }

    private var actions: some View {
        VStack(spacing: 9) {
            Button(action: testCore) {
                Label(isTesting ? "Testing the core..." : "Test the core", systemImage: "bolt.horizontal.circle")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.black.opacity(isTesting ? 0.6 : 1))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.orange.opacity(isTesting ? 0.5 : 0.9)))
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(isTesting)

            Button(action: { activeSheet = .picker }) {
                Label("Add a core file (TrollStore only)", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.7))
            }
            .buttonStyle(PlainButtonStyle())

            HStack(spacing: 9) {
                Button(action: { refresh(); message = nil }) {
                    Label("Check again", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(PlainButtonStyle())

                Button(action: { activeSheet = .jit }) {
                    Label("JIT & signing", systemImage: "bolt.fill")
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

    private var searchPaths: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) { showPaths.toggle() }
            }) {
                HStack(spacing: 5) {
                    Text("FOLDERS ePhone SEARCHES")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(1.4)
                        .foregroundColor(.white.opacity(0.35))
                    Image(systemName: showPaths ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(.white.opacity(0.3))
                }
            }
            .buttonStyle(PlainButtonStyle())

            if showPaths {
                ForEach(report.searchDirectories, id: \.absoluteString) { directory in
                    Text(shortPath(directory.path))
                        .font(.system(size: 9, weight: .regular, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("NOTES")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundColor(.white.opacity(0.35))
            note("The core must be built for arm64 iOS, export qemu_main (or ephone_qemu_main) and ephone_qemu_framebuffer, and be signed with the same certificate as ePhone. A core without the framebuffer hook is unloaded.")
            note("A stock qemu-ios build uses a different loader interface and library name. It will not load unless it is built with these hooks.")
            note("A core is only the CPU emulator. A bootable firmware image is still required. The iPhone row has no core in this build; the separate ePhone Engine card runs the original ARMv6 + Thumb platform test.")
            note("JIT ON means a debugger is attached, or this session already holds a prepared JIT region. ePhone then loads the JIT core. With Xcode or another debugger on a device without TXM, the core makes its own executable mapping. On TXM, it asks StikDebug for executable memory through the universal.js script on the first JIT boot and reuses that region afterwards. If both routes fail, ePhone loads the interpreter core instead. JIT OFF uses the interpreter core.")
        }
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(Color.white.opacity(0.25))
                .frame(width: 3, height: 3)
                .padding(.top, 5)
            Text(text)
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.42))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func refresh() {
        report = QEMUCoreSupport.report(for: brand, architecture: architecture)
    }

    private func importCore(_ url: URL) {
        do {
            let destination = try QEMUCoreSupport.importCore(from: url, for: brand)
            message = "Added \(destination.lastPathComponent) to ePhone/cores. Tap Test the core."
            messageIsError = false
            refresh()
        } catch {
            message = error.localizedDescription
            messageIsError = true
        }
    }

    private func testCore() {
        guard !isTesting else { return }
        isTesting = true
        message = "Testing the core..."
        messageIsError = false
        // Loading a JIT core waits for StikDebug to prepare its 128 MiB region.
        // Keep that off the main thread so the sheet stays responsive.
        let brand = self.brand
        let architecture = self.architecture
        DispatchQueue.global(qos: .userInitiated).async {
            let result = QEMUCoreSupport.loadCore(for: brand, architecture: architecture)
            DispatchQueue.main.async {
                isTesting = false
                message = result.message
                messageIsError = !result.success
                refresh()
                if result.success {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        onCoreLoaded?()
                    }
                }
            }
        }
    }

    private func shortPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }
}
