import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var range = 12
    @State private var month = YearMonth.current()

    var body: some View {
        let nw = model.personalNetWorth(at: model.today)
        let summary = model.monthSummary(month)
        let budget = model.budgetReport(month)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    MonthPicker(month: $month)
                    Spacer()
                    Picker("Zeitraum", selection: $range) {
                        Text("6 Monate").tag(6); Text("12 Monate").tag(12); Text("24 Monate").tag(24)
                    }.pickerStyle(.segmented).frame(width: 280)
                }
                if !model.reviewQueue.isEmpty {
                    Button { model.selection = .review } label: {
                        Label("\(model.reviewQueue.count) Buchungen warten im Review-Center – sie sind in den Zahlen noch nicht enthalten.",
                              systemImage: "exclamationmark.circle")
                    }.buttonStyle(.link)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    KPI(title: "Nettovermögen privat", value: nw.netWorth.compact,
                        detail: nw.participationValue.map { "inkl. Beteiligung\(nw.participationIsEstimate ? " (Schätzung)" : ""): \($0.compact)" })
                    KPI(title: "Liquidität", value: nw.liquidity.compact, detail: "Bank, Bargeld, abzgl. Überzüge")
                    KPI(title: "Ausgaben \(month.displayName)", value: summary.expensesEconomic.compact,
                        detail: "Cashflow: \(summary.expensesCash.compact)")
                    KPI(title: "Verbleibendes Budget", value: budget.totalRemaining.compact,
                        detail: "von \(budget.totalBudget.compact)", warning: budget.totalRemaining.isNegative)
                    KPI(title: "Einkommen", value: summary.incomeEconomic.compact, detail: "Cashflow: \(summary.incomeCash.compact)")
                    KPI(title: "Sparbetrag", value: summary.savingsAmount.compact,
                        detail: "Ziel frei: \(model.settings.savingsGoals.freeSavingMonthly.compact) + 3a \(model.settings.savingsGoals.pillar3aMonthly.compact)")
                    KPI(title: "Sparquote", value: summary.savingsRate.map { $0.percentString() } ?? "–",
                        detail: "Sparbetrag / Einkommen (wirtschaftlich)")
                    KPI(title: "Säule 3a diesen Monat", value: summary.pillar3aContributions.compact,
                        detail: "Ziel \(model.settings.savingsGoals.pillar3aMonthly.compact)")
                }
                HStack(alignment: .top, spacing: 12) {
                    MonthOverviewPanel(summary: summary, budget: budget)
                    WealthOverviewPanel(nw: nw)
                }
                HStack(alignment: .top, spacing: 12) {
                    NetWorthChart(months: range)
                    IncomeExpenseChart(months: range)
                }
                HStack(alignment: .top, spacing: 12) {
                    CategoryDonut(summary: summary)
                    AllocationDonut(nw: nw)
                }
                HStack(alignment: .top, spacing: 12) {
                    SavingsRateChart(months: range)
                    MonthComparisonChart(month: month)
                }
                BudgetVsActualChart(report: budget)
                if !model.dueReminders.isEmpty {
                    Panel(title: "Anstehende Termine") {
                        ForEach(model.dueReminders) { r in
                            HStack {
                                Text(r.dueDate.swissFormatted).monospacedDigit().foregroundStyle(.secondary)
                                Text(r.title)
                                Spacer()
                                Button("Erledigt") { var x = r; x.isDone = true; model.save(x, reason: "Erinnerung erledigt") }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

struct MonthOverviewPanel: View {
    @Environment(AppModel.self) private var model
    let summary: MonthSummary
    let budget: BudgetReport

    var body: some View {
        Panel(title: "Monatsübersicht", subtitle: "Wirtschaftliche Sicht – Vorauszahlungen verteilt") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Einkommen", summary.incomeEconomic)
                row("Ausgaben total", summary.expensesEconomic)
                row("davon Fixkosten", summary.fixedExpensesEconomic)
                row("davon variabel", summary.variableExpensesEconomic)
                row("Sparbetrag", summary.savingsAmount)
                row("Säule 3a", summary.pillar3aContributions)
                row("Budget verbraucht", budget.totalActual)
                row("Budget verbleibend", budget.totalRemaining)
                if summary.pendingReviewCount > 0 {
                    GridRow {
                        Text("Noch ungeprüft").foregroundStyle(.orange)
                        Text("\(summary.pendingReviewCount) Buchungen").foregroundStyle(.orange)
                    }
                }
            }
            WarningList(warnings: summary.unconvertible.isEmpty ? [] :
                            ["\(summary.unconvertible.count) Beträge in Fremdwährung ohne erfassten Kurs – unter Einstellungen › Wechselkurse ergänzen."])
        }
    }

    private func row(_ label: String, _ m: Money) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            MoneyText(money: m).gridColumnAlignment(.trailing)
        }
    }
}

