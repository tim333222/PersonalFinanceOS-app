import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct NetWorthView: View {
    @Environment(AppModel.self) private var model
    @State private var months = 24

    var firstDataDate: LocalDate? {
        var dates: [LocalDate] = model.transactions.map { $0.bookingDate }
        dates += model.snapshots.map { $0.date }
        dates += model.accounts.compactMap { $0.openingDate }
        return dates.min()
    }

    /// Vergleichsstichtag: vor einem Jahr – aber nie vor dem Startmonat (dann: Stand bei Start).
    private var reference: (date: LocalDate, label: String) {
        let yearAgo = model.today.adding(months: -12)
        if let start = model.trackingStartMonth, yearAgo < start.firstDay {
            return (start.firstDay.adding(days: -1), "seit Start (\(start.displayName))")
        }
        // Vor einem Jahr gab es noch keine Daten → mit dem ersten Stand vergleichen (nie „seit einem Jahr: +alles“)
        if let first = firstDataDate, first > yearAgo {
            return (first, "seit \(first.swissFormatted)")
        }
        return (yearAgo, "seit einem Jahr")
    }

    var body: some View {
        let today = model.today
        let now = model.personalNetWorth(at: today)
        let ref = reference
        let then = model.personalNetWorth(at: ref.date)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                NetWorthHero(now: now, then: then, referenceLabel: ref.label)
                CompositionPanel(nw: now)
                FlexRow(minItemWidth: 340) {
                    Panel(title: "Bilanz privat", subtitle: "per \(today.swissFormatted)") {
                        statementTable(now)
                        if let p = now.participationValue, !now.participationIncluded {
                            Divider()
                            HStack {
                                Text("Beteiligung GmbH (\(now.participationMethod?.label ?? ""))").foregroundStyle(.secondary)
                                if now.participationIsEstimate { Text("Schätzung").font(.caption).foregroundStyle(Theme.warning) }
                                Spacer()
                                MoneyText(money: p)
                            }
                            HStack { Text("Nettovermögen inkl. Beteiligung").bold(); Spacer(); MoneyText(money: now.netWorthIncludingParticipation ?? now.netWorth).bold() }
                        }
                        if !now.warnings.isEmpty {
                            DisclosureGroup("\(now.warnings.count) Hinweis\(now.warnings.count == 1 ? "" : "e")") { WarningList(warnings: now.warnings) }
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    VStack(spacing: 12) {
                        if let c = model.companyNetWorth() {
                            Panel(title: "GmbH", subtitle: "Abschluss per \(c.statement.periodEnd.swissFormatted)") {
                                row("Aktiven", c.totalAssets)
                                row("Fremdkapital Dritte", -c.liabilitiesThirdParty)
                                row("Schuld gegenüber dir", -c.shareholderLoansPerStatement)
                                Divider()
                                row("Eigenkapital (Buchwert)", c.bookEquity, bold: true)
                                if !c.warnings.isEmpty {
                                    DisclosureGroup("\(c.warnings.count) Hinweis\(c.warnings.count == 1 ? "" : "e")") { WarningList(warnings: c.warnings) }
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            let cons = model.consolidated(at: today)
                            Panel(title: "Konsolidiert", subtitle: "Privat + GmbH ohne Doppelzählung") {
                                row("Aktiven", cons.grossAssets)
                                row("Schulden", -cons.grossLiabilities)
                                if !cons.timingDifference.isZero { row("Zeitliche Abgrenzung", -cons.timingDifference) }
                                Divider()
                                row("Nettovermögen konsolidiert", cons.netWorth, bold: true)
                                Text(cons.explanation).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Panel(title: "Veränderung je Konto", subtitle: ref.label.prefix(1).uppercased() + ref.label.dropFirst()) {
                    let nowB = model.balances(at: today).filter { !$0.balance.isZero || $0.account.owner.isPerson }
                    let thenB = model.balances(at: ref.date)
                    VStack(spacing: 0) {
                        ForEach(nowB, id: \.account.id) { b in
                            let before = thenB.first { $0.account.id == b.account.id }?.balance ?? .zero(b.account.currency)
                            let delta = b.balance - before
                            HStack(spacing: 10) {
                                Image(systemName: b.account.type.symbol).foregroundStyle(Theme.brand).frame(width: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(b.account.name).font(.callout.weight(.medium)).lineLimit(1)
                                    Text(b.account.owner.isPerson ? b.account.type.label : "GmbH · \(b.account.type.label)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(delta.isZero ? "–" : delta.formatted(signed: true, fractionDigits: 0))
                                    .font(.callout).monospacedDigit().foregroundStyle(delta.isZero ? Color.secondary : (delta.isNegative ? Theme.negative : Theme.positive))
                                    .frame(width: 120, alignment: .trailing)
                                MoneyText(money: b.balance).font(.callout.weight(.semibold)).frame(width: 130, alignment: .trailing)
                            }
                            .padding(.vertical, 6)
                            if b.account.id != nowB.last?.account.id { Divider() }
                        }
                    }
                }
                DevelopmentCharts(months: $months)
            }
            .pageLayout()
        }
    }

    private func value(_ label: String, _ nw: PersonalNetWorth) -> Money {
        if let a = nw.assets.first(where: { $0.label == label }) { return a.amount }
        if let l = nw.liabilities.first(where: { $0.label == label }) { return -l.amount }
        return .zero(model.base)
    }

    private func row(_ title: String, _ m: Money, bold: Bool = false) -> some View {
        HStack { Text(title).foregroundStyle(bold ? .primary : .secondary).fontWeight(bold ? .semibold : .regular); Spacer(); MoneyText(money: m).fontWeight(bold ? .semibold : .regular) }
    }

    private func statementTable(_ nw: PersonalNetWorth) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Vermögenswerte").font(.caption).foregroundStyle(.secondary)
            ForEach(nw.assets) { row($0.label, $0.amount) }
            row("Total Vermögenswerte", nw.totalAssets, bold: true)
            Text("Verbindlichkeiten").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            if nw.liabilities.isEmpty { Text("Keine").foregroundStyle(.secondary) }
            ForEach(nw.liabilities) { row($0.label, -$0.amount) }
            row("Total Verbindlichkeiten", -nw.totalLiabilities, bold: true)
            Divider()
            row("Nettovermögen", nw.netWorth, bold: true)
        }
    }
}

struct DevelopmentCharts: View {
    @Environment(AppModel.self) private var model
    @Binding var months: Int

    var body: some View {
        let current = model.today.yearMonth
        let range = YearMonth.range(model.clampToStart(current.adding(-(months - 1))), current)
        let data = range.map { m -> (YearMonth, PersonalNetWorth) in (m, model.personalNetWorth(at: m == current ? model.today : m.lastDay)) }
        let liquidity = data.map { ChartPoint(date: $0.0.chartDate, label: $0.0.shortName, value: $0.1.liquidity.doubleValue, series: "Liquidität") }
        let debt = data.map { ChartPoint(date: $0.0.chartDate, label: $0.0.shortName, value: $0.1.totalLiabilities.doubleValue, series: "Schulden") }
        let net = data.map { ChartPoint(date: $0.0.chartDate, label: $0.0.shortName, value: $0.1.netWorth.doubleValue, series: "Nettovermögen") }
        Panel(title: "Entwicklung", subtitle: "Nettovermögen, Liquidität und Schulden per Monatsende") {
            Picker("", selection: $months) { Text("12 M").tag(12); Text("24 M").tag(24); Text("60 M").tag(60) }.pickerStyle(.segmented).frame(width: 220).labelsHidden()
            Chart(net + liquidity + debt) { p in
                LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(by: .value("Grösse", p.series))
            }
            .chartForegroundStyleScale(range: Theme.chart)
            .frame(height: 260)
        }
    }
}


/// Kopf: Nettovermögen gross, Veränderung, kleine Verlaufslinie.
struct NetWorthHero: View {
    @Environment(AppModel.self) private var model
    let now: PersonalNetWorth
    let then: PersonalNetWorth
    let referenceLabel: String

    var body: some View {
        let delta = now.netWorth - then.netWorth
        let pct: Double? = then.netWorth.isPositive ? delta.doubleValue / then.netWorth.doubleValue : nil
        let history = model.netWorthHistory(months: 24)
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nettovermögen").font(.callout.weight(.medium)).opacity(0.85)
                Text(now.netWorth.formatted(fractionDigits: 0)).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                HStack(spacing: 8) {
                    Label("\(delta.formatted(signed: true, fractionDigits: 0))\(pct.map { " · " + String(format: "%+.1f %%", $0 * 100) } ?? "")",
                          systemImage: delta.isNegative ? "arrow.down.right" : "arrow.up.right")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.15), in: Capsule())
                    Text(referenceLabel).font(.callout).opacity(0.8)
                }
                Text(now.participationIncluded ? "privat, inkl. GmbH-Anteile" : "privat, ohne GmbH-Beteiligung").font(.caption).opacity(0.7)
            }
            Spacer(minLength: 12)
            if history.count >= 2 {
                Chart(history, id: \.month) { p in
                    AreaMark(x: .value("Monat", p.month.chartDate, unit: .month), y: .value("CHF", p.value.doubleValue))
                        .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Monat", p.month.chartDate, unit: .month), y: .value("CHF", p.value.doubleValue))
                        .foregroundStyle(Color.white).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(width: 320, height: 110)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.36), Color(red: 0.03, green: 0.17, blue: 0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Zusammensetzung des Vermögens: gestapelter Balken + Kacheln je Vermögensart.
struct CompositionPanel: View {
    let nw: PersonalNetWorth

    var body: some View {
        let assets = nw.assets.filter { $0.amount.isPositive }.sorted { $0.amount > $1.amount }
        let total = max(assets.reduce(0.0) { $0 + $1.amount.doubleValue }, 1)
        Panel(title: "Woraus dein Vermögen besteht") {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(assets.enumerated()), id: \.element.id) { i, a in
                        Rectangle().fill(Theme.chart[i % Theme.chart.count])
                            .frame(width: max(3, geo.size.width * a.amount.doubleValue / total - 2))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .frame(height: 16)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                ForEach(Array(assets.enumerated()), id: \.element.id) { i, a in
                    HStack(spacing: 10) {
                        Image(systemName: Self.icon(a.label)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Theme.chart[i % Theme.chart.count], in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.label).font(.callout.weight(.medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text(String(format: "%.0f %%", a.amount.doubleValue / total * 100)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(a.amount.formatted(fractionDigits: 0)).font(.callout.weight(.semibold)).monospacedDigit()
                    }
                    .padding(10)
                    .background(Theme.page.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                ForEach(nw.liabilities.filter { $0.amount.isPositive }) { l in
                    HStack(spacing: 10) {
                        Image(systemName: "minus.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Theme.negative, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text(l.label).font(.callout.weight(.medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text((-l.amount).formatted(fractionDigits: 0)).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.negative)
                    }
                    .padding(10)
                    .background(Theme.negative.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    static func icon(_ label: String) -> String {
        let n = TextNormalizer.normalize(label)
        if n.contains("WERTSCHRIFT") || n.contains("DEPOT") { return "chart.line.uptrend.xyaxis" }
        if n.contains("SAEULE") || n.contains("VORSORGE") || n.contains("FREIZUEGIG") { return "shield.lefthalf.filled" }
        if n.contains("BETEILIGUNG") || n.contains("GMBH") { return "briefcase.fill" }
        if n.contains("FORDERUNG") || n.contains("DARLEHEN") { return "doc.text.fill" }
        if n.contains("BARGELD") { return "dollarsign.circle.fill" }
        if n.contains("BANK") || n.contains("KONTO") { return "building.columns.fill" }
        if n.contains("IMMOBIL") { return "house.fill" }
        return "square.stack.3d.up.fill"
    }
}
