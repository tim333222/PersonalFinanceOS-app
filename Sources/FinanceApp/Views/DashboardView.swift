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
        if model.accounts.isEmpty {
            OnboardingView()
        } else {
            content
        }
    }

    private var content: some View {
        let nw = model.personalNetWorth(at: model.today)
        let previous = model.personalNetWorth(at: model.today.adding(months: -1))
        let summary = model.monthSummary(month)
        let budget = model.budgetReport(month)
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    MonthPicker(month: $month)
                    Spacer()
                    Picker("Zeitraum", selection: $range) {
                        Text("6 Monate").tag(6); Text("12 Monate").tag(12); Text("24 Monate").tag(24)
                    }.pickerStyle(.segmented).frame(width: 280).labelsHidden()
                }
                if !model.reviewQueue.isEmpty {
                    Banner(text: "\(model.reviewQueue.count) Buchungen warten auf deine Prüfung – sie sind in den Zahlen noch nicht enthalten.",
                           icon: "checkmark.seal.fill", tint: Theme.warning, actionTitle: "Jetzt prüfen") { model.selection = .review }
                }
                if let due = model.checkInDueMonth {
                    Banner(text: "Monatsabschluss \(due.displayName) steht an: neue Belege hochladen, prüfen und entscheiden, was mit überzogenen Töpfen und Resten passiert.",
                           icon: "calendar.badge.checkmark", tint: Theme.brand, actionTitle: "Jetzt starten") { model.openCheckIn(due) }
                }
                HeroCard(nw: nw, previous: previous, summary: summary, budget: budget)
                InsightsPanel(month: month)
                QuickActions()
                AIInsightCard()
                FlexRow(minItemWidth: 190) {
                    KPI(title: "Einkommen", value: summary.incomeEconomic.compact,
                        detail: summary.extraordinaryIncomeEconomic.isZero ? "Cashflow: \(summary.incomeCash.compact)"
                            : "inkl. \(summary.extraordinaryIncomeEconomic.compact) ausserordentlich (z. B. Geschenke)",
                        icon: "arrow.down.circle") { model.selection = .incomeExpenses }
                    KPI(title: "Ausgaben", value: summary.expensesEconomic.compact,
                        detail: "Fix \(summary.fixedExpensesEconomic.compact) · variabel \(summary.variableExpensesEconomic.compact)",
                        icon: "arrow.up.circle") { model.selection = .budget }
                    KPI(title: "Sparquote",
                        value: model.salaryPending(summary) ? "–" : (summary.savingsRate.map { $0.percentString() } ?? "–"),
                        detail: model.salaryPending(summary) ? "Lohn diesen Monat noch ausstehend"
                            : (summary.extraordinaryIncomeEconomic.isZero ? "Sparbetrag \(summary.savingsAmount.compact)"
                               : "ohne Geschenke: \(summary.regularSavingsRate.map { $0.percentString() } ?? "–")"),
                        icon: "percent") { model.selection = .incomeExpenses }
                    KPI(title: "Säule 3a", value: summary.pillar3aContributions.compact,
                        detail: "Ziel \(model.settings.savingsGoals.pillar3aMonthly.compact) pro Monat", icon: "shield.lefthalf.filled") { model.selection = .pillar3a }
                }
                FlexRow(minItemWidth: 340) {
                    MonthOverviewPanel(summary: summary, budget: budget)
                    WealthOverviewPanel(nw: nw)
                }
                FlexRow(minItemWidth: 340) {
                    NetWorthChart(months: range)
                    IncomeExpenseChart(months: range)
                }
                FlexRow(minItemWidth: 340) {
                    CategoryDonut(summary: summary)
                    AllocationDonut(nw: nw)
                }
                FlexRow(minItemWidth: 340) {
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
            .pageLayout()
        }
    }
}

/// Häufigste Aufgaben mit einem Klick.
struct QuickActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        FlexRow(minItemWidth: 180) {
            action("Auszug importieren", "tray.and.arrow.down.fill") { model.selection = .importDocs }
            action("Geschenk erfassen", "gift.fill") { model.openQuickEntry(.gift) }
            action("Ausgabe erfassen", "cart.fill") { model.openQuickEntry(.expense) }
            action("Budget anpassen", "slider.horizontal.3") { model.selection = .budget }
            action(model.isRefreshingMarket ? "Kurse werden geladen …" : "Kurse aktualisieren", "chart.line.uptrend.xyaxis") {
                Task { await model.refreshMarketData(manual: true) }
            }
        }
    }

    private func action(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
        QuickActionButton(title: title, icon: icon, perform: perform)
    }
}

