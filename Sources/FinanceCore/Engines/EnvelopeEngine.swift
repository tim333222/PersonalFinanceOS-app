import Foundation

/// Herkunft einer Budget-Zuteilung („Budget heilen“).
public enum AllocationSource: Codable, Hashable, Sendable {
    /// Aus einer ausserordentlichen Einnahme (z. B. Geschenk) – verweist auf die Buchung.
    case extraordinaryIncome(UUID)
    /// Aus der Reserve (Puffer/Ersparnisse) freigegeben.
    case reserve
    /// Aus dem Rest einer anderen Budgetkategorie umgeschichtet.
    case category(String)
    /// Rest dieser Kategorie aus dem Vormonat bewusst übertragen (einmalig, im Monatsabschluss).
    case surplus(YearMonth)
}

/// Zusätzliches Geld für eine Budgetkategorie in einem Monat.
public struct BudgetAllocation: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var month: YearMonth
    public var categoryID: String
    public var amount: Money
    public var source: AllocationSource
    public var note: String
    public var createdAt: Date

    public init(id: UUID = UUID(), month: YearMonth, categoryID: String, amount: Money, source: AllocationSource, note: String = "", createdAt: Date = Date()) {
        self.id = id
        self.month = month
        self.categoryID = categoryID
        self.amount = amount
        self.source = source
        self.note = note
        self.createdAt = createdAt
    }
}

/// Stand eines Budget-Topfs in einem Monat.
public struct EnvelopeLine: Identifiable, Hashable, Sendable {
    public var id: String { categoryID }
    public let categoryID: String
    public let budget: Money
    /// Übertrag aus dem Vormonat: negativ = Defizit, positiv = angespart.
    public let carryIn: Money
    /// Zuteilungen in diesem Monat (Geschenk, Reserve, Umschichtung) minus Abgaben an andere Kategorien.
    public let allocated: Money
    public let spent: Money
    /// Wird ein Rest in den Folgemonat übertragen (angespart)?
    public let accumulates: Bool
    /// Anteil der Sonderbudgets in diesem Monat (kommt zum Budget dazu).
    public var special: Money = .zero()

    public var available: Money { budget + special + carryIn + allocated }
    public var rest: Money { available - spent }
    public var isOver: Bool { rest.isNegative }
    /// Was in den nächsten Monat übertragen wird.
    public var carryOut: Money { rest.isNegative ? rest : (accumulates ? rest : .zero(rest.currency)) }
    public var utilization: Double { available.isPositive ? spent.doubleValue / available.doubleValue : (spent.isPositive ? 2 : 0) }
}

public struct EnvelopeMonth: Sendable {
    public let month: YearMonth
    public let lines: [EnvelopeLine]
    public let start: YearMonth
    public func line(_ categoryID: String) -> EnvelopeLine? { lines.first { $0.categoryID == categoryID } }
    public var totalCarryIn: Money { Money.sum(lines.map(\.carryIn)) }
    public var totalDeficitIn: Money { Money.sum(lines.map(\.carryIn).filter(\.isNegative)) }
    public var totalAllocated: Money { Money.sum(lines.map(\.allocated)) }
    public var totalAvailable: Money { Money.sum(lines.map(\.available)) }
    public var totalRest: Money { Money.sum(lines.map(\.rest)) }
}

/// Budget-Töpfe mit Übertrag:
/// verfügbar = Budget + Übertrag Vormonat + Zuteilungen; Rest = verfügbar − Ausgaben.
/// Ein Defizit wird immer in den Folgemonat übertragen; ein Überschuss nur bei Kategorien „ansparen“.
/// Budgetänderungen (versionierte Budgetzeilen) gelten ab ihrem Monat – die Regel läuft einfach weiter.
public enum EnvelopeEngine {

    public static func compute(target: YearMonth, start: YearMonth, budgetLines: [BudgetLine], categories: [FinanceCategory],
                               allocations: [BudgetAllocation], accumulate: Set<String>, currency: String = "CHF",
                               specials: [BudgetSpecial] = [], spending: (YearMonth) -> [String: Money]) -> EnvelopeMonth {
        compute(target: target, start: start, budgetLines: budgetLines, categories: categories, allocations: allocations,
                accumulates: { id, _ in accumulate.contains(id) }, currency: currency, specials: specials, spending: spending)
    }

