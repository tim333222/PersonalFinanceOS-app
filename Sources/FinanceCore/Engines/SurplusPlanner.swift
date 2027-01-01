import Foundation

/// „Was wäre, wenn …“: einen Überschuss auf Säule 3a, Depot, Sparkonto und Startguthaben verteilen und die Wirkung zeigen.
/// Renditen sind immer Annahmen des Benutzers (Start 0 %) – die App rechnet nur, sie empfiehlt keine Wertschriften.
/// Die Steuerersparnis der Säule 3a rechnet die App mit den hinterlegten Tarifen (kein Annahmewert).
public enum SurplusPlanner {

    public enum Vehicle: String, Codable, CaseIterable, Hashable, Sendable {
        case pillar3a, depot, savings, startBudget

        public var label: String {
            switch self {
            case .pillar3a: return "Säule 3a"
            case .depot: return "Depot (z. B. Saxo, ETF)"
            case .savings: return "Sparkonto / Reserve"
            case .startBudget: return "Startguthaben Budget"
            }
        }
        public var icon: String {
            switch self {
            case .pillar3a: return "shield.lefthalf.filled"
            case .depot: return "chart.line.uptrend.xyaxis"
            case .savings: return "banknote"
            case .startBudget: return "tray.and.arrow.down"
            }
        }
        /// Wird das Geld angelegt (Rendite möglich)? Das Startguthaben wird im Budget ausgegeben.
        public var grows: Bool { self != .startBudget }
    }

    /// Gespeicherter Plan (Einstellungen). Tolerant dekodiert.
    public struct Plan: Codable, Hashable, Sendable {
        public var year: Int
        public var amounts: [Vehicle: Decimal]
        /// Angenommene Rendite p. a. in Prozent je Anlageform.
        public var returns: [Vehicle: Decimal]
        public var horizonYears: Int

        public init(year: Int, amounts: [Vehicle: Decimal] = [:], returns: [Vehicle: Decimal] = [:], horizonYears: Int = 10) {
            self.year = year; self.amounts = amounts; self.returns = returns; self.horizonYears = horizonYears
        }

        enum CodingKeys: String, CodingKey { case year, amounts, returns, horizonYears }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            year = (try? c.decode(Int.self, forKey: .year)) ?? LocalDate.today().year
            func map(_ key: CodingKeys) -> [Vehicle: Decimal] {
                let raw = (try? c.decodeIfPresent([String: Decimal].self, forKey: key)) ?? nil ?? [:]
                return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Vehicle(rawValue: k).map { ($0, v) } })
            }
            amounts = map(.amounts)
            returns = map(.returns)
            horizonYears = (try? c.decodeIfPresent(Int.self, forKey: .horizonYears)) ?? nil ?? 10
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(year, forKey: .year)
            try c.encode(Dictionary(uniqueKeysWithValues: amounts.map { ($0.key.rawValue, $0.value) }), forKey: .amounts)
            try c.encode(Dictionary(uniqueKeysWithValues: returns.map { ($0.key.rawValue, $0.value) }), forKey: .returns)
            try c.encode(horizonYears, forKey: .horizonYears)
        }

        public func amount(_ v: Vehicle) -> Decimal { max(0, amounts[v] ?? 0) }
        public var total: Decimal { Vehicle.allCases.reduce(0) { $0 + amount($1) } }
    }

    /// Wert einer Einmalanlage nach 0…n Jahren bei jährlicher Verzinsung (Rendite in Prozent, auch negativ).
    public static func growth(_ amount: Decimal, annualReturnPercent: Decimal, years: Int) -> [Decimal] {
        var values: [Decimal] = [amount]
        var v = amount
        let factor = 1 + annualReturnPercent / 100
        for _ in 0..<max(0, years) {
            v *= factor
            values.append(Money(v, currency: "CHF").decimalValue)   // auf Rappen runden
            v = values.last!
        }
        return values
    }

    public struct Line: Hashable, Sendable {
        public let vehicle: Vehicle
        public let amount: Decimal
        public let annualReturnPercent: Decimal
        /// Wert je Jahr (Index 0 = heute).
        public let values: [Decimal]
        public var final: Decimal { values.last ?? amount }
        public var gain: Decimal { final - amount }
    }

    public struct Result: Hashable, Sendable {
        public let lines: [Line]
        /// Steuerersparnis im Einzahlungsjahr durch die 3a-Einzahlung.
        public let taxSaving3a: Decimal
        /// Verbleibender 3a-Spielraum nach dem Plan (negativ = über dem Höchstbetrag).
        public let pillar3aRoomAfter: Decimal
        public let horizonYears: Int
        public var invested: Decimal { lines.filter(\.vehicle.grows).reduce(0) { $0 + $1.amount } }
        public var finalValue: Decimal { lines.filter(\.vehicle.grows).reduce(0) { $0 + $1.final } }
        /// Wertzuwachs plus Steuerersparnis (der „Effekt“ des Plans).
        public var totalEffect: Decimal { finalValue - invested + taxSaving3a }
        public func value(afterYears y: Int) -> Decimal {
            lines.filter(\.vehicle.grows).reduce(0) { $0 + ($1.values.indices.contains(y) ? $1.values[y] : $1.final) }
        }
    }

    /// Plan durchrechnen. `taxSaving` liefert die Steuerersparnis für einen 3a-Betrag (die App rechnet sie mit `SwissTax`).
    public static func evaluate(_ plan: Plan, pillar3aRoom: Decimal, taxSaving: (Decimal) -> Decimal) -> Result {
        let into3a = min(plan.amount(.pillar3a), max(0, pillar3aRoom))   // über dem Höchstbetrag nicht abziehbar
        let lines = Vehicle.allCases.filter { plan.amount($0) > 0 }.map { v -> Line in
            let r = v.grows ? (plan.returns[v] ?? 0) : 0
            return Line(vehicle: v, amount: plan.amount(v), annualReturnPercent: r,
                        values: v.grows ? growth(plan.amount(v), annualReturnPercent: r, years: plan.horizonYears) : [plan.amount(v)])
        }
        return Result(lines: lines, taxSaving3a: into3a > 0 ? max(0, taxSaving(into3a)) : 0,
                      pillar3aRoomAfter: pillar3aRoom - plan.amount(.pillar3a), horizonYears: plan.horizonYears)
    }

    /// Empfohlene Reserve: so viele Monatsausgaben sollten jederzeit verfügbar bleiben (Notgroschen).
    public static func emergencyReserve(monthlyExpenses: Money, months: Int = 3) -> Money {
        Money(monthlyExpenses.decimalValue * Decimal(months), currency: monthlyExpenses.currency)
    }
}
