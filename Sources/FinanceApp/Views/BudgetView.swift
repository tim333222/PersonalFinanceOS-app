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
                    Button("Budget ab \(month.displayName) bearbeiten …") { editing = true }
                }
                WarningList(warnings: report.consistencyWarnings)
                HStack(spacing: Theme.gap) {
                    KPI(title: "Budget", value: report.totalBudget.compact, detail: "Summe aller Positionen")
                    KPI(title: "Verbraucht", value: report.totalActual.compact, detail: "wirtschaftlich zugeordnet")
                    KPI(title: "Verbleibend", value: report.totalRemaining.compact, warning: report.totalRemaining.isNegative)
                    KPI(title: "Puffer nach Abweichung", value: report.bufferAfterVariance.compact,
                        detail: "rechnerischer Puffer \(report.computedBuffer.compact)", warning: report.bufferAfterVariance.isNegative)
                }
                Panel(title: "Kategorien", subtitle: "Sparkategorie Säule 3a wird mit den tatsächlichen Einzahlungen verglichen") {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            Text("Kategorie"); Text("Budget"); Text("Ist"); Text("Verbleibend"); Text("Auslastung")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(report.lines) { line in
                            GridRow {
                                Text(line.categoryName).lineLimit(1)
                                MoneyText(money: line.budget).gridColumnAlignment(.trailing)
                                MoneyText(money: line.actual).gridColumnAlignment(.trailing)
                                MoneyText(money: line.remaining, colored: line.isOver).gridColumnAlignment(.trailing)
                                HStack(spacing: 8) {
                                    UsageBar(value: line.utilization, warnAt: model.category(line.categoryID)?.nature == .fixed ? 1.001 : 0.85).frame(width: 160)
                                    Text("\(Int((line.utilization * 100).rounded())) %").font(.caption).monospacedDigit()
                                        .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                                }
                            }
                        }
                        if !report.unbudgeted.isEmpty {
                            GridRow { Text("Ohne Budget").font(.caption).foregroundStyle(.secondary) }
                            ForEach(report.unbudgeted) { line in
                                GridRow {
                                    Text(line.categoryName).foregroundStyle(Theme.warning)
                                    Text("–")
                                    MoneyText(money: line.actual)
                                    MoneyText(money: -line.actual, colored: true)
                                    Text("")
                                }
                            }
                        }
                    }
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
                    Panel(title: "Sparziele") {
                        goalRow("Freies Sparen", goal: report.freeSavingGoal, actual: report.freeSavingActual)
                        goalRow("Säule 3a", goal: report.pillar3aGoal, actual: report.pillar3aActual)
                        goalRow("Puffer (Ziel)", goal: report.configuredBuffer, actual: nil)
                        Text("Freies Sparen = Einkommen − Konsumausgaben − 3a (wirtschaftlich). Budgetierbares Einkommen gemäss Plan: \(report.plannedIncome.formatted()).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .pageLayout()
        }
        .sheet(isPresented: $editing) { BudgetEditor(month: month) }
    }

    private func goalRow(_ title: String, goal: Money, actual: Money?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                if let actual {
                    MoneyText(money: actual)
                    Text("von").foregroundStyle(.secondary)
                }
                MoneyText(money: goal)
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
