import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore
import FinanceMarket

// MARK: - Übersicht

struct InvestmentsView: View {
    @Environment(AppModel.self) private var model
    @State private var newDepot: Account?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if model.portfolioAccounts.isEmpty {
                    emptyState
                } else {
                    PortfolioOverview()
                    ForEach(model.portfolioAccounts) { account in DepotPanel(account: account) }
                }
            }
            .pageLayout()
        }
        .sheet(item: $newDepot) { AccountEditor(account: $0) }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Noch kein Depot").font(.title2.bold())
            Text("Importiere einen Depot- oder Positionsauszug (z. B. Saxo, Yuh) – Depot und Positionen werden automatisch angelegt. Oder lege ein Depot an und erfasse deine Positionen selbst.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Auszug importieren") { model.selection = .importDocs }.buttonStyle(.borderedProminent)
                Button("Depot anlegen") { newDepot = Account(name: "Depot", type: .brokerage, currency: model.base) }
            }
        }
        .card()
    }
}

struct PortfolioOverview: View {
    @Environment(AppModel.self) private var model
    /// Konten der Übersicht (Standard: frei verwaltete Depots). Für die Säule 3a: die Vorsorgekonten.
    var accounts: [Account]? = nil
    var unitLabel = "Depots"
    /// Säule 3a hat einen eigenen Seitenkopf – dort nur die Aufteilung zeigen.
    var showHero = true

    var body: some View {
        let list = accounts ?? model.portfolioAccounts
        let summaries = list.map { (account: $0, summary: model.portfolio($0)) }
        let base = model.base
        let total = summaries.reduce(Money.zero(base)) { $0 + $1.summary.total }
        let invested = summaries.reduce(Money.zero(base)) { $0 + $1.summary.invested }
        let gain = summaries.reduce(Money.zero(base)) { $0 + $1.summary.unrealizedGain }
        let realized = summaries.reduce(Money.zero(base)) { $0 + $1.summary.realizedGain }
        let dividends = summaries.reduce(Money.zero(base)) { $0 + $1.summary.dividends }
        let cash = summaries.reduce(Money.zero(base)) { $0 + $1.summary.cash }
        let positions = summaries.flatMap(\.summary.positions)
        let byClass = group(positions) { $0.isCash ? AssetClass.cash.label : $0.assetClass.label }
        VStack(alignment: .leading, spacing: Theme.gap) {
            if showHero {
                PageHero(label: summaries.count == 1 ? "Depotwert · \(summaries[0].account.name)" : "Depotwert · \(summaries.count) \(unitLabel)", value: total.formatted(fractionDigits: 0)) {
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        if invested.isPositive {
                            HeroChip("\(gain.formatted(signed: true, fractionDigits: 0)) · \((gain.decimalValue / invested.decimalValue).percentString())",
                                     gain.isNegative ? "arrow.down.right" : "arrow.up.right", gain.isNegative ? Theme.negative : Theme.positive)
                        }
                        if !(dividends + realized).isZero {
                            HeroChip("Dividenden & Verkäufe \((dividends + realized).compact)", "banknote", Theme.gold)
                        }
                        if !cash.isZero { HeroChip("Cash \(cash.compact)", "dollarsign.circle") }
                        HeroChip("Kurse \(model.lastMarketRefreshText)", "clock")
                    }
                    if !byClass.isEmpty {
                        SplitBar(items: byClass).padding(.top, 8)
                    }
                } trailing: {
                    HeroSparkline(points: model.balanceHistory(list), caption: "Depotwert per Monatsende")
                }
            }
            if !positions.isEmpty {
                Panel(title: "Aufteilung", subtitle: invested.isPositive ? "Investiert \(invested.compact) · Wert \(total.compact)" : nil) {
                    VStack(alignment: .leading, spacing: 18) {
                        if !showHero { SplitBar(title: "Nach Anlageklasse", items: byClass) }
                        SplitBar(title: "Nach Währung", items: group(positions) { $0.marketValue.currency })
                        if summaries.count > 1 {
                            SplitBar(title: accounts == nil ? "Nach Depot" : "Nach Konto",
                                     items: summaries.map { SplitBar.Item(id: $0.account.name, value: $0.summary.total.doubleValue) })
                        }
                        GainBars(positions: positions.filter { !$0.isCash })
                    }
                }
            }
        }
    }

    private func group(_ positions: [PositionState], by key: (PositionState) -> String) -> [SplitBar.Item] {
        var dict: [String: Double] = [:]
        for p in positions { dict[key(p), default: 0] += p.marketValueBase?.doubleValue ?? 0 }
        return dict.filter { $0.value > 0 }.sorted { $0.value > $1.value }.map { SplitBar.Item(id: $0.key, value: $0.value) }
    }
}

struct AllocationChart: View {
    let title: String
    let items: [(String, Double)]

