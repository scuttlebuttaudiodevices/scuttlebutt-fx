import SwiftUI
import AppKit

public enum ScuttlebuttFinish: String, CaseIterable, Identifiable, Sendable {
    case victorBlackGold
    case candyGreenCream
    case vintageCreamEspresso
    case rawSilverInk

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .victorBlackGold: return "1946 Victor Black & Gold"
        case .candyGreenCream: return "Candy Green & Purple"
        case .vintageCreamEspresso: return "Vintage Cream & Espresso"
        case .rawSilverInk: return "Raw Silver & Ink"
        }
    }

    public var shortName: String {
        switch self {
        case .victorBlackGold: return "Black & Gold"
        case .candyGreenCream: return "Green & Purple"
        case .vintageCreamEspresso: return "Cream & Espresso"
        case .rawSilverInk: return "Raw Silver"
        }
    }

    public var isDark: Bool {
        switch self {
        case .victorBlackGold, .candyGreenCream: return true
        case .vintageCreamEspresso, .rawSilverInk: return false
        }
    }

    public var chassisBase: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.082, green: 0.086, blue: 0.094)       // #151618
        case .candyGreenCream: return Color(red: 0.068, green: 0.235, blue: 0.205)       // #113C34 Deep metallic emerald-teal
        case .vintageCreamEspresso: return Color(red: 0.955, green: 0.916, blue: 0.827)  // #F4EAD3
        case .rawSilverInk: return Color(red: 0.845, green: 0.863, blue: 0.882)          // #D7DCE1
        }
    }

    public var chassisElevated: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.118, green: 0.122, blue: 0.130)
        case .candyGreenCream: return Color(red: 0.105, green: 0.305, blue: 0.265)       // #1B4E44 Lit metallic emerald-teal
        case .vintageCreamEspresso: return Color(red: 0.922, green: 0.875, blue: 0.772)
        case .rawSilverInk: return Color(red: 0.790, green: 0.812, blue: 0.835)
        }
    }

    public var cardFill: Color {
        switch self {
        case .victorBlackGold: return Color.white.opacity(0.045)
        case .candyGreenCream: return Color.black.opacity(0.20)
        case .vintageCreamEspresso: return Color(red: 0.318, green: 0.169, blue: 0.102).opacity(0.065)
        case .rawSilverInk: return Color.black.opacity(0.06)
        }
    }

    public var cardSelectedFill: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.890, green: 0.761, blue: 0.478).opacity(0.14)
        case .candyGreenCream: return Color(red: 0.935, green: 0.902, blue: 0.824).opacity(0.16)
        case .vintageCreamEspresso: return Color(red: 0.318, green: 0.169, blue: 0.102).opacity(0.13)
        case .rawSilverInk: return Color.black.opacity(0.12)
        }
    }

    /// Always dark recessed bezel well for scopes, meters, and VU frames.
    public var panelWell: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.043, green: 0.047, blue: 0.050)
        case .candyGreenCream: return Color(red: 0.036, green: 0.118, blue: 0.104)       // #091E1B
        case .vintageCreamEspresso: return Color(red: 0.138, green: 0.095, blue: 0.072)
        case .rawSilverInk: return Color(red: 0.118, green: 0.126, blue: 0.138)
        }
    }

    public var ink: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.890, green: 0.761, blue: 0.478)       // #E3C27A Vintage Gold
        case .candyGreenCream: return Color(red: 0.935, green: 0.902, blue: 0.824)       // #EFE6D2 Warm parchment cream
        case .vintageCreamEspresso: return Color(red: 0.318, green: 0.169, blue: 0.102)  // #512B1A Espresso
        case .rawSilverInk: return Color(red: 0.085, green: 0.090, blue: 0.098)          // #161719 Jet Ink
        }
    }

    public var inkMuted: Color { ink.opacity(isDark ? 0.32 : 0.28) }

    public var textPrimary: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.953, green: 0.918, blue: 0.831)
        case .candyGreenCream: return Color(red: 0.955, green: 0.925, blue: 0.855)
        case .vintageCreamEspresso: return Color(red: 0.255, green: 0.133, blue: 0.078)
        case .rawSilverInk: return Color(red: 0.080, green: 0.085, blue: 0.095)
        }
    }

    public var textSecondary: Color { textPrimary.opacity(isDark ? 0.62 : 0.68) }

    public var accent: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.910, green: 0.733, blue: 0.380)       // Warm gold
        case .candyGreenCream: return Color(red: 0.780, green: 0.375, blue: 0.635)       // #C760A2 Anodized orchid-purple
        case .vintageCreamEspresso: return Color(red: 0.765, green: 0.392, blue: 0.188)  // Anodized copper
        case .rawSilverInk: return Color(red: 0.180, green: 0.220, blue: 0.265)          // Gunmetal slate
        }
    }

    public var accentSecondary: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.955, green: 0.595, blue: 0.240)
        case .candyGreenCream: return Color(red: 0.960, green: 0.750, blue: 0.350)
        case .vintageCreamEspresso: return Color(red: 0.840, green: 0.480, blue: 0.160)
        case .rawSilverInk: return Color(red: 0.820, green: 0.420, blue: 0.140)
        }
    }

    public var danger: Color { Color(red: 0.855, green: 0.265, blue: 0.225) }

    public var pilotActive: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.965, green: 0.735, blue: 0.295)
        case .candyGreenCream: return Color(red: 0.460, green: 0.920, blue: 0.750)
        case .vintageCreamEspresso: return Color(red: 0.855, green: 0.415, blue: 0.165)
        case .rawSilverInk: return Color(red: 0.220, green: 0.780, blue: 0.480)
        }
    }

    public var knobBodyTop: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.230, green: 0.230, blue: 0.238)
        case .candyGreenCream: return Color(red: 0.725, green: 0.310, blue: 0.575)       // #B94F93 Metallic orchid-purple knob
        case .vintageCreamEspresso: return Color(red: 0.720, green: 0.580, blue: 0.460)  // Warm bronze/espresso knob
        case .rawSilverInk: return Color(red: 0.640, green: 0.665, blue: 0.690)
        }
    }

    public var knobBodyBottom: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.095, green: 0.095, blue: 0.102)
        case .candyGreenCream: return Color(red: 0.335, green: 0.125, blue: 0.265)       // #552044 Deep royal berry-plum
        case .vintageCreamEspresso: return Color(red: 0.455, green: 0.325, blue: 0.235)
        case .rawSilverInk: return Color(red: 0.390, green: 0.415, blue: 0.440)
        }
    }

    public var knobRim: Color {
        switch self {
        case .candyGreenCream: return Color(red: 0.865, green: 0.560, blue: 0.755)   // #DD8FC1 Anodized chamfer highlight
        default: return ink.opacity(0.85)
        }
    }

    public var knobPointer: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.955, green: 0.865, blue: 0.650)
        case .candyGreenCream: return Color(red: 0.985, green: 0.968, blue: 0.925)
        case .vintageCreamEspresso: return Color(red: 0.980, green: 0.950, blue: 0.880)
        case .rawSilverInk: return Color(red: 0.060, green: 0.065, blue: 0.070)
        }
    }

    /// Vintage LED bridge colors (rendered inside dark `panelWell` glass).
    public var meterLow: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.820, green: 0.720, blue: 0.440)
        case .candyGreenCream: return Color(red: 0.480, green: 0.840, blue: 0.720)
        case .vintageCreamEspresso: return Color(red: 0.850, green: 0.720, blue: 0.420)
        case .rawSilverInk: return Color(red: 0.620, green: 0.820, blue: 0.600)
        }
    }

    public var meterMid: Color { Color(red: 0.945, green: 0.745, blue: 0.300) }
    public var meterHigh: Color { Color(red: 0.945, green: 0.495, blue: 0.195) }
    public var meterClip: Color { Color(red: 0.905, green: 0.250, blue: 0.210) }

    /// Phosphor oscilloscope colors for Dynamic EQ (always on dark CRT glass).
    public var scopeBg: Color { Color(red: 0.040, green: 0.052, blue: 0.048) }
    public var scopeSpectrum: Color {
        switch self {
        case .victorBlackGold: return Color(red: 0.890, green: 0.761, blue: 0.478)
        case .candyGreenCream: return Color(red: 0.540, green: 0.900, blue: 0.780)
        case .vintageCreamEspresso: return Color(red: 0.920, green: 0.675, blue: 0.365)
        case .rawSilverInk: return Color(red: 0.620, green: 0.860, blue: 0.820)
        }
    }

    public var scopeCurveStatic: Color { Color(red: 0.955, green: 0.925, blue: 0.840) }
    public var scopeCurveDynamic: Color { Color(red: 0.960, green: 0.560, blue: 0.210) }

    public var swatchBg: Color { chassisBase }
    public var swatchInk: Color {
        switch self {
        case .candyGreenCream: return Color(red: 0.760, green: 0.340, blue: 0.610)
        default: return ink
        }
    }

    public var sparkleTint: Color {
        switch self {
        case .victorBlackGold: return Color.white
        case .candyGreenCream: return Color(red: 0.82, green: 0.96, blue: 0.92)
        case .vintageCreamEspresso: return Color(red: 0.55, green: 0.38, blue: 0.24)
        case .rawSilverInk: return Color.white
        }
    }

    public var sparkleOpacity: Double {
        switch self {
        case .victorBlackGold: return 0.055
        case .candyGreenCream: return 0.095
        case .vintageCreamEspresso: return 0.040
        case .rawSilverInk: return 0.095
        }
    }
}

