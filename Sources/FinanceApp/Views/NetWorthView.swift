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

    var body: some View {
        let today = model.today
        let now = model.personalNetWorth(at: today)
        let monthAgo = model.personalNetWorth(at: today.adding(months: -1))
        let yearAgo = model.personalNetWorth(at: today.adding(months: -12))
        let first = firstDataDate.map { model.personalNetWorth(at: $0) }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Nettovermögen heute", value: now.netWorth.compact, detail: now.participationIncluded ? "privat, inkl. GmbH-Anteile" : "privat, ohne Beteiligung")
                    KPI(title: "vor einem Monat", value: monthAgo.netWorth.compact, detail: "Veränderung \((now.netWorth - monthAgo.netWorth).formatted(signed: true, fractionDigits: 0))")
                    KPI(title: "vor einem Jahr", value: yearAgo.netWorth.compact, detail: "Veränderung \((now.netWorth - yearAgo.netWorth).formatted(signed: true, fractionDigits: 0))")
                    KPI(title: "seit erstem Datensatz", value: first.map { (now.netWorth - $0.netWorth).formatted(signed: true, fractionDigits: 0) } ?? "–",
                        detail: firstDataDate.map { "ab \($0.swissFormatted)" })
                }
                FlexRow(minItemWidth: 340) {
                    Panel(title: "Private Vermögensübersicht") {
                        statementTable(now)
                        if let p = now.participationValue {
                            Divider()
                            HStack {
                                Text("Beteiligung GmbH (\(now.participationMethod?.label ?? ""))").foregroundStyle(.secondary)
                                if now.participationIsEstimate { Text("Schätzung").font(.caption).foregroundStyle(Theme.warning) }
                                Spacer()
                                MoneyText(money: p)
                            }
                            HStack { Text("Nettovermögen inkl. Beteiligung").bold(); Spacer(); MoneyText(money: now.netWorthIncludingParticipation ?? now.netWorth).bold() }
                        }
                        WarningList(warnings: now.warnings)
                    }
                    VStack(spacing: 12) {
                        if let c = model.companyNetWorth() {
                            Panel(title: "GmbH-Übersicht", subtitle: "per \(c.statement.periodEnd.swissFormatted)") {
                                row("Aktiven", c.totalAssets)
                                row("Fremdkapital Dritte", -c.liabilitiesThirdParty)
                                row("Schuld gegenüber Gesellschafter", -c.shareholderLoansPerStatement)
                                Divider()
                                row("Eigenkapital (Buchwert)", c.bookEquity, bold: true)
                                WarningList(warnings: c.warnings)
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
                Panel(title: "Veränderung nach Anlageklassen", subtitle: "heute gegenüber vor einem Jahr") {
                    let labels = Array(Set(now.assets.map(\.label) + yearAgo.assets.map(\.label) + now.liabilities.map(\.label) + yearAgo.liabilities.map(\.label))).sorted()
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        GridRow { Text("Klasse"); Text("vor 1 Jahr"); Text("heute"); Text("Veränderung") }.font(.caption).foregroundStyle(.secondary)
                        ForEach(labels.filter { !value($0, now).isZero || !value($0, yearAgo).isZero }, id: \.self) { label in
                            let a = value(label, now)
                            let b = value(label, yearAgo)
                            GridRow { Text(label); MoneyText(money: b); MoneyText(money: a); MoneyText(money: a - b, signed: true, colored: true) }
                        }
                    }
                }
                Panel(title: "Veränderung nach Konten", subtitle: "heute gegenüber vor einem Jahr") {
                    let nowB = model.balances(at: today)
                    let thenB = model.balances(at: today.adding(months: -12))
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        ForEach(nowB, id: \.account.id) { b in
                            let then = thenB.first { $0.account.id == b.account.id }?.balance ?? .zero(b.account.currency)
                            GridRow {
                                Text(b.account.name); Text(b.account.owner.isPerson ? "privat" : "GmbH").font(.caption).foregroundStyle(.secondary)
                                MoneyText(money: then); MoneyText(money: b.balance); MoneyText(money: b.balance - then, signed: true, colored: true)
                            }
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
