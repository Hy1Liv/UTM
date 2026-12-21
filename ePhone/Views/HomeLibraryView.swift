//
//  HomeLibraryView.swift
//  ePhone
//
//  The dark device library: grid of created phones, live JIT badge, boot and
//  manage actions.
//

import SwiftUI
import UIKit

struct HomeLibraryView: View {
    @ObservedObject var store: LibraryStore

    @State private var activeSheet: LibrarySheet?
    @State private var bootTarget: VirtualPhoneInstance?
    @State private var activeAlert: LibraryAlert?
    @State private var jitStatus = JITDetector.current()
    @State private var coreInstalled = false
    @State private var coreFileFound = false
    @State private var coreSetupBrand: PhoneBrand = .android
    @State private var coreSetupArchitecture: PhoneArchitecture = .aarch64

    private let columns = [GridItem(.adaptive(minimum: 162), spacing: 14)]

    init(store: LibraryStore) {
        _store = ObservedObject(wrappedValue: store)
    }

    var body: some View {
        NavigationView {
            ZStack {
                background
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if let notice = store.autotuneNotice {
                            autotuneBanner(notice)
                        }
                        jitBanner
                        deviceBanner
                        if !coreInstalled {
                            coreBanner
                        }

                        HStack(spacing: 8) {
                            Text("DEVICES")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(1.8)
                                .foregroundColor(.white.opacity(0.4))
                            Text("\(store.instances.count)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundColor(.white.opacity(0.25))
                            Spacer()
                            if !store.instances.isEmpty {
                                Button(action: { activeSheet = .create }) {
                                    Label("New", systemImage: "plus")
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .foregroundColor(BrandTheme.accent(.android))
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }

                        if store.instances.isEmpty {
                            emptyState
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(store.instances) { instance in
                                    DeviceLibraryCard(instance: instance,
                                                      onBoot: { bootTarget = instance },
                                                      onRAM: { activeSheet = .ram(instance) },
                                                      onClone: { clone(instance) },
                                                      onDelete: { requestDelete(instance) })
                                }
                            }
                        }

                        Text("The IPA includes the ARM64 QEMU core, the x86 QEMU core and the UEFI firmware that some guests need. Every tile is marked experimental until an iPhone boot is confirmed. Compuxter is the first tile and runs QuantumOS, the project's own free phone system: one tap downloads its image, with its own custom kernel, shell, apps and store, and it boots its kernel directly with no UEFI firmware. CI boots and touch-tests it in QEMU. The Pixel tile runs the free LineageOS 24 build. The Redmi, Galaxy and OnePlus tiles have one-tap presets for HyperOS 2, One UI 8 and OxygenOS 16 GSIs (unofficial ports attached to the LineageOS VM as the third disk), and the Mate tile has the OpenHarmony 7.0 one-tap preset; no boot of these systems in ePhone has been seen. The Linux tile's default one-tap preset is ePhone Linux Phone 1.0 (Debian 12 + Phosh): it boots its own kernel directly on QEMU virt with no UEFI, and a PC QEMU test reached the Phosh app grid, but no iPhone boot has been seen yet. A second Linux preset offers Ubuntu Touch by UBports as plain files. The Fire tile shows Fire OS as not available yet with no stand-in. Every phone card has a RAM button, so you can change guest RAM after setup, capped by the iPhone memory headroom. The iPhone banner shows this iPhone's model, CPU cores and RAM, and sets safe RAM for every phone in one tap. Windows Phone has an experimental one-tap x86 preset for Microsoft's Windows 10 Mobile 14393 emulator disk, linked from the Internet Archive, and an ARM32 preset that takes your own VHD. The x86 path is very slow on iPhone and no iPhone boot has been seen. The iPhone tile runs the original engine and does not finish an iPhone OS boot.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.28))
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onAppear { store.applyRecommendedRAMOnce() }
        .sheet(item: $activeSheet, onDismiss: { store.reload(); refreshRuntimeState() }) { sheet in
            switch sheet {
            case .create:
                CreatePhoneSheetView(store: store)
            case .jit:
                JITStatusSheet(status: jitStatus, onChange: { jitStatus = $0 })
            case .core:
                CoreSetupSheet(brand: coreSetupBrand, architecture: coreSetupArchitecture) {
                    refreshRuntimeState()
                }
            case .ram(let instance):
                PhoneResourcesSheet(instance: instance, store: store)
            case .device:
                DeviceOptimizerSheet(store: store)
            }
        }
        .fullScreenCover(item: $bootTarget, onDismiss: { store.reload(); refreshRuntimeState() }) { instance in
            EmulatorScreenView(instance: instance)
        }
        .alert(item: $activeAlert) { alert in
            switch alert {
            case .delete(let instance):
                return Alert(title: Text("Delete \(instance.name)?"),
                             message: Text("This removes the device folder, its disks and snapshots. This cannot be undone."),
                             primaryButton: .destructive(Text("Delete")) {
                                 delete(instance)
                             },
                             secondaryButton: .cancel())
            case .message(let title, let message):
                return Alert(title: Text(title),
                             message: Text(message),
                             dismissButton: .default(Text("OK")))
            }
        }
        .onAppear {
            store.reload()
            refreshRuntimeState()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshRuntimeState()
        }
    }

    /// Shows the result of the one-time RAM tuning after an update. The
    /// Optimise all phones button in My iPhone still works at any time.
    private func autotuneBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.green)
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(action: { store.dismissAutotuneNotice() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.5))
                    .padding(4)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.green.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.green.opacity(0.25), lineWidth: 0.7)
                )
        )
    }

