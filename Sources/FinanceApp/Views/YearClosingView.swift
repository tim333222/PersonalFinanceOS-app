import SwiftUI
import Charts
import FinanceCore

/// Jahresabschluss: Rückblick, Töpfe ins neue Jahr (Schwamm drüber), Startguthaben und Überschuss planen.
struct YearClosingView: View {
    @Environment(AppModel.self) private var model
    let year: Int
    @State private var startAmount = Money.zero()
    @State private var startDone: String?
    @State private var forgiveDone: String?
    @State private var showAllCategories = false

    var body: some View {
        let review = model.yearReview(year)
        let nw = model.netWorthChange(year)
        VStack(alignment: .leading, spacing: 16) {
            reviewPanel(review, nw)
            FlexRow(minItemWidth: 420) {
                monthsChart
                categoriesPanel(review)
            }
            potsPanel
            startBudgetPanel(review)
            SurplusPlannerView(year: year + 1, suggested: freeAmount(review))
        }
    }

    /// Was über dem Notgroschen (3 Monatsausgaben) frei verfügbar ist.
    private func freeAmount(_ review: ClosingPlanner.YearReview) -> Money {
        let reserve = SurplusPlanner.emergencyReserve(monthlyExpenses: review.averageMonthlyExpenses)
        let free = model.liquidityNow - reserve - model.startBudget(year: year + 1)
        return free.isPositive ? free : .zero(model.base)
    }

    // MARK: Rückblick

