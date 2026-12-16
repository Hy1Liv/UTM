//
//  RealSystemsView.swift
//  ePhone
//
//  Shows the real system of each brand, the owner's own download page and
//  what a virtual phone can do with it. No file is downloaded here.
//

import SwiftUI

struct RealSystemsView: View {
    let selectedBrand: PhoneBrand
    @Environment(\.presentationMode) private var presentationMode

    private var orderedBrands: [PhoneBrand] {
        RealSystemsCatalog.orderedBrands(selected: selectedBrand)
    }

    var body: some View {
        NavigationView {
            ZStack {
                background
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        gsiPageButtons
                        ForEach(orderedBrands) { brand in
                            brandSection(brand)
                        }
                        footer
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Real systems")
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
            RadialGradient(colors: [Color.orange.opacity(0.12), Color.clear],
                           center: .topTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(.orange.opacity(0.9))
            }

            Text("The real image, and where it lives")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            Text("Every brand here has a real system. Most of them are signed for one device and cannot start in a virtual machine. This list opens the page that publishes each one.")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Buttons that open the HyperOS and One UI GSI pages.
    private var gsiPageButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("VENDOR GSI PAGES")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundColor(.white.opacity(0.35))

            ForEach(RealSystemsCatalog.gsiPageLinks) { link in
                if let url = link.url {
                    Link(destination: url) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.title)
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.92))
                                Text(link.source)
                                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                    .foregroundColor(.white.opacity(0.45))
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.cyan.opacity(0.9))
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color.cyan.opacity(0.055))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Color.cyan.opacity(0.18), lineWidth: 0.7)
                                )
                        )
                    }
                }
            }
        }
    }

    private func brandSection(_ brand: PhoneBrand) -> some View {
        let note = RealSystemsCatalog.notes(for: brand)
        let sources = RealSystemsCatalog.sources(for: brand)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(BrandTheme.accent(brand).opacity(0.15))
                        .frame(width: 28, height: 28)
                    Image(systemName: brand.symbolName)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(BrandTheme.accent(brand))
                }
                Text(brand.displayName)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .foregroundColor(.white.opacity(0.92))
                Spacer(minLength: 0)
            }

            if let note = note {
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.headline)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note.note)
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(sources) { source in
                sourceRow(source)
            }
        }
        .padding(.bottom, 4)
    }

    private func sourceRow(_ source: RealSystemSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(source.system)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(source.status.label.uppercased())
                    .font(.system(size: 6.5, weight: .heavy, design: .rounded))
                    .foregroundColor(Color(hex: source.status.colorHex))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(hex: source.status.colorHex).opacity(0.1)))
                    .lineLimit(1)
            }

            Text("\(source.sourceName) · \(source.license)")
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.42))
                .fixedSize(horizontal: false, vertical: true)

            Text(source.detail)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)

            if let url = source.url {
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text("Open the source page")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundColor(.cyan.opacity(0.9))
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 0.7)
                )
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("WHY THIS LIST IS SHORT")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.5)
                .foregroundColor(.white.opacity(0.35))

            Text("A phone system needs the chip, bootloader and drivers it was built for. A virtual machine has none of them. Of these five brands, only OpenHarmony has a free QEMU image, and that image needs a PC class host. ePhone boots the free LineageOS build on the Android-family tiles. To try a vendor system, power off the phone, open the menu and choose Add System Image (GSI).")
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)

            Text("Links checked 14 December 2026. ePhone opens these pages and never mirrors the files.")
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.3))
                .fixedSize(horizontal: false, vertical: true)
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
}

#if DEBUG
struct RealSystemsView_Previews: PreviewProvider {
    static var previews: some View {
        RealSystemsView(selectedBrand: .samsung)
            .preferredColorScheme(.dark)
    }
}
#endif
