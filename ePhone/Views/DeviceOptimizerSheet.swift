//
//  DeviceOptimizerSheet.swift
//  ePhone
//
//  Shows this iPhone's model, CPU and memory, and sets recommended guest RAM
//  for every phone in the library.
//

import SwiftUI

struct DeviceOptimizerSheet: View {
    @ObservedObject var store: LibraryStore
    @Environment(\.presentationMode) private var presentationMode

    @State private var profile = DeviceProfile.current()
    @State private var resultMessage: String?

    private let accent = BrandTheme.accent(.android)

    private struct Recommendation: Identifiable {
        let id: String
        let name: String
        let detail: String
        let brand: PhoneBrand
        let presetID: String?
        let guestProfile: String?
        let gsiAttached: Bool
    }

    private let recommendations: [Recommendation] = [
        Recommendation(id: "quantumos", name: "Compuxter · QuantumOS", detail: "Own kernel",
                       brand: .quantumOS, presetID: FirmwareCatalog.quantumOS.id, guestProfile: "quantumos", gsiAttached: false),
        Recommendation(id: "lineage", name: "Pixel · LineageOS 24", detail: "Android VM",
                       brand: .android, presetID: FirmwareCatalog.androidLineageVM.id, guestProfile: nil, gsiAttached: false),
        Recommendation(id: "gsi", name: "Vendor GSI", detail: "HyperOS, One UI, OxygenOS",
                       brand: .android, presetID: nil, guestProfile: nil, gsiAttached: true),
        Recommendation(id: "openharmony", name: "Huawei · OpenHarmony 7.0", detail: "Upstream QEMU image",
                       brand: .huawei, presetID: FirmwareCatalog.openHarmonyID, guestProfile: "openharmony", gsiAttached: false),
        Recommendation(id: "linux", name: "Linux · Debian 12 + Phosh", detail: "ePhone Linux Phone 1.0",
                       brand: .linux, presetID: FirmwareCatalog.linuxPhoneID, guestProfile: nil, gsiAttached: false),
        Recommendation(id: "windows-x86", name: "Windows Phone · x86", detail: "Windows 10 Mobile 14393",
                       brand: .windowsPhone, presetID: FirmwareCatalog.windowsPhoneX86ID, guestProfile: "windows-x86", gsiAttached: false),
        Recommendation(id: "windows-arm32", name: "Windows Phone · ARM32", detail: "Your own VHD",
                       brand: .windowsPhone, presetID: FirmwareCatalog.windowsPhoneVHD.id, guestProfile: nil, gsiAttached: false)
    ]

    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "07090C").ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        factsCard
                        recommendationsCard
                        phonesCard
                        applyCard
                        Text("The recommendation comes from the memory iOS reports and the phone's tested defaults. It lowers the risk of a low-memory stop, but it cannot promise that iOS will never stop the app. Close other apps before a boot to free the most memory.")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.35))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("My iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                        .font(.system(size: 15, weight: .bold))
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
        .onAppear { profile = DeviceProfile.current() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(profile.modelName)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text([profile.chipName, "iOS \(profile.systemVersion)"].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
            Text("ePhone reads this iPhone each time you open this page.")
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.35))
        }
    }

    private var factsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("THIS IPHONE")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundColor(.white.opacity(0.4))
            factRow("Model", profile.modelName)
            factRow("Identifier", profile.modelIdentifier)
            factRow("Chip", profile.chipName ?? "Not in ePhone's list")
            factRow("CPU", "\(profile.cpuCores) cores")
            factRow("iPhone memory", SystemMetrics.memoryText(profile.deviceMemoryMB))
            factRow("Free for ePhone now", profile.availableToAppMB > 0 ? SystemMetrics.memoryText(profile.availableToAppMB) : "Not reported by iOS")
            factRow("Safe guest memory now", "\(max(0, profile.safeGuestHeadroomMB)) MB")
            factRow("iOS version", profile.systemVersion)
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
    }

    private var recommendationsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RECOMMENDED FOR THIS IPHONE")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundColor(.white.opacity(0.4))
            ForEach(recommendations) { item in
                recommendationRow(item)
                if item.id != recommendations.last?.id {
                    Divider().background(Color.white.opacity(0.06))
                }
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
    }

    private func recommendationRow(_ item: Recommendation) -> some View {
        let limits = GuestResources.ramLimits(brand: item.brand,
                                              presetID: item.presetID,
                                              gsiAttached: item.gsiAttached)
        let requested = GuestResources.requestedCoreCount(brand: item.brand,
                                                         guestProfile: item.guestProfile,
                                                         usesAndroidVM: item.brand.isAndroidFamily,
                                                         gsiAttached: item.gsiAttached)
        let ram = profile.recommendedRAM(for: limits)
        let cores = profile.recommendedCores(requested)
        return VStack(alignment: .leading, spacing: 2) {
            Text(item.name)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))
            Text("\(SystemMetrics.ramText(ram)) RAM · \(cores) core\(cores == 1 ? "" : "s") · range \(SystemMetrics.ramText(limits.minimumMB)) to \(SystemMetrics.ramText(limits.maximumMB))")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(accent)
            Text(item.detail)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.4))
        }
    }

    /// Shows each phone in the library with its stored RAM, what QEMU
    /// receives on the next boot, and the recommendation for this iPhone, so
    /// the user can see whether optimisation took effect.
    private var phonesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("YOUR PHONES")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.6)
                .foregroundColor(.white.opacity(0.4))
            if store.instances.isEmpty {
                Text("No phones yet.")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.5))
            } else {
                ForEach(store.instances) { instance in
                    phoneRow(instance)
                    if instance.id != store.instances.last?.id {
                        Divider().background(Color.white.opacity(0.06))
                    }
                }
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
    }

    private func phoneRow(_ instance: VirtualPhoneInstance) -> some View {
        let manifest = DeviceManifest.load(from: instance.directoryURL)
        let plainFiles = manifest?.guestProfile == "ubuntutouch" || manifest?.guestProfile == "plainfiles"
        let limits = GuestResources.ramLimits(brand: instance.brand,
                                              manifest: manifest,
                                              gsiAttached: GSIImporter.isGSIPhone(instance))
        let recommended = profile.recommendedRAM(for: limits)
        let resolved = GuestResources.resolve(for: instance, manifest: manifest)
        return VStack(alignment: .leading, spacing: 2) {
            Text(instance.name)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))
            if plainFiles {
                Text("Plain files · QEMU is not started · Optimise skips it")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
            } else {
                Text("Stored \(SystemMetrics.ramText(instance.ramMB)) · QEMU gets \(SystemMetrics.ramText(resolved.ramMB)) now · recommended \(SystemMetrics.ramText(recommended))")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(instance.ramMB == recommended ? accent : .orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                if resolved.ramMB != instance.ramMB {
                    Text("At boot ePhone uses \(SystemMetrics.ramText(resolved.ramMB)) instead of the stored \(SystemMetrics.ramText(instance.ramMB)) (profile limits and iOS headroom).")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var applyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.instances.isEmpty {
                Text("No phones yet. Each new phone starts at the recommended RAM for this iPhone.")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button(action: applyToAll) {
                    HStack(spacing: 6) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 12, weight: .bold))
                        Text("Optimise all phones (\(store.instances.count))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(accent))
                }
                .buttonStyle(PlainButtonStyle())
                Text("Sets the recommended RAM on every QEMU phone in your library. Plain-files phones are skipped because they do not start QEMU.")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let resultMessage = resultMessage {
                Label(resultMessage, systemImage: "checkmark.circle")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.green.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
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
    }

    private func applyToAll() {
        let fresh = DeviceProfile.current()
        profile = fresh
        let summary = store.optimiseRAM(using: fresh)
        var parts: [String] = []
        if summary.updated > 0 {
            parts.append("updated \(summary.updated) phone\(summary.updated == 1 ? "" : "s")")
        }
        if summary.unchanged > 0 {
            parts.append("\(summary.unchanged) already at the recommended RAM")
        }
        if summary.skipped > 0 {
            parts.append("skipped \(summary.skipped) plain-files phone\(summary.skipped == 1 ? "" : "s")")
        }
        if summary.failed > 0 {
            parts.append("\(summary.failed) could not be saved")
        }
        var text = parts.isEmpty ? "No changes." : parts.joined(separator: ", ") + "."
        if summary.failed > 0, let error = summary.firstError {
            text += " \(error)"
        }
        resultMessage = text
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
