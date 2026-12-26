import Foundation

/// Sonderbudget: ein Betrag für einen Zweck in einem Zeitraum (z. B. „London CHF 1'000, Januar bis April, Kategorie Ferien“).
/// Kommt zum normalen Budget der Kategorie dazu, wird gleichmässig auf die Monate verteilt und spart im Zeitraum an –
/// so ist das Geld vom Januar im April noch da. Am Ende entscheidet der Monatsabschluss, was mit dem Rest passiert.
public struct BudgetSpecial: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var categoryID: String
    /// Gesamtbetrag über den ganzen Zeitraum.
    public var total: Money
    public var from: YearMonth
    public var to: YearMonth
    public var leftover: SpecialLeftoverPolicy
    /// Rest-Entscheid am Ende getroffen (Monatsabschluss oder ausdrücklich).
    public var resolved: Bool
    /// Gehört zu einem Plan des Coachs (wird mit ihm aufgehoben).
    public var planID: UUID?
    public var note: String

    public init(id: UUID = UUID(), name: String, categoryID: String, total: Money, from: YearMonth, to: YearMonth,
                leftover: SpecialLeftoverPolicy = .ask, resolved: Bool = false, planID: UUID? = nil, note: String = "") {
        self.id = id; self.name = name; self.categoryID = categoryID; self.total = total
        self.from = min(from, to); self.to = max(from, to)
        self.leftover = leftover; self.resolved = resolved; self.planID = planID; self.note = note
    }

    enum CodingKeys: String, CodingKey { case id, name, categoryID, total, from, to, leftover, resolved, planID, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil ?? "Sonderbudget"
        categoryID = (try? c.decodeIfPresent(String.self, forKey: .categoryID)) ?? nil ?? "sonstiges"
        total = try c.decode(Money.self, forKey: .total)
        from = try c.decode(YearMonth.self, forKey: .from)
        to = try c.decodeIfPresent(YearMonth.self, forKey: .to) ?? from
        leftover = (try? c.decodeIfPresent(SpecialLeftoverPolicy.self, forKey: .leftover)) ?? nil ?? .ask
        resolved = (try? c.decodeIfPresent(Bool.self, forKey: .resolved)) ?? nil ?? false
        planID = (try? c.decodeIfPresent(UUID.self, forKey: .planID)) ?? nil
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? nil ?? ""
    }

    public var months: Int { max(1, from.months(until: to) + 1) }

    public func covers(_ month: YearMonth) -> Bool { from <= month && month <= to }

    /// Anteil im Monat: in ganzen Franken gleichmässig, übrige Franken in den ersten Monaten, Rappen im ersten Monat.
    /// Die Summe aller Anteile ist genau der Gesamtbetrag.
    public func share(in month: YearMonth) -> Money {
        guard covers(month) else { return .zero(total.currency) }
        let n = Int64(months)
        let francs = total.minorUnits / 100
        let cents = total.minorUnits % 100
        let base = francs / n
        let extra = francs % n
        let i = Int64(from.months(until: month))
        let units = (base + (i < extra ? 1 : 0)) * 100 + (i == 0 ? cents : 0)
        return Money(minorUnits: units, currency: total.currency)
    }

    /// Bis und mit `month` zugeteilt.
    public func allocated(through month: YearMonth) -> Money {
        guard month >= from else { return .zero(total.currency) }
        var sum: Int64 = 0
        var m = from
        while m <= min(month, to) { sum += share(in: m).minorUnits; m = m.next }
        return Money(minorUnits: sum, currency: total.currency)
    }

    /// Vorzeitig beenden: Was bis `month` zugeteilt ist, bleibt; der Rest fällt weg. Frühere Monate ändern sich nicht.
    public func ended(at month: YearMonth) -> BudgetSpecial {
        guard month >= from, month < to else { return self }
        var s = self
        s.total = allocated(through: month)
        s.to = month
        return s
    }

    /// Je Kategorie die Anteile aller Sonderbudgets im Monat.
    public static func shares(_ specials: [BudgetSpecial], in month: YearMonth) -> [String: Money] {
        var out: [String: Money] = [:]
        for s in specials where s.covers(month) {
            out[s.categoryID, default: .zero(s.total.currency)] += s.share(in: month)
        }
        return out
    }

    /// Sonderbudgets, die mit diesem Monat enden und noch keinen Rest-Entscheid haben.
    public static func ending(in month: YearMonth, _ specials: [BudgetSpecial]) -> [BudgetSpecial] {
        specials.filter { $0.to == month && !$0.resolved }
    }
}