    private var background: some View {
        ZStack {
            Color(hex: "07090C")
            RadialGradient(colors: [Color(hex: "173A5E").opacity(0.55), Color.clear],
                           center: .topLeading, startRadius: 10, endRadius: 620)
            RadialGradient(colors: [Color(hex: "3C1B5E").opacity(0.28), Color.clear],
                           center: .bottomTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("ePhone")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(hex: "9CC4F0")],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing))
                Text("16 brand tiles. 14 download in one tap.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
            }
            Spacer()
            Button(action: { activeSheet = .create }) {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .heavy))
                    Text("Create")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                }
                .foregroundColor(.black)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(LinearGradient(colors: [Color(hex: "7FE0B0"), Color(hex: "3DDC84")],
                                                  startPoint: .topLeading,
                                                  endPoint: .bottomTrailing))
                )
                .shadow(color: Color(hex: "3DDC84").opacity(0.35), radius: 12, x: 0, y: 4)
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private var coreBanner: some View {
        Button(action: {
            coreSetupBrand = store.instances.first(where: { $0.brand.hasShippedCore })?.brand ?? .linux
            activeSheet = .core
        }) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.15))
                        .frame(width: 30, height: 30)
                    Image(systemName: "cpu")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(coreFileFound ? "Core file found — not loaded" : "Emulator core missing")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(coreFileFound
                         ? "Tap to test it. An unsigned file will not load."
                         : "Boot cannot start. Tap to add or test a core.")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white.opacity(0.25))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.orange.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.orange.opacity(0.18), lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var jitBanner: some View {
        Button(action: { activeSheet = .jit }) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((jitStatus.isActive ? Color.green : Color.orange).opacity(0.15))
                        .frame(width: 30, height: 30)
                    Image(systemName: jitStatus.isActive ? "bolt.fill" : "tortoise.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(jitStatus.isActive ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(jitStatus.badgeText)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(jitStatus.subtitleText)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white.opacity(0.25))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.07), lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var deviceProfile: DeviceProfile {
        DeviceProfile.current()
    }

    private var deviceBanner: some View {
        Button(action: { activeSheet = .device }) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(BrandTheme.accent(.android).opacity(0.15))
                        .frame(width: 30, height: 30)
                    Image(systemName: "iphone")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(BrandTheme.accent(.android))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(deviceProfile.modelName)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(1)
                    Text("\(deviceProfile.cpuCores) CPU cores · \(SystemMetrics.memoryText(deviceProfile.deviceMemoryMB)) RAM · tap to optimise every phone")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white.opacity(0.25))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.07), lineWidth: 0.7)
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel("My iPhone and optimise settings")
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(BrandTheme.wallpaper(.android))
                    .frame(width: 96, height: 168)
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .stroke(Color.white.opacity(0.15), lineWidth: 1)
                    )
                Image(systemName: "iphone")
                    .font(.system(size: 34, weight: .light))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.top, 6)

            VStack(spacing: 5) {
                Text("No ePhones yet")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text("Create a phone in one tap.\nCompuxter (QuantumOS), Linux, Pixel, Galaxy, Redmi and Mate download a ready image. Fire OS is not available yet. Windows Phone can download a very slow x86 disk, or take your own VHD.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
            }

            Button(action: { activeSheet = .create }) {
                Label("Create your first ePhone", systemImage: "plus.circle.fill")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(BrandTheme.accent(.android)))
            }
            .buttonStyle(PlainButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                )
        )
    }

    private func refreshRuntimeState() {
        jitStatus = JITDetector.current()
        if let instance = store.instances.first(where: { $0.brand.hasShippedCore }) {
            coreSetupBrand = instance.brand
            let manifest = DeviceManifest.load(from: instance.directoryURL)
            coreSetupArchitecture = manifest?.resolvedArchitecture(for: instance.brand) ?? instance.brand.architecture
        } else {
            coreSetupBrand = .linux
            coreSetupArchitecture = .aarch64
        }
        let report = QEMUCoreSupport.report(for: coreSetupBrand, architecture: coreSetupArchitecture)
        coreInstalled = report.isAvailable
        coreFileFound = report.isFileFound
    }

    private func clone(_ instance: VirtualPhoneInstance) {
        do {
            _ = try store.clone(instance)
        } catch {
            activeAlert = .message(title: "Clone failed", message: error.localizedDescription)
        }
    }

    /// Opens the delete confirmation after the tapped menu or context menu has
    /// closed. Presenting an alert in the same frame as a menu action can drop
    /// it, which made Delete do nothing. The card also has a direct trash button.
    private func requestDelete(_ instance: VirtualPhoneInstance) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            activeAlert = .delete(instance)
        }
    }

    private func delete(_ instance: VirtualPhoneInstance) {
        if store.delete(instance) { return }
        let detail = store.lastError ?? "The device folder could not be removed."
        // The alert binding is cleared while the confirmation alert dismisses,
        // so present the error after that alert has closed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            activeAlert = .message(title: "Could not delete \(instance.name)",
                                   message: "\(detail)\n\nMake sure no phone is running, then try again.")
        }
    }
}

