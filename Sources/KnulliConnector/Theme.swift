import SwiftUI

enum Palette {
    static let accent = Color(red: 0.98, green: 0.55, blue: 0.18)
    static let accentSoft = Color(red: 0.98, green: 0.55, blue: 0.18).opacity(0.22)
    static let background = Color(red: 0.10, green: 0.10, blue: 0.11)
    static let panel = Color(red: 0.16, green: 0.16, blue: 0.18)
    static let panelRaised = Color(red: 0.22, green: 0.22, blue: 0.24)
    static let border = Color.white.opacity(0.16)
    static let text = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let muted = Color(red: 0.82, green: 0.82, blue: 0.84)
    static let success = Color(red: 0.45, green: 0.86, blue: 0.55)
    static let warning = Color(red: 0.98, green: 0.78, blue: 0.28)
    static let danger = Color(red: 0.96, green: 0.42, blue: 0.40)
}

enum Motion {
    static let fade: Double = 0.22
}

extension View {
    func knulliChrome() -> some View {
        preferredColorScheme(.dark)
            .foregroundStyle(Palette.text)
            .tint(Palette.accent)
    }
}
