import Foundation

/// Was ein Monat in der Schweiz für eine Person realistisch mindestens kostet – sparsam (Studierende, WG), nicht
/// Sozialhilfe-Niveau. Damit kürzt die App beim Sparen nie auf Unmögliches (z. B. CHF 45 Lebensmittel im Monat),
/// sondern zuerst dort, wo es geht: Ferien, Geschenke, Ausgang, Restaurants, Abos.
///
/// Anhaltspunkte (Stand 2025/26): Budgetberatung Schweiz, Budgetbeispiel Einzelperson – Nahrungsmittel ab CHF 370,
/// Franchise/Selbstbehalt CHF 40, Strom ab CHF 60; Budgetvorschlag für Studierende – Nahrungsmittel CHF 200 plus
/// auswärtige Verpflegung CHF 160. Die Untergrenzen hier liegen bewusst dazwischen: knapp, aber machbar.
public enum SwissLivingCosts {

    /// Untergrenze pro Monat für eine Person (wird beim automatischen Kürzen nie unterschritten).
    public static let minimums: [String: Decimal] = [
        "lebensmittel": 250,   // selbst kochen, Aktionen, Discounter
        "arzt": 20,            // Selbstbehalt, Apotheke
        "haushalt": 40,        // Strom, Serafe, Putz- und Pflegemittel
        "telekom": 30,         // günstiges Handy-Abo
        "kleidung": 30
    ]

    /// Lässt sich stark oder ganz zurückfahren – wird zuerst gekürzt.
    public static let discretionary: Set<String> = ["ferien", "geschenke_gemacht", "ausgang", "restaurants", "abos", "mitgliedschaften",
                                                    "sonstiges", "autoersatz"]
    /// Grundbedarf – wird zuletzt gekürzt und nie unter das Minimum.
    public static let essentials: Set<String> = ["lebensmittel", "arzt"]
    /// Lässt sich kurzfristig nicht senken (Rechnungen, Verträge).
    public static let notReducible: Set<String> = ["steuern", "versicherungen", "gebuehren", "halbtax", "krankenkasse", "wohnen", "parkplatz",
                                                   "autoversicherung", "saeule3a"]

    public static func minimum(for id: String, currency: String = "CHF") -> Money? {
        minimums[id].map { Money($0, currency: currency) }
    }

    /// Reihenfolge beim Kürzen: 0 = zuerst (Freizeit, Ferien), 1 = danach, 2 = Grundbedarf zuletzt.
    public static func tier(for category: FinanceCategory?, id: String) -> Int {
        if discretionary.contains(id) { return 0 }
        if essentials.contains(id) || category.map({ BudgetFlexibility.essentialGroups.contains($0.group) && $0.group != .freizeit }) == true { return 2 }
        if let c = category, c.group == .freizeit || c.group == .ferien { return 0 }
        return 1
    }

    /// Untergrenze für automatisches Kürzen – nie über dem heutigen Budget.
    public static func floor(for category: FinanceCategory?, id: String, budget: Money) -> Money {
        let currency = budget.currency
        if notReducible.contains(id) { return budget }
        let relative: Decimal
        switch tier(for: category, id: id) {
        case 0: relative = 0                                                         // Ferien, Ausgang …: bis null
        case 2: relative = minimum(for: id) != nil ? 0 : Decimal(string: "0.6")!     // Grundbedarf: bis zum Minimum (zuletzt)
        default: relative = Decimal(string: "0.5")!                                  // Übriges: höchstens halbieren
        }
        var f = BudgetGoalPlanner.ceilFranc(budget.multiplied(by: relative))
        if let m = minimum(for: id, currency: currency), m > f { f = m }
        return min(f, budget)
    }

    /// Hinweis, wenn eine Vorgabe des Benutzers unter dem realistischen Minimum liegt (die Vorgabe gilt trotzdem).
    public static func realismNote(id: String, amount: Money, name: String) -> String? {
        guard let m = minimum(for: id, currency: amount.currency), amount < m else { return nil }
        return "\(amount.formatted(fractionDigits: 0)) für \(name) ist in der Schweiz kaum machbar – auch sparsam braucht es rund \(m.formatted(fractionDigits: 0)) pro Monat. Ich rechne mit deiner Vorgabe; sag z. B. „\(name.components(separatedBy: " ").first ?? name) \(m.formatted(currencyCode: false, fractionDigits: 0))“, wenn du lieber realistisch planst."
    }

    /// Um `needed` kürzen: zuerst Freizeit/Ferien, dann Übriges, Grundbedarf zuletzt – je Stufe anteilig zum Spielraum,
    /// in Schritten von `step` Rappen (Standard CHF 5), nie unter `floors`.
    /// - Returns: neue Beträge der gekürzten Kategorien und wie viel tatsächlich gekürzt wurde.
    public static func cut(_ needed: Money, budgets: [String: Money], candidates: [String], floors: [String: Money],
                           tiers: [String: Int], step: Int64 = 500) -> (budgets: [String: Money], cut: Money) {
        let currency = needed.currency
        guard needed.isPositive else { return ([:], .zero(currency)) }
        var remaining = (needed.minorUnits + step - 1) / step
        var out: [String: Money] = [:]
        let levels = Set(candidates.map { tiers[$0] ?? 1 }).sorted()
        for level in levels where remaining > 0 {
            let ids = candidates.filter { (tiers[$0] ?? 1) == level }.sorted()
            var room: [String: Int64] = [:]
            for id in ids {
                let budget = budgets[id] ?? .zero(currency)
                let floor = floors[id] ?? .zero(currency)
                let r = max(0, (budget - floor).minorUnits) / step
                if r > 0 { room[id] = r }
            }
            let keys = ids.filter { room[$0] != nil }
            let total = keys.reduce(Int64(0)) { $0 + room[$1]! }
            guard total > 0 else { continue }
            let take = min(remaining, total)
            let parts = Money(minorUnits: take, currency: currency).allocate(weights: keys.map { Decimal(room[$0]!) })
            for (id, p) in zip(keys, parts) where p.minorUnits > 0 {
                let units = min(p.minorUnits, room[id]!)
                out[id] = (budgets[id] ?? .zero(currency)) - Money(minorUnits: units * step, currency: currency)
            }
            remaining -= take
        }
        let cut = out.reduce(Int64(0)) { $0 + ((budgets[$1.key] ?? .zero(currency)) - $1.value).minorUnits }
        return (out, Money(minorUnits: cut, currency: currency))
    }
}
