import SwiftUI
import FinanceCore

/// Der Vorschlag: verstanden, gerechnet, vorher → nachher. Annehmen oder verwerfen.
struct CoachProposalCard: View {
    @Environment(AppModel.self) private var model
    let proposal: CoachProposal
    /// Im Coach-Bereich eingebettet (ohne eigenen Rahmen).
    var embedded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label("Vorschlag", systemImage: "wand.and.stars").font(.headline).foregroundStyle(Theme.brand)
                Spacer()
                Text("„\(proposal.request)“").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 380, alignment: .trailing)
            }
            if proposal.understood.isEmpty {
                Text("Das habe ich nicht verstanden. Nenne einen Betrag, einen Termin oder was fix ist – zum Beispiel „Bis Juni 3'000 sparen, Miete ist fix“.")
                    .foregroundStyle(.secondary)
            } else {
                WrapLayout(spacing: 6, lineSpacing: 6) {
                    Text("Verstanden:").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.vertical, 3)
                    ForEach(proposal.understood, id: \.self) { item in
                        Text(item).font(.caption.weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.subtle, in: Capsule())
                    }
                    if proposal.usedAI {
                        Label("KI", systemImage: "sparkles").font(.caption2.weight(.semibold)).foregroundStyle(Theme.gold).padding(.vertical, 3)
                    }
                }
            }
            if let r = proposal.period {
                periodBlock(r)
            } else if proposal.needsIncomeAmount {
                incomeBlock
            } else if let t = proposal.target, let plan = proposal.plan {
                if let n = proposal.newIncome {
                    infoRow("banknote", "Gerechnet mit Einkommen \(n.formatted(fractionDigits: 0)) pro Monat",
                            proposal.currentIncome.map { "Bisher im Budget: \($0.formatted(fractionDigits: 0))" } ?? "", tint: Theme.brand)
                }
                goalBlock(t, plan)
            } else if proposal.isComposition, let plan = proposal.plan {
                if let n = proposal.newIncome {
                    infoRow("banknote", "Gerechnet mit Einkommen \(n.formatted(fractionDigits: 0)) pro Monat",
                            proposal.currentIncome.map { "Bisher im Budget: \($0.formatted(fractionDigits: 0))" } ?? "", tint: Theme.brand)
                }
                compositionBlock(plan)
            } else if proposal.isIncomeChange {
                incomeBlock
            }
            ForEach(proposal.notes, id: \.self) { note in
                infoRow("info.circle.fill", note, "", tint: Theme.warning)
            }
            if let cap = proposal.cap {
                infoRow("gauge.with.dots.needle.67percent", "Ausgabenlimit \(cap.formatted(fractionDigits: 0)) pro Monat",
                        "Neue oder höhere Posten kürzen danach die flexiblen Posten anteilig.")
            }
            if !proposal.lockChanges.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(proposal.lockChanges.keys.sorted(), id: \.self) { id in
                        let locked = proposal.lockChanges[id] ?? false
                        HStack(spacing: 8) {
                            Image(systemName: locked ? "lock.fill" : "lock.open.fill").foregroundStyle(locked ? Theme.gold : Theme.brand).frame(width: 18)
                            Text(model.categoryName(id)).font(.callout)
                            Text(locked ? "wird nicht verhandelbar" : "wird flexibel").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let note = proposal.aiNote {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.gold)
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(Theme.gold.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !proposal.conversation.isEmpty { conversationView }
            if model.coachBusy {
                Label("Rechne …", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
            }
            Text(embedded ? "Antworte unten, um den Vorschlag anzupassen – z. B. „Ausgang 200“, „nur 800 sparen“, „bis August“ – oder frag nach („Warum weniger Kleider?“)."
                          : "Antworte in der Leiste unten – z. B. „Ausgang 200“, „nur 800 sparen“, „bis August“ – oder frag nach.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Verwerfen") { withAnimation { model.coachProposal = nil } }
                Spacer()
                if proposal.target != nil, let plan = proposal.plan, !plan.feasible {
                    if let earliest = plan.earliestDeadline {
                        Button("Termin \(earliest.displayName)") { model.adjustCoach(deadline: earliest) }
                    }
                    if let reachable = plan.reachableAmount, reachable.isPositive {
                        Button("Ziel \(BudgetGoalPlanner.ceilFranc(reachable).formatted(fractionDigits: 0))") {
                            model.adjustCoach(amount: Money(minorUnits: (reachable.minorUnits / 10000) * 10000, currency: reachable.currency))
                        }
                    }
                }
                if proposal.hasSomethingToApply {
                    Button { withAnimation { model.acceptCoach(proposal) } } label: {
                        Label(proposal.isPeriod && !(proposal.period?.feasible ?? true) ? "Trotzdem übernehmen" : "Übernehmen",
                              systemImage: "checkmark").padding(.horizontal, 6)
                    }
                    .help(proposal.isPeriod && !(proposal.period?.feasible ?? true)
                          ? "Setzt die realistischen Beträge (siehe Hinweise) – der Wunschbetrag wird nicht ganz erreicht" : "Budget so umsetzen")
                    .buttonStyle(.borderedProminent)
                    .disabled(!proposal.canApply)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(embedded ? 14 : 18)
        .background(embedded ? Theme.subtle.opacity(0.5) : Theme.card, in: RoundedRectangle(cornerRadius: embedded ? 12 : 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: embedded ? 12 : 16, style: .continuous).strokeBorder(Theme.brand.opacity(embedded ? 0.25 : 0.5)))
    }

    /// Zeitraum-Plan: Rechnung pro Monat, Sonderbudgets mit Kategorie, angepasste laufende Posten, Widersprüche.
    @ViewBuilder private func periodBlock(_ r: PeriodPlanner.Result) -> some View {
        let from = proposal.periodFrom?.displayName ?? ""
        let to = proposal.periodTo?.displayName ?? ""
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                stat("Zeitraum", "\(r.months) Monat\(r.months == 1 ? "" : "e")", .primary)
                stat("Sparen pro Monat", r.savingsPerMonth.formatted(fractionDigits: 0), r.savingsPerMonth.isNegative ? Theme.negative : Theme.positive)
                stat("Gespart bis \(to)", r.savingsTotal.formatted(fractionDigits: 0), r.savingsTotal.isNegative ? Theme.negative : Theme.brand)
            }
            Text("\(from) bis \(to), pro Monat:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                GridRow {
                    Text("Einnahmen")
                    Text(r.income.formatted(fractionDigits: 0)).monospacedDigit().gridColumnAlignment(.trailing)
                    Text(proposal.newIncome != nil && proposal.currentIncome != nil && proposal.currentIncome != r.income
                         ? "statt \(proposal.currentIncome!.formatted(fractionDigits: 0)) – gilt nur im Zeitraum" : "")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GridRow {
                    Text("− laufende Ausgaben")
                    Text(r.regularAfter.formatted(fractionDigits: 0)).monospacedDigit()
                    Text("davon fix \(r.fixedTotal.formatted(fractionDigits: 0))" + (r.regularAfter != r.regularBefore ? " · bisher \(r.regularBefore.formatted(fractionDigits: 0))" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                GridRow {
                    Text("− Sonderbudgets")
                    Text(r.specialsPerMonth.formatted(fractionDigits: 0)).monospacedDigit()
                    Text("\(r.specialsTotal.formatted(fractionDigits: 0)) verteilt auf \(r.months) Monate").font(.caption).foregroundStyle(.secondary)
                }
                Divider().gridCellColumns(3)
                GridRow {
                    Text("= bleibt zum Sparen").fontWeight(.semibold)
                    Text(r.savingsPerMonth.formatted(fractionDigits: 0)).monospacedDigit().fontWeight(.semibold)
                        .foregroundStyle(r.savingsPerMonth.isNegative ? Theme.negative : Theme.positive)
                    Text("")
                }
            }
            .font(.callout)
            .padding(12)
            .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if !proposal.intent.specials.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sonderbudgets").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(proposal.intent.specials.enumerated()), id: \.offset) { _, sp in
                        HStack(spacing: 8) {
                            CategoryAvatar(category: model.category(sp.categoryID), size: 20)
                            Text(sp.name).font(.callout)
                            Text("→ \(model.categoryName(sp.categoryID ?? "sonstiges"))").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(sp.amount.formatted(fractionDigits: 0)).monospacedDigit().font(.callout)
                        }
                    }
                }
            }
            if !r.regularChanges.isEmpty {
                DisclosureGroup("Laufende Posten \(from) – \(to) (\(r.regularChanges.count) kleiner)") {
                    VStack(spacing: 6) { ForEach(r.regularChanges, id: \.categoryID) { changeRow($0) } }.padding(.top, 6)
                }
                .font(.callout)
            }
            ForEach(r.notes, id: \.self) { note in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warning)
                    Text(note).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let cap = proposal.intent.spendingCap, r.fixedTotal > cap {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nicht verhandelbar bzw. vorgegeben im Zeitraum:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(r.fixedBudgets.sorted { $0.value > $1.value }, id: \.key) { id, amount in
                        HStack(spacing: 8) {
                            CategoryAvatar(category: model.category(id), size: 18)
                            Text(model.categoryName(id)).font(.callout)
                            if proposal.intent.categoryAmounts[id] != nil {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.gold)
                            }
                            Spacer()
                            Text(amount.formatted(fractionDigits: 0)).monospacedDigit().font(.callout)
                        }
                    }
                    Text("Fällt im Zeitraum etwas weg oder kostet weniger? Antworte z. B. „Parkplatz 0“ oder „Wohnung 600“. Oder nenne ein anderes Limit, z. B. „nur 2'300 ausgeben“.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if let k = r.monthsMatchingStatedSavings, k != r.months, let start = proposal.periodFrom {
                HStack(spacing: 10) {
                    Button("Mit \(k) Monaten rechnen (\(start.displayName) – \(start.adding(k - 1).displayName))") { model.adjustCoachPeriod(months: k) }
                    Text("oder so lassen").font(.caption).foregroundStyle(.secondary)
                }
            } else if let n = proposal.intent.statedMonths, n != r.months, let start = proposal.periodFrom {
                Button("Mit \(n) Monaten rechnen (\(start.displayName) – \(start.adding(n - 1).displayName))") { model.adjustCoachPeriod(months: n) }
            }
            if !proposal.carriedDeficits.isEmpty, let start = proposal.periodFrom {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Aus \(start.previous.displayName) laufen Defizite mit: " + proposal.carriedDeficits.keys.sorted().map {
                        "\(model.shortCategoryName($0)) −\(proposal.carriedDeficits[$0]!.formatted(fractionDigits: 0))" }.joined(separator: ", ")
                         + ". Im \(start.displayName) ist dort entsprechend weniger verfügbar.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Toggle("Sauber starten: diese Defizite beim Übernehmen aus der Reserve decken", isOn: Binding(
                        get: { proposal.intent.freshStart }, set: { model.setCoachFreshStart($0) }))
                        .toggleStyle(.checkbox).font(.callout)
                }
                .padding(10)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text("Übernehmen setzt das Budget nur für \(from) bis \(to)\(proposal.newIncome != nil ? " und rechnet dort mit Einnahmen von \(r.income.formatted(fractionDigits: 0))" : ""). Danach gilt wieder das bisherige Budget.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Gespräch zum Vorschlag: Antworten des Benutzers und des Coachs.
    private var conversationView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(proposal.conversation.suffix(embedded ? 10 : 4)) { m in
                HStack(alignment: .top) {
                    if m.fromUser { Spacer(minLength: 60) }
                    if !m.fromUser {
                        Image(systemName: "sparkles").font(.caption).foregroundStyle(Theme.gold).padding(.top, 3)
                    }
                    Text(m.text).font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(m.fromUser ? Theme.brand.opacity(0.14) : Theme.gold.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if !m.fromUser { Spacer(minLength: 40) }
                }
            }
        }
    }

    /// Budget nach Vorgaben („Restaurants 300, Grundlegendes 2'000“): neue Beträge und was danach frei bleibt.
    @ViewBuilder private func compositionBlock(_ plan: BudgetGoalPlanner.Plan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                stat("Frei heute", plan.availableBefore.formatted(fractionDigits: 0), plan.availableBefore.isNegative ? Theme.negative : .primary)
                stat(plan.feasible ? "Frei danach" : "Fehlt pro Monat", (plan.feasible ? plan.availableAfter : plan.shortfall).formatted(fractionDigits: 0),
                     plan.feasible ? Theme.positive : Theme.negative)
            }
            if plan.changes.isEmpty {
                infoRow("checkmark.seal.fill", "Dein Budget entspricht schon deinen Vorgaben", "")
            } else {
                Text(plan.feasible ? "So sähe dein Budget ab \(proposal.month.displayName) aus – deine Vorgaben gesetzt, der Rest angepasst:"
                                   : "Mit deinen Vorgaben geht das Budget nicht auf, selbst wenn die übrigen flexiblen Posten bis zur Untergrenze sinken.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 6) { ForEach(plan.changes, id: \.categoryID) { changeRow($0) } }
            }
        }
    }

    /// Einkommen ändert sich: nachfragen bzw. zeigen, wie das Budget ab dann aufgeht.
    @ViewBuilder private var incomeBlock: some View {
        let from = proposal.incomeFrom?.displayName ?? "nächstem Monat"
        if proposal.needsIncomeAmount {
            VStack(alignment: .leading, spacing: 8) {
                Text("Wie viel Einkommen hast du ab \(from) pro Monat (netto)?").font(.callout.weight(.semibold))
                HStack(spacing: 10) {
                    InlineMoneyField(value: proposal.currentIncome ?? .zero(model.base), width: 130) { model.answerCoachIncome($0) }
                    if let current = proposal.currentIncome, current.isPositive {
                        Text("bisher \(current.formatted(fractionDigits: 0)) – neuen Betrag eintippen und ⏎").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Dann rechne ich aus, welche flexiblen Posten ab \(from) wie viel kleiner werden. Nicht verhandelbare bleiben.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else if let plan = proposal.plan, let newIncome = proposal.newIncome {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    if let current = proposal.currentIncome { stat("Einkommen bisher", current.formatted(fractionDigits: 0), .primary) }
                    stat("ab \(from)", newIncome.formatted(fractionDigits: 0), Theme.brand)
                    stat(plan.feasible ? "Danach noch frei" : "Fehlt pro Monat",
                         (plan.feasible ? plan.availableAfter : plan.shortfall).formatted(fractionDigits: 0),
                         plan.feasible ? Theme.positive : Theme.negative)
                }
                if plan.feasible && plan.changes.isEmpty {
                    infoRow("checkmark.seal.fill", "Dein Budget passt auch mit dem neuen Einkommen", "Es bleibt nichts zu kürzen.")
                } else {
                    Text(plan.feasible ? "Damit es ab \(from) aufgeht, würde ich diese flexiblen Posten anpassen:"
                                       : "Selbst mit diesen Kürzungen fehlen \(plan.shortfall.formatted(fractionDigits: 0)) pro Monat. Senke dein Sparen (3a, Puffer, Ziele) unten bei „Sparziele“ oder gib nicht verhandelbare Posten frei.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 6) { ForEach(plan.changes, id: \.categoryID) { changeRow($0) } }
                }
            }
        }
    }

    @ViewBuilder private func goalBlock(_ t: SavingsTarget, _ plan: BudgetGoalPlanner.Plan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                stat(proposal.isMonthlyOnly ? "Pro Monat" : "Nötig pro Monat", plan.monthlyNeed.formatted(fractionDigits: 0), Theme.brand)
                stat("Dauer", "\(plan.months) Monat\(plan.months == 1 ? "" : "e")", .primary)
                stat("Frei heute", plan.availableBefore.formatted(fractionDigits: 0), plan.availableBefore >= plan.monthlyNeed ? Theme.positive : Theme.warning)
                if !plan.changes.isEmpty || !plan.feasible {
                    stat("Frei danach", plan.availableAfter.formatted(fractionDigits: 0), plan.feasible ? Theme.positive : Theme.negative)
                }
            }
            if plan.feasible {
                if plan.changes.isEmpty {
                    infoRow("checkmark.seal.fill", "Passt ohne Kürzung", "Du hast genug Spielraum – \(plan.surplus.formatted(fractionDigits: 0)) bleiben pro Monat zusätzlich frei.")
                } else {
                    Text("Dafür würde ich diese flexiblen Posten ab \(proposal.month.displayName) anpassen – nicht verhandelbare bleiben, wie sie sind:")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 6) { ForEach(plan.changes, id: \.categoryID) { changeRow($0) } }
                }
            } else {
                infoRow("exclamationmark.triangle.fill",
                        "Bis \(t.deadline.displayName) nicht erreichbar – es fehlen \(plan.shortfall.formatted(fractionDigits: 0)) pro Monat",
                        "Auch wenn alle flexiblen Posten bis zur Untergrenze gekürzt werden. "
                        + (plan.earliestDeadline.map { "Realistisch ist \($0.displayName)" } ?? "")
                        + (plan.reachableAmount.map { " oder \($0.formatted(fractionDigits: 0)) bis \(t.deadline.displayName)." } ?? "."),
                        tint: Theme.warning)
            }
        }
    }

    private func changeRow(_ c: BudgetRebalancer.Change) -> some View {
        let ratio = c.from.isPositive ? CGFloat(c.to.doubleValue / c.from.doubleValue) : 0
        return HStack(spacing: 10) {
            CategoryAvatar(category: model.category(c.categoryID), size: 24)
            HStack(spacing: 4) {
                Text(model.categoryName(c.categoryID)).font(.callout).lineLimit(1)
                if proposal.pins[c.categoryID] != nil {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.gold).help("Deine Vorgabe")
                }
            }
            .frame(width: 190, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.subtle)
                    Capsule().fill(Theme.brand.gradient).frame(width: max(4, geo.size.width * min(ratio, 1)))
                }
            }
            .frame(height: 6)
            Text(c.from.formatted(currencyCode: false, fractionDigits: 0)).monospacedDigit().foregroundStyle(.secondary).strikethrough()
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
            Text(c.to.formatted(currencyCode: false, fractionDigits: 0)).monospacedDigit().bold().frame(minWidth: 54, alignment: .trailing)
            Text(c.delta.formatted(currencyCode: false, signed: true, fractionDigits: 0)).font(.caption).monospacedDigit()
                .foregroundStyle(c.delta.isNegative ? Theme.negative : Theme.positive).frame(width: 50, alignment: .trailing)
        }
    }

    private func stat(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
        }
    }

    private func infoRow(_ icon: String, _ title: String, _ detail: String, tint: Color = Theme.positive) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Sparziele mit Termin: Fortschritt gemäss Plan, Monatsbetrag, Termin.
