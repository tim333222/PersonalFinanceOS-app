import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct IncomeExpenseView: View {
    @Environment(AppModel.self) private var model
    @State private var year = YearMonth.current().year
    @State private var perspective = 0 // 0 = wirtschaftlich, 1 = Cashflow
    @State private var scopeCompany = false
    @State private var categoryFilter: Set<String> = []

    var body: some View {
        let scope: EntityRef = scopeCompany ? (model.primaryCompany.map { .company($0.id) } ?? .person) : .person
        // Erst ab dem Startmonat zählt etwas – leere Monate davor nicht zeigen
        let first = max(YearMonth(year, 1), model.trackingStartMonth ?? YearMonth(year, 1))
        let months = first <= YearMonth(year, 12) ? YearMonth.range(first, YearMonth(year, 12)).filter { $0 <= model.today.yearMonth } : []
        let allSummaries = months.map { model.monthSummary($0, scope: scope) }
        // Leere Monate am Anfang (vor den ersten Daten) weglassen
        let firstWithData = allSummaries.firstIndex { !$0.incomeEconomic.isZero || !$0.expensesEconomic.isZero || !$0.incomeCash.isZero || !$0.expensesCash.isZero }
        let summaries = firstWithData.map { Array(allSummaries[$0...]) } ?? []
        let income = model.incomeAnalysis(year: year)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    Stepper("Jahr \(String(year))", value: $year, in: 2000...2100)
                    Spacer()
                    Picker("Sicht", selection: $perspective) {
                        Text("Wirtschaftlich").tag(0)
                        Text("Cashflow").tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .help("Wirtschaftlich: Leistungsmonat (z. B. Miete im Monat, für den sie gilt). Cashflow: Zahlungsmonat.")
                    if model.primaryCompany != nil {
                        Toggle("GmbH", isOn: $scopeCompany).toggleStyle(.switch)
                    }
                }
                Panel(title: "Monate \(String(year))", subtitle: perspective == 0
                      ? "Vorauszahlungen sind auf den Leistungszeitraum verteilt, Miete im Leistungsmonat."
                      : "Tatsächliche Geldflüsse auf den Konten. Transfers und Kreditkartenausgleich sind nie Ausgaben.") {
                    Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                        GridRow {
                            Text("Monat").gridColumnAlignment(.leading)
                            Text("Einnahmen"); Text("Ausgaben"); Text("Fix"); Text("Variabel"); Text("Sparbetrag"); Text("Quote"); Text("3a"); Text("Offen")
                        }.font(.caption).foregroundStyle(.secondary)
                        ForEach(summaries, id: \.month) { s in
                            GridRow {
                                Text(s.month.displayName).gridColumnAlignment(.leading)
                                MoneyText(money: perspective == 0 ? s.incomeEconomic : s.incomeCash)
                                MoneyText(money: perspective == 0 ? s.expensesEconomic : s.expensesCash)
                                MoneyText(money: s.fixedExpensesEconomic).foregroundStyle(.secondary)
                                MoneyText(money: s.variableExpensesEconomic).foregroundStyle(.secondary)
                                MoneyText(money: perspective == 0 ? s.savingsAmount : s.netCashflow, colored: true)
                                Text(s.savingsRate.map { $0.percentString() } ?? "–").monospacedDigit()
                                MoneyText(money: s.pillar3aContributions)
                                Text(s.pendingReviewCount > 0 ? "\(s.pendingReviewCount)" : "").foregroundStyle(Theme.warning)
                            }
                        }
                    }
                }
                if !scopeCompany {
                    Panel(title: "Einkommen und 13. Monatslohn",
                          subtitle: "Realer Zahlungseingang gegenüber normalisiertem Monatsdurchschnitt") {
                        FlexRow(minItemWidth: 180) {
                            KPI(title: "Normalisierter Durchschnitt", value: income.normalizedMonthlyAverage.compact, detail: "Ist-Einkommen / Anzahl Monate")
                            KPI(title: "Plan budgetierbar", value: model.settings.incomePlan.budgetableMonthlyIncome.compact, detail: "inkl. anteiligem 13.")
                            KPI(title: "Regulärer Lohn (Plan)", value: model.settings.incomePlan.regularMonthlySalaryPayment.compact,
                                detail: "bei \(model.settings.incomePlan.salaryPaymentsPerYear) Lohnzahlungen")
                            KPI(title: "13. Monatslohn offen", value: income.expectedThirteenthOutstanding.compact,
                                detail: income.expectedThirteenthOutstanding.isZero ? "erhalten oder nicht geplant" : "noch erwartet")
                        }
                        Chart {
                            ForEach(income.months, id: \.month) { m in
                                BarMark(x: .value("Monat", m.month.chartDate, unit: .month), y: .value("CHF", m.regularSalary.doubleValue))
                                    .foregroundStyle(by: .value("Art", "Regulärer Lohn"))
                                BarMark(x: .value("Monat", m.month.chartDate, unit: .month), y: .value("CHF", m.thirteenthSalary.doubleValue))
                                    .foregroundStyle(by: .value("Art", "13. Monatslohn"))
                                BarMark(x: .value("Monat", m.month.chartDate, unit: .month), y: .value("CHF", m.otherIncome.doubleValue))
                                    .foregroundStyle(by: .value("Art", "Weiteres"))
                            }
                            RuleMark(y: .value("Durchschnitt", income.normalizedMonthlyAverage.doubleValue))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                                .annotation(position: .top, alignment: .leading) { Text("Normalisiert").font(.caption) }
                        }
            .chartForegroundStyleScale(range: Theme.chart)
                        .frame(height: 200)
                    }
                }
                CategoryYearPanel(year: year, scope: scope, filter: $categoryFilter)
            }
            .pageLayout()
        }
    }
}

