import SwiftUI
import UIKit

/// A restrained palette: neutral greys and graphite for everything, plus three
/// muted status colours — amber (flat), blue (sharp) and green (in tune).
enum Theme {
    static let flat = Color(light: (0.76, 0.50, 0.18), dark: (0.90, 0.66, 0.36))
    static let sharp = Color(light: (0.24, 0.45, 0.72), dark: (0.47, 0.66, 0.92))
    static let inTune = Color(light: (0.16, 0.58, 0.36), dark: (0.36, 0.78, 0.53))
    /// Highlight for the selected key (readable on both white and black keys).
    static let keyHighlight = Color(light: (0.30, 0.33, 0.38), dark: (0.55, 0.58, 0.64))

    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let hairline = Color.primary.opacity(0.12)

    static func status(cents: Double?, tolerance: Double = 1) -> Color {
        guard let c = cents else { return .secondary }
        if abs(c) <= tolerance { return inTune }
        return c < 0 ? flat : sharp
    }
}

extension Color {
    init(light: (Double, Double, Double), dark: (Double, Double, Double)) {
        self.init(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

/// Small uppercase label used above sections.
struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(1.1)
            .foregroundStyle(.secondary)
    }
}

/// A rounded neutral card.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }
}

/// Filled main-action button. The app tints controls with the primary text
/// colour (near-black in light mode, near-white in dark mode), so the label is
/// drawn in the background colour to stay readable in both.
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.primary.opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.3)))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}
