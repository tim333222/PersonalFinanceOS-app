import Foundation

/// Ausgabenlimit: „Ich will höchstens CHF X pro Monat ausgeben.“ Kommt ein Budgetposten dazu oder wird einer erhöht,
/// werden die übrigen variablen Posten anteilig gekürzt – Fixkosten bleiben unverändert.
public enum BudgetRebalancer {

    public struct Change: Hashable, Sendable {
        public let categoryID: String
        public let from: Money
        public let to: Money
        public var delta: Money { to - from }
    }

    public enum Outcome: Hashable, Sendable {
        /// Passt ins Limit – nichts anzupassen. `free` = noch nicht verplant.
        case fits(free: Money)
        /// Andere variable Posten werden gekürzt.
        case adjust(changes: [Change], free: Money)
        /// Selbst wenn alle anderen variablen Posten auf null gingen, reicht das Limit nicht.
        case exceeds(by: Money)
    }

    public static func total(_ amounts: [String: Money], currency: String) -> Money {
        Money(minorUnits: amounts.values.reduce(Int64(0)) { $0 + $1.minorUnits }, currency: currency)
    }

    /// Vorschlag für eine Änderung (neuer Posten, Erhöhung, Senkung) unter einem Limit.
    /// - Parameters:
    ///   - current: aktive Monatsbudgets je Kategorie.
    ///   - fixed: Kategorien mit Fixkosten – werden nie automatisch angepasst.
    /// - Parameters:
    ///   - floors/tiers: realistische Untergrenzen und Reihenfolge (`SwissLivingCosts`); leer = anteilig bis null.
    public static func propose(current: [String: Money], fixed: Set<String>, cap: Money,
                               categoryID: String, newAmount: Money,
                               floors: [String: Money] = [:], tiers: [String: Int] = [:]) -> Outcome {
        let currency = cap.currency
        var after = current
        after[categoryID] = newAmount
        let totalAfter = total(after, currency: currency)
        if totalAfter <= cap { return .fits(free: cap - totalAfter) }

        let others = after.filter { $0.key != categoryID && !fixed.contains($0.key) && $0.value.isPositive }
        let othersTotal = total(others, currency: currency)
        let rest = totalAfter - othersTotal          // Fixkosten + geänderter Posten
        let target = cap - rest                      // so viel bleibt für die anderen variablen Posten
        if target.isNegative || othersTotal.isZero { return .exceeds(by: totalAfter - cap) }

        var reduced = scale(others, to: target)
        if !floors.isEmpty || !tiers.isEmpty {
            // Zuerst Freizeit/Ferien kürzen, Grundbedarf zuletzt, nie unter das Minimum
            let needed = othersTotal - target
            let r = SwissLivingCosts.cut(needed, budgets: others, candidates: others.keys.sorted(), floors: floors, tiers: tiers, step: 100)
            if r.cut < needed { return .exceeds(by: needed - r.cut) }
            reduced = others
            for (id, v) in r.budgets { reduced[id] = v }
        }
        let changes = others.keys.sorted().compactMap { id -> Change? in
            guard let old = others[id], let new = reduced[id], new != old else { return nil }
            return Change(categoryID: id, from: old, to: new)
        }
        var final = after
        for c in changes { final[c.categoryID] = c.to }
        return .adjust(changes: changes.sorted { $0.delta < $1.delta }, free: cap - total(final, currency: currency))
    }

    /// Nicht verplantes Geld anteilig auf die variablen Posten verteilen (bis zum Limit).
    public static func fillUp(current: [String: Money], fixed: Set<String>, cap: Money) -> [Change] {
        let currency = cap.currency
        let variable = current.filter { !fixed.contains($0.key) && $0.value.isPositive }
        let free = cap - total(current, currency: currency)
        guard free.isPositive, !variable.isEmpty else { return [] }
        let raised = scale(variable, to: total(variable, currency: currency) + free)
        return variable.keys.sorted().compactMap { id in
            guard let old = variable[id], let new = raised[id], new != old else { return nil }
            return Change(categoryID: id, from: old, to: new)
        }
    }

    /// Beträge anteilig auf eine Summe bringen – in ganzen Franken, nie über der Summe.
    static func scale(_ amounts: [String: Money], to target: Money) -> [String: Money] {
        let keys = amounts.keys.sorted()
        let francs = max(0, target.minorUnits / 100)
        let weights = keys.map { Decimal(amounts[$0]!.minorUnits) }
        let parts = Money(minorUnits: francs, currency: target.currency).allocate(weights: weights)
        var out: [String: Money] = [:]
        for (k, p) in zip(keys, parts) { out[k] = Money(minorUnits: p.minorUnits * 100, currency: target.currency) }
        return out
    }
}
