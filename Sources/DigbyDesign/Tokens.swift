import SwiftUI
import AppKit

/// The Digby palette with the Book Converter's own accent, sea-glass teal (icon glyph #97BBBE → #628A8E on the field
/// #DAE7E7 → #B0CACC; web accent #2E6E74 / #8FCAD0). Every interface colour adapts to dark mode.
public enum Brand {
    /// Sea-glass teal: the accent (buttons, selection, progress).
    public static let accent = dynamic(light: (0.180, 0.431, 0.455), dark: (0.561, 0.792, 0.816))
    /// Lamplight: arrival only, such as a finished book. Never a warning colour.
    public static let lamp = dynamic(light: (0.788, 0.494, 0.290), dark: (0.914, 0.722, 0.510))
    public static let lampFixed = Color(red: 0.914, green: 0.722, blue: 0.510)
    public static let cream = Color(red: 0.969, green: 0.953, blue: 0.933)

    /// The prominent-button fill. White words stay readable on it in both themes.
    public static let buttonGradient = LinearGradient(
        colors: [dynamic(light: (0.212, 0.494, 0.522), dark: (0.231, 0.482, 0.510)),
                 dynamic(light: (0.153, 0.384, 0.408), dark: (0.169, 0.392, 0.420))],
        startPoint: .top, endPoint: .bottom)

    /// The welcome panel: a reading room at night, one lamp glowing below.
    public static let roomGradient = LinearGradient(
        stops: [.init(color: Color(red: 0.027, green: 0.078, blue: 0.086), location: 0),
                .init(color: Color(red: 0.059, green: 0.165, blue: 0.176), location: 0.52),
                .init(color: Color(red: 0.122, green: 0.310, blue: 0.325), location: 1)],
        startPoint: .top, endPoint: .bottom)

    /// Status colours (--good / --warn, light and dark).
    public static let good = dynamic(light: (0.184, 0.490, 0.357), dark: (0.435, 0.780, 0.620))
    public static let warn = dynamic(light: (0.706, 0.380, 0.165), dark: (0.941, 0.698, 0.549))
    public static let bad = dynamic(light: (0.675, 0.235, 0.220), dark: (0.945, 0.588, 0.561))

    /// A reader's highlighter colours, softened so text on them stays readable.
    public static func highlighter(_ name: String?) -> Color {
        switch name {
        case "red": return dynamic(light: (0.988, 0.749, 0.733), dark: (0.478, 0.212, 0.204))
        case "orange": return dynamic(light: (0.996, 0.835, 0.647), dark: (0.478, 0.310, 0.129))
        case "green": return dynamic(light: (0.757, 0.922, 0.718), dark: (0.180, 0.373, 0.200))
        case "blue": return dynamic(light: (0.725, 0.859, 0.976), dark: (0.157, 0.302, 0.459))
        case "purple": return dynamic(light: (0.871, 0.796, 0.969), dark: (0.322, 0.231, 0.451))
        case "grey", "gray": return dynamic(light: (0.855, 0.863, 0.867), dark: (0.290, 0.302, 0.310))
        default: return dynamic(light: (0.996, 0.925, 0.565), dark: (0.424, 0.365, 0.114)) }
    }
    /// The same colours at full strength, for dots.
    public static func dot(_ name: String?) -> Color {
        switch name {
        case "red": return Color(red: 0.89, green: 0.36, blue: 0.34)
        case "orange": return Color(red: 0.94, green: 0.60, blue: 0.25)
        case "green": return Color(red: 0.36, green: 0.70, blue: 0.38)
        case "blue": return Color(red: 0.30, green: 0.56, blue: 0.86)
        case "purple": return Color(red: 0.60, green: 0.43, blue: 0.83)
        case "grey", "gray": return Color(red: 0.58, green: 0.61, blue: 0.62)
        case nil: return .secondary
        default: return Color(red: 0.93, green: 0.77, blue: 0.20) }
    }

    public static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// Spacing and shape, on a 4-pt grid. Values match the other Digby apps.
public enum Metrics {
    public static let cardRadius: CGFloat = 14
    public static let cardPadding: CGFloat = 18
    public static let sectionGap: CGFloat = 14
    public static let buttonRadius: CGFloat = 10
    public static let fieldRadius: CGFloat = 12
    public static let panelRadius: CGFloat = 22
    public static let thumbnailRadius: CGFloat = 10
    public static let contentMaxWidth: CGFloat = 760
}

/// Type styles. SF Pro throughout; display text uses the light weight.
public enum TypeStyle {
    public static let display = Font.system(size: 28, weight: .light)
    public static let title = Font.system(size: 19, weight: .semibold)
    public static let headline = Font.system(size: 14, weight: .semibold)
    public static let body = Font.system(size: 13)
    public static let caption = Font.system(size: 11.5)
    public static let sectionLabel = Font.system(size: 11, weight: .semibold)
    public static let field = Font.system(size: 17)
    /// Book text: a serif face, a touch larger, with generous leading (set in the view).
    public static let reading = Font.system(size: 15, design: .serif)
}

/// The Digby wordmark lockup (`.digby-lockup` on the sites): "Digby" in Schibsted Grotesk 800 at −0.05em, a thin
/// divider, then the product name in a lighter, slightly dimmed face. Falls back to SF Pro Heavy.
public struct DigbyLockup: View {
    var product: String
    var size: CGFloat
    var color: Color
    public init(product: String = "Book Converter", size: CGFloat = 25, color: Color = .white) {
        self.product = product; self.size = size; self.color = color
    }
    static func mark(_ size: CGFloat) -> Font {
        NSFont(name: "SchibstedGrotesk-ExtraBold", size: size) != nil ? .custom("SchibstedGrotesk-ExtraBold", size: size)
            : .system(size: size, weight: .heavy)
    }
    static func product(_ size: CGFloat) -> Font {
        NSFont(name: "HankenGrotesk-Regular", size: size) != nil ? .custom("HankenGrotesk-Regular", size: size)
            : .system(size: size, weight: .regular)
    }
    public var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Text("Digby").font(Self.mark(size)).tracking(-0.05 * size).foregroundStyle(color)
            Rectangle().fill(color.opacity(0.32)).frame(width: 1, height: size * 0.72)
                .padding(.leading, size * 0.6).padding(.trailing, size * 0.56)
            Text(product).font(Self.product(size * 0.68)).tracking(0.005 * size * 0.68).foregroundStyle(color.opacity(0.78))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("Digby \(product)")
    }
}
