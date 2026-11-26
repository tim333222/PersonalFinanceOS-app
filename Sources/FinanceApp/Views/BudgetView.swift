import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

struct BudgetView: View {
    @Environment(AppModel.self) private var model
    @State private var month = YearMonth.current()
    @State private var editing = false
    @State private var drill: BudgetDrill?
    @State private var heal: HealRequest?
    @Environment(\.layoutWidth) private var layoutWidth

    var body: some View {
        let report = model.budgetReport(month)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack(spacing: 10) {
                    MonthPicker(month: $month)
                    Spacer(minLength: 8)
                    Button { model.openCheckIn(month) } label: { Label("Monatsabschluss", systemImage: "calendar.badge.checkmark") }
                    Button { editing = true } label: { Label("Beträge bearbeiten", systemImage: "slider.horizontal.3") }
                        .help("Alle Budgetbeträge ab \(month.displayName) bearbeiten")
                }
                WarningList(warnings: report.consistencyWarnings)
                let pending = model.transactions.filter { $0.reviewStatus == .needsReview && $0.bookingDate.yearMonth == month && $0.amount.isNegative }
                if !pending.isEmpty {
                    Banner(text: "\(pending.count) Ausgaben über \(Money.sum(pending.map(\.amount.magnitude)).formatted()) sind noch ungeprüft und deshalb noch nicht im Budget enthalten.",
                           icon: "exclamationmark.circle.fill", tint: Theme.warning, actionTitle: "Jetzt prüfen") { model.selection = .review }
                }
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Budget", value: report.totalBudget.compact, detail: "Summe aller Positionen")
                    KPI(title: "Verbraucht", value: report.totalActual.compact, detail: "wirtschaftlich zugeordnet")
                    KPI(title: "Verbleibend", value: report.totalRemaining.compact, warning: report.totalRemaining.isNegative)
                    KPI(title: "Puffer nach Abweichung", value: report.bufferAfterVariance.compact,
                        detail: "rechnerischer Puffer \(report.computedBuffer.compact)", warning: report.bufferAfterVariance.isNegative)
                }
                let env = model.envelope(month)
                if !env.totalDeficitIn.isZero || !env.totalAllocated.isZero {
                    FlexRow(minItemWidth: 180) {
                        KPI(title: "Defizite aus Vormonaten", value: env.totalDeficitIn.compact,
                            detail: "\(env.lines.filter { $0.carryIn.isNegative }.count) Kategorien – mit „Heilen“ ausgleichen", warning: env.totalDeficitIn.isNegative, icon: "arrow.uturn.down.circle")
                        KPI(title: "Zugeteilt diesen Monat", value: env.totalAllocated.compact, detail: "aus Geschenken, Reserve, Umschichtung", icon: "plus.circle")
                        KPI(title: "Verfügbar total", value: env.totalAvailable.compact, detail: "Budget + Übertrag + Zuteilung", icon: "tray.full")
                        KPI(title: "Rest total", value: env.totalRest.compact, warning: env.totalRest.isNegative, icon: "equal.circle")
                    }
                }
                Panel(title: "Budget-Töpfe", subtitle: "Überzogenes zieht in den nächsten Monat mit · „Ansparen“ überträgt auch Reste · Budget anklicken zum Ändern (gilt ab \(month.displayName))") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text("Kategorie"); Text("Budget").gridColumnAlignment(.trailing)
                            if !compact {
                                Text("Vormonat").gridColumnAlignment(.trailing)
                                Text("Zuteilung").gridColumnAlignment(.trailing); Text("Verfügbar").gridColumnAlignment(.trailing)
                                Text("Ausgegeben").gridColumnAlignment(.trailing)
                            }
                            Text("Rest").gridColumnAlignment(.trailing)
                            if !compact { Text("Auslastung") }
                            Text("")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(env.lines) { line in
                            let average = model.averageSpending(categoryID: line.categoryID, before: month)
                            GridRow {
                                VStack(alignment: .leading, spacing: 4) {
                                    Button { drill = BudgetDrill(categoryID: line.categoryID, month: month) } label: {
                                        HStack(spacing: 4) {
                                            Text(model.categoryName(line.categoryID)).font(.callout.weight(.medium)).lineLimit(1)
                                            if line.accumulates { Image(systemName: "arrow.triangle.2.circlepath").font(.caption2).foregroundStyle(Theme.brand).help("Rest wird angespart") }
                                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .help("Buchungen dieser Kategorie anzeigen und umbuchen")
                                    if compact {
                                        UsageBar(value: line.utilization, warnAt: 0.85).frame(maxWidth: 220)
                                        Text(compactDetail(line)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .frame(minWidth: 170, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 1) {
                                    InlineMoneyField(value: line.budget, width: 100) { model.setBudget(categoryID: line.categoryID, amount: $0, from: month) }
                                    if !average.isZero {
                                        Button("Ø \(average.formatted(currencyCode: false, fractionDigits: 0))") {
                                            model.setBudget(categoryID: line.categoryID, amount: average, from: month)
                                        }
                                        .buttonStyle(.link).font(.caption2)
                                        .help("Durchschnitt der letzten drei Monate als Budget übernehmen")
                                    }
                                }
                                if !compact {
                                    carryText(line.carryIn)
                                    Text(line.allocated.isZero ? "–" : line.allocated.formatted(currencyCode: false, signed: true))
                                        .monospacedDigit().foregroundStyle(line.allocated.isZero ? Color.secondary.opacity(0.5) : (line.allocated.isNegative ? Color.secondary : Theme.positive))
                                    MoneyText(money: line.available)
                                    MoneyText(money: line.spent)
                                }
                                VStack(alignment: .trailing, spacing: 1) {
                                    MoneyText(money: line.rest, colored: line.isOver).bold()
                                    if let why = model.explanation(line, month: month) {
                                        Text(why).font(.caption2).foregroundStyle(line.isOver ? Theme.warning : .secondary)
                                            .multilineTextAlignment(.trailing).frame(maxWidth: compact ? 150 : 190, alignment: .trailing)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                if !compact { UsageBar(value: line.utilization, warnAt: 0.85).frame(width: 110) }
                                HStack(spacing: 6) {
                                    if line.isOver {
                                        Button { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.rest.magnitude) } label: {
                                            if compact { Image(systemName: "cross.circle.fill") } else { Label("Heilen", systemImage: "cross.circle.fill") }
                                        }
                                        .buttonStyle(.borderedProminent).tint(Theme.warning).controlSize(.small)
                                        .help("Defizit ausgleichen: mit einem Geschenk, aus der Reserve oder aus einer anderen Kategorie")
                                    }
                                    Menu {
                                        Button("Geld zuteilen …") { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.isOver ? line.rest.magnitude : .zero(model.base)) }
                                        Toggle("Rest ansparen (in nächsten Monat übertragen)", isOn: Binding(get: { line.accumulates }, set: { model.setAccumulate(line.categoryID, $0) }))
                                        Divider()
                                        Button("Ab \(month.displayName) aus dem Budget entfernen", role: .destructive) { model.removeBudget(categoryID: line.categoryID, from: month) }
                                    } label: { Image(systemName: "ellipsis.circle") }
                                    .menuStyle(.borderlessButton).fixedSize()
                                }
                            }
                        }
                        if !report.unbudgeted.isEmpty {
                            GridRow { Text("Ausgaben ohne Budget").font(.caption).foregroundStyle(.secondary).gridCellColumns(compact ? 4 : 9) }
                            ForEach(report.unbudgeted) { line in
                                GridRow {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(line.categoryName).foregroundStyle(Theme.warning)
                                        if compact { Text("ausgegeben \(line.actual.formatted())").font(.caption2).foregroundStyle(.secondary) }
                                    }
                                    InlineMoneyField(value: .zero(line.actual.currency), width: 100) { model.setBudget(categoryID: line.categoryID, amount: $0, from: month) }
                                    if !compact {
                                        Text(""); Text(""); Text("")
                                        MoneyText(money: line.actual)
                                    }
                                    MoneyText(money: -line.actual, colored: true)
                                    if !compact { Text("") }
                                    Text("")
                                }
                            }
                        }
                    }
                    AddBudgetRow(month: month, existing: Set(report.lines.map(\.categoryID)))
                    Divider()
                    HStack {
                        Text("Total Budget").bold()
                        Spacer()
                        MoneyText(money: report.totalBudget).bold()
                        Text("· Einkommen gemäss Plan \(report.plannedIncome.formatted())").foregroundStyle(.secondary)
                        Text("· frei für Sparen und Puffer \((report.plannedIncome - report.totalBudget).formatted())")
                            .foregroundStyle(report.plannedIncome < report.totalBudget ? Theme.negative : .secondary)
                    }
                    .font(.callout)
                }
                FlexRow(minItemWidth: 340) {
                    Panel(title: "Überschreitungen und Auswirkung") {
                        if report.overspentLines.isEmpty && report.unbudgeted.isEmpty {
                            Text("Keine Kategorie über Budget.").foregroundStyle(.secondary)
                        } else {
                            ForEach(report.overspentLines) { l in
                                HStack { Text(l.categoryName); Spacer(); MoneyText(money: l.actual - l.budget, signed: true) }
                            }
                            Divider()
                            HStack { Text("Überschreitungen total"); Spacer(); MoneyText(money: report.totalOverspend).bold() }
                            HStack { Text("Netto-Abweichung (inkl. Unterschreitungen)"); Spacer(); MoneyText(money: report.netVariance, signed: true) }
                            Text(report.bufferAfterVariance.isNegative
                                 ? "Die Abweichung übersteigt den Puffer um \(report.bufferAfterVariance.magnitude.formatted()). Dein Sparziel bleibt bei \(report.freeSavingGoal.formatted()) – es wird nicht automatisch reduziert; die Lücke wird hier sichtbar gemacht."
                                 : "Die Abweichung ist durch den Puffer gedeckt. Das Sparziel von \(report.freeSavingGoal.formatted()) ist nicht betroffen.")
                                .font(.callout).foregroundStyle(report.bufferAfterVariance.isNegative ? .orange : .secondary)
                        }
                    }
                    Panel(title: "Sparziele", subtitle: "Ziele direkt anklicken und ändern") {
                        goalRow("Freies Sparen", goal: report.freeSavingGoal, actual: report.freeSavingActual) { v in
                            var s = model.settings; s.savingsGoals.freeSavingMonthly = v; model.saveSettings(s)
                        }
                        goalRow("Säule 3a", goal: report.pillar3aGoal, actual: report.pillar3aActual) { v in
                            var s = model.settings; s.savingsGoals.pillar3aMonthly = v; model.saveSettings(s)
                        }
                        goalRow("Puffer (Ziel)", goal: report.configuredBuffer, actual: nil) { v in
                            var s = model.settings; s.savingsGoals.bufferMonthly = v; model.saveSettings(s)
                        }
                        Text("Freies Sparen = Einkommen − Konsumausgaben − 3a (wirtschaftlich). Budgetierbares Einkommen gemäss Plan: \(report.plannedIncome.formatted()).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .pageLayout()
        }
        .sheet(isPresented: $editing) { BudgetEditor(month: month) }
        .sheet(item: $drill) { BudgetCategoryDetail(drill: $0) }
        .sheet(item: $heal) { HealSheet(request: $0) }
    }

    private var compact: Bool { layoutWidth < 1150 }

    private func compactDetail(_ line: EnvelopeLine) -> String {
        var parts = ["verfügbar \(line.available.formatted())", "ausgegeben \(line.spent.formatted())"]
        if !line.carryIn.isZero { parts.append("Vormonat \(line.carryIn.formatted(signed: true))") }
        if !line.allocated.isZero { parts.append("Zuteilung \(line.allocated.formatted(signed: true))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func carryText(_ m: Money) -> some View {
        if m.isZero {
            Text("–").foregroundStyle(.tertiary)
        } else {
            Text(m.formatted(currencyCode: false, signed: true)).monospacedDigit()
                .foregroundStyle(m.isNegative ? Theme.negative : Theme.positive)
                .help(m.isNegative ? "Defizit aus dem Vormonat" : "Angespart aus dem Vormonat")
        }
    }

    private func goalRow(_ title: String, goal: Money, actual: Money?, onChange: @escaping (Money) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                if let actual {
                    MoneyText(money: actual)
                    Text("von").foregroundStyle(.secondary)
                }
                InlineMoneyField(value: goal, width: 100, onCommit: onChange)
            }
            if let actual, goal.isPositive {
                UsageBar(value: max(0, Double(actual.minorUnits) / Double(goal.minorUnits)), warnAt: 2)
            }
        }
    }
}

/// Budgetänderungen gelten ab einem Monat; frühere Monate behalten ihre damaligen Werte.
struct BudgetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    @State private var amounts: [String: Money] = [:]
    @State private var newCategory: String?

    var body: some View {
        let active = BudgetEngine.activeLines(model.budgetLines, in: month)
        VStack(alignment: .leading) {
            Text("Monatsbudget ab \(month.displayName)").font(.title3.bold())
            Text("Frühere Monate bleiben unverändert (versionierte Budgetwerte).").font(.caption).foregroundStyle(.secondary)
            Form {
                ForEach(active) { line in
                    HStack {
                        Text(model.categoryName(line.categoryID)).frame(width: 260, alignment: .leading)
                        MoneyField(title: "", money: Binding(get: { amounts[line.categoryID] ?? line.monthlyAmount },
                                                            set: { amounts[line.categoryID] = $0 }))
                        Button(role: .destructive) { amounts[line.categoryID] = .zero() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).help("Ab diesem Monat kein Budget")
                    }
                }
                HStack {
                    CategoryPicker(title: "Kategorie hinzufügen", categories: model.categories.filter { c in !active.contains { $0.categoryID == c.id } && !c.isIncome },
                                   selection: $newCategory)
                    Button("Hinzufügen") {
                        if let c = newCategory { amounts[c] = amounts[c] ?? .zero(); newCategory = nil }
                    }.disabled(newCategory == nil)
                }
                ForEach(amounts.keys.filter { k in !active.contains { $0.categoryID == k } }.sorted(), id: \.self) { key in
                    HStack {
                        Text(model.categoryName(key)).frame(width: 260, alignment: .leading)
                        MoneyField(title: "", money: Binding(get: { amounts[key] ?? .zero() }, set: { amounts[key] = $0 }))
                    }
                }
                let total = active.reduce(Money.zero()) { $0 + (amounts[$1.categoryID] ?? $1.monthlyAmount) }
                    + amounts.filter { k, _ in !active.contains { $0.categoryID == k } }.values.reduce(Money.zero(), +)
                LabeledContent("Total") { MoneyText(money: total).bold() }
            }
            .formStyle(.grouped)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") { save(active); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 680)
    }

    private func save(_ active: [BudgetLine]) {
        var changes: [BudgetLine] = []
        let maxOrder = (model.budgetLines.map(\.sortOrder).max() ?? 0) + 1
        for (index, entry) in amounts.enumerated() {
            let (categoryID, amount) = entry
            if let line = active.first(where: { $0.categoryID == categoryID }) {
                guard amount != line.monthlyAmount else { continue }
                if line.validFrom == month {
                    var l = line; l.monthlyAmount = amount; changes.append(l)
                } else {
                    var old = line; old.validTo = month.previous; changes.append(old)
                    changes.append(BudgetLine(categoryID: categoryID, monthlyAmount: amount, validFrom: month, sortOrder: line.sortOrder))
                }
            } else if amount.isPositive {
                changes.append(BudgetLine(categoryID: categoryID, monthlyAmount: amount, validFrom: month, sortOrder: maxOrder + index))
            }
        }
        model.saveAll(changes, reason: "Budget ab \(month.displayName) geändert")
    }
}

/// Neue Kategorie ins Budget aufnehmen.
struct AddBudgetRow: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let existing: Set<String>
    @State private var categoryID: String?
    @State private var amount = Money.zero()
    @State private var key = UUID()

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Theme.brand)
            CategoryPicker(title: "", categories: model.categories.filter { !$0.isIncome && !existing.contains($0.id) },
                           selection: $categoryID, noneLabel: "Kategorie hinzufügen …")
                .labelsHidden().frame(width: 280)
            if categoryID != nil {
                InlineMoneyField(value: amount) { amount = $0 }.id(key)
                Button("Hinzufügen") {
                    guard let c = categoryID else { return }
                    model.setBudget(categoryID: c, amount: amount, from: month)
                    categoryID = nil
                    amount = .zero()
                    key = UUID()
                }
                .buttonStyle(.borderedProminent)
                .disabled(amount.isZero)
            }
            Spacer()
        }
        .padding(.top, 6)
    }
}