@MainActor
public final class ScuttlebuttThemeStore: ObservableObject {
    public static let shared = ScuttlebuttThemeStore()

    private static let defaultsKey = "ScuttlebuttFX.enclosureFinish"

    @Published public var finish: ScuttlebuttFinish {
        didSet {
            UserDefaults.standard.set(finish.rawValue, forKey: Self.defaultsKey)
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let saved = ScuttlebuttFinish(rawValue: raw) {
            self.finish = saved
        } else {
            self.finish = .victorBlackGold
        }
    }
}

public enum ScuttlebuttFont {
    private static let hasBrandonBlack: Bool = {
        NSFont(name: "BrandonGrotesque-Black", size: 12) != nil
    }()

    private static let hasFuturaBold: Bool = {
        NSFont(name: "Futura-Bold", size: 12) != nil
    }()

    private static let hasFuturaMedium: Bool = {
        NSFont(name: "Futura-Medium", size: 12) != nil
    }()

    public static func display(_ size: CGFloat) -> Font {
        if hasBrandonBlack {
            return .custom("BrandonGrotesque-Black", size: size)
        }
        if hasFuturaBold {
            return .custom("Futura-Bold", size: size)
        }
        return .system(size: size, weight: .black, design: .rounded)
    }

    public static func label(_ size: CGFloat) -> Font {
        if hasFuturaMedium {
            return .custom("Futura-Medium", size: size)
        }
        return .system(size: size, weight: .bold, design: .rounded)
    }

    public static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
