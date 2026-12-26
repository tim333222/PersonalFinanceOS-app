import Foundation

/// Budget nach Vorgaben des Benutzers zusammenstellen: „Restaurants 300, Ausgang 150, für Grundlegendes 2'000,
/// 1'000 sparen“. Genannte Beträge werden gesetzt und bleiben danach unangetastet; der Rest (Sparziel, neues Einkommen)
/// wird wie gewohnt über die übrigen flexiblen Posten ausgeglichen (`BudgetGoalPlanner`).
public enum BudgetComposer {

    public struct Composition: Sendable {
        /// Budgets nach den Vorgaben (Grundlage für die weitere Planung).
        public var input: BudgetGoalPlanner.Input
        /// Hinweise, falls eine Vorgabe nicht ganz aufgeht.
        public var notes: [String]
    }

    /// - Parameters:
    ///   - pins: Kategorie → gewünschter Monatsbetrag.
    ///   - basicsTotal: gewünschter Betrag für „Grundlegendes“ (nicht verhandelbare Posten + Grundbedarf).
    ///   - essentials: Grundbedarf-Kategorien (Lebensmittel, Arzt, ÖV …), die zum Grundlegenden zählen.
    public static func compose(input: BudgetGoalPlanner.Input, pins: [String: Money], basicsTotal: Money?, essentials: Set<String>) -> Composition {
        var i = input
        var notes: [String] = []
        let currency = input.income.currency
        for (id, amount) in pins where amount.minorUnits >= 0 {
            i.budgets[id] = amount
            i.locked.insert(id)
        }
        if let basics = basicsTotal {
            // Fixe Posten bleiben; der Grundbedarf (ohne genannte Posten) wird anteilig auf den Rest gebracht
            let fixedIDs = i.budgets.keys.filter { i.locked.contains($0) && !pins.keys.contains($0) && !essentials.contains($0) }
            let fixed = BudgetRebalancer.total(i.budgets.filter { fixedIDs.contains($0.key) }, currency: currency)
            let pinnedEssentials = BudgetRebalancer.total(i.budgets.filter { pins.keys.contains($0.key) && essentials.contains($0.key) }, currency: currency)
            let scalable = i.budgets.keys.filter { essentials.contains($0) && !pins.keys.contains($0) }.sorted()
            let current = BudgetRebalancer.total(i.budgets.filter { scalable.contains($0.key) }, currency: currency)
            let room = basics - fixed - pinnedEssentials
            if room.isNegative {
                notes.append("Die nicht verhandelbaren Posten allein kosten schon \(fixed.formatted(fractionDigits: 0)) – mehr als die \(basics.formatted(fractionDigits: 0)) für Grundlegendes.")
            }
            if !scalable.isEmpty, current.isPositive {
                let target = max(room, .zero(currency))
                // In ganzen Franken verteilen, anteilig zu den bisherigen Beträgen
                let francs = Money(minorUnits: target.minorUnits / 100, currency: currency)
                let parts = francs.allocate(weights: scalable.map { Decimal(i.budgets[$0]!.minorUnits) })
                var raised: [String] = []
                for (id, p) in zip(scalable, parts) {
                    var amount = Money(minorUnits: p.minorUnits * 100, currency: currency)
                    // Nie unter das realistische Minimum (z. B. Lebensmittel)
                    if let m = SwissLivingCosts.minimum(for: id, currency: currency), amount < m { amount = m; raised.append(id) }
                    i.budgets[id] = amount
                    i.locked.insert(id)
                }
                if !raised.isEmpty {
                    let total = BudgetRebalancer.total(i.budgets.filter { scalable.contains($0.key) }, currency: currency) + fixed + pinnedEssentials
                    notes.append("Für Grundlegendes reichen \(basics.formatted(fractionDigits: 0)) realistisch nicht – mit den Mindestbeträgen sind es \(total.formatted(fractionDigits: 0)).")
                }
            }
        }
        return Composition(input: i, notes: notes)
    }

    /// Plan mit Vorgaben: Änderungen immer gegenüber dem heutigen Budget (Vorgaben + Kürzungen zusammengefasst).
    /// - Parameter target: Sparziel; `nil` = nur so weit kürzen, dass Ausgaben und Verplantes ins Einkommen passen.
    public static func plan(target: SavingsTarget?, input: BudgetGoalPlanner.Input, pins: [String: Money], basicsTotal: Money?,
                            essentials: Set<String>) -> (plan: BudgetGoalPlanner.Plan, notes: [String]) {
        let composition = compose(input: input, pins: pins, basicsTotal: basicsTotal, essentials: essentials)
        let composed = composition.input
        let inner = target.map { BudgetGoalPlanner.plan(target: $0, input: composed) }
            ?? BudgetGoalPlanner.fitIncome(composed.income, input: composed)
        // Endstand je Kategorie: Kürzung des Planers, sonst Vorgabe
        var final = composed.budgets
        for c in inner.changes { final[c.categoryID] = c.to }
        var changes: [BudgetRebalancer.Change] = []
        for (id, to) in final {
            let from = input.budgets[id] ?? .zero(to.currency)
            if from != to { changes.append(BudgetRebalancer.Change(categoryID: id, from: from, to: to)) }
        }
        changes.sort { $0.delta < $1.delta }
        let currency = input.income.currency
        let before = input.income - BudgetRebalancer.total(input.budgets, currency: currency) - input.reserved
        let plan = BudgetGoalPlanner.Plan(monthlyNeed: inner.monthlyNeed, months: inner.months, availableBefore: before,
                                          availableAfter: inner.availableAfter, changes: changes, feasible: inner.feasible,
                                          shortfall: inner.shortfall, earliestDeadline: inner.earliestDeadline,
                                          reachableAmount: inner.reachableAmount)
        return (plan, composition.notes)
    }
}
