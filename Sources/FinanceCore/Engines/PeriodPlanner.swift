import Foundation

/// Budget für einen Zeitraum („Januar bis Mai: 3'300 Einnahmen, nur 1'300 ausgeben, Sonderbudgets Auto 800, Ferien 2'400,
/// der Rest wird gespart“). Rechnet je Monat: Einnahmen − laufende Ausgaben − Sonderbudgets = Sparen – und prüft die
/// Angaben des Benutzers gegeneinander (Anzahl Monate, genannter Sparbetrag). Nichts wird geschönt.
public enum PeriodPlanner {

    public struct Input: Sendable {
        public var from: YearMonth
        public var to: YearMonth
        /// Einnahmen pro Monat im Zeitraum.
        public var income: Money
        /// Höchstens so viel laufende Ausgaben pro Monat (inkl. Fixkosten); nil = Budget wie bisher.
        public var spendingCap: Money?
        public var specials: [SpecialBudget]
        /// Vom Benutzer genannter Sparbetrag pro Monat und Anzahl Monate – nur zur Kontrolle.
        public var statedSavings: Money?
        public var statedMonths: Int?
        /// Laufende Monatsbudgets heute (ohne Sparkategorien) und was davon nicht verhandelbar ist.
        public var budgets: [String: Money]
        public var locked: Set<String>
        /// Bereits verplant fürs Sparen (Säule 3a, Puffer, Sparziele) – Teil des Sparbetrags.
        public var reserved: Money
        /// Vorgaben je Kategorie im Zeitraum („Parkplatz 0“) – gesetzt und nicht weiter angepasst.
        public var pins: [String: Money] = [:]
        /// Realistische Untergrenzen und Kürz-Reihenfolge (`SwissLivingCosts`); leer = anteilig bis null.
        public var floors: [String: Money] = [:]
        public var tiers: [String: Int] = [:]
        /// Kategorienamen für Hinweise.
        public var names: [String: String] = [:]

        public init(from: YearMonth, to: YearMonth, income: Money, spendingCap: Money?, specials: [SpecialBudget],
                    statedSavings: Money?, statedMonths: Int?, budgets: [String: Money], locked: Set<String>, reserved: Money) {
            self.from = from; self.to = to; self.income = income; self.spendingCap = spendingCap; self.specials = specials
            self.statedSavings = statedSavings; self.statedMonths = statedMonths; self.budgets = budgets; self.locked = locked; self.reserved = reserved
        }
    }

    public struct Result: Hashable, Sendable {
        public let months: Int
        public let income: Money
        public let fixedTotal: Money
        /// Nicht verhandelbare und vorgegebene Posten im Zeitraum (für die Rückfrage, wenn das Limit nicht reicht).
        public let fixedBudgets: [String: Money]
        public let regularBefore: Money
        public let regularAfter: Money
        /// Laufende Posten, die für den Zeitraum kleiner werden.
        public let regularChanges: [BudgetRebalancer.Change]
        public let specialsTotal: Money
        public let specialsPerMonth: Money
        /// Sonderbudget je Kategorie und Monat.
        public let specialsByCategory: [String: Money]
        public let savingsPerMonth: Money
        public var savingsTotal: Money { savingsPerMonth.multiplied(by: Decimal(months)) }
        /// Mit dieser Anzahl Monate ergäbe sich genau der genannte Sparbetrag (falls er nicht aufgeht).
        public let monthsMatchingStatedSavings: Int?
        public let feasible: Bool
        public let notes: [String]
        /// Monatsbudgets im Zeitraum: laufende Posten (angepasst) plus Sonderbudgets.
        public let periodBudgets: [String: Money]
        /// Nur die laufenden Posten im Zeitraum (ohne Sonderbudgets) – das wird als Zeitraum-Budget gespeichert.
        public let regularBudgets: [String: Money]
    }

