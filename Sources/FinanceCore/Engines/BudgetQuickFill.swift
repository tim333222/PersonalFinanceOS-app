import Foundation

/// Schnell budgetieren: alle Beträge auf einmal aus dem Vormonat oder den tatsächlichen Ausgaben übernehmen.
/// Werte auf ganze Franken aufgerundet; nie unter die realistische Untergrenze (`SwissLivingCosts`).
public enum BudgetQuickFill: String, CaseIterable, Identifiable, Sendable {
    /// So viel wie im Vormonat budgetiert.
    case lastBudget
    /// So viel wie im Vormonat ausgegeben.
    case lastSpent
    /// Durchschnitt der Ausgaben der letzten drei Monate.
    case averageSpent

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lastBudget: return "Wie im Vormonat budgetiert"
        case .lastSpent: return "So viel wie im Vormonat ausgegeben"
        case .averageSpent: return "Durchschnitt der Ausgaben (3 Monate)"
        }
    }

    /// - Parameters:
    ///   - ids: Kategorien, die ausgefüllt werden sollen (z. B. nur flexible).
    ///   - previousBudget: Budget im Vormonat je Kategorie.
    ///   - spent: Ausgaben je Monat, jüngster Monat zuerst (für `.lastSpent` genügt einer, für `.averageSpent` bis drei).
    /// - Returns: neuer Betrag je Kategorie; Kategorien ohne Grundlage fehlen (bleiben, wie sie sind).
    public static func values(_ kind: BudgetQuickFill, ids: [String], previousBudget: [String: Money],
                              spent: [[String: Money]], currency: String = "CHF") -> [String: Money] {
        var out: [String: Money] = [:]
        for id in ids {
            let value: Money?
            switch kind {
            case .lastBudget:
                value = previousBudget[id]
            case .lastSpent:
                value = spent.first.map { $0[id] ?? .zero(currency) }
            case .averageSpent:
                let months = Array(spent.prefix(3))
                guard !months.isEmpty else { value = nil; break }
                let total = months.reduce(Int64(0)) { $0 + ($1[id]?.minorUnits ?? 0) }
                value = Money(minorUnits: total / Int64(months.count), currency: currency)
            }
            guard let value else { continue }
            var amount = BudgetGoalPlanner.ceilFranc(max(Money.zero(currency), value))
            // Ausgaben-Werte nie unter die realistische Untergrenze (z. B. Lebensmittel nicht CHF 0, nur weil noch nichts verbucht ist)
            if kind != .lastBudget, let floor = SwissLivingCosts.minimum(for: id, currency: currency) { amount = max(amount, floor) }
            out[id] = amount
        }
        return out
    }
}

/// Jahresplan: Budget je Kategorie und Monat (normale Zeilen, Zeiträume, Sonderbudgets) und Einnahmen –
/// damit sichtbar ist, was in welchem Monat gilt.
public struct BudgetYearPlan: Sendable {
    public struct Cell: Hashable, Sendable {
        public let budget: Money
        public let special: Money
        /// Gilt eine Zeitraum-Zeile (z. B. aus einem Plan)?
        public let isPeriod: Bool
        public var total: Money { budget + special }
    }

    public let months: [YearMonth]
    public let categoryIDs: [String]
    /// [Kategorie: [Monat: Zelle]]
    public let cells: [String: [YearMonth: Cell]]
    public let income: [YearMonth: Money]

    public func cell(_ id: String, _ month: YearMonth) -> Cell? { cells[id]?[month] }

    public func total(_ month: YearMonth, currency: String = "CHF") -> Money {
        Money.sum(categoryIDs.compactMap { cells[$0]?[month]?.total }, currency: currency)
    }

    public static func build(months: [YearMonth], lines: [BudgetLine], specials: [BudgetSpecial], excluding: Set<String> = [],
                             income: (YearMonth) -> Money, currency: String = "CHF") -> BudgetYearPlan {
        var cells: [String: [YearMonth: Cell]] = [:]
        var order: [String: Int] = [:]
        for m in months {
            let active = BudgetEngine.activeLines(lines, in: m).filter { !excluding.contains($0.categoryID) }
            let shares = BudgetSpecial.shares(specials, in: m).filter { !excluding.contains($0.key) }
            for l in active {
                cells[l.categoryID, default: [:]][m] = Cell(budget: l.monthlyAmount, special: shares[l.categoryID] ?? .zero(currency), isPeriod: l.isPeriod)
                order[l.categoryID] = min(order[l.categoryID] ?? Int.max, l.sortOrder)
            }
            for (id, share) in shares where !active.contains(where: { $0.categoryID == id }) {
                cells[id, default: [:]][m] = Cell(budget: .zero(currency), special: share, isPeriod: false)
                order[id] = min(order[id] ?? Int.max, 999)
            }
        }
        // Kategorien, die in allen Monaten 0 sind, weglassen
        let ids = cells.keys.filter { id in cells[id]!.values.contains { !$0.total.isZero } }
            .sorted { (order[$0] ?? 0, $0) < (order[$1] ?? 0, $1) }
        return BudgetYearPlan(months: months, categoryIDs: ids, cells: cells,
                              income: Dictionary(uniqueKeysWithValues: months.map { ($0, income($0)) }))
    }
}
