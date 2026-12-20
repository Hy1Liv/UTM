//
//  DeviceBezelView.swift
//  ePhone
//
//  Brand specific hardware frames with working power, volume, home and
//  navigation buttons, plus the floating emulator HUD.
//

import SwiftUI

struct DeviceBezelView<Screen: View>: View {
    let brand: PhoneBrand
    let engine: QEMUEngineManager
    let onButton: (HardwareButton, Bool) -> Void
    let screen: Screen

    @State private var navigationCollapsed = false

    init(brand: PhoneBrand,
         engine: QEMUEngineManager,
         onButton: @escaping (HardwareButton, Bool) -> Void,
         @ViewBuilder screen: () -> Screen) {
        self.brand = brand
        self.engine = engine
        self.onButton = onButton
        self.screen = screen()
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = BezelLayout(brand: brand, available: geometry.size)

            ZStack {
                housing(layout: layout)

                VStack(spacing: 0) {
                    topChrome(layout: layout)
                        .frame(height: layout.topInset)
                        .padding(.horizontal, layout.sideInset)

                    screen
                        .frame(width: layout.screenWidth, height: layout.screenHeight)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: layout.screenRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: layout.screenRadius, style: .continuous)
                                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .overlay(glassReflection(layout: layout))
                        .overlay(alignment: .bottom) {
                            if brand.usesAndroidNavigationBar {
                                AndroidNavigationBar(brand: brand,
                                                     collapsed: $navigationCollapsed,
                                                     onButton: onButton)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 8)
                            }
                        }

                    bottomChrome(layout: layout)
                        .frame(height: layout.bottomInset)
                        .padding(.horizontal, layout.sideInset)
                }
                .frame(width: layout.phoneWidth, height: layout.phoneHeight)