    public static func plan(_ i: Input) -> Result {
        let currency = i.income.currency
        let months = max(1, i.from.months(until: i.to) + 1)
        let before = BudgetRebalancer.total(i.budgets, currency: currency)
        // Vorgaben setzen; sie zählen wie nicht verhandelbare Posten
        var start = i.budgets
        for (id, amount) in i.pins where amount.minorUnits >= 0 { start[id] = amount }
        let fixedIDs = start.keys.filter { i.locked.contains($0) || i.pins.keys.contains($0) }
        let fixedBudgets = start.filter { fixedIDs.contains($0.key) }
        let fixed = BudgetRebalancer.total(fixedBudgets, currency: currency)
        let flexIDs = start.keys.filter { !fixedIDs.contains($0) && start[$0]!.isPositive }.sorted()
        let flexTotal = BudgetRebalancer.total(start.filter { flexIDs.contains($0.key) }, currency: currency)
        var regular = start
        var notes: [String] = []
        var feasible = true

        // Laufende Ausgaben aufs Limit bringen: Fixkosten bleiben; gekürzt wird zuerst bei Ferien/Ausgang/Geschenken,
        // Grundbedarf zuletzt und nie unter das realistische Minimum
        if let cap = i.spendingCap, cap < fixed + flexTotal {
            let room = cap - fixed
            if room.isNegative {
                feasible = false
                notes.append("Die nicht verhandelbaren Posten allein kosten \(fixed.formatted(fractionDigits: 0)) pro Monat – mehr als die \(cap.formatted(fractionDigits: 0)), die du ausgeben willst.")
            }
            let needed = fixed + flexTotal - cap
            let step: Int64 = i.floors.isEmpty && i.tiers.isEmpty ? 100 : 500
            let r = SwissLivingCosts.cut(needed, budgets: start, candidates: flexIDs, floors: i.floors, tiers: i.tiers, step: step)
            for (id, v) in r.budgets { regular[id] = v }
            if r.cut < needed && !room.isNegative {
                let realistic = fixed + flexTotal - r.cut
                let atMin = flexIDs.filter { id in (i.floors[id].map { (regular[id] ?? .zero(currency)) <= $0 } ?? false) && SwissLivingCosts.minimums[id] != nil }
                let examples = atMin.prefix(3).map { "\(i.names[$0] ?? $0) \(regular[$0]!.formatted(fractionDigits: 0))" }.joined(separator: ", ")
                notes.append("Realistisch kommst du nicht ganz auf \(cap.formatted(fractionDigits: 0)): mindestens \(realistic.formatted(fractionDigits: 0)) laufend"
                             + (examples.isEmpty ? "." : " (Untergrenzen z. B. \(examples)).")
                             + " Ferien, Ausgang und Geschenke sind schon so weit wie möglich gekürzt.")
            }
        }
        for (id, amount) in i.pins {
            if let note = SwissLivingCosts.realismNote(id: id, amount: amount, name: i.names[id] ?? id) { notes.append(note) }
        }
        let after = BudgetRebalancer.total(regular, currency: currency)
        var changes: [BudgetRebalancer.Change] = []
        for (id, to) in regular where i.budgets[id] != to {
            changes.append(BudgetRebalancer.Change(categoryID: id, from: i.budgets[id] ?? .zero(currency), to: to))
        }
        changes.sort { $0.delta < $1.delta }

        // Sonderbudgets gleichmässig auf die Monate verteilen (auf ganze Franken aufgerundet)
        let specialsTotal = Money.sum(i.specials.map(\.amount), currency: currency)
        var byCategory: [String: Money] = [:]
        for sp in i.specials {
            let id = sp.categoryID ?? "sonstiges"
            byCategory[id] = (byCategory[id] ?? .zero(currency)) + sp.amount
        }
        for (id, total) in byCategory {
            byCategory[id] = BudgetGoalPlanner.ceilFranc(Money(minorUnits: (total.minorUnits + Int64(months) - 1) / Int64(months), currency: currency))
        }
        let specialsPerMonth = BudgetRebalancer.total(byCategory, currency: currency)
        let savings = i.income - after - specialsPerMonth
        if savings.isNegative {
            feasible = false
            notes.append("Einnahmen \(i.income.formatted(fractionDigits: 0)) reichen nicht: laufend \(after.formatted(fractionDigits: 0)) plus Sonderbudgets \(specialsPerMonth.formatted(fractionDigits: 0)) pro Monat – es fehlen \(savings.magnitude.formatted(fractionDigits: 0)).")
        } else if savings < i.reserved {
            notes.append("Zum Sparen bleiben \(savings.formatted(fractionDigits: 0)) – weniger als heute schon verplant (Säule 3a, Puffer, Sparziele: \(i.reserved.formatted(fractionDigits: 0))).")
        }

        // Angaben gegeneinander prüfen: Anzahl Monate und genannter Sparbetrag
        if let n = i.statedMonths, n != months {
            notes.append("\(i.from.displayName) bis \(i.to.displayName) sind \(months) Monate – du hast \(n) geschrieben. Gerechnet ist mit \(months); antworte z. B. „\(YearMonth.germanMonthNames[i.from.month - 1]) bis \(YearMonth.germanMonthNames[i.from.adding(n - 1).month - 1])“, wenn es \(n) sein sollen.")
        }
        var matching: Int?
        if let stated = i.statedSavings, abs((stated - savings).minorUnits) >= 100 {
            for k in 1...24 {
                let perMonth = Money(minorUnits: (specialsTotal.minorUnits + Int64(k) - 1) / Int64(k), currency: currency)
                if abs((i.income - after - BudgetGoalPlanner.ceilFranc(perMonth) - stated).minorUnits) < 100 { matching = k; break }
            }
            notes.append("Du willst \(stated.formatted(fractionDigits: 0)) pro Monat sparen – gerechnet bleiben \(savings.formatted(fractionDigits: 0))."
                         + (matching.map { " Deine \(stated.formatted(fractionDigits: 0)) passen zu \($0) Monaten." } ?? ""))
        }

        var periodBudgets = regular
        for (id, add) in byCategory { periodBudgets[id] = (periodBudgets[id] ?? .zero(currency)) + add }
        return Result(months: months, income: i.income, fixedTotal: fixed, fixedBudgets: fixedBudgets, regularBefore: before, regularAfter: after, regularChanges: changes,
                      specialsTotal: specialsTotal, specialsPerMonth: specialsPerMonth, specialsByCategory: byCategory,
                      savingsPerMonth: savings, monthsMatchingStatedSavings: matching, feasible: feasible, notes: notes,
                      periodBudgets: periodBudgets, regularBudgets: regular)
    }
}