/// One alert presenter for the library. A single `.alert(item:)` serves both
/// the delete confirmation and error messages, so one alert cannot shadow the
/// other (two alert modifiers on the same view caused Delete to do nothing).
enum LibraryAlert: Identifiable {
    case delete(VirtualPhoneInstance)
    case message(title: String, message: String)

    var id: String {
        switch self {
        case .delete(let instance):
            return "delete-\(instance.id.uuidString)"
        case .message(let title, let message):
            return "message-\(title)-\(message)"
        }
    }
}

private enum LibrarySheet: Identifiable {
    case create
    case jit
    case core
    case ram(VirtualPhoneInstance)
    case device

    var id: String {
        switch self {
        case .create: return "create"
        case .jit: return "jit"
        case .core: return "core"
        case .ram(let instance): return "ram-\(instance.id.uuidString)"
        case .device: return "device"
        }
    }
}

// MARK: - Device card

struct DeviceLibraryCard: View {
    let instance: VirtualPhoneInstance
    let onBoot: () -> Void
    let onRAM: () -> Void
    let onClone: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: UIImage?

    init(instance: VirtualPhoneInstance,
         onBoot: @escaping () -> Void,
         onRAM: @escaping () -> Void,
         onClone: @escaping () -> Void,
         onDelete: @escaping () -> Void) {
        self.instance = instance
        self.onBoot = onBoot
        self.onRAM = onRAM
        self.onClone = onClone
        self.onDelete = onDelete
    }

    private var brand: PhoneBrand { instance.brand }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(BrandTheme.wallpaper(brand))

                MiniDevicePreview(instance: instance, thumbnail: thumbnail)
                    .padding(.top, 14)