struct QuickActionButton: View {
    let title: String
    let icon: String
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(hovering ? Color.white : Theme.brand)
                    .frame(width: 30, height: 30)
                    .background(hovering ? Theme.brand : Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hovering ? Theme.brand.opacity(0.5) : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

/// Hauptkarte: Nettovermögen gross, daneben die drei wichtigsten Monatsfragen.
struct HeroCard: View {
    @Environment(AppModel.self) private var model
    let nw: PersonalNetWorth
    let previous: PersonalNetWorth
    let summary: MonthSummary
    let budget: BudgetReport

    @Environment(\.layoutWidth) private var width

    var body: some View {
        Group {
            if width >= 1020 {
                HStack(alignment: .center, spacing: 32) {
                    netWorthBlock.frame(minWidth: 300, alignment: .leading)
                    Rectangle().fill(.white.opacity(0.14)).frame(width: 1).padding(.vertical, 6)
                    figures.frame(maxWidth: .infinity)
                }
            } else {
                // Schmales Fenster: Nettovermögen oben, Kennzahlen darunter (brechen bei Bedarf um)
                VStack(alignment: .leading, spacing: 18) {
                    netWorthBlock
                    Rectangle().fill(.white.opacity(0.15)).frame(height: 1)
                    figures
                }
            }
        }
        .padding(26)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.36), Color(red: 0.03, green: 0.17, blue: 0.18)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(alignment: .bottom) {
            // feine goldene Linie als Akzent
            Rectangle().fill(LinearGradient(colors: [Theme.gold.opacity(0), Theme.gold.opacity(0.8), Theme.gold.opacity(0)],
                                            startPoint: .leading, endPoint: .trailing))
                .frame(height: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var netWorthBlock: some View {
        let delta = nw.netWorth - previous.netWorth
        return VStack(alignment: .leading, spacing: 6) {
            Text("Nettovermögen").font(.headline).foregroundStyle(.white.opacity(0.85))
            Text(nw.netWorth.compact).font(Theme.heroFont).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 6) {
                Image(systemName: delta.isNegative ? "arrow.down.right" : "arrow.up.right")
                Text("\(delta.formatted(signed: true, fractionDigits: 0)) seit letztem Monat").lineLimit(1)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.white.opacity(0.15), in: Capsule())
            .foregroundStyle(.white)
            .fixedSize()
            if let p = nw.participationValue {
                Text(nw.participationIncluded ? "inkl. GmbH-Anteile \(p.compact)\(nw.participationIsEstimate ? " (Schätzung)" : "")"
                                              : "Beteiligung GmbH separat: \(p.compact)\(nw.participationIsEstimate ? " (Schätzung)" : "")")
                    .font(.caption).foregroundStyle(.white.opacity(0.75))
            }
            if model.settings.marketDataEnabled && !model.securities.isEmpty {
                Label(model.isRefreshingMarket ? "Kurse werden aktualisiert …" : "Kurse: \(model.lastMarketRefreshText)",
                      systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .layoutPriority(1)
    }

    private var figures: some View {
        FlexGridLayout(minItemWidth: 150, spacing: 20).callAsFunction {
            heroFigure("Liquidität", nw.liquidity.compact, "Wie viel Geld habe ich wirklich?")
            heroFigure("Budget übrig", model.envelope(summary.month).totalRest.compact, "inkl. Überträge und Zuteilungen")
            if model.salaryPending(summary) {
                heroFigure("Ausgegeben", summary.expensesEconomic.compact, "Lohn noch ausstehend")
            } else {
                heroFigure("Gespart", summary.savingsAmount.compact, "Einkommen minus Ausgaben")
            }
        }
    }

    private func heroFigure(_ title: String, _ value: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.white.opacity(0.8))
            Text(value).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(hint).font(.caption2).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Geführter Einstieg, solange noch keine Konten existieren.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var newAccount: Account?
    @State private var dropTargeted = false
    @State private var showPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 18) {
                    BrandMark().frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Willkommen bei Finance OS").font(.system(size: 30, weight: .bold))
                        Text("Zieh einfach deine Auszüge hinein – Konten, Depots und Vorsorge werden automatisch erkannt und angelegt.")
                            .font(.title3).foregroundStyle(.secondary)
                    }
                }
                AutoDropZone(targeted: dropTargeted) { showPicker = true }
                    .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                        for provider in providers {
                            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                                if let url { Task { @MainActor in model.enqueueImport([url]) } }
                            }
                        }
                        model.selection = .importDocs
                        return true
                    }
                HowItWorks()
                Banner(text: "Geschenk bekommen oder bar bezahlt? Über „Erfassen“ oben rechts trägst du alles ohne Dokument ein.",
                       icon: "gift.fill", actionTitle: "Geschenk erfassen") { model.openQuickEntry(.gift) }
            }
            .pageLayout()
        }
        .sheet(item: $newAccount) { AccountEditor(account: $0) }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: FileDialogs.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.enqueueImport(urls); model.selection = .importDocs }
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String, _ icon: String, _ action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(number)").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Theme.brand, in: Circle())
                Spacer()
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Theme.brand)
            }
            Text(title).font(.title3.weight(.semibold))
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action, action: perform).buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        .card()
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
                if !summary.extraordinaryIncomeEconomic.isZero {
                    row("davon ausserordentlich", summary.extraordinaryIncomeEconomic)
                }
                row("Ausgaben total", summary.expensesEconomic)
                row("davon Fixkosten", summary.fixedExpensesEconomic)
                row("davon variabel", summary.variableExpensesEconomic)
                row("Sparbetrag", summary.savingsAmount)
                row("Säule 3a", summary.pillar3aContributions)
                row("Budget verbraucht", budget.totalActual)
                row("Budget verbleibend", budget.totalRemaining)
                if summary.pendingReviewCount > 0 {
                    GridRow {
                        Text("Noch ungeprüft").foregroundStyle(Theme.warning)
                        Text("\(summary.pendingReviewCount) Buchungen").foregroundStyle(Theme.warning)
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
                AreaMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Theme.brand.opacity(0.25), Theme.brand.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Theme.brand)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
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
        let range = YearMonth.range(max(current.adding(-(months - 1)), model.firstDataMonth ?? current), current)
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
            .chartForegroundStyleScale(["Einnahmen": Theme.brand, "Ausgaben": Theme.gold])
            .frame(height: 220)
        }
    }
}

