import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore
import FinanceMarket

struct InvestmentsView: View {
    @Environment(AppModel.self) private var model
    @State private var accountID: UUID?
    @State private var showTrade = false
    @State private var showPrice = false
    @State private var tickerFor: Security?

    var investmentAccounts: [Account] { model.accounts.filter { $0.type == .brokerage && !$0.isArchived } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    Picker("Depot", selection: $accountID) {
                        Text("Alle Depots").tag(UUID?.none)
                        ForEach(investmentAccounts) { Text($0.name).tag(UUID?.some($0.id)) }
                    }.frame(width: 320)
                    Spacer()
                    Button("Transaktion erfassen …") { showTrade = true }.disabled(investmentAccounts.isEmpty)
                    Button("Kurs erfassen …") { showPrice = true }.disabled(model.securities.isEmpty)
                    Button("Auszug importieren") { model.selection = .importDocs }
                }
                let withoutSymbol = model.securities.filter { ($0.symbol ?? "").isEmpty }
                if !withoutSymbol.isEmpty {
                    Banner(text: "\(withoutSymbol.count) Wertschriften ohne Tickersymbol – für diese gibt es keine automatischen Kurse.",
                           icon: "magnifyingglass.circle.fill", actionTitle: "Ticker finden") { tickerFor = withoutSymbol.first }
                }
                SecuritiesPanel(tickerFor: $tickerFor)
                if investmentAccounts.isEmpty {
                    ContentUnavailableView("Kein Depot erfasst", systemImage: "chart.line.uptrend.xyaxis",
                                           description: Text("Unter „Konten & Liquidität“ ein Konto vom Typ „Wertschriftendepot“ anlegen (z. B. Saxo)."))
                }
                ForEach(investmentAccounts.filter { accountID == nil || $0.id == accountID }) { account in
                    DepotPanel(account: account)
                }
            }
            .pageLayout()
        }
        .sheet(isPresented: $showTrade) { TradeEditor(accounts: investmentAccounts + model.accounts.filter { $0.type.isRetirement }) }
        .sheet(isPresented: $showPrice) { PriceEditor() }
        .sheet(item: $tickerFor) { TickerFinder(security: $0) }
    }
}

struct DepotPanel: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        let snaps = model.snapshots.filter { $0.accountID == account.id }.sorted { $0.date < $1.date }
        let positions = model.latestPositions(accountID: account.id)
        let holdings = model.holdings(accountID: account.id).filter { $0.quantity != 0 }
        Panel(title: account.name, subtitle: snaps.last.map { "Letzter bestätigter Wert per \($0.date.swissFormatted) (\($0.source.label))" } ?? "Noch kein Stand importiert") {
            HStack(spacing: Theme.gap) {
                if let live = model.liveValuation(of: account), live.priced > 0 {
                    KPI(title: "Aktueller Wert (Live-Kurse)", value: live.value.formatted(),
                        detail: "\(live.priced) von \(live.total) Positionen mit aktuellem Kurs\(live.date.map { " · Kurs vom \($0.swissFormatted)" } ?? "")",
                        icon: "dot.radiowaves.left.and.right")
                }
                KPI(title: "Depotwert", value: (snaps.last?.balance ?? .zero(account.currency)).formatted())
                if let perf = performance(snaps) {
                    KPI(title: "Anlageerfolg seit \(snaps.first!.date.swissFormatted)", value: perf.investmentGain.formatted(signed: true),
                        detail: "Nettoeinzahlungen \(perf.netExternalFlows.formatted()) sind herausgerechnet")
                    KPI(title: "Rendite (Modified Dietz)", value: perf.modifiedDietzReturn.map { $0.percentString(digits: 2) } ?? "–",
                        detail: "geldgewichtet")
                }
            }
            if snaps.count >= 2 {
                Chart(snaps) { s in
                    LineMark(x: .value("Datum", s.date.date()), y: .value(account.currency, s.balance.doubleValue))
                    PointMark(x: .value("Datum", s.date.date()), y: .value(account.currency, s.balance.doubleValue))
                }
                .frame(height: 180)
            }
            if let positions {
                Text("Positionen per \(positions.date.swissFormatted)").font(.subheadline.bold())
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow { Text("Wertschrift"); Text("Anzahl"); Text("Kurs"); Text("Marktwert"); Text("Einstand"); Text("Gewinn/Verlust") }
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(positions.positions.enumerated()), id: \.offset) { _, p in
                        GridRow {
                            Text(p.name).lineLimit(1)
                            Text(NSDecimalNumber(decimal: p.quantity).stringValue).monospacedDigit()
                            Text(p.price.map { MoneyFormat.string($0) } ?? "–").monospacedDigit()
                            MoneyText(money: p.marketValue)
                            if let c = p.costBasis { MoneyText(money: c) } else { Text("–") }
                            if let c = p.costBasis, c.currency == p.marketValue.currency {
                                let gain = p.marketValue - c
                                HStack(spacing: 4) {
                                    MoneyText(money: gain, signed: true, colored: true)
                                    if c.isPositive { Text((gain.decimalValue / c.decimalValue).percentString()).font(.caption).foregroundStyle(.secondary) }
                                }
                            } else { Text("–") }
                        }
                    }
                }
            }
            if !holdings.isEmpty {
                Text("Bestände aus erfassten Transaktionen").font(.subheadline.bold()).padding(.top, 6)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow { Text("Wertschrift"); Text("Anzahl"); Text("Einstand"); Text("Marktwert"); Text("Unrealisiert"); Text("Realisiert"); Text("Dividenden"); Text("Gebühren"); Text("Kurs") }
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(holdings) { h in
                        GridRow {
                            Text(h.security.name).lineLimit(1)
                            Text(NSDecimalNumber(decimal: h.quantity).stringValue).monospacedDigit()
                            MoneyText(money: h.costBasis)
                            if let mv = h.marketValue { MoneyText(money: mv) } else { Text("kein Kurs").foregroundStyle(Theme.warning) }
                            if let g = h.unrealizedGain { MoneyText(money: g, signed: true, colored: true) } else { Text("–") }
                            MoneyText(money: h.realizedGain, signed: true)
                            MoneyText(money: h.dividends)
                            MoneyText(money: h.fees)
                            Text(h.priceDate.map { "\($0.swissFormatted)\(h.isStale(asOf: model.today) ? " (veraltet)" : "")" } ?? "–")
                                .font(.caption).foregroundStyle(h.isStale(asOf: model.today) ? .orange : .secondary)
                        }
                    }
                }
            }
        }
    }

    /// Performance zwischen erstem und letztem Stand; Einzahlungen ins Depot (Transfers) sind kein Ertrag.
    private func performance(_ snaps: [BalanceSnapshot]) -> PerformanceResult? {
        guard let first = snaps.first, let last = snaps.last, first.date < last.date,
              first.balance.currency == last.balance.currency else { return nil }
        var flows = model.transactions.filter { $0.accountID == account.id && [TransactionKind.investmentTransfer, .pillar3aContribution].contains($0.kind) }
            .map { ExternalFlow(date: $0.cashDate, amount: $0.amount) }
        flows += model.investmentTransactions.filter { $0.accountID == account.id && $0.type.isExternalFlow }
            .map { ExternalFlow(date: $0.date, amount: $0.type == .deposit ? $0.grossAmount : -$0.grossAmount) }
        return PerformanceEngine.performance(startDate: first.date, startValue: first.balance, endDate: last.date, endValue: last.balance,
                                             flows: flows.filter { $0.amount.currency == first.balance.currency })
    }
}