    var body: some View {
        let total = items.reduce(0) { $0 + $1.1 }
        Panel(title: title) {
            if items.isEmpty {
                Text("Keine Daten").foregroundStyle(.secondary).frame(height: 140)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    Chart(Array(items.enumerated()), id: \.offset) { _, item in
                        SectorMark(angle: .value("Wert", item.1), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(by: .value("Gruppe", item.0))
                    }
                    .chartLegend(.hidden)
                    .chartForegroundStyleScale(range: Theme.chart)
                    .frame(width: 120, height: 120)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(items.prefix(6).enumerated()), id: \.offset) { index, item in
                            HStack(spacing: 6) {
                                Circle().fill(Theme.chart[index % Theme.chart.count]).frame(width: 8, height: 8)
                                Text(item.0).font(.callout).lineLimit(1)
                                Spacer()
                                Text(total > 0 ? "\(Int((item.1 / total * 100).rounded())) %" : "–").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PortfolioHistoryChart: View {
    @Environment(AppModel.self) private var model
    var accounts: [Account]? = nil

    var body: some View {
        let current = model.today.yearMonth
        let first = model.firstDataMonth ?? current
        let months = YearMonth.range(model.clampToStart(max(current.adding(-11), first)), current)
        let points = months.map { m -> ChartPoint in
            let date = m == current ? model.today : m.lastDay
            var acc = MoneyAccumulator(converter: model.converter)
            for a in accounts ?? model.portfolioAccounts {
                acc.add(BalanceEngine.balance(of: a, at: date, snapshots: model.snapshots, transactions: model.balanceTransactions).balance)
            }
            return ChartPoint(date: m.chartDate, label: m.shortName, value: acc.total.doubleValue)
        }
        let trimmed = Array(points.drop { $0.value == 0 })
        if trimmed.count >= 2 {
            Panel(title: accounts == nil ? "Entwicklung des Depotwerts" : "Entwicklung des Vorsorgevermögens",
                  subtitle: "Summe per Monatsende (Stände aus Auszügen und Kursen)") {
                Chart(trimmed) { p in
                    AreaMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                        .foregroundStyle(LinearGradient(colors: [Theme.brand.opacity(0.25), Theme.brand.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                        .foregroundStyle(Theme.brand).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
                }
                .frame(height: 200)
            }
        }
    }
}

// MARK: - Depot

struct TradeContext: Identifiable {
    let id = UUID()
    let account: Account
    var securityID: UUID?
    var type: InvestmentTxType
}

/// Depot mit bearbeitbarer Positionstabelle.
struct DepotPanel: View {
    @Environment(AppModel.self) private var model
    let account: Account
    @State private var detail: PositionState?
    @Environment(\.layoutWidth) private var layoutWidth
    private var compact: Bool { layoutWidth < 1150 }
    @State private var trade: TradeContext?
    @State private var addPosition = false

    var body: some View {
        let summary = model.portfolio(account)
        VStack(alignment: .leading, spacing: 14) {
            header(summary)
            if summary.positions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(account.type.isRetirement
                         ? "Noch keine Fonds erfasst. Füge deine 3a-Fonds hinzu (Name oder ISIN, Anteile) oder importiere einen Vermögensausweis mit Positionen – dann verfolgt die App Kurse, Gewinn und Aufteilung."
                         : (summary.baseSnapshot == nil
                            ? "Noch keine Positionen. Importiere einen Positionsauszug oder füge Positionen hinzu."
                            : "Der letzte Stand enthält keine Positionen."))
                        .foregroundStyle(.secondary)
                    Button("Position hinzufügen") { addPosition = true }.buttonStyle(.borderedProminent)
                }
            } else {
                positionsGrid(summary)
            }
            recentTransactions
        }
        .card()
        .sheet(item: $detail) { PositionDetailSheet(account: account, positionID: $0.id) }
        .sheet(item: $trade) { TradeSheet(context: $0) }
        .sheet(isPresented: $addPosition) { AddPositionSheet(account: account) }
    }

    private func header(_ summary: PortfolioSummary) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: account.type.symbol)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Theme.brand, Theme.brandDeep], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(.title3.weight(.semibold))
                Text(stateText(summary)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                // Ohne erfasste Positionen (z. B. 3a nur mit Saldo): Stand gemäss Auszug statt CHF 0
                let shown = summary.positions.isEmpty
                    ? (model.balances(at: model.today).first { $0.account.id == account.id }?.balance ?? summary.total) : summary.total
                Text(shown.formatted()).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                if summary.invested.isPositive {
                    Text("\(summary.unrealizedGain.formatted(signed: true)) · \(summary.unrealizedPercent?.percentString() ?? "–")")
                        .font(.callout.weight(.medium)).monospacedDigit()
                        .foregroundStyle(summary.unrealizedGain.isNegative ? Theme.negative : Theme.positive)
                }
            }
            Menu {
                Button("Position hinzufügen …") { addPosition = true }
                Button("Kauf erfassen …") { trade = TradeContext(account: account, type: .buy) }
                Button("Verkauf erfassen …") { trade = TradeContext(account: account, type: .sell) }
                Button("Dividende erfassen …") { trade = TradeContext(account: account, type: .dividend) }
                Button("Einzahlung / Auszahlung …") { trade = TradeContext(account: account, type: .deposit) }
                Divider()
                Button("Auszug importieren") { model.selection = .importDocs }
                Button("Kurse aktualisieren") { Task { await model.refreshMarketData(manual: true) } }
            } label: { Label("Bearbeiten", systemImage: "plus.circle") }
            .menuStyle(.borderedButton).fixedSize()
        }
    }

    private func stateText(_ s: PortfolioSummary) -> String {
        var parts: [String] = []
        if let inst = model.institutions.first(where: { $0.id == account.institutionID }) { parts.append(inst.name) }
        if let base = s.baseSnapshot {
            parts.append(base.editNote != nil ? "zuletzt bearbeitet \(base.date.swissFormatted)" : "Stand gemäss Auszug \(base.date.swissFormatted)")
        }
        let pending = PortfolioCalculator.pendingTransactions(model.investmentTransactions.filter { $0.accountID == account.id }, after: s.baseSnapshot).count
        if pending > 0 { parts.append("\(pending) Transaktionen seither eingerechnet") }
        if !s.unconvertible.isEmpty { parts.append("Wechselkurs fehlt: \(s.unconvertible.joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }

    /// Positionen als Kacheln: Name, Wert gross, Gewinn als farbige Pille, Anteil als Balken.
    private func positionsGrid(_ summary: PortfolioSummary) -> some View {
        let securities = summary.positions.filter { !$0.isCash }
            .sorted { ($0.marketValueBase?.minorUnits ?? 0) > ($1.marketValueBase?.minorUnits ?? 0) }
        let cash = summary.positions.filter(\.isCash)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 12)], spacing: 12) {
            ForEach(Array(securities.enumerated()), id: \.element.id) { index, p in
                PositionTile(position: p, color: Theme.chart[index % Theme.chart.count], today: model.today,
                             open: { detail = p },
                             trade: { type in trade = TradeContext(account: account, securityID: p.securityID, type: type) },
                             remove: { model.removePosition(account, position: p) })
            }
            ForEach(cash) { p in
                VStack(alignment: .leading, spacing: 10) {
                    Label("Liquidität im Depot", systemImage: "dollarsign.circle").font(.system(size: 14, weight: .semibold))
                    InlineMoneyField(value: p.marketValue, width: 160) { model.setCash(account, amount: $0) }
                    HStack(spacing: 8) {
                        HBar(fraction: p.weight, color: Theme.gold, height: 5, showTrack: true)
                        Text("\(Int((p.weight * 100).rounded())) %").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(Theme.gold.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
            }
        }
    }

    private func positionsTable(_ summary: PortfolioSummary) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                Text("Wertschrift"); Text("Anzahl").gridColumnAlignment(.trailing); Text("Kurs").gridColumnAlignment(.trailing)
                Text("Wert").gridColumnAlignment(.trailing)
                if !compact { Text("Einstand").gridColumnAlignment(.trailing) }
                Text("Gewinn / Verlust").gridColumnAlignment(.trailing)
                if !compact { Text("Anteil") }
                Text("")
            }
            .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.bottom, 6)
            ForEach(summary.positions) { p in
                Divider().gridCellColumns(compact ? 6 : 8)
                if p.isCash { cashRow(p) } else { positionRow(p) }
            }
        }
    }

    private func positionRow(_ p: PositionState) -> some View {
        GridRow {
            Button { detail = p } label: {
                VStack(alignment: .leading, spacing: 4) {
                    // Name gross – die ISIN steht nur klein darunter
                    Text(p.displayName).font(.system(size: 15, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if let sym = p.symbol {
                            Text(sym).font(.caption2.weight(.semibold)).foregroundStyle(Theme.brand)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Theme.subtle, in: Capsule())
                        } else {
                            Text("kein Ticker").font(.caption2.weight(.semibold)).foregroundStyle(Theme.warning)
                        }
                        if let isin = p.isin { Text(isin).font(.caption2).monospaced().foregroundStyle(.tertiary).lineLimit(1) }
                        if !compact { Text(p.assetClass.label).font(.caption2).foregroundStyle(.secondary) }
                    }
                    if compact {
                        HStack(spacing: 8) {
                            HBar(fraction: p.weight, color: Theme.brand, height: 4).frame(width: 60)
                            Text("\(Int((p.weight * 100).rounded())) % · Einstand \(p.costBasis.map { $0.formatted(currencyCode: false) } ?? "–")")
                                .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minWidth: compact ? 180 : 240, maxWidth: 340, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            InlineDecimalField(value: p.quantity, width: 90) { model.setQuantity(account, position: p, quantity: $0) }
            VStack(alignment: .trailing, spacing: 2) {
                Text(p.price.map { "\(p.priceCurrency) \(MoneyFormat.string($0))" } ?? "–").monospacedDigit()
                HStack(spacing: 4) {
                    if let c = p.priceChange {
                        Text(c.percentString(digits: 2)).foregroundStyle(c < 0 ? Theme.negative : Theme.positive)
                    }
                    Text(p.priceDate.map { $0 == model.today ? "heute" : $0.swissFormatted } ?? "")
                        .foregroundStyle(p.isStale(asOf: model.today) ? Theme.warning : .secondary)
                }
                .font(.caption2).monospacedDigit()
            }
            MoneyText(money: p.marketValue)
            if !compact {
                Text(p.costBasis.map { $0.formatted(currencyCode: false) } ?? "–").monospacedDigit().foregroundStyle(.secondary)
            }
            VStack(alignment: .trailing, spacing: 2) {
                if let g = p.unrealizedGain {
                    MoneyText(money: g, signed: true, colored: true)
                    Text(p.unrealizedPercent?.percentString() ?? "").font(.caption2).monospacedDigit()
                        .foregroundStyle(g.isNegative ? Theme.negative : Theme.positive)
                } else {
                    Text("Einstand fehlt").font(.caption).foregroundStyle(.tertiary)
                }
            }
            if !compact {
                HBar(fraction: p.weight, color: Theme.brand, height: 6).frame(width: 70)
                    .help("\(Int((p.weight * 100).rounded())) % des Depots")
            }
            Menu {
                Button("Details und bearbeiten …") { detail = p }
                Button("Kauf erfassen …") { trade = TradeContext(account: account, securityID: p.securityID, type: .buy) }
                Button("Verkauf erfassen …") { trade = TradeContext(account: account, securityID: p.securityID, type: .sell) }
                Button("Dividende erfassen …") { trade = TradeContext(account: account, securityID: p.securityID, type: .dividend) }
                Divider()
                Button("Position entfernen", role: .destructive) { model.removePosition(account, position: p) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.vertical, 8)
    }

    private func cashRow(_ p: PositionState) -> some View {
        GridRow {
            HStack(spacing: 6) {
                Image(systemName: "dollarsign.circle").foregroundStyle(Theme.brand)
                Text("Liquidität").font(.callout.weight(.medium))
            }
            Text("")
            Text("")
            InlineMoneyField(value: p.marketValue, width: 120) { model.setCash(account, amount: $0) }
            if !compact { Text("") }
            Text("")
            if !compact { HBar(fraction: p.weight, color: Theme.gold, height: 6).frame(width: 70) }
            Text("")
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var recentTransactions: some View {
        let txs = model.investmentTransactions.filter { $0.accountID == account.id }.sorted { $0.date > $1.date }
        if !txs.isEmpty {
            DisclosureGroup("Transaktionen (\(txs.count))") {
                ForEach(txs.prefix(30)) { t in
                    HStack {
                        Text(t.date.swissFormatted).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
                        Text(t.type.label).frame(width: 90, alignment: .leading)
                        Text(t.securityID.flatMap { id in model.securities.first { $0.id == id }?.name } ?? "–").lineLimit(1)
                        Spacer()
                        if t.quantity != 0 { Text("\(t.quantity.quantityString) Stk.").monospacedDigit().foregroundStyle(.secondary) }
                        MoneyText(money: t.grossAmount)
                        Button(role: .destructive) { model.deleteTrade(t, account: account) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    .font(.callout)
                }
            }
            .font(.callout)
        }
    }
}

// MARK: - Position im Detail

struct PositionDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    let positionID: String
    @State private var trade: TradeContext?
    @State private var findTicker: Security?

    var body: some View {
        let summary = model.portfolio(account)
        let p = summary.positions.first { $0.id == positionID }
        VStack(spacing: 0) {
            if let p {
                content(p)
            } else {
                ContentUnavailableView("Position nicht mehr vorhanden", systemImage: "tray")
            }
            Divider()
            HStack {
                if let p {
                    Button("Kauf") { trade = TradeContext(account: account, securityID: p.securityID, type: .buy) }
                    Button("Verkauf") { trade = TradeContext(account: account, securityID: p.securityID, type: .sell) }
                    Button("Dividende") { trade = TradeContext(account: account, securityID: p.securityID, type: .dividend) }
                }
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 760, height: 720)
        .sheet(item: $trade) { TradeSheet(context: $0) }
        .sheet(item: $findTicker) { TickerFinder(security: $0) }
    }

    private func content(_ p: PositionState) -> some View {
        let security = p.securityID.flatMap { id in model.securities.first { $0.id == id } }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.displayName).font(.title2.bold())
                    HStack(spacing: 8) {
                        if let sym = p.symbol { Text(sym).font(.callout.weight(.semibold)).foregroundStyle(Theme.brand) }
                        Text(p.assetClass.label).foregroundStyle(.secondary)
                        if let isin = p.isin { Text("ISIN \(isin)").font(.caption).foregroundStyle(.tertiary).textSelection(.enabled) }
                    }
                }
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Wert", value: p.marketValue.formatted(), detail: p.marketValueBase.flatMap { $0.currency != p.marketValue.currency ? $0.formatted() : nil })
                    KPI(title: "Gewinn / Verlust", value: p.unrealizedGain?.formatted(signed: true) ?? "–",
                        detail: p.unrealizedPercent?.percentString(), warning: p.unrealizedGain?.isNegative ?? false)
                    KPI(title: "Dividenden", value: p.dividends.formatted(), detail: p.realizedGain.isZero ? nil : "realisiert \(p.realizedGain.formatted(signed: true))")
                }
                Form {
                    Section("Bestand") {
                        LabeledContent("Anzahl") { InlineDecimalField(value: p.quantity, width: 140) { model.setQuantity(account, position: p, quantity: $0) } }
                        LabeledContent("Einstandswert total") {
                            InlineMoneyField(value: p.costBasis ?? .zero(p.marketValue.currency), width: 140) { model.setCostBasis(account, position: p, total: $0.isZero ? nil : $0) }
                        }
                        LabeledContent("Ø Kaufkurs", value: p.averageCost.map { "\(p.marketValue.currency) \(MoneyFormat.string($0))" } ?? "–")
                        LabeledContent("Aktueller Kurs") {
                            Text("\(p.price.map { "\(p.priceCurrency) \(MoneyFormat.string($0))" } ?? "–")  \(p.priceDate?.swissFormatted ?? "") · \(p.priceSource ?? "")")
                                .foregroundStyle(p.isStale(asOf: model.today) ? Theme.warning : .primary)
                        }
                    }
                    if let sec = security {
                        Section("Wertschrift") {
                            SecurityEditor(security: sec) { findTicker = $0 }
                        }
                    }
                }
                .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 420)
                if let sid = p.securityID { PriceHistory(securityID: sid) }
            }
            .padding(24)
        }
    }
}

struct PriceHistory: View {
    @Environment(AppModel.self) private var model
    let securityID: UUID

    var body: some View {
        let quotes = model.quotes.filter { $0.securityID == securityID }.sorted { $0.date < $1.date }
        let byDay = Dictionary(grouping: quotes, by: \.date).compactMap { $0.value.max { $0.recordedAt < $1.recordedAt } }.sorted { $0.date < $1.date }
        if byDay.count >= 2 {
            Panel(title: "Kursverlauf", subtitle: "\(byDay.count) Kurse seit \(byDay.first!.date.swissFormatted)") {
                Chart(byDay) { q in
                    LineMark(x: .value("Datum", q.date.date()), y: .value(q.currency, q.price.doubleValue))
                        .foregroundStyle(Theme.brand).interpolationMethod(.monotone)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 160)
            }
        }
    }
}

// MARK: - Transaktion erfassen

struct TradeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let context: TradeContext
    @State private var type: InvestmentTxType = .buy
    @State private var securityID: UUID?
    @State private var date = LocalDate.today()
    @State private var quantity: Decimal = 0
    @State private var price: Decimal = 0
    @State private var amount = Money.zero()
    @State private var fee = Money.zero()
    @State private var amountKey = UUID()

    private var currency: String {
        if type.isExternalFlow { return context.account.currency }
        return model.securities.first { $0.id == securityID }?.currency ?? context.account.currency
    }
    private var needsSecurity: Bool { [InvestmentTxType.buy, .sell, .dividend, .distribution].contains(type) }
    private var usesQuantity: Bool { type == .buy || type == .sell }
    private var gross: Money { usesQuantity ? Money(quantity * price, currency: currency) : Money(minorUnits: amount.minorUnits, currency: currency) }

    var body: some View {
        let held = model.portfolio(context.account).positions.filter { !$0.isCash }
        Form {
            Picker("Art", selection: $type) {
                ForEach([InvestmentTxType.buy, .sell, .dividend, .fee, .deposit, .withdrawal, .withholdingTax], id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if needsSecurity {
                Picker("Wertschrift", selection: $securityID) {
                    Text("Bitte wählen").tag(UUID?.none)
                    ForEach(held.compactMap(\.securityID), id: \.self) { id in
                        Text(model.securities.first { $0.id == id }?.name ?? "?").tag(UUID?.some(id))
                    }
                    let others = model.securities.filter { s in !held.contains { $0.securityID == s.id } }
                    if !others.isEmpty {
                        Divider()
                        ForEach(others) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                if type == .sell, let p = held.first(where: { $0.securityID == securityID }) {
                    Text("Im Bestand: \(p.quantity.quantityString) Stück").font(.caption).foregroundStyle(.secondary)
                }
            }
            LocalDatePicker(title: "Datum", date: $date)
            if usesQuantity {
                LabeledContent("Anzahl") { InlineDecimalField(value: quantity, width: 120) { quantity = $0 } }
                LabeledContent("Kurs pro Stück (\(currency))") { InlineDecimalField(value: price, width: 120) { price = $0 } }
                LabeledContent("Betrag", value: gross.formatted())
            } else {
                LabeledContent("Betrag (\(currency))") { InlineMoneyField(value: amount, width: 140) { amount = $0 }.id(amountKey) }
            }
            if type != .fee && type != .withholdingTax {
                LabeledContent("Gebühren / Courtage") { InlineMoneyField(value: fee, width: 140) { fee = $0 } }
            }
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Erfassen") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }
        .formStyle(.grouped)
        .frame(width: 600)
        .padding()
        .onAppear {
            type = context.type
            securityID = context.securityID
            if let sid = context.securityID, let p = held.first(where: { $0.securityID == sid }), let pr = p.price { price = pr }
        }
    }

    private var valid: Bool {
        if needsSecurity && securityID == nil { return false }
        if usesQuantity { return quantity > 0 && price > 0 }
        return amount.isPositive
    }

    private func save() {
        let t = InvestmentTransaction(accountID: context.account.id, securityID: needsSecurity ? securityID : nil, date: date, type: type,
                                      quantity: usesQuantity ? quantity : 0, pricePerUnit: usesQuantity ? price : nil, grossAmount: gross,
                                      fee: Money(minorUnits: fee.minorUnits, currency: currency))
        model.recordTrade(t, account: context.account)
        dismiss()
    }
}

// MARK: - Position hinzufügen

struct AddPositionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var name = ""
    @State private var symbol = ""
    @State private var isin = ""
    @State private var currency = "CHF"
    @State private var assetClass: AssetClass = .other
    @State private var classChosen = false
    @State private var quantity: Decimal = 0
    @State private var averagePrice: Decimal = 0
    @State private var currentPrice: Decimal = 0
    @State private var picked: Listing?
    @State private var manual = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Position hinzufügen").font(.title2.bold())
            if picked == nil && !manual {
                ListingPicker(preferredCurrency: account.currency) { pick($0) }
                Button("Ohne Suche manuell erfassen") { manual = true }.buttonStyle(.link)
            } else {
                if let p = picked { ListingSummary(listing: p) { picked = nil } }
                Form {
                    Section("Wertschrift") {
                        TextField("Name", text: $name)
                            .onChange(of: name) { _, n in
                                if !classChosen { assetClass = AssetClassifier.classify(name: n, isin: isin, symbol: symbol) }
                            }
                        TextField("Ticker (für automatische Kurse)", text: $symbol)
                        TextField("ISIN (optional)", text: $isin)
                        Picker("Handelswährung", selection: $currency) {
                            ForEach(["CHF", "USD", "EUR", "GBP", "JPY", "CAD", "SEK", "HKD"], id: \.self) { Text($0).tag($0) }
                        }
                        Picker("Anlageklasse", selection: Binding(get: { assetClass }, set: { assetClass = $0; classChosen = true })) {
                            ForEach(AssetClass.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                    }
                    Section("Bestand") {
                        LabeledContent("Anzahl") { InlineDecimalField(value: quantity, width: 130) { quantity = $0 } }
                        LabeledContent("Ø Kaufkurs in \(currency) (optional)") { InlineDecimalField(value: averagePrice, width: 130) { averagePrice = $0 } }
                        LabeledContent("Aktueller Kurs in \(currency)") { InlineDecimalField(value: currentPrice, width: 130) { currentPrice = $0 } }
                        if quantity > 0 && currentPrice > 0 {
                            LabeledContent("Wert", value: Money(quantity * currentPrice, currency: currency).formatted())
                        }
                    }
                }
                .formStyle(.grouped)
            }
            Spacer(minLength: 0)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Hinzufügen") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || quantity <= 0)
            }
        }
        .padding(22)
        .frame(width: 760, height: 760)
    }

    private func pick(_ l: Listing) {
        picked = l
        name = l.name
        symbol = l.symbol
        isin = l.isin ?? ""
        if let c = l.currency { currency = c }
        if let p = l.price { currentPrice = p }
        switch l.typeLabel {
        case "ETF": assetClass = .etf
        case "Aktie": assetClass = .equity
        case "Fonds": assetClass = .fund
        case "Krypto": assetClass = .crypto
        default: assetClass = AssetClassifier.classify(name: l.name, isin: l.isin, symbol: l.symbol)
        }
        classChosen = true
    }

    private func save() {
        let sec = Security(name: name.trimmingCharacters(in: .whitespaces), isin: isin.isEmpty ? nil : isin.uppercased(),
                           symbol: symbol.isEmpty ? nil : symbol.uppercased(), currency: currency, assetClass: assetClass)
        model.addPosition(account, security: sec, quantity: quantity, averagePrice: averagePrice > 0 ? averagePrice : nil,
                          currentPrice: currentPrice > 0 ? currentPrice : nil)
        dismiss()
        if sec.symbol != nil { Task { await model.refreshMarketData(manual: false) } }
    }
}

/// Suche nach Wertschriften mit allen Handelsplätzen: Börse, Währung und aktueller Kurs auf einen Blick.
struct ListingPicker: View {
    @Environment(AppModel.self) private var model
    let preferredCurrency: String
    var initialTerm: String = ""
    let onPick: (Listing) -> Void
    @State private var term = ""
    @State private var results: [Listing] = []
    @State private var searching = false
    @State private var searched = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Name, ISIN oder Ticker – z. B. Vanguard All-World, IE00BK5BQT80, AAPL", text: $term)
                    .textFieldStyle(.roundedBorder).onSubmit(search)
                Button("Suchen", action: search).buttonStyle(.borderedProminent).disabled(term.trimmingCharacters(in: .whitespaces).count < 2 || searching)
            }
            Text("Dieselbe Wertschrift wird oft an mehreren Börsen in verschiedenen Währungen gehandelt. Wähle den Handelsplatz, an dem du gekauft hast – er steht auf deiner Abrechnung (z. B. SIX Swiss Exchange in CHF).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if searching {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Suche Handelsplätze, Währungen und Kurse …").foregroundStyle(.secondary) }
            } else if searched && results.isEmpty {
                Text("Nichts gefunden. Tipp: mit der ISIN suchen – sie steht auf jeder Abrechnung.").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups, id: \.key) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title).font(.system(size: 15, weight: .semibold))
                                HStack(spacing: 8) {
                                    if let isin = group.isin { Text(isin).font(.caption2).monospaced().foregroundStyle(.tertiary) }
                                    if !group.type.isEmpty { Text(group.type).font(.caption2).foregroundStyle(.secondary) }
                                    Text("\(group.items.count) Handelsplätze").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
                            ForEach(group.items) { l in
                                Divider()
                                row(l)
                            }
                        }
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardBorder))
                    }
                }
            }
        }
        .onAppear { if term.isEmpty { term = initialTerm; if !term.isEmpty { search() } } }
    }

    private struct Group { let key: String; let title: String; let isin: String?; let type: String; let items: [Listing] }

    private var groups: [Group] {
        var order: [String] = []
        var dict: [String: [Listing]] = [:]
        for l in results {
            let key = l.isin ?? l.name.uppercased()
            if dict[key] == nil { order.append(key) }
            dict[key, default: []].append(l)
        }
        return order.map { key in
            let items = dict[key]!.sorted { a, b in
                let pa = a.currency == preferredCurrency ? 0 : 1, pb = b.currency == preferredCurrency ? 0 : 1
                if pa != pb { return pa < pb }
                let sa = a.exchange.contains("SIX") ? 0 : 1, sb = b.exchange.contains("SIX") ? 0 : 1
                if sa != sb { return sa < sb }
                return (a.price != nil ? 0 : 1) < (b.price != nil ? 0 : 1)
            }
            let title = items.map(\.name).max { $0.count < $1.count } ?? key
            return Group(key: key, title: title, isin: items.first?.isin, type: items.first?.typeLabel ?? "", items: items)
        }
    }

    private func row(_ l: Listing) -> some View {
        HStack(spacing: 12) {
            Text(l.symbol).font(.callout.weight(.semibold)).foregroundStyle(Theme.brand)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Theme.subtle, in: Capsule())
                .frame(width: 120, alignment: .leading)
            Text(l.exchange.isEmpty ? "Börse unbekannt" : l.exchange).frame(width: 170, alignment: .leading)
            Text(l.currency ?? "?").font(.callout.weight(.bold)).monospaced()
                .foregroundStyle(l.currency == preferredCurrency ? Color.white : Color.primary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(l.currency == preferredCurrency ? Theme.positive : Theme.subtle, in: RoundedRectangle(cornerRadius: 5))
            Text(l.price.map { MoneyFormat.string($0) } ?? "kein Kurs").monospacedDigit()
                .foregroundStyle(l.price == nil ? .secondary : .primary).frame(width: 100, alignment: .trailing)
            if let warning = warning(l) {
                Label(warning, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
            } else if l.currency == preferredCurrency {
                Text("passt zu deinem Depot").font(.caption).foregroundStyle(Theme.positive)
            }
            Spacer()
            Button("Wählen") { onPick(l) }.buttonStyle(.bordered)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// Warnung bei veraltetem oder stark abweichendem Kurs (typisch für wenig gehandelte Börsen).
    private func warning(_ l: Listing) -> String? {
        if let t = l.priceTime, Date().timeIntervalSince(t) > 10 * 24 * 3600 { return "Kurs veraltet – wenig gehandelt" }
        guard let p = l.price, let c = l.currency else { return nil }
        let peers = results.filter { $0.currency == c && ($0.isin ?? $0.name) == (l.isin ?? l.name) }.compactMap(\.price).sorted()
        guard peers.count >= 3 else { return nil }
        let median = peers[peers.count / 2]
        guard median > 0 else { return nil }
        let deviation = abs(((p - median) / median).doubleValue)
        return deviation > 0.2 ? "Kurs auffällig – wenig gehandelt" : nil
    }

    private func search() {
        let q = term.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        searching = true
        Task {
            results = await model.searchListings(q)
            searching = false
            searched = true
        }
    }
}

/// Gewählter Handelsplatz als kompakte Zusammenfassung.
struct ListingSummary: View {
    let listing: Listing
    let change: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(listing.name).font(.headline)
                Text("\(listing.symbol) · \(listing.exchange) · \(listing.currency ?? "?")" + (listing.price.map { " · Kurs \(MoneyFormat.string($0))" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Anderen Handelsplatz wählen", action: change).buttonStyle(.link)
        }
        .padding(12)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Ticker suchen

/// Tickersymbol per ISIN oder Name suchen. Gesendet wird nur der Suchbegriff (ISIN/Name).
struct TickerFinder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let security: Security
    @State private var manual = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Handelsplatz für „\(security.name)“").font(.title3.bold())
                Text("Aktuell: \(security.symbol ?? "kein Ticker") · Währung \(security.currency)").font(.callout).foregroundStyle(.secondary)
            }
            ListingPicker(preferredCurrency: security.currency, initialTerm: security.isin ?? security.name) { apply($0) }
            HStack {
                TextField("oder Ticker direkt eingeben", text: $manual).textFieldStyle(.roundedBorder).frame(width: 220)
                Button("Übernehmen") { applyManual() }.disabled(manual.isEmpty)
                Spacer()
                Button("Schliessen") { dismiss() }
            }
        }
        .padding(22)
        .frame(width: 780, height: 620)
        .onAppear { manual = security.symbol ?? "" }
    }

    private func apply(_ l: Listing) {
        var s = model.securities.first { $0.id == security.id } ?? security
        s.symbol = l.symbol
        if let c = l.currency { s.currency = c }        // Währung des gewählten Handelsplatzes
        if s.isin == nil { s.isin = l.isin }
        model.updateSecurity(s)
        dismiss()
        Task { await model.refreshMarketData(manual: true) }
    }

    private func applyManual() {
        var s = model.securities.first { $0.id == security.id } ?? security
        s.symbol = manual.trimmingCharacters(in: .whitespaces).uppercased()
        model.updateSecurity(s)
        dismiss()
        Task { await model.refreshMarketData(manual: true) }
    }
}

/// Stammdaten einer Wertschrift bearbeiten (eigene Kopie, gespeichert mit „Übernehmen“).
struct SecurityEditor: View {
    @Environment(AppModel.self) private var model
    let security: Security
    let findTicker: (Security) -> Void
    @State private var draft: Security

    init(security: Security, findTicker: @escaping (Security) -> Void) {
        self.security = security
        self.findTicker = findTicker
        _draft = State(initialValue: security)
    }

    var body: some View {
        TextField("Name", text: $draft.name)
        LabeledContent("Ticker") {
            HStack {
                Text(draft.symbol ?? "fehlt – keine automatischen Kurse").foregroundStyle(draft.symbol == nil ? Theme.warning : .primary)
                Button(draft.symbol == nil ? "Ticker suchen …" : "Ändern …") { findTicker(security) }
            }
        }
        TextField("ISIN", text: Binding(get: { draft.isin ?? "" }, set: { draft.isin = $0.isEmpty ? nil : $0.uppercased() }))
        Picker("Anlageklasse", selection: $draft.assetClass) { ForEach(AssetClass.allCases, id: \.self) { Text($0.label).tag($0) } }
        Picker("Handelswährung", selection: $draft.currency) {
            ForEach(["CHF", "USD", "EUR", "GBP", "JPY", "CAD", "SEK", "NOK", "DKK", "HKD", "AUD"], id: \.self) { Text($0).tag($0) }
        }
        if draft != security {
            HStack {
                Spacer()
                Button("Verwerfen") { draft = security }
                Button("Übernehmen") { model.updateSecurity(draft) }.buttonStyle(.borderedProminent)
            }
        }
    }
}


/// Eine Position als Kachel.
struct PositionTile: View {
    let position: PositionState
    let color: Color
    let today: LocalDate
    let open: () -> Void
    let trade: (InvestmentTxType) -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        let p = position
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.displayName).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    HStack(spacing: 6) {
                        if let sym = p.symbol {
                            Text(sym).font(.caption2.weight(.semibold)).foregroundStyle(Theme.brand)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.subtle, in: Capsule())
                        } else {
                            Text("kein Ticker").font(.caption2.weight(.semibold)).foregroundStyle(Theme.warning)
                        }
                        Text(p.assetClass.label).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Menu {
                    Button("Details und bearbeiten …", action: open)
                    Button("Kauf erfassen …") { trade(.buy) }
                    Button("Verkauf erfassen …") { trade(.sell) }
                    Button("Dividende erfassen …") { trade(.dividend) }
                    Divider()
                    Button("Position entfernen", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(p.marketValue.formatted(fractionDigits: 0))
                    .font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 6)
                if let g = p.unrealizedGain {
                    Text("\(g.formatted(currencyCode: false, signed: true, fractionDigits: 0)) · \(p.unrealizedPercent?.percentString() ?? "")")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(g.isNegative ? Theme.negative : Theme.positive)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((g.isNegative ? Theme.negative : Theme.positive).opacity(0.12), in: Capsule())
                        .lineLimit(1).fixedSize()
                } else {
                    Text("Einstand fehlt").font(.caption).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 6) {
                Text("\(p.quantity.quantityString) × \(p.price.map { "\(p.priceCurrency) \(MoneyFormat.string($0))" } ?? "–")")
                if let c = p.priceChange {
                    Text(c.percentString(digits: 2)).foregroundStyle(c < 0 ? Theme.negative : Theme.positive)
                }
                Text(p.priceDate.map { $0 == today ? "heute" : $0.swissFormatted } ?? "")
                    .foregroundStyle(p.isStale(asOf: today) ? Theme.warning : .secondary)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 8) {
                HBar(fraction: p.weight, color: color, height: 5, showTrack: true)
                Text("\(Int((p.weight * 100).rounded())) % des Depots").font(.caption2).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hovering ? color.opacity(0.6) : Theme.cardBorder))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
        .help("Klicken für Details, Anzahl und Kurs")
    }
}