struct SavingsRateChart: View {
    @Environment(AppModel.self) private var model
    let months: Int

    var body: some View {
        let current = model.today.yearMonth
        let points = YearMonth.range(max(current.adding(-(months - 1)), model.firstDataMonth ?? current), current).compactMap { m -> ChartPoint? in
            guard let r = model.monthSummary(m).savingsRate else { return nil }
            // Auf ±100 % begrenzen, damit Ausreisser (z. B. Monat mit sehr wenig Einkommen) die Skala nicht verzerren
            return ChartPoint(date: m.chartDate, label: m.shortName, value: max(-100, min(100, r.doubleValue * 100)))
        }
        Panel(title: "Monatliche Sparquote", subtitle: "in Prozent des Einkommens") {
            if points.isEmpty {
                Text("Noch keine Monate mit Einkommen erfasst.").foregroundStyle(.secondary).frame(height: 200)
            } else {
                Chart(points) { p in
                    BarMark(x: .value("Monat", p.date, unit: .month), y: .value("%", p.value))
                        .foregroundStyle(p.value < 0 ? Theme.negative : Theme.brand)
                        .cornerRadius(4)
                }
                .chartYScale(domain: -100...100)
                .chartYAxis { AxisMarks(values: [-100, -50, 0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0) %") } } }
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
                    .chartForegroundStyleScale(range: Theme.chart)
                    .frame(width: 200, height: 200)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.prefix(9).enumerated()), id: \.element.key) { index, item in
                            HStack(spacing: 8) {
                                Circle().fill(Theme.chart[index % Theme.chart.count]).frame(width: 8, height: 8)
                                Text(model.categoryName(item.key)).lineLimit(1)
                                Spacer()
                                MoneyText(money: item.value, font: .callout)
                            }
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
                    .chartForegroundStyleScale(range: Theme.chart)
                    .frame(width: 200, height: 200)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, line in
                            HStack(spacing: 8) {
                                Circle().fill(Theme.chart[index % Theme.chart.count]).frame(width: 8, height: 8)
                                Text(line.label)
                                Spacer()
                                MoneyText(money: line.amount, font: .callout)
                            }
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
        let keys = Array(Set(now.keys).union(before.keys)
            .sorted { max(now[$0]?.minorUnits ?? 0, before[$0]?.minorUnits ?? 0) > max(now[$1]?.minorUnits ?? 0, before[$1]?.minorUnits ?? 0) }
            .prefix(8))
        let maxValue = keys.map { max(now[$0]?.doubleValue ?? 0, before[$0]?.doubleValue ?? 0) }.max() ?? 1
        Panel(title: "Vergleich mit Vormonat", subtitle: "Ausgaben je Kategorie") {
            HStack(spacing: 14) {
                legendDot(Theme.brand, month.shortName)
                legendDot(Theme.gold, month.previous.shortName)
            }
            if keys.isEmpty { Text("Keine Ausgaben in beiden Monaten.").foregroundStyle(.secondary) }
            ForEach(keys, id: \.self) { key in
                let a = now[key] ?? .zero()
                let b = before[key] ?? .zero()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.categoryName(key)).lineLimit(1)
                        Spacer()
                        MoneyText(money: a, font: .callout)
                        DeltaChip(delta: a - b)
                    }
                    HBar(fraction: a.doubleValue / max(maxValue, 1), color: Theme.brand)
                    HBar(fraction: b.doubleValue / max(maxValue, 1), color: Theme.gold.opacity(0.75))
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 8, height: 8); Text(text).font(.caption).foregroundStyle(.secondary) }
    }
}

struct BudgetVsActualChart: View {
    @Environment(AppModel.self) private var model
    let report: BudgetReport

