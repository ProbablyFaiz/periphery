import SwiftUI

/// Near-black glass, white text at a few opacities, and color only for "needs you now".
enum Theme {
    /// The only color in the UI, reserved for "this needs you now": live or imminent meetings,
    /// blocked agents, rain soon.
    static let accent = Color(red: 0.46, green: 0.87, blue: 0.78)
    /// Something is wrong (failed agent, low battery, unreachable feed).
    static let warning = Color(red: 1.0, green: 0.74, blue: 0.40)
    static let primary = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.33)
    static let hairline = Color.white.opacity(0.07)
}

/// Small-caps section heading: "TODAY", "TO-DO", "AGENTS".
struct SectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 13.5, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(Theme.tertiary)
    }
}

/// A 1 pt divider in `Theme.hairline`, horizontal by default.
struct Hairline: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}