struct TradeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let accounts: [Account]
    @State private var accountID: UUID?
    @State private var securityID: UUID?
    @State private var newName = ""
    @State private var newISIN = ""
    @State private var newCurrency = "CHF"
    @State private var type: InvestmentTxType = .buy
    @State private var date = LocalDate.today()
    @State private var quantity: Decimal = 0
    @State private var price: Decimal = 0
    @State private var gross = Money.zero()
    @State private var fee = Money.zero()
    @State private var grossKey = UUID()

    var body: some View {
        Form {
            AccountPicker(title: "Depot", accounts: accounts, selection: $accountID)
            Picker("Art", selection: $type) { ForEach(InvestmentTxType.allCases, id: \.self) { Text($0.label).tag($0) } }
            if !type.isExternalFlow && type != .fee {
                Picker("Wertschrift", selection: $securityID) {
                    Text("Neu …").tag(UUID?.none)
                    ForEach(model.securities) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                if securityID == nil {
                    TextField("Name", text: $newName)
                    TextField("ISIN", text: $newISIN)
                    TextField("Währung", text: $newCurrency)
                }
            }
            LocalDatePicker(title: "Datum", date: $date)
            if type == .buy || type == .sell {
                DecimalField(title: "Anzahl", value: $quantity)
                DecimalField(title: "Kurs", value: $price)
                Button("Bruttobetrag = Anzahl × Kurs") { gross = Money(quantity * price, currency: gross.currency); grossKey = UUID() }.buttonStyle(.link)
            }
            MoneyField(title: "Bruttobetrag", money: $gross).id(grossKey)
            MoneyField(title: "Gebühren", money: $fee)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") { save(); dismiss() }.disabled(accountID == nil || gross.isZero).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped).frame(width: 520).padding()
    }

    private func save() {
        guard let accountID else { return }
        var sid = securityID
        var currency = model.securities.first { $0.id == securityID }?.currency ?? newCurrency.uppercased()
        if !type.isExternalFlow && type != .fee && sid == nil && !newName.isEmpty {
            let s = Security(name: newName, isin: newISIN.isEmpty ? nil : newISIN, currency: currency)
            model.save(s, reason: "Wertschrift angelegt")
            sid = s.id
        }
        if type.isExternalFlow || type == .fee { currency = model.account(accountID)?.currency ?? currency }
        model.save(InvestmentTransaction(accountID: accountID, securityID: sid, date: date, type: type, quantity: quantity,
                                         pricePerUnit: price == 0 ? nil : price, grossAmount: Money(minorUnits: gross.minorUnits, currency: currency),
                                         fee: Money(minorUnits: fee.minorUnits, currency: currency)), reason: "Depottransaktion erfasst")
    }
}

struct PriceEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var securityID: UUID?
    @State private var date = LocalDate.today()
    @State private var price: Decimal = 0
    @State private var source = "Manuell"

    var body: some View {
        Form {
            Picker("Wertschrift", selection: $securityID) {
                Text("Bitte wählen").tag(UUID?.none)
                ForEach(model.securities) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            LocalDatePicker(title: "Kursdatum", date: $date)
            DecimalField(title: "Kurs", value: $price, suffix: model.securities.first { $0.id == securityID }?.currency)
            TextField("Quelle (z. B. Depotauszug Saxo)", text: $source)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    guard let s = model.securities.first(where: { $0.id == securityID }) else { return }
                    model.save(PriceQuote(securityID: s.id, date: date, price: price, currency: s.currency, source: source, isDelayed: true),
                               reason: "Kurs erfasst")
                    dismiss()
                }.disabled(securityID == nil || price <= 0)
            }
        }
        .formStyle(.grouped).frame(width: 460).padding()
    }
}


