//
//  BrandTheme.swift
//  ePhone
//
//  Colours and gradients derived from the brand palette.
//

import SwiftUI

extension Color {
    /// Creates a colour from "RRGGBB" or "AARRGGBB".
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)

        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double

        switch cleaned.count {
        case 8:
            alpha = Double((value & 0xFF000000) >> 24) / 255.0
            red = Double((value & 0x00FF0000) >> 16) / 255.0
            green = Double((value & 0x0000FF00) >> 8) / 255.0
            blue = Double(value & 0x000000FF) / 255.0
        default:
            alpha = 1.0
            red = Double((value & 0xFF0000) >> 16) / 255.0
            green = Double((value & 0x00FF00) >> 8) / 255.0
            blue = Double(value & 0x0000FF) / 255.0
        }

        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

enum BrandTheme {
    static func accent(_ brand: PhoneBrand) -> Color {
        Color(hex: brand.accentHex)
    }

    /// Wallpaper shown on the virtual screen before a guest frame arrives.
    static func wallpaper(_ brand: PhoneBrand) -> LinearGradient {
        LinearGradient(colors: [
            Color(hex: brand.wallpaperTopHex),
            Color(hex: brand.wallpaperBottomHex)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Housing gradient for the physical phone frame.
    static func housing(_ brand: PhoneBrand) -> LinearGradient {
        switch brand {
        case .iphone:
            return LinearGradient(colors: [
                Color(white: 0.16),
                Color(white: 0.06),
                Color(white: 0.12)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .windowsPhone:
            return LinearGradient(colors: [
                Color(hex: "1C1C1E"),
                Color(hex: "0B0B0C"),
                Color(hex: "202022")
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .quantumOS:
            return LinearGradient(colors: [
                Color(hex: "2A1F5C"),
                Color(hex: "0B0820"),
                Color(hex: "1A1238")
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            return LinearGradient(colors: [
                Color(white: 0.13),
                Color(white: 0.04),
                Color(white: 0.1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// Subtle accent glow used behind device previews.
    static func glow(_ brand: PhoneBrand) -> RadialGradient {
        RadialGradient(colors: [
            accent(brand).opacity(0.45),
            accent(brand).opacity(0.0)
        ], center: .center, startRadius: 4, endRadius: 180)
    }

    /// Wall clock style wallpaper line drawn as a SwiftUI decoration.
    static func wallpaperSymbol(_ brand: PhoneBrand) -> String {
        switch brand {
        case .quantumOS: return "atom"
        case .iphone: return "applelogo"
        case .android: return "android"
        case .linux: return "terminal.fill"
        case .xiaomi: return "circle.hexagongrid.fill"
        case .samsung: return "s.circle.fill"
        case .huawei: return "h.circle.fill"
        case .amazon: return "a.circle.fill"
        case .oneplus: return "plus.circle.fill"
        case .palm: return "hand.raised.fill"
        case .oppo: return "circle.lefthalf.filled"
        case .tecno: return "camera.fill"
        case .infinix: return "bolt.fill"
        case .alcatel: return "flame.fill"
        case .blackberry: return "circle.grid.cross.fill"
        case .windowsPhone: return "square.grid.2x2.fill"
        }
    }
}

/// Reusable pressable bezel button that reports the press and the release.
struct BezelPressButton<Label: View>: View {
    let actionDown: () -> Void
    let actionUp: () -> Void
    let label: () -> Label

    @State private var isPressed = false

    init(actionDown: @escaping () -> Void,
         actionUp: @escaping () -> Void,
         @ViewBuilder label: @escaping () -> Label) {
        self.actionDown = actionDown
        self.actionUp = actionUp
        self.label = label
    }

    var body: some View {
        label()
            .contentShape(Rectangle())
            .scaleEffect(isPressed ? 0.96 : 1.0)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            actionDown()
                        }
                    }
                    .onEnded { _ in
                        isPressed = false
                        actionUp()
                    }
            )
    }
}