    /// - Parameter accumulates: Wird der Rest einer Kategorie in diesem Monat angespart? (Änderungen gelten ab ihrem Monat.)
    public static func compute(target: YearMonth, start: YearMonth, budgetLines: [BudgetLine], categories: [FinanceCategory],
                               allocations: [BudgetAllocation], accumulates: (String, YearMonth) -> Bool, currency: String = "CHF",
                               specials: [BudgetSpecial] = [], spending: (YearMonth) -> [String: Money]) -> EnvelopeMonth {
        let savings = Set(categories.filter(\.isSavings).map(\.id))
        let begin = min(start, target)
        var carry: [String: Money] = [:]
        var result: [EnvelopeLine] = []
        var m = begin
        while m <= target {
            let active = BudgetEngine.activeLines(budgetLines, in: m).filter { !savings.contains($0.categoryID) }
            let spent = spending(m)
            let monthAllocations = allocations.filter { $0.month == m }
            let specialShares = BudgetSpecial.shares(specials, in: m)
            var ids = Set(active.map(\.categoryID)).union(carry.keys)
            ids.formUnion(monthAllocations.map(\.categoryID).filter { !savings.contains($0) })
            ids.formUnion(specialShares.keys)
            var lines: [EnvelopeLine] = []
            for id in ids {
                let budget = active.first { $0.categoryID == id }?.monthlyAmount ?? .zero(currency)
                let incoming = monthAllocations.filter { $0.categoryID == id }.map(\.amount)
                let outgoing = monthAllocations.filter { if case .category(let c) = $0.source { return c == id } else { return false } }.map(\.amount)
                // Im Zeitraum eines Sonderbudgets wird angespart, damit das Geld bis zum Schluss bleibt
                let inSpecial = specials.contains { $0.categoryID == id && $0.from <= m && m < $0.to }
                var line = EnvelopeLine(categoryID: id, budget: budget, carryIn: carry[id] ?? .zero(currency),
                                        allocated: Money.sum(incoming, currency: currency) - Money.sum(outgoing, currency: currency),
                                        spent: spent[id] ?? .zero(currency), accumulates: accumulates(id, m) || inSpecial)
                line.special = specialShares[id] ?? .zero(currency)
                lines.append(line)
            }
            carry = [:]
            for l in lines {
                let out = carryOut(of: l, month: m, specials: specials, regularAccumulates: accumulates(l.categoryID, m))
                if !out.isZero { carry[l.categoryID] = out }
            }
            if m == target { result = lines }
            m = m.next
        }
        let order = Dictionary(uniqueKeysWithValues: BudgetEngine.activeLines(budgetLines, in: target).map { ($0.categoryID, $0.sortOrder) })
        result.sort { (order[$0.categoryID] ?? 999, $0.categoryID) < (order[$1.categoryID] ?? 999, $1.categoryID) }
        return EnvelopeMonth(month: target, lines: result, start: begin)
    }

    /// Übertrag in den Folgemonat. Endet ein Sonderbudget in diesem Monat, entscheidet seine Rest-Regel über seinen Anteil
    /// am Rest (höchstens sein Gesamtbetrag): „zurück ins Budget“ → verfällt, sonst bleibt er noch einen Monat verfügbar.
    static func carryOut(of line: EnvelopeLine, month: YearMonth, specials: [BudgetSpecial], regularAccumulates: Bool) -> Money {
        let ending = specials.filter { $0.categoryID == line.categoryID && $0.to == month }.sorted { $0.from < $1.from }
        guard !ending.isEmpty, line.rest.isPositive else { return line.carryOut }
        var left = line.rest
        var kept = Money.zero(line.rest.currency)
        for s in ending {
            let part = min(left, s.total)
            if s.leftover != .release { kept += part }
            left -= part
        }
        // Was über die Sonderbudgets hinaus übrig ist, folgt der normalen Regel der Kategorie
        return kept + (regularAccumulates ? left : .zero(left.currency))
    }

    /// Wie viel einer ausserordentlichen Einnahme ist noch nicht verteilt?
    public static func remaining(of income: Transaction, allocations: [BudgetAllocation]) -> Money {
        let used = allocations.filter { if case .extraordinaryIncome(let id) = $0.source { return id == income.id } else { return false } }.map(\.amount)
        return income.amount.magnitude - Money.sum(used, currency: income.amount.currency)
    }
}