/// Wertschriften mit Tickersymbol und letztem Kurs.
struct SecuritiesPanel: View {
    @Environment(AppModel.self) private var model
    @Binding var tickerFor: Security?

    var body: some View {
        if !model.securities.isEmpty {
            Panel(title: "Wertschriften und Kurse", subtitle: "Kurse werden automatisch aktualisiert · zuletzt \(model.lastMarketRefreshText)") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { Text("Wertschrift"); Text("ISIN"); Text("Ticker"); Text("Letzter Kurs").gridColumnAlignment(.trailing); Text("Stand"); Text("") }
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(model.securities) { sec in
                        let q = model.quotes.filter { $0.securityID == sec.id }.max { $0.recordedAt < $1.recordedAt }
                        GridRow {
                            Text(sec.name).lineLimit(1)
                            Text(sec.isin ?? "–").font(.caption).foregroundStyle(.secondary)
                            Text(sec.symbol ?? "fehlt").foregroundStyle((sec.symbol ?? "").isEmpty ? Theme.warning : .primary)
                            Text(q.map { "\($0.currency) \(MoneyFormat.string($0.price))" } ?? "–").monospacedDigit()
                            Text(q.map { "\($0.date.swissFormatted) · \($0.source)" } ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Button((sec.symbol ?? "").isEmpty ? "Ticker finden" : "Ändern") { tickerFor = sec }.buttonStyle(.link)
                        }
                    }
                }
            }
        }
    }
}

/// Tickersymbol per ISIN oder Name suchen. Gesendet wird nur der Suchbegriff (ISIN/Name).
struct TickerFinder: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let security: Security
    @State private var term = ""
    @State private var manual = ""
    @State private var results: [SymbolMatch] = []
    @State private var searching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ticker für „\(security.name)“").font(.title3.bold())
            Text("Für Schweizer Börse (SIX) enden Ticker meist auf „.SW“, z. B. VWRL.SW. Gesendet wird nur der Suchbegriff.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("ISIN oder Name", text: $term).textFieldStyle(.roundedBorder).onSubmit(search)
                Button("Suchen", action: search).buttonStyle(.borderedProminent).disabled(term.count < 2 || searching)
                if searching { ProgressView().controlSize(.small) }
            }
            List(results) { r in
                HStack {
                    VStack(alignment: .leading) {
                        Text(r.symbol).bold()
                        Text(r.name).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(r.exchange) · \(r.type)").font(.caption).foregroundStyle(.secondary)
                    Button("Übernehmen") { apply(r.symbol) }
                }
            }
            .frame(minHeight: 200)
            HStack {
                TextField("oder Ticker direkt eingeben", text: $manual).textFieldStyle(.roundedBorder).frame(width: 220)
                Button("Übernehmen") { apply(manual) }.disabled(manual.isEmpty)
                Spacer()
                Button("Schliessen") { dismiss() }
            }
        }
        .padding(22)
        .frame(width: 620, height: 500)
        .onAppear { term = security.isin ?? security.name; manual = security.symbol ?? "" }
    }

    private func search() {
        searching = true
        Task {
            results = await model.searchSymbols(term)
            searching = false
        }
    }

    private func apply(_ symbol: String) {
        var s = security
        s.symbol = symbol.trimmingCharacters(in: .whitespaces).uppercased()
        model.save(s, reason: "Tickersymbol gesetzt")
        dismiss()
        Task { await model.refreshMarketData(manual: true) }
    }
}