struct SavingsTargetsSection: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    @State private var editing: SavingsTarget?
    @State private var savedText = ""

    var body: some View {
        let targets = model.settings.savingsTargets
        if !targets.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Deine Ziele").font(.title3.weight(.semibold))
                    Spacer()
                    Text("\(Money.sum(targets.filter { $0.deadline >= month }.map(\.monthlyPlan), currency: model.base).formatted(fractionDigits: 0)) pro Monat eingeplant")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach(targets) { card($0) }
                }
            }
            .popover(item: $editing) { t in
                VStack(alignment: .leading, spacing: 10) {
                    Text("Bereits gespart für „\(t.name)“").font(.headline)
                    TextField("Betrag", text: $savedText).textFieldStyle(.roundedBorder).frame(width: 180)
                    Text("Der Monatsbetrag wird ab \(model.today.yearMonth.displayName) neu berechnet.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Speichern") {
                            if let v = NumberParser.parse(savedText, style: .dotDecimal) { model.updateSavingsTarget(t, saved: Money(v, currency: model.base)) }
                            editing = nil
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(16)
            }
        }
    }

    private func card(_ t: SavingsTarget) -> some View {
        let progress = t.plannedProgress(at: month)
        let ratio = t.amount.isPositive ? min(1, progress.doubleValue / t.amount.doubleValue) : 0
        let done = month > t.deadline
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.subtle, lineWidth: 7)
                Circle().trim(from: 0, to: ratio).stroke(Theme.brand.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int((ratio * 100).rounded())) %").font(.caption.weight(.bold)).monospacedDigit()
            }
            .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text("\(t.amount.formatted(fractionDigits: 0)) bis \(t.deadline.displayName)").font(.caption).foregroundStyle(.secondary)
                Text(done ? "Termin erreicht" : "\(t.monthlyPlan.formatted(fractionDigits: 0)) pro Monat · noch \(t.monthsLeft(from: month)) Monat\(t.monthsLeft(from: month) == 1 ? "" : "e")")
                    .font(.caption.weight(.medium)).foregroundStyle(Theme.brand)
                Text("gemäss Plan \(progress.formatted(fractionDigits: 0)) angespart").font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            Menu {
                Button("Bereits gespart nachführen …") { savedText = MoneyFormat.string(t.saved.decimalValue); editing = t }
                Divider()
                Button("Ziel entfernen", role: .destructive) { model.removeSavingsTarget(t) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

/// Lernende Vorschläge: dauerhaft überzogen → Budget realistischer; kaum genutzt → Geld freigeben.
struct BudgetAdviceSection: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth

    var body: some View {
        let advice = Array(model.budgetAdvice(month).prefix(4))
        if !advice.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Die App hat dazugelernt", systemImage: "lightbulb.max.fill").font(.headline).foregroundStyle(Theme.gold)
                ForEach(advice) { s in
                    HStack(spacing: 10) {
                        CategoryAvatar(category: model.category(s.categoryID), size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.categoryName(s.categoryID)).font(.callout.weight(.medium))
                            Text(s.isRaise
                                 ? "In \(s.monthsOver) Monaten überzogen, im Schnitt \(s.average.formatted(fractionDigits: 0)) – realistischer: \(s.to.formatted(fractionDigits: 0))"
                                 : "Im Schnitt nur \(s.average.formatted(fractionDigits: 0)) gebraucht – \(s.delta.magnitude.formatted(fractionDigits: 0)) freigeben fürs Sparen")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(s.from.formatted(currencyCode: false, fractionDigits: 0)) → \(s.to.formatted(currencyCode: false, fractionDigits: 0))")
                            .font(.callout.weight(.semibold)).monospacedDigit()
                        Button("Übernehmen") { model.applyAdvice(s, month: month) }.controlSize(.small)
                        Button { model.dismissAdvice(s, month: month) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).help("Nicht jetzt")
                    }
                    .padding(10)
                    .background(Theme.page.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.gold.opacity(0.35)))
        }
    }
}