                HStack(alignment: .top) {
                    brandBadge
                    Spacer()
                    HStack(spacing: 6) {
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color.red.opacity(0.9))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.black.opacity(0.35)))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityLabel("Delete \(instance.name)")
                        Menu {
                            Button(action: onBoot) {
                                Label("Boot", systemImage: "play.fill")
                            }
                            Button(action: onRAM) {
                                Label("Change RAM", systemImage: "memorychip")
                            }
                            Button(action: onClone) {
                                Label("Clone", systemImage: "plus.square.on.square")
                            }
                            Button(role: .destructive, action: onDelete) {
                                Label("Delete", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white.opacity(0.75))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.black.opacity(0.35)))
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 178)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(instance.name)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if !instance.isProvisioned {
                        Text("SETUP")
                            .font(.system(size: 6.5, weight: .heavy, design: .rounded))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                    }
                }
                Text(instance.presetName)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(1)
                Text(instance.resourceSummary)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Button(action: onRAM) {
                    HStack(spacing: 4) {
                        Image(systemName: "memorychip")
                            .font(.system(size: 9, weight: .bold))
                        Text("RAM")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel("Change RAM for \(instance.name)")

                Button(action: onBoot) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .heavy))
                        Text("Boot")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(BrandTheme.accent(brand)))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .stroke(Color.white.opacity(0.075), lineWidth: 0.8)
                )
        )
        .contextMenu {
            Button(action: onRAM) {
                Label("Change RAM", systemImage: "memorychip")
            }
            Button(action: onClone) {
                Label("Clone", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
        }
        .onAppear {
            thumbnail = UIImage(contentsOfFile: instance.snapshotThumbnailURL.path)
        }
    }

    private var brandBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: brand.symbolName)
                .font(.system(size: 8, weight: .bold))
            Text(brand.displayName)
                .font(.system(size: 8, weight: .bold, design: .rounded))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(Capsule().fill(BrandTheme.accent(brand).opacity(0.85)))
    }
}

private struct MiniDevicePreview: View {
    let instance: VirtualPhoneInstance
    let thumbnail: UIImage?

    var body: some View {
        GeometryReader { geometry in
            let height = max(60, geometry.size.height - 4)
            let width = max(1, min(geometry.size.width - 24, height * instance.brand.screenAspect + 12))
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.black)
                    .frame(width: width + 8, height: height)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(Color.white.opacity(0.22), lineWidth: 1)
                    )

                Group {
                    if let thumbnail = thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            BrandTheme.wallpaper(instance.brand)
                            VStack(spacing: 5) {
                                Image(systemName: instance.brand.symbolName)
                                    .font(.system(size: 18, weight: .light))
                                    .foregroundColor(.white.opacity(0.85))
                                Text(instance.brand.displayName)
                                    .font(.system(size: 7, weight: .bold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .frame(width: width, height: height - 12)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                if instance.brand.usesAndroidNavigationBar {
                    Circle()
                        .fill(Color.black)
                        .frame(width: 4, height: 4)
                        .offset(y: -(height / 2) + 10)
                } else {
                    Capsule()
                        .fill(Color.black.opacity(0.8))
                        .frame(width: width * 0.24, height: 3)
                        .offset(y: -(height / 2) + 9)
                }
            }
            .frame(width: geometry.size.width, height: height)
        }
        .frame(height: 140)
    }
}

// MARK: - RAM editor

/// Changes the guest RAM of an existing phone. Every profile reads the stored
/// value through GuestResources, so the change applies to the next boot.
struct PhoneResourcesSheet: View {
    let instance: VirtualPhoneInstance
    @ObservedObject var store: LibraryStore
    @Environment(\.presentationMode) private var presentationMode

    @State private var ramMB: Int
    @State private var saveError: String?
    private let limits: GuestRAMLimits
    private let manifest: DeviceManifest?
    private let accent: Color

    init(instance: VirtualPhoneInstance, store: LibraryStore) {
        self.instance = instance
        _store = ObservedObject(wrappedValue: store)
        let loaded = DeviceManifest.load(from: instance.directoryURL)
        let limits = GuestResources.ramLimits(brand: instance.brand,
                                              manifest: loaded,
                                              gsiAttached: GSIImporter.isGSIPhone(instance))
        self.manifest = loaded
        self.limits = limits
        self.accent = BrandTheme.accent(instance.brand)
        _ramMB = State(initialValue: min(max(instance.ramMB, limits.minimumMB), limits.maximumMB))
    }

    private var clampedRAM: Int {
        min(max(ramMB, limits.minimumMB), limits.maximumMB)
    }

    private var previewResources: GuestResources {
        var preview = instance
        preview.ramMB = clampedRAM
        return GuestResources.resolve(for: preview, manifest: manifest)
    }