struct WealthOverviewPanel: View {
    @Environment(AppModel.self) private var model
    let nw: PersonalNetWorth

    var body: some View {
        Panel(title: "Vermögen", subtitle: "Privat und GmbH getrennt") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(nw.assets) { line in
                    GridRow { Text(line.label).foregroundStyle(.secondary); MoneyText(money: line.amount) }
                }
                ForEach(nw.liabilities) { line in
                    GridRow { Text(line.label).foregroundStyle(.secondary); MoneyText(money: -line.amount) }
                }
                Divider()
                GridRow { Text("Nettovermögen privat").bold(); MoneyText(money: nw.netWorth).bold() }
                if let c = model.companyNetWorth() {
                    GridRow { Text("GmbH Eigenkapital (Buchwert per \(c.statement.periodEnd.swissFormatted))").foregroundStyle(.secondary)
                              MoneyText(money: c.bookEquity) }
                    GridRow { Text("Konsolidiert (ohne Doppelzählung)").foregroundStyle(.secondary)
                              MoneyText(money: model.consolidated(at: model.today).netWorth) }
                }
            }
            WarningList(warnings: nw.warnings)
        }
    }
}

struct NetWorthChart: View {
    @Environment(AppModel.self) private var model
    let months: Int
    @State private var selected: Date?

    var body: some View {
        let points = model.netWorthHistory(months: months).map { ChartPoint(date: $0.month.chartDate, label: $0.month.shortName, value: $0.value.doubleValue) }
        Panel(title: "Entwicklung Nettovermögen", subtitle: "Privat, ohne Beteiligung, per Monatsende") {
            Chart(points) { p in
                LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value)).interpolationMethod(.monotone)
                AreaMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value)).opacity(0.08)
                if let selected, Calendar.current.isDate(selected, equalTo: p.date, toGranularity: .month) {
                    RuleMark(x: .value("Monat", p.date, unit: .month))
                        .annotation(position: .top) { Text("\(p.label): CHF \(Int(p.value))").font(.caption).padding(4).background(.background) }
                }
            }
            .chartXSelection(value: $selected)
            .frame(height: 220)
        }
    }
}

struct IncomeExpenseChart: View {
    @Environment(AppModel.self) private var model
    let months: Int

    var body: some View {
        let current = model.today.yearMonth
        let range = YearMonth.range(current.adding(-(months - 1)), current)
        let points = range.flatMap { m -> [ChartPoint] in
            let s = model.monthSummary(m)
            return [ChartPoint(date: m.chartDate, label: m.shortName, value: s.incomeEconomic.doubleValue, series: "Einnahmen"),
                    ChartPoint(date: m.chartDate, label: m.shortName, value: s.expensesEconomic.doubleValue, series: "Ausgaben")]
        }
        Panel(title: "Einnahmen gegen Ausgaben", subtitle: "Wirtschaftlich") {
            Chart(points) { p in
                BarMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(by: .value("Art", p.series))
                    .position(by: .value("Art", p.series))
            }
            .chartForegroundStyleScale(["Einnahmen": Color.green.opacity(0.7), "Ausgaben": Color.accentColor])
            .frame(height: 220)
        }
    }
}

struct SavingsRateChart: View {
    @Environment(AppModel.self) private var model
    let months: Int

    var body: some View {
        let current = model.today.yearMonth
        let points = YearMonth.range(current.adding(-(months - 1)), current).compactMap { m -> ChartPoint? in
            guard let r = model.monthSummary(m).savingsRate else { return nil }
            return ChartPoint(date: m.chartDate, label: m.shortName, value: r.doubleValue * 100)
        }
        Panel(title: "Monatliche Sparquote", subtitle: "in Prozent des Einkommens") {
            if points.isEmpty {
                Text("Noch keine Monate mit Einkommen erfasst.").foregroundStyle(.secondary).frame(height: 200)
            } else {
                Chart(points) { p in
                    BarMark(x: .value("Monat", p.date, unit: .month), y: .value("%", p.value))
                        .foregroundStyle(p.value < 0 ? Color.red : Color.accentColor)
                }
                .frame(height: 200)
            }
        }
    }
}

