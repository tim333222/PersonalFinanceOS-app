import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct ForecastView: View {
    @Environment(AppModel.self) private var model
    @State private var draft: ForecastAssumptions?

    var body: some View {
        let liquidity = model.liquidityForecast()
        let scenarios = model.scenarioForecasts()
        let savings = model.historicalMonthlySavings(months: model.settings.forecast.historyMonths)
        let recurring = RecurringDetector.detect(model.transactions.filter { $0.scope.isPerson && $0.reviewStatus.isFinal })
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if !model.settings.forecast.confirmedByUser {
                    Label("Die Renditeannahmen sind Platzhalter (0 %). Prognosen beruhen nur auf deinen eigenen Annahmen – bitte unten festlegen und bestätigen.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                }
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Erwartete Liquidität Ende Monat", value: liquidity.endOfMonth.compact, warning: liquidity.endOfMonth.isNegative)
                    KPI(title: "Erwartete Liquidität Ende Jahr", value: liquidity.endOfYear.compact)
                    ForEach(scenarios.filter { $0.scenario.name == "Neutral" }) { s in
                        KPI(title: "Nettovermögen in 1 Jahr (neutral)", value: s.inOneYear.compact)
                        KPI(title: "in 5 Jahren (neutral)", value: s.inFiveYears.compact)
                    }
                }
                Panel(title: "Annahmen der Liquiditätsprognose") {
                    ForEach(liquidity.assumptions, id: \.self) { Text("• \($0)").font(.callout) }
                }
                Panel(title: "Szenarien Nettovermögen", subtitle: "Basis: Ø Sparbetrag der letzten \(model.settings.forecast.historyMonths) Monate = \(savings.formatted()) pro Monat") {
                    let points = scenarios.flatMap { s in s.points.map { ChartPoint(date: $0.month.chartDate, label: $0.month.shortName, value: $0.value.doubleValue, series: s.scenario.name) } }
                    Chart(points) { p in
                        LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value)).foregroundStyle(by: .value("Szenario", p.series))
                    }
            .chartForegroundStyleScale(range: Theme.chart)
                    .frame(height: 260)
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        GridRow { Text("Szenario"); Text("Rendite p.a."); Text("Sparfaktor"); Text("in 1 Jahr"); Text("in 5 Jahren") }.font(.caption).foregroundStyle(.secondary)
                        ForEach(scenarios) { s in
                            GridRow {
                                Text(s.scenario.name)
                                Text("\(MoneyFormat.string(s.scenario.annualReturnPercent)) %").monospacedDigit()
                                Text("× \(MoneyFormat.string(s.scenario.savingsFactor))").monospacedDigit()
                                MoneyText(money: s.inOneYear)
                                MoneyText(money: s.inFiveYears)
                            }
                        }
                    }
                }
                Panel(title: "Annahmen bearbeiten", subtitle: "Rendite wirkt nur auf Depots und Vorsorge; Sparbetrag aus realen Daten × Faktor") {
                    if let binding = Binding($draft) {
                        Stepper("Durchschnitt über \(binding.wrappedValue.historyMonths) Monate", value: binding.historyMonths, in: 1...36)
                        ForEach(binding.scenarios) { $s in
                            HStack {
                                Text(s.name).frame(width: 120, alignment: .leading)
                                DecimalField(title: "Rendite", value: $s.annualReturnPercent, suffix: "% p.a.").frame(width: 170)
                                DecimalField(title: "Sparfaktor", value: $s.savingsFactor, suffix: "×").frame(width: 150)
                            }
                        }
                        Button("Annahmen bestätigen und speichern") {
                            var f = binding.wrappedValue
                            f.confirmedByUser = true
                            var s = model.settings
                            s.forecast = f
                            model.saveSettings(s)
                        }
                    }
                }
                .onAppear { draft = model.settings.forecast }
                Panel(title: "Erkannte wiederkehrende Zahlungen", subtitle: "Aus bestätigten Buchungen abgeleitet") {
                    if recurring.isEmpty { Text("Noch zu wenig Daten.").foregroundStyle(.secondary) }
                    ForEach(recurring) { r in
                        HStack {
                            Text(r.merchantKey)
                            Text(r.recurrence.label).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("nächste ca. \(r.nextExpected.swissFormatted)").font(.caption).foregroundStyle(r.nextExpected < model.today ? .orange : .secondary)
                            MoneyText(money: r.averageAmount)
                        }
                    }
                }
            }
            .pageLayout()
        }
    }
}

struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = LocalDate.today().year

    var body: some View {
        let months = YearMonth.range(YearMonth(year, 1), YearMonth(year, 12))
        let summaries = months.map { model.monthSummary($0) }
        let income = Money.sum(summaries.map(\.incomeEconomic), currency: model.base)
        let expenses = Money.sum(summaries.map(\.expensesEconomic), currency: model.base)
        let pillar = Money.sum(summaries.map(\.pillar3aContributions), currency: model.base)
        let byCategory = CashflowAnalyzer.annualExpensesByCategory(year: year, transactions: model.transactions, context: model.context())
            .sorted { $0.value > $1.value }
        let start = model.personalNetWorth(at: LocalDate(year: year - 1, month: 12, day: 31)!)
        let endDate = min(LocalDate(year: year, month: 12, day: 31)!, model.today)
        let end = model.personalNetWorth(at: endDate)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    Stepper("Jahresbericht \(String(year))", value: $year, in: 2000...2100).font(.title3)
                    Spacer()
                    Menu("Export") {
                        Button("Jahresbericht als Excel …") { exportReport(summaries: summaries, categories: byCategory, xlsx: true) }
                        Button("Jahresbericht als CSV …") { exportReport(summaries: summaries, categories: byCategory, xlsx: false) }
                        Button("Alle Buchungen \(String(year)) als Excel …") { exportYearTransactions(xlsx: true) }
                        Divider()
                        Button("Vollständiger Datenexport (JSON) …") {
                            if let url = FileDialogs.save(name: "PersonalFinanceOS-Export.json", types: [.json]) { model.exportFullJSON(to: url) }
                        }
                    }.frame(width: 110)
                }
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Einkommen", value: income.compact)
                    KPI(title: "Ausgaben", value: expenses.compact)
                    KPI(title: "Sparbetrag", value: (income - expenses).compact,
                        detail: income.isPositive ? "Sparquote \((Decimal((income - expenses).minorUnits) / Decimal(income.minorUnits)).percentString())" : nil)
                    KPI(title: "Säule 3a", value: pillar.compact)
                    KPI(title: "Nettovermögen", value: end.netWorth.compact, detail: "Veränderung \((end.netWorth - start.netWorth).formatted(signed: true, fractionDigits: 0))")
                }
                Panel(title: "Ausgaben nach Kategorie \(String(year))", subtitle: "Wie viel gebe ich jährlich für Wohnen, Auto, Krankenkasse, Ausgang usw. aus?") {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        GridRow { Text("Kategorie"); Text("Jahr"); Text("Ø Monat"); Text("Budget Jahr") }.font(.caption).foregroundStyle(.secondary)
                        ForEach(byCategory, id: \.key) { item in
                            let budget = months.reduce(Money.zero(model.base)) { sum, m in
                                sum + (BudgetEngine.activeLines(model.budgetLines, in: m).first { $0.categoryID == item.key }?.monthlyAmount ?? .zero(model.base))
                            }
                            GridRow {
                                Text(model.categoryName(item.key))
                                MoneyText(money: item.value)
                                MoneyText(money: Money(minorUnits: item.value.minorUnits / 12, currency: item.value.currency))
                                MoneyText(money: budget).foregroundStyle(item.value > budget && budget.isPositive ? Theme.negative : .secondary)
                            }
                        }
                    }
                }
                Panel(title: "Jahresübersicht nach Monaten") {
                    Chart {
                        ForEach(summaries, id: \.month) { s in
                            BarMark(x: .value("Monat", s.month.chartDate, unit: .month), y: .value("CHF", s.savingsAmount.doubleValue))
                                .foregroundStyle(s.savingsAmount.isNegative ? Theme.negative : Theme.positive.opacity(0.75))
                        }
                    }
                    .frame(height: 200)
                    Text("Balken = Sparbetrag je Monat (Einkommen − Ausgaben, wirtschaftlich).").font(.caption).foregroundStyle(.secondary)
                }
            }
            .pageLayout()
        }
    }

    private func amount(_ m: Money) -> String { MoneyFormat.string(m.decimalValue).replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "−", with: "-") }

    private func exportReport(summaries: [MonthSummary], categories: [(key: String, value: Money)], xlsx: Bool) {
        guard let url = FileDialogs.save(name: "Jahresbericht-\(year).\(xlsx ? "xlsx" : "csv")", types: [xlsx ? FileDialogs.xlsx : .commaSeparatedText]) else { return }
        var rows = summaries.map { s in
            [s.month.description, amount(s.incomeEconomic), amount(s.expensesEconomic), amount(s.fixedExpensesEconomic),
             amount(s.variableExpensesEconomic), amount(s.savingsAmount), s.savingsRate.map { MoneyFormat.string($0 * 100) } ?? "", amount(s.pillar3aContributions)]
        }
        rows.append([])
        rows.append(["Kategorie", "Jahresausgaben"])
        rows += categories.map { [model.categoryName($0.key), amount($0.value)] }
        model.exportTable(name: "Jahresbericht \(year)", header: ["Monat", "Einkommen", "Ausgaben", "Fix", "Variabel", "Sparbetrag", "Sparquote %", "Säule 3a"],
                          rows: rows, to: url, asXLSX: xlsx)
    }

    private func exportYearTransactions(xlsx: Bool) {
        guard let url = FileDialogs.save(name: "Buchungen-\(year).\(xlsx ? "xlsx" : "csv")", types: [xlsx ? FileDialogs.xlsx : .commaSeparatedText]) else { return }
        model.exportTransactions(model.transactions.filter { $0.bookingDate.year == year }, to: url, asXLSX: xlsx)
    }
}