    private var isPlainFiles: Bool {
        manifest?.guestProfile == "ubuntutouch" || manifest?.guestProfile == "plainfiles"
    }

    private var recommendedRAM: Int {
        DeviceProfile.current().recommendedRAM(for: limits)
    }

    private var deviceProfile: DeviceProfile {
        DeviceProfile.current()
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(instance.name)
                                .font(.system(size: 20, weight: .heavy, design: .rounded))
                                .foregroundColor(.white)
                            Text(instance.presetName)
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundColor(.white.opacity(0.45))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Guest RAM")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.85))
                                Spacer()
                                Text(SystemMetrics.ramText(clampedRAM))
                                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                                    .foregroundColor(accent)
                            }
                            if isPlainFiles || limits.minimumMB >= limits.maximumMB {
                                Text(isPlainFiles
                                     ? "Plain files: QEMU is not started, so guest RAM does not apply."
                                     : "Fixed at \(SystemMetrics.ramText(limits.maximumMB)): the current iOS memory headroom leaves no other value.")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.6))
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Slider(value: Binding<Double>(get: { Double(clampedRAM) },
                                                              set: { ramMB = min(max(Int($0), limits.minimumMB), limits.maximumMB) }),
                                       in: Double(limits.minimumMB)...Double(limits.maximumMB),
                                       step: 256)
                                    .accentColor(accent)
                            }
                            Text("The guest uses this memory only while it runs. Lower values leave more memory for iOS and other apps. Recommended for this iPhone: \(SystemMetrics.ramText(recommendedRAM)). iOS gives ePhone up to \(max(512, GuestResources.headroomAvailableMB())) MB of memory headroom now; a value above the headroom is not used.")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundColor(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Text("\(limits.minimumMB) MB")
                                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.35))
                                Spacer()
                                Text("\(limits.maximumMB) MB")
                                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.35))
                            }
                            if !isPlainFiles {
                                Button(action: { ramMB = recommendedRAM }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "wand.and.stars")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(clampedRAM == recommendedRAM
                                             ? "Recommended value is set"
                                             : "Use recommended: \(SystemMetrics.ramText(recommendedRAM))")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    }
                                    .foregroundColor(accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(accent.opacity(0.12)))
                                }
                                .buttonStyle(PlainButtonStyle())
                                .disabled(clampedRAM == recommendedRAM)
                            }
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.045))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                                )
                        )

                        VStack(alignment: .leading, spacing: 8) {
                            if isPlainFiles {
                                factRow("QEMU", "Not started for this preset (plain files)")
                                factRow("Guest RAM", "Not used")
                            } else {
                                factRow("QEMU will receive", "\(previewResources.ramMB) MB RAM · \(previewResources.cpuCount) cores")
                                factRow("Stored setting", "\(instance.ramMB) MB")
                                factRow("Recommended for this iPhone", "\(recommendedRAM) MB")
                                factRow("Allowed range", "\(limits.minimumMB) to \(limits.maximumMB) MB")
                            }
                            factRow("This iPhone", "\(deviceProfile.modelName) · \(deviceProfile.cpuCores) cores · \(SystemMetrics.memoryText(deviceProfile.deviceMemoryMB)) RAM")
                            factRow("Architecture", instance.brand.architecture.displayName)
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.035))
                        )

                        if isPlainFiles {
                            Label("This preset is plain files and does not start QEMU. A RAM change has no effect on it.", systemImage: "info.circle")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundColor(.orange.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let saveError = saveError {
                            Label(saveError, systemImage: "exclamationmark.triangle")
                                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                .foregroundColor(.red.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text("Memory is set per phone. The value you save is stored in instance.json, and at the next boot QEMU gets it as its -m argument. RAM above the iPhone headroom can make iOS stop the app, so the range is capped at the headroom.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.35))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("RAM and resources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") { save() }
                        .font(.system(size: 15, weight: .bold))
                        .disabled(isPlainFiles)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
    }

    private func save() {
        if store.setRAM(clampedRAM, for: instance) {
            presentationMode.wrappedValue.dismiss()
        } else {
            saveError = store.lastError ?? "The RAM setting could not be saved."
        }
    }


    private func factRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.6))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.trailing)
        }
    }
}
