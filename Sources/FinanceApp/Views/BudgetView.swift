import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

struct BudgetView: View {
    @Environment(AppModel.self) private var model
    @State private var month = YearMonth.current()
    @State private var editing = false

    var body: some View {
        let report = model.budgetReport(month)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    MonthPicker(month: $month)
                    Spacer()
                    Button("Alle Beträge ab \(month.displayName) bearbeiten …") { editing = true }
                }
                WarningList(warnings: report.consistencyWarnings)
                HStack(spacing: Theme.gap) {
                    KPI(title: "Budget", value: report.totalBudget.compact, detail: "Summe aller Positionen")
                    KPI(title: "Verbraucht", value: report.totalActual.compact, detail: "wirtschaftlich zugeordnet")
                    KPI(title: "Verbleibend", value: report.totalRemaining.compact, warning: report.totalRemaining.isNegative)
                    KPI(title: "Puffer nach Abweichung", value: report.bufferAfterVariance.compact,
                        detail: "rechnerischer Puffer \(report.computedBuffer.compact)", warning: report.bufferAfterVariance.isNegative)
                }
                Panel(title: "Kategorien", subtitle: "Auf einen Betrag klicken, neuen Wert eingeben, Enter – gilt ab \(month.displayName), frühere Monate bleiben unverändert") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                        GridRow {
                            Text("Kategorie"); Text("Budget").gridColumnAlignment(.trailing); Text("Ist").gridColumnAlignment(.trailing)
                            Text("Übrig").gridColumnAlignment(.trailing); Text("Auslastung"); Text("Ø 3 Monate").gridColumnAlignment(.trailing); Text("")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(report.lines) { line in
                            let average = model.averageSpending(categoryID: line.categoryID, before: month)
                            let isSavings = model.category(line.categoryID)?.isSavings ?? false
                            GridRow {
                                Text(line.categoryName).lineLimit(1)
                                InlineMoneyField(value: line.budget) { model.setBudget(categoryID: line.categoryID, amount: $0, from: month) }
                                MoneyText(money: line.actual)
                                MoneyText(money: line.remaining, colored: line.isOver)
                                HStack(spacing: 8) {
                                    UsageBar(value: line.utilization, warnAt: model.category(line.categoryID)?.nature == .fixed ? 1.001 : 0.85).frame(width: 130)
                                    Text("\(Int((line.utilization * 100).rounded())) %").font(.caption).monospacedDigit()
                                        .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                                }
                                if isSavings || average.isZero {
                                    Text("–").foregroundStyle(.tertiary)
                                } else {
                                    Button {
                                        model.setBudget(categoryID: line.categoryID, amount: average, from: month)
                                    } label: {
                                        Text(average.formatted(currencyCode: false, fractionDigits: 0)).monospacedDigit()
                                    }
                                    .buttonStyle(.link)
                                    .help("Als Budget übernehmen: Durchschnitt der letzten drei Monate")
                                }
                                Button { model.removeBudget(categoryID: line.categoryID, from: month) } label: {
                                    Image(systemName: "minus.circle").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("Ab \(month.displayName) aus dem Budget entfernen")
                            }
                        }
                        if !report.unbudgeted.isEmpty {
                            GridRow { Text("Ausgaben ohne Budget").font(.caption).foregroundStyle(.secondary).gridCellColumns(7) }
                            ForEach(report.unbudgeted) { line in
                                GridRow {
                                    Text(line.categoryName).foregroundStyle(Theme.warning)
                                    InlineMoneyField(value: .zero(line.actual.currency)) { model.setBudget(categoryID: line.categoryID, amount: $0, from: month) }
                                    MoneyText(money: line.actual)
                                    MoneyText(money: -line.actual, colored: true)
                                    Text("")
                                    Text("")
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
                HStack(alignment: .top, spacing: Theme.gap) {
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