struct BudgetDrill: Identifiable {
    var id: String { categoryID + month.displayName }
    let categoryID: String
    let month: YearMonth
}

/// Was ist in dieser Budgetkategorie verbucht? Mit direkter Umbuchung in eine andere Kategorie.
struct BudgetCategoryDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let drill: BudgetDrill

    var body: some View {
        let report = model.budgetReport(drill.month)
        let line = report.lines.first { $0.categoryID == drill.categoryID }
        let items = model.transactions.filter { t in
            t.categoryID == drill.categoryID && t.amount.isNegative
                && (t.economicDate.yearMonth == drill.month
                    || (t.servicePeriod.map { $0.start.yearMonth <= drill.month && $0.end.yearMonth >= drill.month } ?? false)
                       && AccrualEngine.periodApplies(t, category: model.category(t.categoryID ?? "")))
        }.sorted { $0.bookingDate > $1.bookingDate }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(model.categoryName(drill.categoryID)) · \(drill.month.displayName)").font(.title2.bold())
                if let line {
                    FlexRow(minItemWidth: 180) {
                        KPI(title: "Budget", value: line.budget.formatted())
                        KPI(title: "Verbraucht", value: line.actual.formatted(), warning: line.isOver)
                        KPI(title: line.isOver ? "Überschritten" : "Übrig", value: line.remaining.magnitude.formatted(), warning: line.isOver)
                    }
                }
                Text("Falsch verbucht? Kategorie direkt ändern – das Budget rechnet sofort neu. Ungeprüfte Buchungen zählen erst nach der Bestätigung.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(22)
            Divider()
            if items.isEmpty {
                ContentUnavailableView("Keine Buchungen in dieser Kategorie", systemImage: "tray")
            } else {
                List(items) { t in
                    HStack(spacing: 12) {
                        Text(t.bookingDate.swissFormatted).monospacedDigit().foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.displayText).lineLimit(1)
                            HStack(spacing: 6) {
                                if t.reviewStatus == .needsReview { Text("ungeprüft – noch nicht eingerechnet").font(.caption2).foregroundStyle(Theme.warning) }
                                if let p = t.servicePeriod, AccrualEngine.periodApplies(t, category: model.category(t.categoryID ?? "")) {
                                    Text("verteilt \(p.start.yearMonth.shortName)–\(p.end.yearMonth.shortName)").font(.caption2).foregroundStyle(Theme.brand)
                                }
                                if let acc = model.account(t.accountID) { Text(acc.name).font(.caption2).foregroundStyle(.tertiary) }
                            }
                        }
                        Spacer()
                        MoneyText(money: t.amount)
                        Button { model.timingRequest = t } label: { Image(systemName: "calendar") }
                            .buttonStyle(.borderless).help("Wann zählt diese Ausgabe? Im Zahlungsmonat oder verteilt")
                        CategoryPicker(title: "", categories: model.categories.filter { !$0.isIncome },
                                       selection: Binding(get: { t.categoryID }, set: { new in
                                           var u = t
                                           u.categoryID = new
                                           model.update(u, reason: "Umgebucht von \(model.categoryName(t.categoryID)) nach \(model.categoryName(new))")
                                       }))
                            .labelsHidden().frame(width: 220)
                    }
                    .padding(.vertical, 3)
                }
            }
            Divider()
            HStack { Spacer(); Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent) }.padding(14)
        }
        .frame(width: 860, height: 640)
    }
}