struct CategoryDonut: View {
    @Environment(AppModel.self) private var model
    let summary: MonthSummary

    var body: some View {
        let items = summary.expensesByCategory.filter { $0.value.isPositive }.sorted { $0.value > $1.value }
        Panel(title: "Ausgaben nach Kategorien", subtitle: summary.month.displayName) {
            if items.isEmpty {
                Text("Keine Ausgaben in diesem Monat.").foregroundStyle(.secondary).frame(height: 220)
            } else {
                HStack(alignment: .top) {
                    Chart(items, id: \.key) { item in
                        SectorMark(angle: .value("CHF", item.value.doubleValue), innerRadius: .ratio(0.6), angularInset: 1)
                            .foregroundStyle(by: .value("Kategorie", model.categoryName(item.key)))
                    }
                    .chartLegend(.hidden)
                    .frame(width: 200, height: 200)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items.prefix(9), id: \.key) { item in
                            HStack { Text(model.categoryName(item.key)).lineLimit(1); Spacer(); MoneyText(money: item.value, font: .callout) }
                        }
                    }
                }
            }
        }
    }
}

struct AllocationDonut: View {
    let nw: PersonalNetWorth

    var body: some View {
        let items = nw.assets.filter { $0.amount.isPositive }
        Panel(title: "Vermögensaufteilung", subtitle: "Privat") {
            if items.isEmpty {
                Text("Noch keine Konten oder Stände erfasst.").foregroundStyle(.secondary).frame(height: 220)
            } else {
                HStack(alignment: .top) {
                    Chart(items) { line in
                        SectorMark(angle: .value("CHF", line.amount.doubleValue), innerRadius: .ratio(0.6), angularInset: 1)
                            .foregroundStyle(by: .value("Anlage", line.label))
                    }
                    .chartLegend(.hidden)
                    .frame(width: 200, height: 200)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items) { line in
                            HStack { Text(line.label); Spacer(); MoneyText(money: line.amount, font: .callout) }
                        }
                    }
                }
            }
        }
    }
}

struct MonthComparisonChart: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth

    var body: some View {
        let now = model.monthSummary(month).expensesByCategory
        let before = model.monthSummary(month.previous).expensesByCategory
        let keys = Set(now.keys).union(before.keys).sorted { (now[$0]?.minorUnits ?? 0) > (now[$1]?.minorUnits ?? 0) }.prefix(8)
        let points = keys.flatMap { k in
            [ChartPoint(date: Date(), label: model.categoryName(k), value: (now[k] ?? .zero()).doubleValue, series: month.shortName),
             ChartPoint(date: Date(), label: model.categoryName(k), value: (before[k] ?? .zero()).doubleValue, series: month.previous.shortName)]
        }
        Panel(title: "Vergleich mit Vormonat", subtitle: "Ausgaben je Kategorie") {
            Chart(points) { p in
                BarMark(x: .value("CHF", p.value), y: .value("Kategorie", p.label))
                    .foregroundStyle(by: .value("Monat", p.series))
                    .position(by: .value("Monat", p.series))
            }
            .frame(height: 220)
        }
    }
}

struct BudgetVsActualChart: View {
    @Environment(AppModel.self) private var model
    let report: BudgetReport

    var body: some View {
        let lines = report.lines.filter { !$0.budget.isZero || !$0.actual.isZero }
        Panel(title: "Budget gegen Ist", subtitle: report.month.displayName) {
            Chart {
                ForEach(lines) { l in
                    BarMark(x: .value("CHF", l.actual.doubleValue), y: .value("Kategorie", l.categoryName))
                        .foregroundStyle(l.isOver ? Color.red.opacity(0.75) : Color.accentColor.opacity(0.75))
                    PointMark(x: .value("Budget", l.budget.doubleValue), y: .value("Kategorie", l.categoryName))
                        .symbol(.diamond).foregroundStyle(.secondary)
                }
            }
            .frame(height: CGFloat(max(lines.count, 1)) * 22 + 30)
            Text("Balken = Ist, Raute = Budget. Rot = über Budget.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
