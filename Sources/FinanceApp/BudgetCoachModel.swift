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
    /// Vorgaben je Kategorie bzw. für Grundlegendes (Budget zusammenstellen).
    var pins: [String: Money] = [:]
    var basicsTotal: Money? = nil
    var notes: [String] = []
    /// Gespräch zum Vorschlag (Rückfragen, Anpassungen, Antworten des Coachs).
    var conversation: [ChatMessage] = []

    /// Plan für einen Zeitraum (Einnahmen, laufende Ausgaben, Sonderbudgets, Sparen).
    var period: PeriodPlanner.Result? = nil
    var periodFrom: YearMonth? = nil
    var periodTo: YearMonth? = nil
    /// Defizite aus dem Vormonat, die in den Plan hineinlaufen (Kategorie → Betrag).
    var carriedDeficits: [String: Money] = [:]

    var isComposition: Bool { !pins.isEmpty || basicsTotal != nil }
    var isPeriod: Bool { period != nil }

    var isIncomeChange: Bool { incomeFrom != nil || needsIncomeAmount || newIncome != nil }
    var hasSomethingToApply: Bool { target != nil || cap != nil || !lockChanges.isEmpty || !(plan?.changes.isEmpty ?? true) || period != nil }
    /// Zeitraum-Pläne lassen sich auch übernehmen, wenn die Wunschzahl realistisch nicht erreicht wird (dann mit den realistischen Beträgen).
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
        var tiers: [String: Int] = [:]
        for (id, amount) in budgets {
            floors[id] = BudgetFlexibility.floor(for: category(id), id: id, budget: amount)
            tiers[id] = SwissLivingCosts.tier(for: category(id), id: id)
        }
        return BudgetGoalPlanner.Input(income: budgetReport(month).plannedIncome, budgets: budgets, locked: locked, floors: floors,
                                       reserved: reservedForSaving(month, excluding: excluding), month: month, tiers: tiers)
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
        // Die KI ergänzt nur, wenn die Regeln nichts Verwertbares gefunden haben – sonst verfälschte sie klare Angaben
        if !intent.isActionable, LocalAI.shared.availability.isAvailable,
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
        if intent.isPeriodPlan { return makePeriodProposal(request: request, intent: intent, usedAI: usedAI) }
        let month = month ?? today.yearMonth
        var lockChanges: [String: Bool] = [:]
        for id in intent.lockCategories where !budgetLocked(id) { lockChanges[id] = true }
        for id in intent.flexibleCategories where budgetLocked(id) { lockChanges[id] = false }
        var locked = lockedCategoryIDs
        for (id, l) in lockChanges { if l { locked.insert(id) } else { locked.remove(id) } }
        let target = intent.savingsTarget(today: month)

        // Einkommen: ändert es sich ab einem Monat, oder nennt der Benutzer einfach sein Einkommen („ich verdiene 5'000“)?
        var incomeFrom: YearMonth?, currentIncome: Money?, newIncome: Money?, needsIncomeAmount = false
        if intent.incomeChangeMentioned {
            let isChange = intent.incomeLower != nil || intent.incomeDelta != nil || intent.incomeFrom != nil
            let from = max(intent.incomeFrom ?? (isChange ? month.adding(1) : month), month)
            incomeFrom = from
            currentIncome = budgetReport(from).plannedIncome
            newIncome = intent.incomeNew ?? intent.incomeDelta.map { (currentIncome ?? .zero(base)) + $0 }
            if newIncome == nil && target == nil && intent.categoryAmounts.isEmpty && intent.basicsTotal == nil { needsIncomeAmount = true }
            if newIncome == nil { incomeFrom = needsIncomeAmount ? from : nil }
        }
        let planMonth = incomeFrom ?? month
        var input = plannerInput(planMonth, locked: locked)
        if let newIncome { input.income = newIncome }
        let essentials = Set(input.budgets.keys.filter { id in
            !locked.contains(id) && (BudgetFlexibility.essentialCategories.contains(id) || category(id).map { BudgetFlexibility.essentialGroups.contains($0.group) } ?? false)
        })
        var plan: BudgetGoalPlanner.Plan?
        var notes: [String] = []
        if target != nil || newIncome != nil || !intent.categoryAmounts.isEmpty || intent.basicsTotal != nil {
            let r = BudgetComposer.plan(target: target, input: input, pins: intent.categoryAmounts, basicsTotal: intent.basicsTotal, essentials: essentials)
            plan = r.plan
            notes = r.notes
            for (id, amount) in intent.categoryAmounts {
                if let note = SwissLivingCosts.realismNote(id: id, amount: amount, name: categoryName(id)) { notes.append(note) }
            }
        }

        var understood: [String] = describe(intent, target: target)
        let incomeIsChange = intent.incomeLower != nil || intent.incomeDelta != nil || intent.incomeFrom != nil
        if let from = incomeFrom, incomeIsChange, newIncome != nil || needsIncomeAmount {
            understood.removeAll { $0.hasPrefix("Einkommen ") }
            understood.insert(intent.incomeLower == false ? "mehr Einkommen ab \(from.displayName)" : "weniger Einkommen ab \(from.displayName)", at: 0)
            if let n = newIncome { understood.insert("neu \(n.formatted(fractionDigits: 0)) pro Monat", at: 1) }
        }
        var p = CoachProposal(request: request, intent: intent, month: planMonth, target: target, plan: plan, lockChanges: lockChanges,
                              cap: intent.spendingCap, understood: understood, usedAI: usedAI, aiNote: nil,
                              isMonthlyOnly: intent.targetAmount == nil && intent.monthlyAmount != nil)
        p.incomeFrom = (newIncome != nil || needsIncomeAmount) ? incomeFrom : nil
        p.currentIncome = currentIncome
        p.newIncome = newIncome
        p.needsIncomeAmount = needsIncomeAmount
        p.pins = intent.categoryAmounts
        p.basicsTotal = intent.basicsTotal
        p.notes = notes
        return p
    }

    /// Zeitraum-Plan („Januar bis Mai 3'300 Einnahmen, nur 1'300 ausgeben, Sonderbudgets …, Rest sparen“).
    func makePeriodProposal(request: String, intent: BudgetIntent, usedAI: Bool) -> CoachProposal {
        let from = max(intent.periodFrom ?? today.yearMonth, today.yearMonth)
        let to = max(intent.periodTo ?? from, from)
        var lockChanges: [String: Bool] = [:]
        for id in intent.lockCategories where !budgetLocked(id) { lockChanges[id] = true }
        for id in intent.flexibleCategories where budgetLocked(id) { lockChanges[id] = false }
        var locked = lockedCategoryIDs
        for (id, l) in lockChanges { if l { locked.insert(id) } else { locked.remove(id) } }
        let input = PeriodPlanner.Input(from: from, to: to, income: intent.incomeNew ?? budgetReport(from).plannedIncome,
                                        spendingCap: intent.spendingCap, specials: intent.specials,
                                        statedSavings: intent.monthlyAmount, statedMonths: intent.statedMonths,
                                        budgets: spendingBudgets(from), locked: locked, reserved: reservedForSaving(from))
        var withPins = input
        withPins.pins = intent.categoryAmounts
        let realism = plannerInput(from, locked: locked)
        withPins.floors = realism.floors
        withPins.tiers = realism.tiers
        withPins.names = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let result = PeriodPlanner.plan(withPins)
        var understood = ["\(from.displayName) – \(to.displayName)"]
        if let n = intent.incomeNew { understood.append("Einnahmen \(n.formatted(fractionDigits: 0)) pro Monat") }
        if let c = intent.spendingCap { understood.append("laufend höchstens \(c.formatted(fractionDigits: 0))") }
        for sp in intent.specials { understood.append("\(sp.name) \(sp.amount.formatted(fractionDigits: 0))") }
        for id in intent.categoryAmounts.keys.sorted() { understood.append("\(shortCategoryName(id)) \(intent.categoryAmounts[id]!.formatted(fractionDigits: 0)) pro Monat") }
        if let m = intent.monthlyAmount { understood.append("sparen \(m.formatted(fractionDigits: 0)) pro Monat") }
        if !intent.lockCategories.isEmpty { understood.append("fix: " + intent.lockCategories.map { shortCategoryName($0) }.joined(separator: ", ")) }
        switch intent.specialLeftover {
        case .release: understood.append("Rest Ende \(to.displayName) zurück ins Budget")
        case .keep: understood.append("Rest Ende \(to.displayName) behalten")
        default: break
        }
        var p = CoachProposal(request: request, intent: intent, month: from, target: nil, plan: nil, lockChanges: lockChanges,
                              cap: nil, understood: understood, usedAI: usedAI, aiNote: nil, isMonthlyOnly: false)
        p.period = result
        p.periodFrom = from
        p.periodTo = to
        p.carriedDeficits = carriedDeficits(into: from, categories: Set(result.periodBudgets.keys))
        if intent.freshStart { p.understood.append("sauberer Start") }
        p.newIncome = intent.incomeNew
        p.currentIncome = budgetReport(from).plannedIncome
        return p
    }

    /// Sauberer Start ein-/ausschalten (Defizite aus dem Vormonat beim Übernehmen aus der Reserve decken).
    func setCoachFreshStart(_ on: Bool) {
        guard let p = coachProposal else { return }
        var intent = p.intent
        intent.freshStart = on
        var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI)
        next.conversation = p.conversation
        coachProposal = next
    }

    /// Zeitraum ändern (z. B. „4 Monate“ statt Januar bis Mai) und neu rechnen.
    func adjustCoachPeriod(months: Int) {
        guard let p = coachProposal, let from = p.periodFrom, months > 0 else { return }
        var intent = p.intent
        intent.periodFrom = from
        intent.periodTo = from.adding(months - 1)
        intent.statedMonths = nil
        var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI)
        next.conversation = p.conversation
        next.conversation.append(ChatMessage(fromUser: false, text: "Gerechnet mit \(months) Monaten (\(from.displayName) bis \(from.adding(months - 1).displayName)): "
                                             + "Sparen \(next.period?.savingsPerMonth.formatted(fractionDigits: 0) ?? "–") pro Monat."))
        coachProposal = next
    }

    /// Budget nur für einen Zeitraum setzen; danach gilt wieder das bisherige Budget.
    /// - Returns: neu angelegte Zeilen und der Stand der veränderten Zeilen vorher (für „Plan aufheben“).
    @discardableResult
    func setBudgets(_ amounts: [String: Money], from: YearMonth, to: YearMonth, reason: String) -> (created: [UUID], originals: [BudgetLine]) {
        var changes: [BudgetLine] = []
        var created: [UUID] = []
        var originals: [BudgetLine] = []
        var removals: [BudgetLine] = []
        var order = (budgetLines.map(\.sortOrder).max() ?? 0) + 1
        for id in amounts.keys.sorted() {
            guard let amount = amounts[id] else { continue }
            let own = budgetLines.filter { $0.categoryID == id }
            // Zeilen, die erst im Zeitraum beginnen, würden den Plan überdecken: ganz drin → entfällt, sonst danach weiter
            for l in own where l.validFrom > from && l.validFrom <= to {
                originals.append(l)
                if let end = l.validTo, end <= to { removals.append(l) } else { var t = l; t.validFrom = to.next; changes.append(t) }
            }
            // Gleicher Beginn wie der Zeitraum: offene Zeile teilen, begrenzte (früherer Plan) überschreiben
            if let same = own.first(where: { $0.validFrom == from }) {
                originals.append(same)
                if same.validTo == nil {
                    var rest = same
                    rest.validFrom = to.next
                    changes.append(rest)
                    let line = BudgetLine(categoryID: id, monthlyAmount: amount, validFrom: from, validTo: to, sortOrder: same.sortOrder)
                    changes.append(line)
                    created.append(line.id)
                } else {
                    var l = same
                    l.monthlyAmount = amount
                    l.validTo = to
                    changes.append(l)
                }
                continue
            }
            let sortOrder: Int
            if let existing = own.first?.sortOrder { sortOrder = existing } else { sortOrder = order; order += 1 }
            let line = BudgetLine(categoryID: id, monthlyAmount: amount, validFrom: from, validTo: to, sortOrder: sortOrder)
            changes.append(line)
            created.append(line.id)
        }
        for l in removals { delete(l, reason: reason) }
        if !changes.isEmpty { saveAll(changes, reason: reason) }
        return (created, originals)
    }

    /// Plan aufheben: angelegte Zeilen löschen, vorherige Zeilen wiederherstellen, Einnahmen und Ansparen zurücksetzen.
    func removePeriodPlan(_ plan: SpecialBudgetPlan, reason: String? = nil) {
        let why = reason ?? "Plan \(plan.from.displayName) – \(plan.to.displayName) aufgehoben"
        if plan.createdLineIDs.isEmpty && plan.originalLines.isEmpty {
            // Plan aus 0.56/0.57 (ohne Protokoll): Zeilen genau im Zeitraum sind seine; geteilte Zeilen wieder zusammenführen
            let own = budgetLines.filter { $0.validFrom == plan.from && $0.validTo == plan.to }
            for line in own {
                delete(line, reason: why)
                let others = budgetLines.filter { $0.categoryID == line.categoryID }
                if !others.contains(where: { $0.validFrom == plan.from }),
                   var rest = others.first(where: { $0.validFrom == plan.to.next && $0.validTo == nil }) {
                    rest.validFrom = plan.from
                    save(rest, reason: why)
                }
            }
        }
        for line in budgetLines where plan.createdLineIDs.contains(line.id) { delete(line, reason: why) }
        if !plan.originalLines.isEmpty { saveAll(plan.originalLines, reason: why) }
        var s = settings
        s.incomePeriods.removeAll { $0.from == plan.from && $0.to == plan.to }
        for id in plan.enabledAccumulate {
            if s.envelopeAccumulateFrom[id] == plan.from { s.envelopeAccumulateFrom.removeValue(forKey: id) }
            if s.envelopeAccumulateOff[id] == plan.to.next { s.envelopeAccumulateOff.removeValue(forKey: id) }
        }
        s.specialPlans.removeAll { $0.id == plan.id }
        save(s, reason: why)
    }

    /// Defizite aus dem Vormonat, die in den Plan hineinlaufen würden (Kategorie → Betrag, positiv).
    func carriedDeficits(into month: YearMonth, categories ids: Set<String>) -> [String: Money] {
        var out: [String: Money] = [:]
        for line in envelope(month).lines where ids.contains(line.categoryID) && line.carryIn.isNegative {
            out[line.categoryID] = line.carryIn.magnitude
        }
        return out
    }

    func acceptPeriodProposal(_ p: CoachProposal) {
        guard let from = p.periodFrom, let to = p.periodTo else { return }
        // Ein früherer Plan im selben Zeitraum wird ersetzt (z. B. erst Januar–Mai, dann Januar–April)
        for old in settings.specialPlans where !old.resolved && old.overlaps(from, to) {
            removePeriodPlan(old, reason: "Plan \(old.from.displayName) – \(old.to.displayName) ersetzt durch \(from.displayName) – \(to.displayName)")
        }
        // Mit dem Budget ohne alten Plan neu rechnen
        let fresh = makePeriodProposal(request: p.request, intent: p.intent, usedAI: p.usedAI)
        guard let r = fresh.period else { return }
        var s = settings
        for (id, l) in fresh.lockChanges {
            let standard = BudgetFlexibility.isLocked(category(id), id: id, overrides: [:])
            if l == standard { s.budgetLockOverrides.removeValue(forKey: id) } else { s.budgetLockOverrides[id] = l }
        }
        if let income = fresh.newIncome {
            s.incomePeriods.removeAll { $0.from == from && $0.to == to }
            s.incomePeriods.append(IncomePeriod(from: from, to: to, monthlyAmount: income, note: p.request))
        }
        // Sonderbudgets ansparen lassen: Geld vom Januar ist im April noch da
        var enabled: [String] = []
        for id in Set(p.intent.specials.map { $0.categoryID ?? "sonstiges" }) where !s.accumulates(id, in: from) {
            s.envelopeAccumulateOff.removeValue(forKey: id)
            s.envelopeAccumulateFrom[id] = from
            // Nach dem Zeitraum wieder wie vorher (der Rest des letzten Monats wird im Abschluss entschieden)
            s.envelopeAccumulateOff[id] = to.next
            enabled.append(id)
        }
        save(s, reason: "Budget-Coach: Plan \(from.displayName) – \(to.displayName)")
        let current = spendingBudgets(from)
        let changed = r.periodBudgets.filter { current[$0.key] != $0.value }
        let lines = setBudgets(changed, from: from, to: to,
                               reason: "Plan \(from.displayName) – \(to.displayName): laufend \(r.regularAfter.formatted(fractionDigits: 0)), Sonderbudgets \(r.specialsPerMonth.formatted(fractionDigits: 0)), sparen \(r.savingsPerMonth.formatted(fractionDigits: 0)) pro Monat")
        // Sauberer Start: Defizite aus dem Vormonat in den Plan-Kategorien aus der Reserve decken
        var cleared: [String] = []
        if p.intent.freshStart {
            for (id, amount) in carriedDeficits(into: from, categories: Set(r.periodBudgets.keys)) {
                allocate(BudgetAllocation(month: from, categoryID: id, amount: amount, source: .reserve,
                                          note: "Sauberer Start Plan \(from.displayName) – \(to.displayName)"))
                cleared.append("\(shortCategoryName(id)) \(amount.formatted(fractionDigits: 0))")
            }
        }
        var s2 = settings
        s2.specialPlans.append(SpecialBudgetPlan(from: from, to: to, specials: p.intent.specials, leftover: p.intent.specialLeftover ?? .ask,
                                                 enabledAccumulate: enabled.sorted(), createdLineIDs: lines.created,
                                                 originalLines: lines.originals, income: fresh.newIncome, request: p.request))
        save(s2, reason: "Plan \(from.displayName) – \(to.displayName) gespeichert")
        coachProposal = nil
        // Zeigen, was übernommen wurde – direkt im ersten Monat des Plans
        var notice = "Übernommen: \(from.displayName) – \(to.displayName)"
        if let income = fresh.newIncome { notice += " · Einnahmen \(income.formatted(fractionDigits: 0))" }
        notice += " · laufend \(r.regularAfter.formatted(fractionDigits: 0)) · Sonderbudgets \(r.specialsPerMonth.formatted(fractionDigits: 0)) · sparen \(r.savingsPerMonth.formatted(fractionDigits: 0)) pro Monat."
        notice += " \(changed.count) Budgetposten gelten nur in diesem Zeitraum, danach wieder wie bisher."
        if !cleared.isEmpty { notice += " Defizite aus \(from.previous.displayName) gedeckt: " + cleared.joined(separator: ", ") + "." }
        coachNotice = notice
        budgetMonthRequest = from
        dockHidden = false
        dockPanel = nil
        if selection != .budget { selection = .budget }
    }

    /// Was der Coach aus einem Satz verstanden hat – als kurze Stichworte.
    func describe(_ intent: BudgetIntent, target: SavingsTarget? = nil) -> [String] {
        var understood: [String] = []
        if let a = intent.targetAmount { understood.append("Ziel \(a.formatted(fractionDigits: 0))") }
        if let m = intent.monthlyAmount { understood.append("\(m.formatted(fractionDigits: 0)) pro Monat sparen") }
        if let d = target?.deadline ?? intent.deadline { understood.append("bis \(d.displayName)") }
        if let n = intent.goalName, target != nil { understood.append("für „\(n)“") }
        if let s = intent.alreadySaved { understood.append("schon \(s.formatted(fractionDigits: 0)) gespart") }
        if let c = intent.spendingCap { understood.append("höchstens \(c.formatted(fractionDigits: 0)) ausgeben") }
        if let b = intent.basicsTotal { understood.append("Grundlegendes \(b.formatted(fractionDigits: 0))") }
        if let a = intent.periodFrom, let b = intent.periodTo { understood.append("\(a.displayName) – \(b.displayName)") }
        for sp in intent.specials { understood.append("\(sp.name) \(sp.amount.formatted(fractionDigits: 0))") }
        for id in intent.categoryAmounts.keys.sorted() { understood.append("\(shortCategoryName(id)) \(intent.categoryAmounts[id]!.formatted(fractionDigits: 0))") }
        if !intent.lockCategories.isEmpty { understood.append("fix: " + intent.lockCategories.map { shortCategoryName($0) }.joined(separator: ", ")) }
        if !intent.flexibleCategories.isEmpty { understood.append("flexibel: " + intent.flexibleCategories.map { shortCategoryName($0) }.joined(separator: ", ")) }
        if intent.incomeChangeMentioned, let n = intent.incomeNew { understood.append("Einkommen \(n.formatted(fractionDigits: 0))") }
        else if intent.incomeChangeMentioned, let d = intent.incomeDelta { understood.append("Einkommen \(d.formatted(signed: true, fractionDigits: 0))") }
        return understood
    }

    /// Antwort auf einen offenen Vorschlag: Anpassung („Ausgang lieber 200“) oder Frage („warum weniger Kleider?“).
    func replyToCoach(_ text: String) async {
        guard var p = coachProposal else { await askCoach(text); return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dockHidden = false
        dockPanel = nil
        p.conversation.append(ChatMessage(fromUser: true, text: trimmed))
        coachProposal = p
        coachBusy = true
        defer { coachBusy = false }
        let month = today.yearMonth
        // Bei einem Zeitraum-Plan sind Beträge mit Namen Sonderbudgets („London 800“, „Auto 600“)
        var followUp = BudgetIntentParser.parse(p.isPeriod ? "Sonderbudget: " + trimmed : trimmed, categories: categories, today: month, currency: base)
        if p.isPeriod {
            // Im Zeitraum-Plan gibt es kein Sparziel mit Termin: „Ende April“ ist das Ende des Zeitraums, kein neues Ziel
            followUp.deadline = nil
            followUp.targetAmount = nil
            followUp.goalName = nil
            followUp.alreadySaved = nil
        }
        let isQuestion = BudgetIntentParser.looksLikeQuestion(trimmed) && !followUp.isActionable
        // „Übernehmen“, „ja so machen“: direkt umsetzen
        if BudgetIntentParser.isAcceptance(trimmed) && !followUp.isActionable {
            guard let current = coachProposal, current.id == p.id else { return }
            if current.canApply {
                acceptCoach(current)
                chat.append(ChatMessage(fromUser: true, text: trimmed))
                chat.append(ChatMessage(fromUser: false, text: coachNotice ?? "Übernommen."))
            } else {
                var c = current
                c.conversation.append(ChatMessage(fromUser: false, text: "So kann ich es noch nicht übernehmen: Die Rechnung geht nicht auf (siehe Hinweise oben). Passe einen Betrag an – z. B. „nur 800 sparen“ oder einen späteren Termin."))
                coachProposal = c
            }
            return
        }
        // Zustimmung („perfekt“, „passt“): nichts ändern
        if !followUp.isActionable && BudgetIntentParser.isAcknowledgement(trimmed) {
            guard var current = coachProposal, current.id == p.id else { return }
            current.conversation.append(ChatMessage(fromUser: false, text: current.canApply
                ? "Freut mich! Sag „übernehmen“ oder klick auf „Übernehmen“ – dann setze ich den Plan so um."
                : "Gern – damit ich übernehmen kann, muss die Rechnung noch aufgehen (siehe Hinweise oben)."))
            coachProposal = current
            return
        }
        // Die KI ändert im Gespräch nie Zahlen: Anpassungen nur aus dem, was die Regeln sicher verstanden haben.
        if !isQuestion && followUp.isActionable {
            let intent = p.intent.updated(with: followUp)
            var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI)
            next.conversation = p.conversation
            if followUp.specialLeftover != nil && describe(followUp).isEmpty {
                next.conversation.append(ChatMessage(fromUser: false, text: leftoverSentence(intent.specialLeftover, until: next.periodTo)))
            } else {
                var text = coachSummary(old: p, new: next, change: describe(followUp))
                if followUp.specialLeftover != nil { text += " " + leftoverSentence(intent.specialLeftover, until: next.periodTo) }
                next.conversation.append(ChatMessage(fromUser: false, text: text))
            }
            coachProposal = next
            return
        }
        // Frage zum Vorschlag oder nicht verstanden
        var reply: String
        if LocalAI.shared.availability.isAvailable {
            let facts = coachFacts(p) + "\nBisheriges Gespräch:\n" + p.conversation.suffix(6).map { ($0.fromUser ? "Benutzer: " : "Coach: ") + $0.text }.joined(separator: "\n")
            reply = await LocalAI.shared.answerAboutProposal(trimmed, facts: facts) ?? ""
            if reply.isEmpty { reply = "Das konnte ich gerade nicht beantworten." }
            if !isQuestion { reply += "\n\nWenn du etwas ändern willst, nenne einen Betrag – z. B. „Ausgang 200“, „nur 800 sparen“ oder „bis August“." }
        } else {
            reply = isQuestion
                ? "Für Fragen braucht es die lokale KI (Einstellungen › KI). Anpassen kannst du den Vorschlag auch so – z. B. „Ausgang 200“, „nur 800 sparen“, „bis August“ oder „Miete ist fix“."
                : "Das habe ich nicht verstanden. Sag mir, was sich ändern soll – z. B. „Ausgang 200“, „Restaurants lieber 150“, „nur 800 sparen“, „bis August“ oder „Kleider sind flexibel“."
        }
        guard var current = coachProposal, current.id == p.id else { return }
        current.conversation.append(ChatMessage(fromUser: false, text: reply))
        coachProposal = current
    }

    /// Ende eines Sonderbudget-Zeitraums: Rest zurück ins allgemeine Budget oder im Folgemonat verfügbar lassen.
    @discardableResult
    func resolveSpecialPlan(_ plan: SpecialBudgetPlan, month: YearMonth, policy: SpecialLeftoverPolicy) -> [String] {
        var done: [String] = []
        let env = envelope(month)
        for (id, planned) in plan.totalsByCategory {
            guard let line = env.line(id), line.rest.isPositive, line.accumulates else { continue }
            // Höchstens den geplanten Sonderbetrag zurückgeben – eigenes Angespartes bleibt
            let amount = min(line.rest, planned)
            if policy == .release {
                allocate(BudgetAllocation(month: month.next, categoryID: id, amount: -amount, source: .surplus(month),
                                          note: "Sonderbudget beendet: Rest zurück ins allgemeine Budget"))
                done.append("\(categoryName(id)): Rest \(amount.formatted()) aus dem Sonderbudget zurück ins allgemeine Budget")
            } else {
                done.append("\(categoryName(id)): Rest \(line.rest.formatted()) bleibt im \(month.next.displayName) verfügbar")
            }
        }
        var s = settings
        if let i = s.specialPlans.firstIndex(where: { $0.id == plan.id }) { s.specialPlans[i].resolved = true }
        save(s, reason: "Sonderbudgets \(plan.from.displayName) – \(plan.to.displayName) abgeschlossen")
        if done.isEmpty { done.append("Sonderbudgets \(plan.title): nichts übrig") }
        return done
    }

    func leftoverSentence(_ policy: SpecialLeftoverPolicy?, until: YearMonth?) -> String {
        let end = until?.displayName ?? "Ende des Zeitraums"
        switch policy ?? .ask {
        case .release: return "Notiert: Was Ende \(end) in den Sonderbudgets übrig ist, geht zurück ins allgemeine Budget. Im Monatsabschluss \(end) zeige ich dir die Beträge und du bestätigst."
        case .keep: return "Notiert: Was Ende \(end) in den Sonderbudgets übrig ist, bleibt im Folgemonat noch verfügbar. Im Monatsabschluss \(end) zeige ich dir die Beträge."
        case .ask: return "Im Monatsabschluss \(end) frage ich dich, was mit dem Rest der Sonderbudgets passiert."
        }
    }

    /// Kurze Rückmeldung des Coachs nach einer Anpassung – mit den Zahlen aus der Berechnung.
    func coachSummary(old: CoachProposal, new: CoachProposal, change: [String]) -> String {
        var parts: [String] = ["Angepasst: " + change.joined(separator: ", ") + "."]
        if let r = new.period {
            parts.append("Pro Monat: laufend \(r.regularAfter.formatted(fractionDigits: 0)), Sonderbudgets \(r.specialsPerMonth.formatted(fractionDigits: 0)), sparen \(r.savingsPerMonth.formatted(fractionDigits: 0)).")
            parts += r.notes
            return parts.joined(separator: " ")
        }
        if let plan = new.plan {
            if !plan.feasible {
                parts.append("So geht es nicht ganz auf – es fehlen \(plan.shortfall.formatted(fractionDigits: 0)) pro Monat.")
            } else if new.target != nil {
                parts.append("Du sparst \(plan.monthlyNeed.formatted(fractionDigits: 0)) pro Monat, danach bleiben \(plan.surplus.formatted(fractionDigits: 0)) frei.")
            } else {
                parts.append("Danach bleiben \(plan.availableAfter.formatted(fractionDigits: 0)) pro Monat frei.")
            }
            let cuts = plan.changes.filter { !new.pins.keys.contains($0.categoryID) && $0.delta.isNegative }
            if !cuts.isEmpty {
                parts.append("Dafür kleiner: " + cuts.prefix(4).map { "\(shortCategoryName($0.categoryID)) \($0.to.formatted(fractionDigits: 0))" }.joined(separator: ", ") + ".")
            }
        }
        parts += new.notes
        return parts.joined(separator: " ")
    }

    /// Alternative rechnen: späterer Termin oder kleinerer Betrag.
    func adjustCoach(deadline: YearMonth? = nil, amount: Money? = nil) {
        guard let p = coachProposal else { return }
        var intent = p.intent
        if let deadline { intent.deadline = deadline }
        if let amount { intent.targetAmount = amount; intent.monthlyAmount = nil }
        var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI, month: p.month)
        next.aiNote = nil
        next.conversation = p.conversation
        coachProposal = next
    }

    /// Antwort auf die Rückfrage „Wie viel verdienst du ab …?“.
    func answerCoachIncome(_ amount: Money) {
        guard let p = coachProposal, amount.isPositive else { return }
        var intent = p.intent
        intent.incomeNew = amount
        intent.incomeDelta = nil
        var next = makeCoachProposal(request: p.request, intent: intent, usedAI: p.usedAI)
        next.conversation = p.conversation
        coachProposal = next
    }

    func acceptCoach(_ p: CoachProposal) {
        if p.isPeriod { acceptPeriodProposal(p); return }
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
        if p.isComposition, p.target == nil, p.newIncome == nil, let plan = p.plan {
            lines.append("Vorgaben: " + p.pins.keys.sorted().map { "\(categoryName($0)) \(p.pins[$0]!.formatted())" }.joined(separator: ", ")
                         + (p.basicsTotal.map { ", Grundlegendes \($0.formatted())" } ?? ""))
            lines.append("Änderungen: " + plan.changes.map { "\(categoryName($0.categoryID)) von \($0.from.formatted()) auf \($0.to.formatted())" }.joined(separator: "; "))
            lines.append(plan.feasible ? "Danach frei pro Monat \(plan.availableAfter.formatted())." : "Es fehlen \(plan.shortfall.formatted()) pro Monat.")
        }
        if let r = p.period, let from = p.periodFrom, let to = p.periodTo {
            lines.append("Zeitraum \(from.displayName) bis \(to.displayName) (\(r.months) Monate).")
            lines.append("Pro Monat: Einnahmen \(r.income.formatted()), laufende Ausgaben \(r.regularAfter.formatted()) (davon fix \(r.fixedTotal.formatted())), Sonderbudgets \(r.specialsPerMonth.formatted()), bleibt zum Sparen \(r.savingsPerMonth.formatted()) – im ganzen Zeitraum \(r.savingsTotal.formatted()).")
            lines.append("Sonderbudgets gesamt \(r.specialsTotal.formatted()): " + p.intent.specials.map { "\($0.name) \($0.amount.formatted())" }.joined(separator: ", ") + ".")
            lines += r.notes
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
