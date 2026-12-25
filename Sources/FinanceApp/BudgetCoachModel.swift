import Foundation
import FinanceCore

/// Vorschlag des Budget-Coachs: was verstanden wurde, was sich ändern würde – der Benutzer nimmt an oder verwirft.
struct CoachProposal: Identifiable {
    let id = UUID()
    let request: String
    var intent: BudgetIntent
    var month: YearMonth
    var target: SavingsTarget?
    var plan: BudgetGoalPlanner.Plan?
    /// Kategorie → gesperrt (true) / freigegeben (false), nur Änderungen gegenüber heute.
    var lockChanges: [String: Bool]
    var cap: Money?
    var understood: [String]
    var usedAI: Bool
    var aiNote: String?
    /// Monatliches Sparen ohne festes Ziel („jeden Monat 500“).
    var isMonthlyOnly: Bool
    /// Einkommen ändert sich ab diesem Monat (Budget wird ab dann angepasst).
    var incomeFrom: YearMonth? = nil
    var currentIncome: Money? = nil
    var newIncome: Money? = nil
    /// Einkommensänderung erkannt, aber kein Betrag – die App fragt nach.
    var needsIncomeAmount = false

    var isIncomeChange: Bool { incomeFrom != nil || needsIncomeAmount || newIncome != nil }
    var hasSomethingToApply: Bool { target != nil || cap != nil || !lockChanges.isEmpty || (newIncome != nil && !(plan?.changes.isEmpty ?? true)) }
    var canApply: Bool { hasSomethingToApply && (plan?.feasible ?? true) }
}

extension AppModel {

    // MARK: Was ist verhandelbar?

    func budgetLocked(_ id: String) -> Bool {
        BudgetFlexibility.isLocked(category(id), id: id, overrides: settings.budgetLockOverrides)
    }

    /// Kategorie sperren (nicht verhandelbar) oder freigeben. Gleich wie der Standard → Überschreibung entfernen.
    func setBudgetLocked(_ id: String, _ locked: Bool) {
        var s = settings
        let standard = BudgetFlexibility.isLocked(category(id), id: id, overrides: [:])
        if locked == standard { s.budgetLockOverrides.removeValue(forKey: id) } else { s.budgetLockOverrides[id] = locked }
        save(s, reason: "\(categoryName(id)): \(locked ? "nicht verhandelbar" : "flexibel")")
    }

    var lockedCategoryIDs: Set<String> { Set(categories.map(\.id).filter { budgetLocked($0) }) }

    /// Monatsbudgets ohne Sparkategorien (Säule 3a usw.).
    func spendingBudgets(_ month: YearMonth) -> [String: Money] {
        budgetAmounts(month).filter { !(category($0.key)?.isSavings ?? false) }
    }

    /// Schon fürs Sparen verplant: Säule 3a, Puffer und die anderen Sparziele.
    func reservedForSaving(_ month: YearMonth, excluding: UUID? = nil) -> Money {
        let savingsLines = Money.sum(budgetAmounts(month).filter { category($0.key)?.isSavings ?? false }.values, currency: base)
        let pillar = max(settings.savingsGoals.pillar3aMonthly, savingsLines)
        let targets = Money.sum(settings.savingsTargets.filter { $0.id != excluding && $0.deadline >= month }.map(\.monthlyPlan), currency: base)
        return pillar + settings.savingsGoals.bufferMonthly + targets
    }

    func plannerInput(_ month: YearMonth, locked: Set<String>, excluding: UUID? = nil) -> BudgetGoalPlanner.Input {
        let budgets = spendingBudgets(month)
        var floors: [String: Money] = [:]
        for (id, amount) in budgets { floors[id] = BudgetFlexibility.floor(for: category(id), id: id, budget: amount) }
        return BudgetGoalPlanner.Input(income: budgetReport(month).plannedIncome, budgets: budgets, locked: locked, floors: floors,
                                       reserved: reservedForSaving(month, excluding: excluding), month: month)
    }

