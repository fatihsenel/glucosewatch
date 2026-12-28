import SwiftUI

/// Colour sets for low / in range / high, used by the app and the complications.
enum ColorTheme: String, CaseIterable, Sendable {
    case classic, ocean, colorblind, minimal

    var name: String {
        switch self {
        case .classic: return L("Classic")
        case .ocean: return L("Ocean")
        case .colorblind: return String(localized: "Clear (colours)", defaultValue: "Clear", bundle: Localized.bundle)
        case .minimal: return L("Minimal")
        }
    }

    var low: Color {
        switch self {
        case .classic: return Color(red: 1.0, green: 0.27, blue: 0.33)
        case .ocean: return Color(red: 1.0, green: 0.42, blue: 0.48)
        // Magenta / teal / yellow: low, in range and high stay distinct with
        // protanopia, deuteranopia and tritanopia (checked with the Machado
        // 2009 simulation). The earlier orange low looked like the yellow high
        // with red-green colour blindness.
        case .colorblind: return Color(red: 0.92, green: 0.32, blue: 0.88)
        case .minimal: return Color(red: 1.0, green: 0.30, blue: 0.30)
        }
    }

    var inRange: Color {
        switch self {
        case .classic: return Color(red: 0.20, green: 0.88, blue: 0.52)
        case .ocean: return Color(red: 0.20, green: 0.80, blue: 0.95)
        case .colorblind: return Color(red: 0.10, green: 0.72, blue: 0.56)
        case .minimal: return Color(red: 0.92, green: 0.92, blue: 0.95)
        }
    }

    var high: Color {
        switch self {
        case .classic: return Color(red: 1.0, green: 0.76, blue: 0.18)
        case .ocean: return Color(red: 0.70, green: 0.52, blue: 1.0)
        case .colorblind: return Color(red: 0.96, green: 0.89, blue: 0.26)
        case .minimal: return Color(red: 1.0, green: 0.70, blue: 0.25)
        }
    }

    var veryLow: Color {
        switch self {
        case .colorblind: return Color(red: 0.62, green: 0.16, blue: 0.62)
        default: return Color(red: 0.75, green: 0.10, blue: 0.20)
        }
    }

    var veryHigh: Color {
        switch self {
        case .ocean: return Color(red: 0.55, green: 0.30, blue: 0.95)
        case .colorblind: return Color(red: 1.0, green: 0.60, blue: 0.10)
        default: return Color(red: 1.0, green: 0.52, blue: 0.10)
        }
    }

    func color(_ range: GlucoseRange) -> Color {
        switch range {
        case .low: return low
        case .inRange: return inRange
        case .high: return high
        }
    }

    /// The colour set picked in Settings.
    static var current: ColorTheme { UserSettings.theme }
}

/// How the reading is drawn on the main page.
enum DialStyle: String, CaseIterable, Sendable {
    case ring, bold, thin, gauge, number, glance

    var name: String {
        switch self {
        case .ring: return L("Ring")
        case .bold: return L("Bold")
        case .thin: return L("Thin")
        case .gauge: return L("Gauge")
        case .number: return L("Number")
        case .glance: return L("Glance")
        }
    }

    /// The dial's stroke, in points (the styles without a dial use the ring's).
    var lineWidth: CGFloat {
        switch self {
        case .bold: return 15
        case .thin, .gauge: return 4
        default: return 9
        }
    }
}