/// Gewinn/Verlust je Position als waagrechte Balken (grün/rot).
struct GainBars: View {
    let positions: [PositionState]

    var body: some View {
        let items = positions.compactMap { p in p.unrealizedGain.map { (name: p.displayName, gain: $0) } }
            .sorted { $0.gain.minorUnits > $1.gain.minorUnits }
        let maxAbs = items.map { abs($0.gain.doubleValue) }.max() ?? 0
        VStack(alignment: .leading, spacing: 8) {
            Text("Gewinn / Verlust je Position").font(.subheadline.weight(.semibold))
            if items.isEmpty || maxAbs == 0 {
                Text("Für Gewinn und Verlust fehlt der Einstand – in den Details einer Position nachtragen.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 10) {
                        Text(item.name).font(.caption).lineLimit(1).frame(width: 180, alignment: .leading)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(item.gain.isNegative ? Theme.negative : Theme.positive)
                                .frame(width: max(3, geo.size.width * CGFloat(abs(item.gain.doubleValue) / maxAbs)))
                        }
                        .frame(height: 10)
                        Text(item.gain.formatted(signed: true, fractionDigits: 0)).font(.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(item.gain.isNegative ? Theme.negative : Theme.positive)
                            .frame(width: 110, alignment: .trailing)
                    }
                }
            }
        }
    }
}
