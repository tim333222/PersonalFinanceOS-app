import Foundation
import FinanceCore
import FinanceStore

/// Budget 2.0: jede Änderung mit klarer Gültigkeit (nur Monat / ab Monat / Zeitraum), Sonderbudgets als eigene Schicht,
/// Geld verschieben, Einnahmen je Monat – und jede Budgetänderung lässt sich rückgängig machen.
extension AppModel {

    // MARK: Budget bearbeiten

    /// Budget einer Kategorie ändern. `nil` = kein Budget in diesem Bereich.
    @discardableResult
    func editBudget(categoryID: String, amount: Money?, scope: BudgetScope, reason: String? = nil) -> BudgetLineEditor.Edit {
        editBudgets([categoryID: amount], scope: scope, reason: reason ?? budgetEditReason(categoryID: categoryID, amount: amount, scope: scope))
    }

    /// Mehrere Kategorien auf einmal (z. B. ein Plan des Coachs) – ein Schritt, ein Rückgängig.
    @discardableResult
    func editBudgets(_ amounts: [String: Money?], scope: BudgetScope, reason: String, remember: Bool = true) -> BudgetLineEditor.Edit {
        var lines = budgetLines
        var total = BudgetLineEditor.Edit()
        var order = (budgetLines.map(\.sortOrder).max() ?? 0) + 1
        for id in amounts.keys.sorted() {
            let edit = BudgetLineEditor.set(amounts[id] ?? nil, categoryID: id, scope: scope, lines: lines, sortOrder: order)
            if !lines.contains(where: { $0.categoryID == id }) { order += 1 }
            lines = BudgetLineEditor.applying(edit, to: lines)
            for o in edit.originals where !total.originals.contains(where: { $0.id == o.id }) && !total.created.contains(o.id) { total.originals.append(o) }
            // Zeilen, die in diesem Schritt erst entstanden und wieder entfallen, nicht doppelt führen
            total.delete += edit.delete.filter { d in !total.created.contains(d.id) }
            total.created += edit.created
            total.save.removeAll { s in edit.delete.contains { $0.id == s.id } || edit.save.contains { $0.id == s.id } }
            total.save += edit.save
        }
        total.created.removeAll { id in total.delete.contains { $0.id == id } }
        guard !total.isEmpty else { return total }
        for l in total.delete where budgetLines.contains(where: { $0.id == l.id }) { delete(l, reason: reason) }
        if !total.save.isEmpty { saveAll(total.save, reason: reason) }
        if remember { lastBudgetEdit = (total, reason) }
        return total
    }

    /// Letzte Budgetänderung zurücknehmen.
    func undoLastBudgetEdit() {
        guard let last = lastBudgetEdit else { return }
        let why = "Rückgängig: \(last.reason)"
        for l in budgetLines where last.edit.created.contains(l.id) { delete(l, reason: why) }
        if !last.edit.originals.isEmpty { saveAll(last.edit.originals, reason: why) }
        lastBudgetEdit = nil
    }

    func budgetEditReason(categoryID: String, amount: Money?, scope: BudgetScope) -> String {
        let what = amount.map { "\(categoryName(categoryID)) \($0.formatted(fractionDigits: 0))" } ?? "\(categoryName(categoryID)) ohne Budget"
        return "\(what) \(scopeText(scope))"
    }

    func scopeText(_ scope: BudgetScope) -> String {
        switch scope {
        case .month(let m): return "nur im \(m.displayName)"
        case .from(let m): return "ab \(m.displayName)"
        case .period(let a, let b): return "\(a.displayName) – \(b.displayName)"
        }
    }

    /// Zeitraum-Zeile, die im Monat für die Kategorie gilt (z. B. aus einem Plan).
    func periodLine(_ categoryID: String, in month: YearMonth) -> BudgetLine? {
        BudgetEngine.activeLines(budgetLines.filter { $0.categoryID == categoryID }, in: month).first { $0.isPeriod }
    }

    // MARK: Geld verschieben

    /// Betrag von einer Kategorie in eine andere schieben (nur in diesem Monat).
    func moveMoney(from: String, to: String, amount: Money, month: YearMonth) {
        guard amount.isPositive, from != to else { return }
        allocate(BudgetAllocation(month: month, categoryID: to, amount: amount, source: .category(from), note: "Verschoben"))
    }

    // MARK: Sonderbudgets

    var budgetSpecials: [BudgetSpecial] { settings.budgetSpecials }

    func specials(overlapping month: YearMonth) -> [BudgetSpecial] {
        settings.budgetSpecials.filter { $0.covers(month) }
    }

    /// Laufende und kommende Sonderbudgets (für die Budget-Seite), dazu beendete ohne Rest-Entscheid.
    func specialsToShow(around month: YearMonth) -> [BudgetSpecial] {
        settings.budgetSpecials
            .filter { $0.to >= month || !$0.resolved && $0.to >= month.adding(-1) }
            .sorted { ($0.from, $0.name) < ($1.from, $1.name) }
    }

    func saveSpecial(_ special: BudgetSpecial) {
        var s = settings
        if let i = s.budgetSpecials.firstIndex(where: { $0.id == special.id }) { s.budgetSpecials[i] = special } else { s.budgetSpecials.append(special) }
        save(s, reason: "Sonderbudget „\(special.name)“: \(special.total.formatted(fractionDigits: 0)) \(special.from.displayName) – \(special.to.displayName) (\(categoryName(special.categoryID)))")
    }