                hardwareButtons(layout: layout)
            }
            .frame(width: layout.phoneWidth, height: layout.phoneHeight)
            .shadow(color: Color.black.opacity(0.55), radius: 26, x: 0, y: 18)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }

    // MARK: - Housing

    private func housing(layout: BezelLayout) -> some View {
        RoundedRectangle(cornerRadius: layout.housingRadius, style: .continuous)
            .fill(BrandTheme.housing(brand))
            .overlay(
                RoundedRectangle(cornerRadius: layout.housingRadius, style: .continuous)
                    .stroke(
                        LinearGradient(colors: [
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.03),
                            Color.white.opacity(0.14)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: layout.housingRadius - 2, style: .continuous)
                    .stroke(Color.black.opacity(0.6), lineWidth: 1)
                    .padding(2)
            )
            .overlay(alignment: .top) {
                if brand == .windowsPhone {
                    Text("LUMIA")
                        .font(.system(size: 8, weight: .heavy, design: .rounded))
                        .tracking(3)
                        .foregroundColor(.white.opacity(0.35))
                        .padding(.top, 8)
                }
            }
            .frame(width: layout.phoneWidth, height: layout.phoneHeight)
    }

    private func glassReflection(layout: BezelLayout) -> some View {
        LinearGradient(colors: [
            Color.white.opacity(0.10),
            Color.white.opacity(0.0),
            Color.white.opacity(0.0)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
        .clipShape(RoundedRectangle(cornerRadius: layout.screenRadius, style: .continuous))
        .allowsHitTesting(false)
    }

    // MARK: - Chrome

    @ViewBuilder
    private func topChrome(layout: BezelLayout) -> some View {
        if brand == .iphone {
            HStack(spacing: 8) {
                Capsule()
                    .fill(Color.black.opacity(0.85))
                    .frame(width: layout.screenWidth * 0.30, height: 6)
                Circle()
                    .fill(Color(white: 0.12))
                    .frame(width: 7, height: 7)
                    .overlay(Circle().fill(Color.blue.opacity(0.25)).frame(width: 3, height: 3))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if brand == .windowsPhone {
            HStack {
                Text("windows phone")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.35))
                Spacer()
                Circle()
                    .fill(Color.black.opacity(0.9))
                    .frame(width: 6, height: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            punchHole
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var punchHole: some View {
        Group {
            switch brand {
            case .samsung:
                Circle()
                    .fill(Color.black)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
            case .xiaomi:
                Circle()
                    .fill(Color.black)
                    .frame(width: 6, height: 6)
            case .huawei:
                Capsule()
                    .fill(Color.black)
                    .frame(width: 34, height: 7)
            case .android:
                Circle()
                    .fill(Color.black)
                    .frame(width: 8, height: 8)
            case .amazon:
                Capsule()
                    .fill(Color.black)
                    .frame(width: 20, height: 5)
            case .oneplus:
                Circle()
                    .fill(Color.black)
                    .frame(width: 7, height: 7)
            case .oppo:
                Circle()
                    .fill(Color.black)
                    .frame(width: 8, height: 8)
            case .tecno:
                Circle()
                    .fill(Color.black)
                    .frame(width: 6, height: 6)
            case .infinix:
                Circle()
                    .fill(Color.black)
                    .frame(width: 6, height: 6)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func bottomChrome(layout: BezelLayout) -> some View {
        if brand == .iphone {
            HStack {
                Spacer()
                BezelPressButton(actionDown: { onButton(.home, true) },
                                 actionUp: { onButton(.home, false) }) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.04)],
                                                 startPoint: .top, endPoint: .bottom))
                        Circle()
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                            .padding(2)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Color.white.opacity(0.35), lineWidth: 1.4)
                            .frame(width: 15, height: 15)
                    }
                    .frame(width: layout.screenWidth * 0.22, height: layout.screenWidth * 0.22)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if brand == .windowsPhone {
            HStack(spacing: 0) {
                lumiaButton(.back, symbol: "arrow.left")
                lumiaButton(.home, symbol: "square.grid.2x2")
                lumiaButton(.search, symbol: "magnifyingglass")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            HStack(spacing: 6) {
                Spacer()
                Text(brand.displayName.uppercased())
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .tracking(2.5)
                    .foregroundColor(.white.opacity(0.28))
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private func lumiaButton(_ button: HardwareButton, symbol: String) -> some View {
        BezelPressButton(actionDown: { onButton(button, true) },
                         actionUp: { onButton(button, false) }) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white.opacity(0.75))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Side hardware

    private func hardwareButtons(layout: BezelLayout) -> some View {
        ZStack {
            VStack(spacing: 9) {
                sideButton(.volumeUp, height: 34)
                sideButton(.volumeDown, height: 34)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, layout.phoneHeight * 0.17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(x: -4)

            VStack(spacing: 9) {
                sideButton(.power, height: 52)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, layout.phoneHeight * 0.18)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .offset(x: 4)
        }
        .frame(width: layout.phoneWidth, height: layout.phoneHeight)
        .allowsHitTesting(true)
    }

    private func sideButton(_ button: HardwareButton, height: CGFloat) -> some View {
        BezelPressButton(actionDown: { onButton(button, true) },
                         actionUp: { onButton(button, false) }) {
            Capsule()
                .fill(LinearGradient(colors: [
                    Color(white: 0.42),
                    Color(white: 0.16),
                    Color(white: 0.34)
                ], startPoint: .top, endPoint: .bottom))
                .frame(width: 4.5, height: height)
                .overlay(Capsule().stroke(Color.black.opacity(0.5), lineWidth: 0.5))
        }
    }
}

// MARK: - Layout

struct BezelLayout {
    let phoneWidth: CGFloat
    let phoneHeight: CGFloat
    let screenWidth: CGFloat
    let screenHeight: CGFloat
    let sideInset: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let housingRadius: CGFloat
    let screenRadius: CGFloat

    init(brand: PhoneBrand, available: CGSize) {
        let side: CGFloat = brand == .iphone ? 20 : 13
        let top: CGFloat = brand == .iphone ? 46 : 24
        let bottom: CGFloat = {
            switch brand {
            case .iphone: return 88
            case .windowsPhone: return 58
            default: return 32
            }
        }()

        let usableWidth = max(available.width - 16, 150)
        let usableHeight = max(available.height - 16, 260)
        let aspect = brand.screenAspect

        var height = usableHeight - top - bottom
        var width = height * aspect
        if width > usableWidth - (side * 2) {
            width = max(usableWidth - (side * 2), 110)
            height = width / aspect
        }
        width = max(width, 110)
        height = max(height, 150)

        self.screenWidth = width
        self.screenHeight = height
        self.sideInset = side
        self.topInset = top
        self.bottomInset = bottom
        self.phoneWidth = width + (side * 2)
        self.phoneHeight = height + top + bottom
        self.housingRadius = brand == .iphone ? 34 : (brand == .windowsPhone ? 26 : 40)
        self.screenRadius = brand == .iphone ? 10 : (brand == .windowsPhone ? 12 : 28)
    }
}

// MARK: - Android navigation bar

struct AndroidNavigationBar: View {
    let brand: PhoneBrand
    @Binding var collapsed: Bool
    let onButton: (HardwareButton, Bool) -> Void

    var body: some View {
        if collapsed {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) { collapsed = false }
            }) {
                Capsule()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: 46, height: 5)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 18)
                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            }
            .buttonStyle(PlainButtonStyle())
        } else {
            HStack(spacing: 18) {
                navButton(.back, symbol: "chevron.left")
                navButton(.home, symbol: "circle")
                navButton(.recents, symbol: "square.fill")

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) { collapsed = true }
                }) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.55))
                        .padding(.leading, 2)
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        }
    }

    private func navButton(_ button: HardwareButton, symbol: String) -> some View {
        BezelPressButton(actionDown: { onButton(button, true) },
                         actionUp: { onButton(button, false) }) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 30, height: 24)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - HUD

struct EmulatorHUDPill: View {
    @ObservedObject var engine: QEMUEngineManager
    var onShowJIT: () -> Void = {}

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        engine.isHUDVisible.toggle()
                    }
                }) {
                    Image(systemName: engine.isHUDVisible ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                }
                .buttonStyle(PlainButtonStyle())

                if engine.isHUDVisible {
                    metric(value: String(format: "%.0f", engine.fps), label: "FPS")
                    metric(value: SystemMetrics.memoryText(engine.ramUsageMB), label: "APP RAM")
                    jitBadge

                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1, height: 18)

                    iconButton("square.and.arrow.down", help: "Save snapshot") {
                        engine.saveSnapshot()
                    }
                    iconButton("arrow.counterclockwise", help: "Load snapshot") {
                        engine.loadSnapshot()
                    }
                    iconButton("power", help: "Power off", tint: Color.red.opacity(0.9)) {
                        engine.powerOff()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.6))

            if engine.isHUDVisible, let message = engine.snapshotMessage {
                Text(message)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
            }
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(label)
                .font(.system(size: 7, weight: .semibold, design: .rounded))
                .tracking(0.6)
                .foregroundColor(.white.opacity(0.45))
        }
    }

    private var jitBadge: some View {
        Button(action: onShowJIT) {
            HStack(spacing: 4) {
                Circle()
                    .fill(engine.jitStatus.isActive ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)
                Text(engine.jitStatus.badgeText)
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(engine.jitStatus.badgeText)
    }

    private func iconButton(_ symbol: String,
                            help: String,
                            tint: Color = Color.white.opacity(0.8),
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(help)
    }
}