    /// Pro Monat frei fürs Sparen (Einkommen − Budget − bereits Verplantes).
    func freeForSaving(_ month: YearMonth) -> Money {
        let input = plannerInput(month, locked: lockedCategoryIDs)
        return input.income - BudgetRebalancer.total(input.budgets, currency: base) - input.reserved
    }

    /// Noch frei für flexible Ausgaben im Monat (wie oben im Budget).
    func flexibleRest(_ month: YearMonth) -> Money {
        let locked = lockedCategoryIDs
        let lines = envelope(month).lines.filter { !locked.contains($0.categoryID) && !(category($0.categoryID)?.isSavings ?? false) }
        return Money.sum(lines.map(\.available), currency: base) - Money.sum(lines.map(\.spent), currency: base)
    }

    // MARK: Coach

    /// Wunsch in Alltagssprache verstehen (Regeln, ergänzt durch die lokale KI) und daraus einen Vorschlag machen.
    func askCoach(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dockHidden = false
        coachBusy = true
        defer { coachBusy = false }
        let month = today.yearMonth
        var intent = BudgetIntentParser.parse(trimmed, categories: categories, today: month, currency: base)
        var usedAI = false
        if LocalAI.shared.availability.isAvailable,
           let ai = await LocalAI.shared.budgetIntent(text: trimmed, categories: categories, today: month) {
            intent = intent.merged(with: ai)
            usedAI = true
        }
        var proposal = makeCoachProposal(request: trimmed, intent: intent, usedAI: usedAI)
        coachProposal = proposal
        // Kurze Erklärung der KI (nur Formulierung – die Zahlen kommen aus der Berechnung)
        if LocalAI.shared.availability.isAvailable, proposal.hasSomethingToApply,
           let note = await LocalAI.shared.explainBudgetProposal(facts: coachFacts(proposal)) {
            proposal.aiNote = note
            if coachProposal?.id == proposal.id { coachProposal = proposal }
        }
    }

    func makeCoachProposal(request: String, intent: BudgetIntent, usedAI: Bool, month: YearMonth? = nil) -> CoachProposal {
        let month = month ?? today.yearMonth
        var lockChanges: [String: Bool] = [:]
        for id in intent.lockCategories where !budgetLocked(id) { lockChanges[id] = true }
        for id in intent.flexibleCategories where budgetLocked(id) { lockChanges[id] = false }
        var locked = lockedCategoryIDs
        for (id, l) in lockChanges { if l { locked.insert(id) } else { locked.remove(id) } }
        var target = intent.savingsTarget(today: month)
        var plan = target.map { BudgetGoalPlanner.plan(target: $0, input: plannerInput(month, locked: locked)) }
        // Einkommen ändert sich: Budget ab dann so anpassen, dass es aufgeht
        var incomeFrom: YearMonth?, currentIncome: Money?, newIncome: Money?, needsIncomeAmount = false
        if intent.incomeChangeMentioned && target == nil {
            let from = max(intent.incomeFrom ?? month.adding(1), month)
            incomeFrom = from
            currentIncome = budgetReport(from).plannedIncome
            newIncome = intent.incomeNew ?? intent.incomeDelta.map { (currentIncome ?? .zero(base)) + $0 }
            if let newIncome {
                plan = BudgetGoalPlanner.fitIncome(newIncome, input: plannerInput(from, locked: locked))
            } else {
                needsIncomeAmount = true
            }
            target = nil
        }

        var understood: [String] = []
        if let a = intent.targetAmount { understood.append("Ziel \(a.formatted(fractionDigits: 0))") }
        if let m = intent.monthlyAmount { understood.append("\(m.formatted(fractionDigits: 0)) pro Monat") }
        if let d = target?.deadline ?? intent.deadline { understood.append("bis \(d.displayName)") }
        if let n = intent.goalName, target != nil { understood.append("für „\(n)“") }
        if let s = intent.alreadySaved { understood.append("schon \(s.formatted(fractionDigits: 0)) gespart") }
        if let c = intent.spendingCap { understood.append("höchstens \(c.formatted(fractionDigits: 0)) ausgeben") }
        if !intent.lockCategories.isEmpty { understood.append("fix: " + intent.lockCategories.map { shortCategoryName($0) }.joined(separator: ", ")) }
        if !intent.flexibleCategories.isEmpty { understood.append("flexibel: " + intent.flexibleCategories.map { shortCategoryName($0) }.joined(separator: ", ")) }
        if let from = incomeFrom {
            understood.insert(intent.incomeLower == false ? "mehr Einkommen ab \(from.displayName)" : "weniger Einkommen ab \(from.displayName)", at: 0)
            if let n = newIncome { understood.insert("neu \(n.formatted(fractionDigits: 0)) pro Monat", at: 1) }
        }
        var p = CoachProposal(request: request, intent: intent, month: incomeFrom ?? month, target: target, plan: plan, lockChanges: lockChanges,
                              cap: intent.spendingCap, understood: understood, usedAI: usedAI, aiNote: nil,
                              isMonthlyOnly: intent.targetAmount == nil && intent.monthlyAmount != nil)
        p.incomeFrom = incomeFrom
        p.currentIncome = currentIncome
        p.newIncome = newIncome
        p.needsIncomeAmount = needsIncomeAmount
        return p
    }

