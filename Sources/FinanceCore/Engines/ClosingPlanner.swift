import Foundation

/// Rechenregeln für Monats- und Jahresabschluss: Defizite mit Resten verrechnen, Jahresrückblick, Startguthaben.
/// Die App setzt die Ergebnisse als Budget-Zuteilungen um (mit Audit-Trail und Rückgängig).
public enum ClosingPlanner {

    /// Ein Budget-Topf mit seinem Stand am Monatsende (negativ = Defizit).
    public struct Pot: Hashable, Sendable {
        public let id: String
        public let rest: Money
        public init(id: String, rest: Money) { self.id = id; self.rest = rest }
    }

    /// Umschichtung von einem Topf mit Rest zu einem Topf mit Defizit.
    public struct Transfer: Hashable, Sendable {
        public let from: String
        public let to: String
        public let amount: Money
    }

    /// Defizite mit Resten anderer Töpfe verrechnen: grösstes Defizit zuerst, jeweils aus dem grössten Rest.
    /// Reicht der Rest nicht, bleibt der ungedeckte Teil als Defizit stehen (wird mitgenommen oder anders geheilt).
    public static func offset(deficits: [Pot], rests: [Pot]) -> [Transfer] {
        var available = rests.filter(\.rest.isPositive).map { ($0.id, $0.rest) }
        var transfers: [Transfer] = []
        for d in deficits.filter(\.rest.isNegative).sorted(by: { $0.rest < $1.rest }) {
            var open = d.rest.magnitude
            while open.isPositive, let i = available.indices.filter({ available[$0].1.isPositive && available[$0].0 != d.id })
                    .max(by: { available[$0].1 < available[$1].1 }) {
                let amount = min(open, available[i].1)
                transfers.append(Transfer(from: available[i].0, to: d.id, amount: amount))
                available[i].1 -= amount
                open -= amount
            }
        }
        return transfers
    }

    /// Nicht gedeckter Teil der Defizite nach dem Verrechnen.
    public static func uncovered(deficits: [Pot], after transfers: [Transfer]) -> Money {
        let currency = deficits.first?.rest.currency ?? "CHF"
        let total = Money.sum(deficits.filter(\.rest.isNegative).map(\.rest.magnitude), currency: currency)
        return total - Money.sum(transfers.map(\.amount), currency: currency)
    }

    // MARK: Jahresrückblick

    public struct YearReview: Hashable, Sendable {
        public let year: Int
        public let income: Money
        public let extraordinaryIncome: Money
        public let expenses: Money
        public let fixedExpenses: Money
        public let variableExpenses: Money
        public let pillar3a: Money
        public let invested: Money
        public let months: Int
        /// Einnahmen − Ausgaben (wirtschaftlich).
        public var savings: Money { income - expenses }
        public var savingsRate: Decimal? { income.isPositive ? savings.decimalValue / income.decimalValue : nil }
        /// Durchschnittliche Ausgaben pro Monat (über die Monate mit Daten).
        public var averageMonthlyExpenses: Money { months > 0 ? Money(expenses.decimalValue / Decimal(months), currency: expenses.currency) : .zero(expenses.currency) }
        public let bestMonth: (month: YearMonth, savings: Money)?
        public let worstMonth: (month: YearMonth, savings: Money)?
        public let expensesByCategory: [String: Money]

        public static func == (a: YearReview, b: YearReview) -> Bool {
            a.year == b.year && a.income == b.income && a.expenses == b.expenses && a.months == b.months
        }
        public func hash(into h: inout Hasher) { h.combine(year); h.combine(income); h.combine(expenses) }
    }

    /// Jahresrückblick aus den Monatsauswertungen (nur Monate mit Einnahmen oder Ausgaben zählen).
    public static func review(year: Int, summaries: [MonthSummary], currency: String = "CHF") -> YearReview {
        let list = summaries.filter { $0.month.year == year && ($0.incomeEconomic.isPositive || $0.expensesEconomic.isPositive) }
        func sum(_ f: (MonthSummary) -> Money) -> Money { Money.sum(list.map(f), currency: currency) }
        var byCategory: [String: Money] = [:]
        for s in list { for (c, v) in s.expensesByCategory { byCategory[c, default: .zero(currency)] += v } }
        let ranked = list.map { ($0.month, $0.savingsAmount) }
        return YearReview(year: year, income: sum(\.incomeEconomic), extraordinaryIncome: sum(\.extraordinaryIncomeEconomic),
                          expenses: sum(\.expensesEconomic), fixedExpenses: sum(\.fixedExpensesEconomic),
                          variableExpenses: sum(\.variableExpensesEconomic), pillar3a: sum(\.pillar3aContributions),
                          invested: sum(\.investmentNetContributions), months: list.count,
                          bestMonth: ranked.max { $0.1 < $1.1 }.map { (month: $0.0, savings: $0.1) },
                          worstMonth: ranked.min { $0.1 < $1.1 }.map { (month: $0.0, savings: $0.1) },
                          expensesByCategory: byCategory)
    }

    // MARK: Startguthaben

    /// Startguthaben auf Töpfe verteilen: zuerst übernommene Defizite ausgleichen, der Rest nach Gewicht
    /// (z. B. Monatsbudget der variablen Töpfe) – die Summe entspricht immer genau dem Betrag.
    public static func distributeStart(amount: Money, deficits: [Pot], weights: [(id: String, weight: Money)]) -> [(id: String, amount: Money)] {
        guard amount.isPositive else { return [] }
        var left = amount
        var result: [String: Money] = [:]
        var order: [String] = []
        func add(_ id: String, _ m: Money) {
            guard m.isPositive else { return }
            if result[id] == nil { order.append(id) }
            result[id, default: .zero(amount.currency)] += m
        }
        for d in deficits.filter(\.rest.isNegative).sorted(by: { $0.rest < $1.rest }) where left.isPositive {
            let part = min(left, d.rest.magnitude)
            add(d.id, part)
            left -= part
        }
        let usable = weights.filter(\.weight.isPositive)
        if left.isPositive && !usable.isEmpty {
            let parts = left.allocate(weights: usable.map { $0.weight.decimalValue })   // auf den Rappen genau, Summe exakt
            for (w, p) in zip(usable, parts) { add(w.id, p) }
            left = .zero(left.currency)
        }
        return order.map { ($0, result[$0]!) }
    }
}
