import SwiftUI
import FinanceCore

/// Einheitliches Symbol und Farbe je Kategorie – in der Durchsicht, in Listen und im Budget.
enum CategoryStyle {
    static func icon(_ category: FinanceCategory?) -> String {
        guard let c = category else { return "questionmark" }
        switch c.id {
        case "wohnen": return "house.fill"
        case "krankenkasse": return "cross.case.fill"
        case "arzt": return "stethoscope"
        case "parkplatz": return "parkingsign.circle.fill"
        case "benzin": return "fuelpump.fill"
        case "autoversicherung": return "car.fill"
        case "autowartung": return "wrench.and.screwdriver.fill"
        case "autoersatz": return "car.2.fill"
        case "lebensmittel": return "cart.fill"
        case "ausgang": return "wineglass.fill"
        case "restaurants": return "fork.knife"
        case "telekom": return "iphone"
        case "haushalt": return "lightbulb.fill"
        case "kleidung": return "tshirt.fill"
        case "ferien": return "airplane"
        case "halbtax", "oev": return "tram.fill"
        case "saeule3a": return "shield.lefthalf.filled"
        case "abos": return "play.rectangle.fill"
        case "versicherungen": return "umbrella.fill"
        case "gebuehren": return "building.columns.fill"
        case "steuern": return "doc.text.fill"
        case "mitgliedschaften": return "person.2.fill"
        case "geschenke_gemacht", "geschenk_erhalten": return "gift.fill"
        case "sonstiges": return "square.grid.2x2.fill"
        case "lohn": return "briefcase.fill"
        case "nebenverdienst": return "hammer.fill"
        case "zinsertrag": return "percent"
        case "einkommen_sonstiges": return "banknote.fill"
        case "erbschaft": return "heart.fill"
        case "verkauf_privat": return "tag.fill"
        case "gewinn": return "star.fill"
        case "rueckzahlung_privat": return "arrow.uturn.left.circle.fill"
        case CashbackAllocator.categoryID: return "percent"
        default: return icon(group: c.group)
        }
    }

    static func icon(group: CategoryGroup) -> String {
        switch group {
        case .wohnen: return "house.fill"
        case .gesundheit: return "cross.case.fill"
        case .mobilitaet: return "car.fill"
        case .essen: return "cart.fill"
        case .freizeit: return "theatermasks.fill"
        case .kommunikation: return "iphone"
        case .haushalt: return "lightbulb.fill"
        case .persoenlich: return "bag.fill"
        case .ferien: return "airplane"
        case .vorsorge: return "shield.lefthalf.filled"
        case .steuern: return "doc.text.fill"
        case .einkommen: return "banknote.fill"
        case .finanzen: return "building.columns.fill"
        case .geschaeft: return "briefcase.fill"
        case .sonstiges: return "square.grid.2x2.fill"
        }
    }

    static func color(_ category: FinanceCategory?) -> Color {
        guard let c = category else { return .gray }
        return color(group: c.group)
    }

    static func color(group: CategoryGroup) -> Color {
        switch group {
        case .wohnen: return .orange
        case .gesundheit: return .red
        case .mobilitaet: return .blue
        case .essen: return .green
        case .freizeit: return .pink
        case .kommunikation: return .indigo
        case .haushalt: return Theme.gold
        case .persoenlich: return .purple
        case .ferien: return .teal
        case .vorsorge: return Theme.brand
        case .steuern: return .gray
        case .einkommen: return Theme.positive
        case .finanzen: return .gray
        case .geschaeft: return .brown
        case .sonstiges: return .gray
        }
    }
}

/// Rundes Symbol für Händler/Kategorie.
struct CategoryAvatar: View {
    let category: FinanceCategory?
    var systemImage: String? = nil
    var tint: Color? = nil
    var size: CGFloat = 40

    var body: some View {
        let color = tint ?? CategoryStyle.color(category)
        Image(systemName: systemImage ?? CategoryStyle.icon(category))
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}