    /// Alternative rechnen: späterer Termin oder kleinerer Betrag.
    func adjustCoach(deadline: YearMonth? = nil, amount: Money? = nil) {
        guard let p = coachProposal else { return }
        var intent = p.intent
        if let deadline { intent.deadline = deadline }
        if let amount { intent.targetAmount = amount; intent.monthlyAmount = nil }
        var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI, month: p.month)
        next.aiNote = nil
        coachProposal = next
    }

    /// Antwort auf die Rückfrage „Wie viel verdienst du ab …?“.
    func answerCoachIncome(_ amount: Money) {
        guard let p = coachProposal, amount.isPositive else { return }
        var intent = p.intent
        intent.incomeNew = amount
        intent.incomeDelta = nil
        coachProposal = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI)
    }

    func acceptCoach(_ p: CoachProposal) {
        var s = settings
        for (id, l) in p.lockChanges {
            let standard = BudgetFlexibility.isLocked(category(id), id: id, overrides: [:])
            if l == standard { s.budgetLockOverrides.removeValue(forKey: id) } else { s.budgetLockOverrides[id] = l }
        }
        if let cap = p.cap { s.spendingCap = cap }
        var targetName: String?
        if var t = p.target, let plan = p.plan, plan.feasible {
            t.monthlyPlan = plan.monthlyNeed
            s.savingsTargets.append(t)
            targetName = t.name
        }
        save(s, reason: "Budget-Coach: \(p.request)")
        if let plan = p.plan, plan.feasible, !plan.changes.isEmpty {
            setBudgets(Dictionary(uniqueKeysWithValues: plan.changes.map { ($0.categoryID, $0.to) }), from: p.month,
                       reason: p.newIncome != nil ? "Einkommen ab \(p.month.displayName) \(p.newIncome!.formatted()): Budget angepasst"
                                                  : "Sparziel „\(targetName ?? "Sparen")“: Budget ab \(p.month.displayName) angepasst")
        }
        coachProposal = nil
    }

    func removeSavingsTarget(_ t: SavingsTarget) {
        var s = settings
        s.savingsTargets.removeAll { $0.id == t.id }
        save(s, reason: "Sparziel „\(t.name)“ entfernt")
    }

    /// Bereits gesparten Betrag nachführen – der Monatsbetrag wird neu berechnet.
    func updateSavingsTarget(_ t: SavingsTarget, saved: Money) {
        var s = settings
        guard let i = s.savingsTargets.firstIndex(where: { $0.id == t.id }) else { return }
        let month = today.yearMonth
        var u = t
        u.saved = saved
        u.start = month
        u.monthlyPlan = u.monthlyNeed(from: month)
        s.savingsTargets[i] = u
        save(s, reason: "Sparziel „\(t.name)“: bereits gespart \(saved.formatted())")
    }

    /// Kurzer Name für Chips („Wohnung inkl. Nebenkosten“ → „Wohnung“).
    func shortCategoryName(_ id: String) -> String {
        let name = categoryName(id)
        return String(name.split(whereSeparator: { $0 == "/" || $0 == "(" }).first ?? Substring(name))
            .replacingOccurrences(of: " inkl. Nebenkosten", with: "").trimmingCharacters(in: .whitespaces)
    }

    func coachFacts(_ p: CoachProposal) -> String {
        var lines: [String] = ["Wunsch: \(p.request)"]
        if let t = p.target, let plan = p.plan {
            lines.append("Ziel: \(t.amount.formatted()) für \(t.name) bis \(t.deadline.displayName), nötig pro Monat \(plan.monthlyNeed.formatted()) während \(plan.months) Monaten.")
            lines.append("Frei pro Monat vorher \(plan.availableBefore.formatted()), nachher \(plan.availableAfter.formatted()).")
            if plan.feasible {
                lines.append(plan.changes.isEmpty ? "Keine Kürzung nötig." :
                    "Kürzungen: " + plan.changes.map { "\(categoryName($0.categoryID)) von \($0.from.formatted()) auf \($0.to.formatted())" }.joined(separator: "; "))
            } else {
                lines.append("Nicht machbar: es fehlen \(plan.shortfall.formatted()) pro Monat. Frühester Termin \(plan.earliestDeadline?.displayName ?? "–"), bis zum Wunschtermin erreichbar \(plan.reachableAmount?.formatted() ?? "–").")
            }
        }
        if let from = p.incomeFrom, let n = p.newIncome, let plan = p.plan {
            lines.append("Einkommen ab \(from.displayName): bisher \(p.currentIncome?.formatted() ?? "–"), neu \(n.formatted()) pro Monat.")
            lines.append(plan.feasible
                ? (plan.changes.isEmpty ? "Das Budget passt ohne Kürzung." : "Kürzungen ab \(from.displayName): " + plan.changes.map { "\(categoryName($0.categoryID)) von \($0.from.formatted()) auf \($0.to.formatted())" }.joined(separator: "; "))
                : "Selbst mit allen Kürzungen fehlen \(plan.shortfall.formatted()) pro Monat – Sparziele oder nicht verhandelbare Posten müssten angepasst werden.")
        }
        if let c = p.cap { lines.append("Ausgabenlimit \(c.formatted()).") }
        let fixed = p.lockChanges.filter(\.value).map { categoryName($0.key) }
        if !fixed.isEmpty { lines.append("Nicht verhandelbar: \(fixed.joined(separator: ", ")).") }
        return lines.joined(separator: "\n")
    }

    // MARK: Lernende Vorschläge

    /// Vorschläge aus den letzten (bis zu drei) abgeschlossenen Monaten seit dem Startmonat.
    func budgetAdvice(_ month: YearMonth) -> [BudgetAdvisor.Suggestion] {
        let start = settings.trackingStart ?? envelopeStart
        let months = (1...3).map { month.adding(-$0) }.filter { $0 >= start }.reversed()
        let history = months.map { monthSummary($0).expensesByCategory }
        let dismissed = Set(settings.dismissedBudgetSuggestions)
        return BudgetAdvisor.suggestions(budgets: spendingBudgets(month), history: Array(history), locked: lockedCategoryIDs)
            .filter { !dismissed.contains("\($0.categoryID)|\(month.description)") }
    }

    func applyAdvice(_ s: BudgetAdvisor.Suggestion, month: YearMonth) {
        setBudgets([s.categoryID: s.to], from: month,
                   reason: "Vorschlag übernommen: \(categoryName(s.categoryID)) \(s.from.formatted(fractionDigits: 0)) → \(s.to.formatted(fractionDigits: 0))")
    }

    func dismissAdvice(_ s: BudgetAdvisor.Suggestion, month: YearMonth) {
        var st = settings
        st.dismissedBudgetSuggestions.append("\(s.categoryID)|\(month.description)")
        save(st, reason: "Vorschlag verworfen: \(categoryName(s.categoryID))")
    }
}