    private func reviewPanel(_ r: ClosingPlanner.YearReview, _ nw: (start: Money, end: Money, since: LocalDate)) -> some View {
        Panel(title: "Jahresrückblick \(String(year))", subtitle: "\(r.months) Monate mit Daten · wirtschaftliche Sicht (wie im Budget)") {
            VStack(alignment: .leading, spacing: 12) {
                FlexRow(minItemWidth: 170) {
                    KPI(title: "Einnahmen", value: r.income.formatted(fractionDigits: 0),
                        detail: r.extraordinaryIncome.isPositive ? "davon ausserordentlich \(r.extraordinaryIncome.formatted(fractionDigits: 0))" : nil, icon: "arrow.down.circle")
                    KPI(title: "Ausgaben", value: r.expenses.formatted(fractionDigits: 0), detail: "Ø \(r.averageMonthlyExpenses.formatted(fractionDigits: 0)) pro Monat", icon: "arrow.up.circle")
                    KPI(title: "Gespart", value: r.savings.formatted(fractionDigits: 0), detail: r.savingsRate.map { "Sparquote \($0.percentString())" },
                        warning: r.savings.isNegative, icon: "banknote")
                    KPI(title: "Nettovermögen", value: nw.end.formatted(fractionDigits: 0),
                        detail: "\((nw.end - nw.start).formatted(signed: true, fractionDigits: 0)) seit " + (nw.since.month == 12 && nw.since.day == 31 ? "Jahresbeginn" : nw.since.adding(days: 1).swissFormatted),
                        warning: (nw.end - nw.start).isNegative, icon: "chart.line.uptrend.xyaxis")
                }
                HStack(spacing: 18) {
                    if r.pillar3a.isPositive { Label("Säule 3a: \(r.pillar3a.formatted(fractionDigits: 0)) einbezahlt", systemImage: "shield.lefthalf.filled") }
                    if !r.invested.isZero { Label("Depot: \(r.invested.formatted(signed: true, fractionDigits: 0)) netto", systemImage: "chart.pie") }
                    if let b = r.bestMonth { Label("Bester Monat: \(b.month.displayName) (\(b.savings.formatted(signed: true, fractionDigits: 0)))", systemImage: "star") }
                    if let w = r.worstMonth, w.month != r.bestMonth?.month {
                        Label("Schwächster: \(w.month.displayName) (\(w.savings.formatted(signed: true, fractionDigits: 0)))", systemImage: "arrow.down.right")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var monthsChart: some View {
        let months = YearMonth.range(YearMonth(year, 1), YearMonth(year, 12)).filter { $0 <= model.today.yearMonth }
        let points = months.map { m -> ChartPoint in
            let s = model.monthSummary(m)
            return ChartPoint(date: m.chartDate, label: m.shortName, value: s.savingsAmount.doubleValue, series: s.savingsAmount.isNegative ? "Minus" : "Gespart")
        }
        return Panel(title: "Gespart je Monat", subtitle: "Einnahmen − Ausgaben") {
            Chart(points) { p in
                BarMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(p.value < 0 ? Theme.negative : Theme.brand)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.narrow)) } }
            .frame(height: 200)
        }
    }

    private func categoriesPanel(_ r: ClosingPlanner.YearReview) -> some View {
        let sorted = r.expensesByCategory.filter { $0.value.isPositive }.sorted { $0.value > $1.value }
        let shown = showAllCategories ? sorted : Array(sorted.prefix(8))
        let total = r.expenses.doubleValue
        return Panel(title: "Wohin das Geld ging", subtitle: "Ausgaben \(String(year)) je Kategorie") {
            VStack(spacing: 6) {
                ForEach(shown, id: \.key) { c in
                    HStack(spacing: 8) {
                        CategoryAvatar(category: model.category(c.key), size: 20)
                        Text(model.categoryName(c.key)).font(.callout).lineLimit(1)
                        Spacer()
                        Text(total > 0 ? "\(Int((c.value.doubleValue / total * 100).rounded())) %" : "").font(.caption).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        Text(c.value.formatted(fractionDigits: 0)).font(.callout).monospacedDigit().frame(width: 100, alignment: .trailing)
                    }
                }
                if sorted.count > 8 {
                    Button(showAllCategories ? "Weniger" : "Alle \(sorted.count) Kategorien") { showAllCategories.toggle() }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    // MARK: Töpfe ins neue Jahr

    private var potsPanel: some View {
        let pots = model.potsAtYearEnd(year)
        let deficit = Money.sum(pots.deficits.map(\.rest.magnitude), currency: model.base)
        let saved = Money.sum(pots.savedUp.map(\.carryOut), currency: model.base)
        return Panel(title: "Töpfe ins neue Jahr", subtitle: "Was nach den Entscheiden im Dezember noch in den Januar \(String(year + 1)) geht") {
            VStack(alignment: .leading, spacing: 10) {
                if pots.deficits.isEmpty {
                    Label("Keine Defizite – das neue Jahr startet sauber.", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.positive)
                } else {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Defizite: \(deficit.formatted()) in \(pots.deficits.count) Töpfen").font(.callout.weight(.semibold)).foregroundStyle(Theme.negative)
                            Text(pots.deficits.map { "\(model.categoryName($0.categoryID)) \($0.rest.magnitude.formatted(fractionDigits: 0))" }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Schwamm drüber – neu starten") { forgiveAll(pots.deficits) }
                            .buttonStyle(.borderedProminent)
                            .help("Alle Defizite aus dem Ersparten decken: jeder Topf startet im Januar bei null.")
                    }
                }
                if let forgiveDone { Label(forgiveDone, systemImage: "checkmark").font(.caption).foregroundStyle(Theme.positive) }
                if !pots.savedUp.isEmpty {
                    Divider()
                    Text("Angespart und bleibt: \(saved.formatted()) (Rückstellungen für Fixkosten, Sparziele)").font(.callout.weight(.medium))
                    Text(pots.savedUp.map { "\(model.categoryName($0.categoryID)) \($0.carryOut.formatted(fractionDigits: 0))" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func forgiveAll(_ deficits: [EnvelopeLine]) {
        let dec = YearMonth(year, 12)
        var total = Money.zero(model.base)
        for l in deficits where l.isOver {
            model.allocate(BudgetAllocation(month: dec, categoryID: l.categoryID, amount: l.rest.magnitude, source: .reserve, note: "Jahresabschluss: Schwamm drüber"))
            total += l.rest.magnitude
        }
        forgiveDone = "Schwamm drüber: \(total.formatted()) aus dem Ersparten gedeckt – alle Töpfe starten im Januar bei null."
    }

    // MARK: Startguthaben

    private func startBudgetPanel(_ r: ClosingPlanner.YearReview) -> some View {
        let next = year + 1
        let january = model.envelope(YearMonth(next, 1))
        let carried = january.lines.filter { $0.carryIn.isNegative }.map { ClosingPlanner.Pot(id: $0.categoryID, rest: $0.carryIn) }
        let variable = Set(model.categories.filter { $0.nature == .variable && !$0.isIncome && !$0.isSavings }.map(\.id))
        let weights = january.lines.filter { variable.contains($0.categoryID) && $0.budget.isPositive }.map { (id: $0.categoryID, weight: $0.budget) }
        let preview = ClosingPlanner.distributeStart(amount: startAmount, deficits: carried, weights: weights)
        let already = model.startBudget(year: next)
        let reserve = SurplusPlanner.emergencyReserve(monthlyExpenses: r.averageMonthlyExpenses)
        return Panel(title: "Startguthaben \(String(next))", subtitle: "Wie viel vom Ersparten nimmst du als zusätzliches Budget in den Januar mit?") {
            VStack(alignment: .leading, spacing: 10) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    GridRow { Text("Gespart \(String(year))").foregroundStyle(.secondary); Text(r.savings.formatted()).monospacedDigit() }
                    GridRow { Text("Liquidität heute (Konten, Bargeld)").foregroundStyle(.secondary); Text(model.liquidityNow.formatted()).monospacedDigit() }
                    GridRow { Text("Notgroschen (3 Monatsausgaben)").foregroundStyle(.secondary); Text(reserve.formatted()).monospacedDigit() }
                    GridRow { Text("Frei über dem Notgroschen").fontWeight(.semibold); Text(freeAmount(r).formatted()).monospacedDigit().fontWeight(.semibold) }
                }
                .font(.callout)
                if already.isPositive {
                    HStack {
                        Label("Bereits als Startguthaben zugeteilt: \(already.formatted())", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.positive)
                        Spacer()
                        Button("Entfernen") { model.removeStartBudget(year: next); startDone = nil }.buttonStyle(.link)
                    }
                    .font(.callout)
                }
                HStack(spacing: 10) {
                    Text("Startguthaben").font(.callout)
                    MoneyField(title: "", money: $startAmount).frame(width: 140)
                    ForEach([Decimal(200), 500, 1_000], id: \.self) { v in
                        Button("+\(MoneyFormat.string(v, fractionDigits: 0))") { startAmount = startAmount + Money(v, currency: model.base) }.controlSize(.small)
                    }
                    if !carried.isEmpty {
                        Button("Defizite ausgleichen") { startAmount = Money.sum(carried.map(\.rest.magnitude), currency: model.base) }.controlSize(.small)
                    }
                    Spacer()
                    Button("Übernehmen") {
                        model.applyStartBudget(preview, year: next)
                        startDone = "Startguthaben \(startAmount.formatted()) auf \(preview.count) Töpfe im Januar verteilt."
                        startAmount = .zero(model.base)
                    }
                    .buttonStyle(.borderedProminent).disabled(preview.isEmpty)
                }
                if !preview.isEmpty {
                    Text("Verteilung: zuerst übernommene Defizite, der Rest anteilig auf die variablen Töpfe (nach Budget):").font(.caption).foregroundStyle(.secondary)
                    WrapLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(preview, id: \.id) { p in
                            Text("\(model.categoryName(p.id)) +\(p.amount.formatted(currencyCode: false, fractionDigits: 0))")
                                .font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Theme.subtle, in: Capsule())
                        }
                    }
                }
                if let startDone { Label(startDone, systemImage: "checkmark").font(.caption).foregroundStyle(Theme.positive) }
                Text("Das Startguthaben kommt aus deinem Ersparten und wird als Zuteilung im Januar gebucht (rückgängig machbar). Den Rest kannst du unten anlegen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Überschuss planen: „Was wäre, wenn ich X in die Säule 3a, Y ins Depot … stecke?“
struct SurplusPlannerView: View {
    @Environment(AppModel.self) private var model
    let year: Int
    let suggested: Money
    @State private var plan: SurplusPlanner.Plan?
    @State private var amounts: [SurplusPlanner.Vehicle: Money] = [:]
    @State private var saved = false

    private let vehicles: [SurplusPlanner.Vehicle] = [.pillar3a, .depot, .savings]

    var body: some View {
        let p = currentPlan
        let room = model.pillar3aRoom(year: year)
        let result = SurplusPlanner.evaluate(p, pillar3aRoom: room) { model.taxSaving3a(year: year, amount: $0) }
        let liquidity = model.liquidityNow
        Panel(title: "Überschuss anlegen – was wäre, wenn?", subtitle: "Verteile einen Betrag auf Säule 3a, Depot und Sparkonto und sieh die Wirkung bis in \(p.horizonYears) Jahren") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Label("Vorschlag frei verfügbar: \(suggested.formatted(fractionDigits: 0))", systemImage: "lightbulb").font(.callout)
                    Button("Vorschlag verteilen") { distribute(suggested, room: room) }.controlSize(.small).disabled(!suggested.isPositive)
                    Spacer()
                    Picker("Zeitraum", selection: Binding(get: { p.horizonYears }, set: { v in update { $0.horizonYears = v } })) {
                        ForEach([5, 10, 20, 30], id: \.self) { Text("\($0) Jahre").tag($0) }
                    }
                    .frame(width: 200)
                }
                // Eingaben je Anlageform
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Anlage").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("Betrag").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("Rendite p. a. (Annahme)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("nach \(p.horizonYears) Jahren").font(.caption.weight(.semibold)).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    }
                    ForEach(vehicles, id: \.self) { v in
                        let line = result.lines.first { $0.vehicle == v }
                        GridRow {
                            Label(v.label, systemImage: v.icon).font(.callout)
                            MoneyField(title: "", money: Binding(get: { amounts[v] ?? Money(p.amount(v), currency: model.base) },
                                                                 set: { m in amounts[v] = m; update { $0.amounts[v] = m.decimalValue } }))
                                .frame(width: 130)
                            DecimalField(title: "", value: Binding(get: { p.returns[v] ?? 0 }, set: { r in update { $0.returns[v] = r } }), suffix: "%")
                                .frame(width: 110)
                            Text(line.map { Money($0.final, currency: model.base).formatted(fractionDigits: 0) } ?? "–").font(.callout.weight(.medium)).monospacedDigit()
                        }
                    }
                }
                if room > 0 || p.amount(.pillar3a) > 0 {
                    Text(p.amount(.pillar3a) > room
                         ? "Säule 3a \(String(year)): noch \(chf(room)) möglich – der Teil darüber ist nicht abziehbar und kann nicht einbezahlt werden."
                         : "Säule 3a \(String(year)): noch \(chf(room)) möglich (Höchstbetrag minus Einzahlungen und Plan).")
                        .font(.caption).foregroundStyle(p.amount(.pillar3a) > room ? Theme.warning : .secondary)
                }
                // Ergebnis
                FlexRow(minItemWidth: 170) {
                    KPI(title: "Angelegt", value: chf(result.invested), icon: "tray.and.arrow.down")
                    KPI(title: "Wert nach \(p.horizonYears) Jahren", value: chf(result.finalValue), detail: "Zuwachs \(chf(result.finalValue - result.invested))", icon: "chart.line.uptrend.xyaxis")
                    KPI(title: "Steuerersparnis 3a \(String(year))", value: chf(result.taxSaving3a), detail: "gerechnet mit deinem Steuerprofil", icon: "percent")
                    KPI(title: "Effekt total", value: chf(result.totalEffect), detail: "Zuwachs + Steuerersparnis", icon: "sparkles")
                }
                if result.invested > 0 {
                    projectionChart(result)
                }
                if result.invested > liquidity.decimalValue {
                    Label("Der Plan legt mehr an, als du heute an Liquidität hast (\(liquidity.formatted(fractionDigits: 0))).", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
                HStack {
                    Text("Renditen sind deine Annahmen, keine Prognose und keine Anlageempfehlung. Die Steuerersparnis rechnet die App mit den Tarifen \(String(year)) und deinen Angaben unter Steuern.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(saved ? "Gespeichert ✓" : "Plan speichern") { model.saveSurplusPlan(p); saved = true }
                        .buttonStyle(.borderedProminent).disabled(saved)
                }
            }
        }
        .onAppear { load() }
    }

    private var currentPlan: SurplusPlanner.Plan {
        plan ?? SurplusPlanner.Plan(year: year)
    }

    private func load() {
        guard plan == nil else { return }
        if let stored = model.settings.surplusPlan, stored.year == year {
            plan = stored
        } else {
            let r = model.assumedReturnPercent
            plan = SurplusPlanner.Plan(year: year, returns: [.pillar3a: r, .depot: r, .savings: 0])
        }
    }

    private func update(_ change: (inout SurplusPlanner.Plan) -> Void) {
        var p = currentPlan
        change(&p)
        plan = p
        saved = false
    }

    /// Vorschlag: zuerst den 3a-Spielraum füllen (Steuervorteil), dann je zur Hälfte Depot und Sparkonto.
    private func distribute(_ amount: Money, room: Decimal) {
        let total = amount.decimalValue
        let into3a = min(total, room)
        let rest = total - into3a
        let depot = Money(rest / 2, currency: model.base).decimalValue
        let values: [SurplusPlanner.Vehicle: Decimal] = [.pillar3a: into3a, .depot: depot, .savings: rest - depot]
        amounts = values.mapValues { Money($0, currency: model.base) }
        update { p in for (k, v) in values { p.amounts[k] = v } }
    }

    private func projectionChart(_ r: SurplusPlanner.Result) -> some View {
        let now = model.today.year
        let points = r.lines.filter(\.vehicle.grows).flatMap { line in
            line.values.enumerated().map { i, v in
                ChartPoint(date: LocalDate(year: now + i, month: 1, day: 1)!.date(), label: String(now + i), value: v.doubleValue, series: line.vehicle.label)
            }
        }
        return Chart(points) { p in
            AreaMark(x: .value("Jahr", p.date, unit: .year), y: .value("CHF", p.value))
                .foregroundStyle(by: .value("Anlage", p.series))
        }
        .chartForegroundStyleScale(range: Theme.chart)
        .frame(height: 200)
    }

    private func chf(_ d: Decimal) -> String { Money(d, currency: model.base).formatted(fractionDigits: 0) }
}

/// Eigene Seite: Jahresabschluss und Planung (auch ausserhalb des Monatsabschlusses).
struct YearPlanningView: View {
    @Environment(AppModel.self) private var model
    @State private var year = LocalDate.today().month <= 3 ? LocalDate.today().year - 1 : LocalDate.today().year

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Picker("Jahr", selection: $year) {
                        ForEach([model.today.year - 1, model.today.year], id: \.self) { Text(String($0)).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    Spacer()
                    if model.isYearClosed(year) {
                        Label("Jahr \(String(year)) abgeschlossen", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.positive)
                    } else if year < model.today.year {
                        Button("Jahr \(String(year)) abschliessen") { model.closeYear(year) }
                            .help("Markiert das Jahr als abgeschlossen. Monate schliesst du im Monatsabschluss ab.")
                    }
                }
                YearClosingView(year: year)
            }
            .pageLayout()
        }
    }
}
