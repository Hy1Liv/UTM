//
//  CreatePhoneSheetView.swift
//  ePhone
//
//  Brand selector, preset picker, resource sliders, manual import and the
//  live progress of the one-click provisioning pipeline.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CreatePhoneSheetView: View {
    @ObservedObject var store: LibraryStore
    @StateObject private var provisioner = OneClickProvisioner()
    @Environment(\.presentationMode) private var presentationMode

    @State private var selectedBrand: PhoneBrand = .quantumOS
    @State private var selectedPresetID: String = FirmwareCatalog.quantumOS.id
    @State private var deviceName = ""
    @State private var ramMB = PhoneBrand.quantumOS.defaultRAMMB
    @State private var storageGB = PhoneBrand.quantumOS.defaultStorageGB
    @State private var customURL = ""
    @State private var activeSheet: CreateSheet?
    @State private var pendingImportURL: URL?
    @State private var coreInstalled = false
    @State private var didPrepare = false
    @State private var scheduledDismiss = false
    @State private var showEngine = false

    init(store: LibraryStore) {
        _store = ObservedObject(wrappedValue: store)
    }

    private var accent: Color { BrandTheme.accent(selectedBrand) }

    private var preset: FirmwareCatalogItem {
        FirmwareCatalog.item(withID: selectedPresetID)
            ?? FirmwareCatalog.defaultItem(for: selectedBrand)
            ?? FirmwareCatalog.quantumOS
    }

    private var brandPresets: [FirmwareCatalogItem] {
        FirmwareCatalog.items(for: selectedBrand)
    }

    /// Architecture the selected preset needs. The x86 Windows preset uses the
    /// x86 core; every other preset uses the brand default.
    private var presetArchitecture: PhoneArchitecture {
        preset.guestArchitecture ?? selectedBrand.architecture
    }

    var body: some View {
        NavigationView {
            ZStack {
                background
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        brandSection
                        presetSection
                        nameSection
                        resourcesSection
                        if provisioner.phase != .idle {
                            progressSection
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle("Create ePhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismissSheet() }
                        .disabled(false)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                createBar
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showEngine) {
            OriginalEngineView()
                .ignoresSafeArea()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                DocumentPicker { url in
                    activeSheet = nil
                    pendingImportURL = url
                }
            case .core:
                CoreSetupSheet(brand: selectedBrand, architecture: presetArchitecture) {
                    coreInstalled = QEMUCoreSupport.report(for: selectedBrand, architecture: presetArchitecture).isAvailable
                }
            case .rules:
                FirmwareRulesView()
            case .realSystems:
                RealSystemsView(selectedBrand: selectedBrand)
            }
        }
        .onAppear(perform: prepareInitialState)
        .onChange(of: provisioner.phase) { phase in
            guard phase == .completed,
                  let instance = provisioner.createdInstance,
                  !scheduledDismiss else {
                return
            }
            scheduledDismiss = true
            store.markProvisioned(instance)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                presentationMode.wrappedValue.dismiss()
            }
        }
    }

    private var background: some View {
        ZStack {
            Color(hex: "07090C")
            RadialGradient(colors: [accent.opacity(0.18), Color.clear],
                           center: .topTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }

    // MARK: - Sections

    private var brandSection: some View {
        section("Platform") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 9)], spacing: 9) {
                ForEach(PhoneBrand.allCases) { brand in
                    brandTile(brand: brand)
                }
            }
            Button(action: { showEngine = true }) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.orange.opacity(0.15))
                            .frame(width: 30, height: 30)
                        Image(systemName: "iphone.homebutton")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.orange)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ePhone Engine (original)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.9))
                        Text("ARMv6 + Thumb core. Runs an S5L8900 platform test. It is not an iPhone OS boot.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.45))
                            .lineLimit(3)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.orange.opacity(0.8))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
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

            Button(action: { activeSheet = .rules }) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.cyan.opacity(0.13))
                            .frame(width: 30, height: 30)
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.cyan.opacity(0.85))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Image rules")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.9))
                        Text("What ePhone can host, link, or read from your device.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.45))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.3))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.cyan.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.cyan.opacity(0.14), lineWidth: 0.7)
                        )
                )
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: { activeSheet = .realSystems }) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.orange.opacity(0.13))
                            .frame(width: 30, height: 30)
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.orange.opacity(0.85))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Real systems")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundColor(.white.opacity(0.9))
                        Text("Where One UI, HyperOS, Fire OS, HarmonyOS and Windows Phone live.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.45))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.3))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.orange.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.orange.opacity(0.14), lineWidth: 0.7)
                        )
                )
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private func brandTile(brand: PhoneBrand) -> some View {
        let isSelected = brand == selectedBrand
        let isAvailable = brand.hasShippedCore || brand.opensPlatformTest
        return Button(action: {
            guard !provisioner.isBusy, isAvailable else { return }
            if brand.opensPlatformTest {
                showEngine = true
            } else {
                selectBrand(brand)
            }
        }) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(BrandTheme.accent(brand).opacity(isSelected ? 0.25 : 0.13))
                        .frame(width: 32, height: 32)
                    Image(systemName: brand.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrandTheme.accent(brand))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(brand.displayName)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(isAvailable ? brand.platformLine : "Core not in this build")
                        .font(.system(size: 8, weight: .medium, design: .rounded))
                        .foregroundColor(isAvailable ? .white.opacity(0.4) : .orange.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if brand.opensPlatformTest {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(BrandTheme.accent(brand))
                } else if !isAvailable {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.orange.opacity(0.75))
                } else if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(BrandTheme.accent(brand))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? BrandTheme.accent(brand).opacity(0.13) : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? BrandTheme.accent(brand).opacity(0.9) : Color.white.opacity(0.07),
                            lineWidth: isSelected ? 1.3 : 0.7)
            )
            .opacity(isAvailable ? 1 : 0.55)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(provisioner.isBusy || !isAvailable)
    }

    private var presetSection: some View {
        section("Preset") {
            VStack(alignment: .leading, spacing: 9) {
                Menu {
                    ForEach(brandPresets) { item in
                        Button(action: {
                            selectPreset(item)
                        }) {
                            Text("\(item.title) · \(item.version)")
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(preset.title)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(preset.version)
                                    .font(.system(size: 9, weight: .medium, design: .rounded))
                                    .foregroundColor(.white.opacity(0.45))
                                Text("·")
                                    .foregroundColor(.white.opacity(0.2))
                                Text(preset.sizeText)
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.55))
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            tag(preset.availability.shortLabel,
                                color: availabilityColor(preset.availability))
                            tag(preset.isDirectFileURL ? "DIRECT FILE" : "SOURCE PAGE",
                                color: preset.isDirectFileURL ? .green : .orange)
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white.opacity(0.3))
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color.white.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
                    )
                }
                .disabled(provisioner.isBusy)

                VStack(alignment: .leading, spacing: 5) {
                    TextField("Custom direct URL (.zip, .xz, .img, .vhd)", text: $customURL)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(.white)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(Color.white.opacity(0.07), lineWidth: 0.7)
                        )
                        .disabled(provisioner.isBusy)

                    if selectedBrand == .windowsPhone && preset.guestArchitecture == .x86 && pendingImportURL == nil && customURL.isEmpty {
                        Label("Downloads a 2.2 GB x86 Windows 10 Mobile ZIP from the Internet Archive, then unpacks a 2.9 GB dynamic VHD that can grow to 10 GB. It needs the x86 core, about 5.5 GB free at setup and is very slow on iPhone. ePhone does not host it.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if preset.basePresetID != nil && pendingImportURL == nil && customURL.isEmpty {
                        Label("One tap downloads the free LineageOS 24 VM (1.07 GB) as the base and the \(preset.sizeText) \(preset.guestSystem ?? "GSI") image. Setup needs about \((preset.sizeMB + (preset.expandedSizeMB ?? 2800) + 1023) / 1024) GB free. In the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. ePhone does not host the GSI, no licence is granted, this preset is experimental and unproven, and no \(preset.guestSystem ?? "GSI") boot in ePhone has been seen.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if preset.notAvailableYet {
                        Label("Fire OS is not available yet. This tile shows the real system name and no stand-in. No preset downloads Fire OS yet.",
                              systemImage: "exclamationmark.triangle")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if selectedBrand == .windowsPhone && preset.guestArchitecture != .x86 && pendingImportURL == nil && customURL.isEmpty {
                        Label("Windows Phone needs a bootable ARM32 VHD. Import a file or paste a direct link. No image ships.",
                              systemImage: "info.circle")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if selectedBrand != .windowsPhone && pendingImportURL == nil && !preset.isDirectFileURL && customURL.isEmpty {
                        Label("This entry links to a download page. Add a direct link or import a file.",
                              systemImage: "info.circle")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange.opacity(0.85))
                    }
                    if !customURL.isEmpty {
                        Label("The custom link overrides the preset URL.",
                              systemImage: "link")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.green.opacity(0.8))
                    }
                    Label(preset.resolvedAvailabilityNote, systemImage: availabilitySymbol(preset.availability))
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(availabilityColor(preset.availability).opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var nameSection: some View {
        section("Device name") {
            TextField("My ePhone", text: $deviceName)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
                )
                .disabled(provisioner.isBusy)
        }
    }

    private var resourcesSection: some View {
        section("Resources") {
            VStack(spacing: 14) {
                if preset.id == FirmwareCatalog.quantumOS.id {
                    VStack(spacing: 14) {
                        sliderRow(title: "Guest RAM",
                                  value: SystemMetrics.ramText(ramMB),
                                  binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                                  range: ramRange(brand: selectedBrand, preset: preset),
                                  step: 256)
                        VStack(alignment: .leading, spacing: 6) {
                            resourceFact(title: "CPU", value: "2 cores")
                            resourceFact(title: "Root disk", value: "512 MB (fixed)")
                            resourceFact(title: "Display", value: "480 × 1040")
                        }
                        ramHeadroomNote
                    }
                    Label("Compuxter is the brand. QuantumOS is its free phone system: its own custom kernel and shell, built-in apps and a local store, with no UEFI or other third-party boot firmware. The image carries its own 512 MB disk and uses 2 cores. RAM is adjustable from 512 MB to 2 GB, limited to the memory headroom iOS gives ePhone. CI boots it in QEMU and checks the built-in apps with touch input; an iPhone boot has not been observed yet. The first boot is slow on the interpreter.",
                          systemImage: "atom")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preset.id == FirmwareCatalog.openHarmonyID {
                    VStack(spacing: 14) {
                        sliderRow(title: "Guest RAM",
                                  value: SystemMetrics.ramText(ramMB),
                                  binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                                  range: ramRange(brand: selectedBrand, preset: preset),
                                  step: 256)
                        VStack(alignment: .leading, spacing: 6) {
                            resourceFact(title: "CPU", value: "\(min(4, GuestResources.hostCPUCores)) cores")
                            resourceFact(title: "Disks", value: "6 fixed raw images")
                        }
                        ramHeadroomNote
                    }
                    Label("OpenHarmony uses the Guest RAM slider, up to 4 GB and never more than the memory headroom iOS reports for ePhone. The package fixes the six disks, so the disk slider does not apply. The archive is 1.06 GB and expands to several GB. Upstream warns TCG can be too slow and ePhone uses an interpreter; no phone boot has been seen yet.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preset.guestArchitecture == .x86 {
                    VStack(spacing: 14) {
                        sliderRow(title: "Guest RAM",
                                  value: "\(ramMB) MB",
                                  binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                                  range: ramRange(brand: selectedBrand, preset: preset),
                                  step: 256)
                        VStack(alignment: .leading, spacing: 6) {
                            resourceFact(title: "CPU", value: "2 cores (software emulation)")
                            resourceFact(title: "Disk", value: "Fixed VHD from the image")
                            resourceFact(title: "Display", value: "Set by the guest")
                        }
                        ramHeadroomNote
                    }
                    Label("This downloads Microsoft's x86 Windows 10 Mobile 14393 emulator disk from a community Internet Archive ZIP. ePhone does not host it. The ZIP is about 2.2 GB and unpacks to a 2.9 GB dynamic VHD, so setup needs about 5.5 GB free. The VHD grows as Windows writes (10 GB virtual size), so keep free space for it. The x86 core is an interpreter: the first boot can take a very long time or may not finish. The storage slider does not apply.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preset.basePresetID != nil {
                    VStack(spacing: 14) {
                        sliderRow(title: "Guest RAM",
                                  value: SystemMetrics.ramText(ramMB),
                                  binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                                  range: ramRange(brand: selectedBrand, preset: preset),
                                  step: 256)
                        VStack(alignment: .leading, spacing: 6) {
                            resourceFact(title: "CPU", value: "\(min(GuestResources.gsiCPUCount, GuestResources.hostCPUCores)) cores (interpreter)")
                            resourceFact(title: "Disks", value: "LineageOS base + \(preset.guestSystem ?? "GSI") (vdc)")
                        }
                        ramHeadroomNote
                    }
                    Label("The setup downloads the free LineageOS 24 VM as the base and attaches the \(preset.guestSystem ?? "GSI") image as the third disk. It needs about \((preset.sizeMB + (preset.expandedSizeMB ?? 2800) + 1023) / 1024) GB free. After setup, boot it and, in the LineageOS boot menu, set SELinux to Permissive and choose Boot GSI from /dev/block/vdc. The RAM slider starts at the value recommended for this iPhone (up to 4 GB, with 512 MB kept free for iOS when the preset would take the whole headroom) and can be lowered. The GSI is an outside community copy, not from ePhone. No open licence is granted, the preset is experimental and unproven, and no \(preset.guestSystem ?? "GSI") boot in ePhone has been seen.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preset.id == FirmwareCatalog.linuxPhoneID {
                    VStack(spacing: 14) {
                        sliderRow(title: "Guest RAM",
                                  value: SystemMetrics.ramText(ramMB),
                                  binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                                  range: ramRange(brand: selectedBrand, preset: preset),
                                  step: 256)
                        sliderRow(title: "Data disk (/home)",
                                  value: "\(storageGB) GB",
                                  binding: Binding<Double>(get: { Double(storageGB) }, set: { storageGB = Int($0) }),
                                  range: 4.0...64.0,
                                  step: 2)
                        VStack(alignment: .leading, spacing: 6) {
                            resourceFact(title: "CPU", value: "2 cores")
                            resourceFact(title: "Root disk", value: "6 GB (fixed)")
                            resourceFact(title: "Display", value: "720 × 1440")
                        }
                        ramHeadroomNote
                    }
                    Label("ePhone Linux Phone 1.0: Debian 12 ARM64 with Phosh and GDM autologin. One tap downloads the 606 MB ZIP from the ePhone GitHub release, checks the SHA-256, unpacks the 6 GB root disk, kernel and initramfs and creates the data disk. It boots its own kernel directly on QEMU virt with no UEFI and no GRUB. Login is ephone / ephone (also the sudo password). A PC QEMU test reached the Phosh app grid at 720 × 1440; an iPhone boot has not been seen yet, and the interpreter is slow. The files are plain and editable. Experimental and unproven.",
                          systemImage: "shippingbox")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preset.id == FirmwareCatalog.ubuntuTouchID {
                    VStack(alignment: .leading, spacing: 6) {
                        resourceFact(title: "Format", value: "Plain files (ubuntutouch/)")
                        resourceFact(title: "Files", value: "Rootfs, device package, keyring")
                        resourceFact(title: "Checks", value: "SHA-256 on all three files")
                    }
                    Label("Ubuntu Touch by UBports for the PinePhone (16.04, arm64). One tap downloads the rootfs (362 MB), the device package (30 MB) and the keyring from UBports' own server, checks all three SHA-256 values and unpacks them to plain files under ubuntutouch/. Nothing is wrapped: the kernel, disks and system files are normal files you can change, and Ubuntu Touch includes the OpenStore for apps. No boot in ePhone yet: the PinePhone kernel targets its Allwinner A64 hardware, not the QEMU virt board. Experimental and unproven.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else if !preset.plainFolder.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        resourceFact(title: "Format", value: "Plain files (\(preset.plainFolder)/)")
                        resourceFact(title: "Guest RAM", value: "Not used (no QEMU boot yet)")
                    }
                    Label("This preset downloads real files and unpacks them under \(preset.plainFolder)/ in the phone folder. ePhone does not start QEMU for it, so there is no RAM or disk setting.", systemImage: "info.circle")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.orange.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    sliderRow(title: "Guest RAM",
                              value: SystemMetrics.ramText(ramMB),
                              binding: Binding<Double>(get: { Double(ramMB) }, set: { ramMB = Int($0) }),
                              range: ramRange(brand: selectedBrand, preset: preset),
                              step: 256)
                    sliderRow(title: "Data disk",
                              value: "\(storageGB) GB",
                              binding: Binding<Double>(get: { Double(storageGB) }, set: { storageGB = Int($0) }),
                              range: 1...128,
                              step: 1)
                    ramHeadroomNote

                    if preset.shipsOwnDisks {
                        Label("The image carries its own disks. The Guest RAM slider still applies, capped by the iPhone headroom. A GSI added later uses up to 8 cores, never more than this iPhone has. The storage slider does not resize the disks.",
                              systemImage: "shippingbox")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.45))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 8) {
                    architectureChip(presetArchitecture.displayName)
                    architectureChip(selectedBrand.firmwareFormat.displayName)
                    architectureChip(presetArchitecture.qemuBinaryName)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func resourceFact(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.7))
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(accent)
        }
    }

    private func sliderRow(title: String,
                           value: String,
                           binding: Binding<Double>,
                           range: ClosedRange<Double>,
                           step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.7))
                Spacer()
                Text(value)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(accent)
            }
            if range.upperBound > range.lowerBound {
                Slider(value: binding, in: range, step: step)
                    .accentColor(accent)
                    .disabled(provisioner.isBusy)
            } else {
                Text("Fixed at \(value) while the memory iOS gives ePhone stays at this level.")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(provisioner.phase.title)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(provisioner.statusText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("\(Int((provisioner.progress * 100).rounded()))%")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundColor(provisioner.phase == .failed ? .red : accent)
            }

            ProgressView(value: provisioner.progress)
                .progressViewStyle(LinearProgressViewStyle(tint: provisioner.phase == .failed ? .red : accent))
                .scaleEffect(x: 1, y: 1.6, anchor: .center)
                .padding(.vertical, 2)

            if !provisioner.detailText.isEmpty {
                Text(provisioner.detailText)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !provisioner.speedText.isEmpty {
                Label(provisioner.speedText, systemImage: "speedometer")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundColor(.green.opacity(0.8))
            }

            VStack(alignment: .leading, spacing: 5) {
                stepRow(1, "Device folder")
                stepRow(2, "Download firmware")
                stepRow(3, "Extract and build disks")
                stepRow(4, "Install boot files")
                stepRow(5, "Save instance.json")
            }
            .padding(.top, 2)

            if let message = provisioner.errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.red.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: { activeSheet = .picker }) {
                        Label("Import a local file instead", systemImage: "square.and.arrow.down")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.1)))
            }

            if !provisioner.logLines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(provisioner.logLines.suffix(4).indices), id: \.self) { index in
                        Text(provisioner.logLines[index])
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundColor(.white.opacity(0.35))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if provisioner.isBusy {
                Button(action: { provisioner.cancel() }) {
                    Text("Cancel setup")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(accent.opacity(0.22), lineWidth: 0.8)
                )
        )
    }

    /// Largest guest RAM iOS still lets ePhone allocate, in MB. One rule in
    /// GuestResources serves this slider, the QEMU arguments and the cards.
    private var maxGuestRAMMB: Int {
        max(512, GuestResources.headroomAvailableMB())
    }

    /// RAM slider range for the selected brand and preset. GuestResources owns
    /// the limits and the iPhone headroom cap, so the slider, the default and
    /// the saved value agree.
    private func ramLimits(brand: PhoneBrand, preset: FirmwareCatalogItem?) -> GuestRAMLimits {
        GuestResources.ramLimits(brand: brand, presetID: preset?.id)
    }

    private func ramRange(brand: PhoneBrand, preset: FirmwareCatalogItem?) -> ClosedRange<Double> {
        let limits = ramLimits(brand: brand, preset: preset)
        let low = min(limits.minimumMB, limits.maximumMB)
        let high = max(limits.minimumMB, limits.maximumMB)
        return Double(low)...Double(high)
    }

    /// Guest RAM that fits this iPhone with the selected preset.
    private var recommendedRAMForSelection: Int {
        DeviceProfile.current().recommendedRAM(for: ramLimits(brand: selectedBrand, preset: preset))
    }


    private var ramHeadroomNote: some View {
        Label("Recommended for this iPhone: \(SystemMetrics.ramText(recommendedRAMForSelection)). Guest RAM is limited to the memory headroom iOS gives ePhone (up to \(maxGuestRAMMB) MB now). A bigger guest can make iOS stop the app when a phone boots.", systemImage: "memorychip")
            .font(.system(size: 9, weight: .medium, design: .rounded))
            .foregroundColor(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var needsLocalImage: Bool {
        pendingImportURL == nil &&
        customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !preset.isDirectFileURL
    }

    private var canStartCreation: Bool {
        !provisioner.isBusy && selectedBrand.hasShippedCore && !needsLocalImage && !preset.notAvailableYet
    }

    private var createBar: some View {
        VStack(spacing: 7) {
            if let pendingImportURL = pendingImportURL {
                HStack(spacing: 6) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 9))
                        .foregroundColor(accent)
                    Text(pendingImportURL.lastPathComponent)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                    Button(action: { self.pendingImportURL = nil }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.35))
                    }
                    .buttonStyle(PlainButtonStyle())
                    Spacer()
                }
            }

            if selectedBrand.hasShippedCore && !coreInstalled {
                Button(action: { activeSheet = .core }) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.orange)
                        Text("Emulator core not ready — Boot will stop after setup.")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundColor(.orange.opacity(0.9))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("Fix")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundColor(.orange)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.1)))
                }
                .buttonStyle(PlainButtonStyle())
            }

            HStack(spacing: 9) {
                Button(action: { activeSheet = .picker }) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                        .overlay(Circle().stroke(Color.white.opacity(0.1), lineWidth: 0.7))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(provisioner.isBusy)

                Button(action: startCreation) {
                    HStack(spacing: 8) {
                        if provisioner.isBusy {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .black))
                        } else {
                            Image(systemName: pendingImportURL == nil ? "wand.and.stars" : "tray.and.arrow.up.fill")
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text(provisioner.isBusy
                             ? "Working…"
                             : (preset.notAvailableYet
                                ? "Not available yet"
                                : (needsLocalImage
                                   ? "Import a file first"
                                   : (provisioner.phase == .failed
                                      ? "Retry"
                                      : (pendingImportURL == nil ? "Create ePhone" : "Install local file")))))
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(accent.opacity(canStartCreation ? 1.0 : 0.5)))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!canStartCreation)
            }

            if provisioner.phase == .idle {
                Text(preset.notAvailableYet
                     ? "Fire OS is not available yet."
                     : (needsLocalImage
                        ? "Import a \(selectedBrand.firmwareFormat.displayName) file, or paste a direct link."
                        : "Downloads \(preset.sizeText) · \(presetArchitecture.displayName)"))
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.3))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(Material.ultraThinMaterial)
        .overlay(Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5), alignment: .top)
    }

    // MARK: - Helpers

    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundColor(.white.opacity(0.35))
            content()
        }
    }

    private func availabilityColor(_ availability: FirmwareAvailability) -> Color {
        switch availability {
        case .freeHosted: return .green
        case .ownerDownload: return .orange
        case .outsideDownload: return .orange
        case .userImport: return .cyan
        }
    }

    private func availabilitySymbol(_ availability: FirmwareAvailability) -> String {
        switch availability {
        case .freeHosted: return "shippingbox.fill"
        case .ownerDownload: return "arrow.down.circle.fill"
        case .outsideDownload: return "globe"
        case .userImport: return "lock.shield.fill"
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 4, height: 4)
            Text(text)
                .font(.system(size: 6.5, weight: .heavy, design: .rounded))
                .foregroundColor(color.opacity(0.9))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.1)))
    }

    private func architectureChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .semibold, design: .rounded))
            .foregroundColor(.white.opacity(0.5))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func stepRow(_ index: Int, _ title: String) -> some View {
        let completed = provisioner.phase.stepNumber > index
        let current = provisioner.phase.stepNumber == index
        return HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(completed ? accent : (current ? accent.opacity(0.25) : Color.white.opacity(0.06)))
                    .frame(width: 13, height: 13)
                if completed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 6, weight: .black))
                        .foregroundColor(.black)
                } else {
                    Text("\(index)")
                        .font(.system(size: 6.5, weight: .bold, design: .rounded))
                        .foregroundColor(current ? accent : .white.opacity(0.3))
                }
            }
            Text(title)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(completed || current ? .white.opacity(0.7) : .white.opacity(0.28))
            Spacer()
        }
    }

    // MARK: - Actions

    private func prepareInitialState() {
        guard !didPrepare else { return }
        didPrepare = true
        selectedBrand = .quantumOS
        selectedPresetID = FirmwareCatalog.quantumOS.id
        ramMB = defaultRAM(for: .quantumOS, preset: FirmwareCatalog.quantumOS)
        storageGB = PhoneBrand.quantumOS.defaultStorageGB
        deviceName = store.uniqueName(for: "Compuxter 1")
        coreInstalled = QEMUCoreSupport.report(for: selectedBrand, architecture: presetArchitecture).isFileFound
    }

    /// Selects a brand and its default preset together, so the preset, RAM
    /// and storage always belong to the same brand.
    private func selectBrand(_ brand: PhoneBrand) {
        guard !provisioner.isBusy, brand != selectedBrand else { return }
        selectedBrand = brand
        applyBrandDefaults(brand)
    }

    /// Selects a preset and applies its RAM and core defaults at once.
    private func selectPreset(_ item: FirmwareCatalogItem) {
        guard !provisioner.isBusy, item.id != selectedPresetID else { return }
        selectedPresetID = item.id
        customURL = ""
        applyPresetDefaults(item)
    }

    private func applyBrandDefaults(_ brand: PhoneBrand) {
        let defaultPreset = FirmwareCatalog.defaultItem(for: brand)
        ramMB = defaultRAM(for: brand, preset: defaultPreset)
        storageGB = brand.defaultStorageGB
        let presetID = defaultPreset?.id
        selectedPresetID = presetID ?? FirmwareCatalog.quantumOS.id
        deviceName = store.uniqueName(for: "\(brand.displayName) 1")
        customURL = ""
        pendingImportURL = nil
        let architecture = defaultPreset?.guestArchitecture ?? brand.architecture
        coreInstalled = QEMUCoreSupport.report(for: brand, architecture: architecture).isFileFound
    }

    /// RAM and core check follow the preset, so switching between the x86
    /// Windows preset and the ARM32 VHD preset picks the right default and core.
    private func applyPresetDefaults(_ item: FirmwareCatalogItem) {
        ramMB = defaultRAM(for: selectedBrand, preset: item)
        if item.shipsOwnDisks {
            storageGB = selectedBrand.defaultStorageGB
        }
        let architecture = item.guestArchitecture ?? selectedBrand.architecture
        coreInstalled = QEMUCoreSupport.report(for: selectedBrand, architecture: architecture).isFileFound
    }

    private func defaultRAM(for brand: PhoneBrand, preset: FirmwareCatalogItem?) -> Int {
        let limits = GuestResources.ramLimits(brand: brand, presetID: preset?.id)
        return DeviceProfile.current().recommendedRAM(for: limits)
    }

    private func startCreation() {
        guard !provisioner.isBusy, selectedBrand.hasShippedCore, !needsLocalImage else { return }
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = store.uniqueName(for: trimmed.isEmpty ? "\(selectedBrand.displayName) 1" : trimmed)

        if let localFile = pendingImportURL {
            provisioner.importLocalFile(localFile,
                                        name: finalName,
                                        brand: selectedBrand,
                                        preset: preset,
                                        ramMB: ramMB,
                                        storageGB: storageGB)
        } else {
            provisioner.createPhone(name: finalName,
                                    brand: selectedBrand,
                                    preset: preset,
                                    ramMB: ramMB,
                                    storageGB: storageGB,
                                    overrideURL: customURL)
        }
    }

    private func dismissSheet() {
        if provisioner.isBusy {
            provisioner.cancel()
        }
        presentationMode.wrappedValue.dismiss()
    }
}

// MARK: - Document picker

private enum CreateSheet: String, Identifiable {
    case picker
    case core
    case rules
    case realSystems

    var id: String { rawValue }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.item], asCopy: true)
        controller.allowsMultipleSelection = false
        controller.shouldShowFileExtensions = true
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
