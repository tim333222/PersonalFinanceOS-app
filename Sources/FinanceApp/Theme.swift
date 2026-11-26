import SwiftUI
import AppKit

/// Gestaltungsgrundlagen. Farbwelt aus dem App-Logo: Petrol (Vertrauen, Ruhe), warmes Creme,
/// Gold nur als sparsamer Akzent für Vermögensaufbau. Alle Farben passen sich Hell/Dunkel an.
enum Theme {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark]) != nil ? dark : light
        })
    }

    static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    // Marke
    static let brand = dynamic(light: rgb(15, 107, 99), dark: rgb(72, 178, 165))
    static let brandDeep = dynamic(light: rgb(10, 62, 62), dark: rgb(28, 110, 104))
    static let gold = dynamic(light: rgb(184, 138, 38), dark: rgb(226, 182, 82))

    // Flächen
    static let page = dynamic(light: rgb(246, 244, 239), dark: rgb(24, 27, 28))
    static let card = dynamic(light: rgb(255, 255, 255), dark: rgb(34, 38, 40))
    static let cardBorder = dynamic(light: rgb(0, 0, 0, 0.07), dark: rgb(255, 255, 255, 0.08))
    static let subtle = dynamic(light: rgb(15, 107, 99, 0.07), dark: rgb(72, 178, 165, 0.12))

    // Bedeutung
    static let positive = dynamic(light: rgb(36, 128, 82), dark: rgb(92, 196, 138))
    static let negative = dynamic(light: rgb(184, 64, 56), dark: rgb(236, 112, 100))
    static let warning = dynamic(light: rgb(183, 110, 20), dark: rgb(240, 170, 80))

    // Diagrammpalette (unterscheidbar, ruhig)
    static let chart: [Color] = [
        brand, gold, dynamic(light: rgb(92, 112, 160), dark: rgb(140, 160, 210)),
        dynamic(light: rgb(170, 96, 120), dark: rgb(214, 140, 166)), dynamic(light: rgb(110, 140, 80), dark: rgb(160, 196, 120)),
        dynamic(light: rgb(120, 120, 120), dark: rgb(170, 170, 170)), dynamic(light: rgb(60, 150, 170), dark: rgb(110, 196, 214)),
        dynamic(light: rgb(196, 120, 60), dark: rgb(234, 160, 100))
    ]

    // Masse
    static let radius: CGFloat = 14
    static let pad: CGFloat = 18
    static let gap: CGFloat = 14
    static let pageInset: CGFloat = 28

    // Schrift
    static let valueFont = Font.system(size: 26, weight: .semibold, design: .rounded)
    static let heroFont = Font.system(size: 40, weight: .semibold, design: .rounded)
    static let titleFont = Font.system(size: 26, weight: .bold)
}

/// Karte als Grundbaustein aller Inhalte.
struct CardBackground: ViewModifier {
    var highlighted = false
    func body(content: Content) -> some View {
        content
            .padding(Theme.pad)
            .background(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(highlighted ? Theme.brand.opacity(0.5) : Theme.cardBorder, lineWidth: 1)
            )
    }
}

extension View {
    func card(highlighted: Bool = false) -> some View { modifier(CardBackground(highlighted: highlighted)) }

    /// Standard-Seitenlayout: Hintergrund, Abstände, scrollbar.
    func pageLayout() -> some View { modifier(PageLayout()) }
}

/// Seitenränder passen sich der Fensterbreite an; sehr breite Fenster zentrieren den Inhalt.
struct PageLayout: ViewModifier {
    @Environment(\.layoutWidth) private var width
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, width < 1000 ? 18 : Theme.pageInset)
            .padding(.vertical, width < 1000 ? 18 : 24)
            .frame(maxWidth: 1440, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}
