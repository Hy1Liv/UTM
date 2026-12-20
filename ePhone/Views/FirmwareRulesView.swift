//
//  FirmwareRulesView.swift
//  ePhone
//
//  Plain-language rules for the images the app can host, link or import.
//

import SwiftUI

struct FirmwareRulesView: View {
    @Environment(\.presentationMode) private var presentationMode

    private var items: [FirmwareCatalogItem] {
        FirmwareCatalog.allItems
    }

    var body: some View {
        NavigationView {
            ZStack {
                background
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        rules
                        catalogue
                        legalNote
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Image rules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
    }

    private var background: some View {
        ZStack {
            Color(hex: "07090C")
            RadialGradient(colors: [Color.cyan.opacity(0.14), Color.clear],
                           center: .topTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                Circle()
                    .fill(Color.cyan.opacity(0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.cyan.opacity(0.9))
            }

            Text("Not every phone image can ship in an app")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            Text("ePhone uses four simple rules. They keep the app legal and keep your files private.")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rules: some View {
        VStack(spacing: 9) {
            ruleCard(icon: "shippingbox.fill",
                     color: .green,
                     title: "Free images can be hosted",
                     text: "If the image and the software needed to run it are free, ePhone can host a copy. Compuxter (QuantumOS) is this kind of image. Ubuntu Touch is free software too, downloaded from UBports' own server.")

            ruleCard(icon: "arrow.down.circle.fill",
                     color: .orange,
                     title: "Owner images are downloaded or linked",
                     text: "Apple and vendor images stay on the owner's server. The app downloads from that server or opens its page. ePhone does not mirror the file.")

            ruleCard(icon: "globe",
                     color: .orange,
                     title: "Outside copies are linked, not hosted",
                     text: "Some files live on a community archive, not on the owner's server. The Windows 10 Mobile x86 disk, the HyperOS 2 GSI and the One UI 8 GSI are three: the app downloads them from the Internet Archive and ePhone does not mirror them. The OxygenOS 16 GSI comes from Mystic GSI's SourceForge folder. Microsoft's, Xiaomi's, Samsung's or OnePlus's terms still apply.")

            ruleCard(icon: "lock.shield.fill",
                     color: .cyan,
                     title: "Your images stay yours",
                     text: "For a Windows VHD, you can bring a file you are licensed to use. It stays in the app's storage and is never uploaded.")
        }
    }

    private func ruleCard(icon: String,
                          color: Color,
                          title: String,
                          text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(color.opacity(0.9))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.92))
                Text(text)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.46))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(color.opacity(0.14), lineWidth: 0.7)
                )
        )
    }

    private var catalogue: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("CURRENT CATALOGUE")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundColor(.white.opacity(0.35))

            VStack(spacing: 7) {
                ForEach(items) { item in
                    catalogueRow(item)
                }
            }
        }
    }

    private func catalogueRow(_ item: FirmwareCatalogItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(BrandTheme.accent(item.brand).opacity(0.14))
                    .frame(width: 30, height: 30)
                Image(systemName: item.brand.symbolName)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(BrandTheme.accent(item.brand))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(2)
                    Spacer(minLength: 3)
                    Text(item.availability.displayName.uppercased())
                        .font(.system(size: 6.5, weight: .heavy, design: .rounded))
                        .foregroundColor(availabilityColor(item.availability))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(availabilityColor(item.availability).opacity(0.1)))
                        .lineLimit(1)
                }
                Text("\(item.version) · \(item.sizeText)")
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.35))
                    .lineLimit(1)
                Text(note(for: item))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 0.7)
                )
        )
    }

    private func note(for item: FirmwareCatalogItem) -> String {
        item.resolvedAvailabilityNote
    }

    private var legalNote: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.orange.opacity(0.85))
                Text("A file being online does not give ePhone the right to redistribute it. Apple and Microsoft system images are not bundled.")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.48))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let url = URL(string: "https://runcontainer-7.github.io/ePhone/images.html") {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Text("Read the image policy")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(.cyan.opacity(0.9))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.orange.opacity(0.12), lineWidth: 0.7)
                )
        )
    }

    private func availabilityColor(_ availability: FirmwareAvailability) -> Color {
        switch availability {
        case .freeHosted: return .green
        case .ownerDownload: return .orange
        case .outsideDownload: return .orange
        case .userImport: return .cyan
        }
    }
}

#if DEBUG
struct FirmwareRulesView_Previews: PreviewProvider {
    static var previews: some View {
        FirmwareRulesView()
            .preferredColorScheme(.dark)
    }
}
#endif