    func deleteSpecial(_ special: BudgetSpecial) {
        var s = settings
        s.budgetSpecials.removeAll { $0.id == special.id }
        save(s, reason: "Sonderbudget „\(special.name)“ gelöscht")
    }

    /// Vorzeitig beenden: bis zu diesem Monat Zugeteiltes bleibt, Rest-Regel gilt ab sofort.
    func endSpecial(_ special: BudgetSpecial, at month: YearMonth, leftover: SpecialLeftoverPolicy) {
        var ended = month < special.from ? special : special.ended(at: month)
        if month < special.from {
            deleteSpecial(special); return
        }
        ended.leftover = leftover
        ended.resolved = true
        saveSpecial(ended)
    }

    /// Rest-Entscheid am Ende (Monatsabschluss).
    func resolveSpecial(_ special: BudgetSpecial, policy: SpecialLeftoverPolicy) {
        var s = special
        s.leftover = policy
        s.resolved = true
        saveSpecial(s)
    }

    /// Wie viel des Sonderbudgets ist am Ende des Monats noch im Topf (höchstens der Gesamtbetrag)?
    func specialLeft(_ special: BudgetSpecial, in month: YearMonth) -> Money {
        guard let line = envelope(month).line(special.categoryID) else { return .zero(base) }
        return max(.zero(base), min(line.rest, special.total))
    }

    // MARK: Einnahmen je Monat

    /// Einnahmen für einen Monat oder Zeitraum festlegen (nil = wieder das normale Einkommen).
    func setIncome(_ amount: Money?, from: YearMonth, to: YearMonth, note: String = "") {
        var s = settings
        // Überschneidende Zeiträume kürzen oder entfernen
        var kept: [IncomePeriod] = []
        for p in s.incomePeriods {
            if p.to < from || p.from > to { kept.append(p); continue }
            if p.from < from { kept.append(IncomePeriod(from: p.from, to: from.previous, monthlyAmount: p.monthlyAmount, note: p.note)) }
            if p.to > to { kept.append(IncomePeriod(from: to.next, to: p.to, monthlyAmount: p.monthlyAmount, note: p.note)) }
        }
        if let amount, amount.isPositive { kept.append(IncomePeriod(from: from, to: to, monthlyAmount: amount, note: note)) }
        s.incomePeriods = kept.sorted { $0.from < $1.from }
        let what = amount.map { "Einnahmen \($0.formatted(fractionDigits: 0))" } ?? "normales Einkommen"
        save(s, reason: "\(what) \(from == to ? "im \(from.displayName)" : "\(from.displayName) – \(to.displayName)")")
    }

    func incomePeriod(for month: YearMonth) -> IncomePeriod? {
        settings.incomePeriods.last { $0.from <= month && month <= $0.to }
    }

    // MARK: Umstellung auf 2.0

    /// Einmalig: Pläne aus 0.56–0.58 hatten ihre Sonderbudgets in die Budgetzeilen eingerechnet und das Ansparen
    /// umgeschaltet. Jetzt: Zeilen nur noch mit dem laufenden Anteil (als Zeitraum-Zeilen), Sonderbudgets als eigene Schicht.
    func migrateBudgetTwoOnce() {
        let key = "budget-2.0"
        guard !settings.completedMigrations.contains(key) else { return }
        var s = settings
        var lineChanges: [BudgetLine] = []
        for (index, plan) in s.specialPlans.enumerated() where !plan.migrated {
            let months = max(1, plan.from.months(until: plan.to) + 1)
            let totals = plan.totalsByCategory
            for line in budgetLines where line.validFrom == plan.from && line.validTo == plan.to && line.kind == nil {
                var l = line
                l.kind = .period
                if let total = totals[line.categoryID], !plan.resolved {
                    let share = BudgetGoalPlanner.ceilFranc(Money(minorUnits: (total.minorUnits + Int64(months) - 1) / Int64(months), currency: total.currency))
                    l.monthlyAmount = max(.zero(base), l.monthlyAmount - share)
                }
                lineChanges.append(l)
            }
            if !plan.resolved {
                var ids: [UUID] = []
                for sp in plan.specials {
                    let special = BudgetSpecial(name: sp.name, categoryID: sp.categoryID ?? "sonstiges", total: sp.amount, from: plan.from, to: plan.to,
                                                leftover: plan.leftover, planID: plan.id)
                    s.budgetSpecials.append(special)
                    ids.append(special.id)
                }
                s.specialPlans[index].specialIDs = ids
                for id in plan.enabledAccumulate {
                    if s.envelopeAccumulateFrom[id] == plan.from { s.envelopeAccumulateFrom.removeValue(forKey: id) }
                    if s.envelopeAccumulateOff[id] == plan.to.next { s.envelopeAccumulateOff.removeValue(forKey: id) }
                }
                s.specialPlans[index].enabledAccumulate = []
            }
            s.specialPlans[index].migrated = true
        }
        s.completedMigrations.append(key)
        if !lineChanges.isEmpty { saveAll(lineChanges, reason: "Umstellung Budget 2.0: Zeitraum-Pläne") }
        save(s, reason: "Umstellung Budget 2.0: Sonderbudgets als eigene Schicht")
    }
}