    var body: some View {
        let lines = report.lines.filter { !$0.budget.isZero || !$0.actual.isZero }
        Panel(title: "Budget gegen Ist", subtitle: "\(report.month.displayName) · Balken = Anteil des Budgets, rot = überschritten") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible(), spacing: 28)], alignment: .leading, spacing: 12) {
                ForEach(lines) { l in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(l.categoryName).lineLimit(1)
                            Spacer()
                            Text("\(l.actual.formatted(currencyCode: false, fractionDigits: 0)) / \(l.budget.formatted(currencyCode: false, fractionDigits: 0))")
                                .font(.callout).monospacedDigit()
                                .foregroundStyle(l.isOver ? Theme.negative : Color.secondary)
                        }
                        // Balkenlänge = eigene Auslastung (Ist / Budget), damit auch kleine Budgets lesbar sind
                        HBar(fraction: l.budget.isZero ? (l.actual.isZero ? 0 : 1) : l.actual.doubleValue / l.budget.doubleValue,
                             color: l.isOver ? Theme.negative : Theme.brand, height: 10, showTrack: true)
                    }
                }
            }
        }
    }
}

/// Einfacher horizontaler Balken (Anteil 0…1 der verfügbaren Breite).
struct HBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 7
    var showTrack = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if showTrack { Capsule().fill(Theme.subtle) }
                Capsule().fill(color)
                    .frame(width: fraction > 0 ? max(height, geo.size.width * min(fraction, 1)) : 0)
            }
        }
        .frame(height: height)
    }
}

/// Kleine Veränderungsanzeige (mehr Ausgaben = orange, weniger = grün).
struct DeltaChip: View {
    let delta: Money
    var body: some View {
        if delta.isZero {
            Text("±0").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
        } else {
            Text(delta.formatted(currencyCode: false, signed: true, fractionDigits: 0))
                .font(.caption2.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background((delta.isPositive ? Theme.warning : Theme.positive).opacity(0.14), in: Capsule())
                .foregroundStyle(delta.isPositive ? Theme.warning : Theme.positive)
                .frame(width: 64, alignment: .trailing)
        }
    }
}


/// „Was gerade wichtig ist“ – verständliche Hinweise mit Erklärung, was mit dem Geld passiert.
struct InsightsPanel: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth

    var body: some View {
        let items = model.insights(for: month)
        if !items.isEmpty {
            Panel(title: "Was gerade wichtig ist", subtitle: month.displayName) {
                ForEach(items) { i in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: i.icon).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(i.tint == .warning ? Theme.warning : (i.tint == .good ? Theme.positive : Theme.brand))
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.title).font(.callout.weight(.semibold))
                            Text(i.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if let title = i.actionTitle, let action = i.action { Button(title, action: action).buttonStyle(.link) }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}