struct CategoryYearPanel: View {
    @Environment(AppModel.self) private var model
    let year: Int
    let scope: EntityRef
    @Binding var filter: Set<String>

    var body: some View {
        let annual = CashflowAnalyzer.annualExpensesByCategory(year: year, transactions: model.transactions, context: model.context(scope: scope))
            .sorted { $0.value > $1.value }
        let active = filter.isEmpty ? Set(annual.map(\.key)) : filter
        let months = YearMonth.range(YearMonth(year, 1), YearMonth(year, 12))
        let points = months.flatMap { m -> [ChartPoint] in
            let s = model.monthSummary(m, scope: scope)
            return s.expensesByCategory.filter { active.contains($0.key) }.map {
                ChartPoint(date: m.chartDate, label: m.shortName, value: $0.value.doubleValue, series: model.categoryName($0.key))
            }
        }
        Panel(title: "Jahresausgaben nach Kategorie", subtitle: "Klick auf eine Kategorie filtert die Grafik") {
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(annual, id: \.key) { item in
                        Button {
                            if filter.contains(item.key) { filter.remove(item.key) } else { filter.insert(item.key) }
                        } label: {
                            HStack {
                                Image(systemName: filter.contains(item.key) ? "checkmark.square" : "square")
                                Text(model.categoryName(item.key)).lineLimit(1)
                                Spacer()
                                MoneyText(money: item.value, font: .callout)
                                Text("Ø \(Money(minorUnits: item.value.minorUnits / 12, currency: item.value.currency).compact)/Mt.")
                                    .font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                            }
                        }.buttonStyle(.plain)
                    }
                    if !filter.isEmpty { Button("Filter zurücksetzen") { filter = [] }.buttonStyle(.link) }
                }
                .frame(width: 430)
                Chart(points) { p in
                    BarMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                        .foregroundStyle(by: .value("Kategorie", p.series))
                }
            .chartForegroundStyleScale(range: Theme.chart)
                .frame(minHeight: 260)
            }
        }
    }
}
