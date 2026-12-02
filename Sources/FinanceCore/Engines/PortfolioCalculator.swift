import Foundation

/// Aktueller Zustand einer Position (Wertschrift oder Liquidität) in einem Depot.
public struct PositionState: Identifiable, Hashable, Sendable {
    /// Wertschrift-ID oder „cash“ bzw. „name:…“ für Positionen ohne Wertschrift.
    public let id: String
    public let securityID: UUID?
    public let name: String
    public let isin: String?
    public let symbol: String?
    public let assetClass: AssetClass
    public let isCash: Bool
    public var quantity: Decimal
    /// Einstandswert (Kaufpreis inkl. Gebühren) in Positionswährung; nil = unbekannt.
    public var costBasis: Money?
    /// Aktueller Kurs pro Stück und seine Herkunft.
    public var price: Decimal?
    public var priceCurrency: String
    public var priceDate: LocalDate?
    public var priceSource: String?
    /// Kursveränderung zum vorherigen bekannten Kurs (in Prozent als Bruch).
    public var priceChange: Decimal?
    public var marketValue: Money
    public var marketValueBase: Money?
    public var realizedGain: Money
    public var dividends: Money
    public var fees: Money
    /// Anteil am Depotwert (0…1).
    public var weight: Double = 0

    public var averageCost: Decimal? {
        guard let c = costBasis, quantity > 0 else { return nil }
        return c.decimalValue / quantity
    }
    public var unrealizedGain: Money? {
        guard let c = costBasis, c.currency == marketValue.currency, !isCash else { return nil }
        return marketValue - c
    }
    public var unrealizedPercent: Decimal? {
        guard let g = unrealizedGain, let c = costBasis, c.isPositive else { return nil }
        return g.decimalValue / c.decimalValue
    }
    public func isStale(asOf date: LocalDate, days: Int = 4) -> Bool {
        guard !isCash else { return false }
        guard let d = priceDate else { return true }
        return d.days(until: date) > days
    }
}

public struct PortfolioSummary: Sendable {
    public let positions: [PositionState]
    public let baseSnapshot: PositionSnapshot?
    public let total: Money
    public let invested: Money
    public let unrealizedGain: Money
    public let realizedGain: Money
    public let dividends: Money
    public let cash: Money
    public let unconvertible: [String]
    public var unrealizedPercent: Decimal? { invested.isPositive ? unrealizedGain.decimalValue / invested.decimalValue : nil }
}

/// Berechnet den aktuellen Bestand eines Depots:
/// letzter Positionsstand (Auszug oder manuelle Bearbeitung) + danach erfasste Käufe, Verkäufe, Dividenden, Gebühren.
public enum PortfolioCalculator {

    public static func key(securityID: UUID?, name: String) -> String {
        if let id = securityID { return id.uuidString }
        let n = TextNormalizer.normalize(name)
        if n == "LIQUIDITAET" || n == "CASH" { return "cash" }
        // Liquidität je Währung („Liquidität USD“) – eigene Cash-Position in Originalwährung
        if n.hasPrefix("LIQUIDITAET ") || n.hasPrefix("CASH "), let cur = n.split(separator: " ").last, cur.count == 3, n.split(separator: " ").count == 2 {
            return "cash:" + cur
        }
        return "name:" + n
    }

    /// Transaktionen, die noch nicht im Stand enthalten sind.
    public static func pendingTransactions(_ txs: [InvestmentTransaction], after snapshot: PositionSnapshot?) -> [InvestmentTransaction] {
        guard let snapshot else { return txs }
        if let applied = snapshot.appliedTransactionIDs {
            // Manueller Stand: alles, was danach erfasst wurde (auch rückdatiert), kommt dazu
            let done = Set(applied)
            return txs.filter { !done.contains($0.id) }
        }
        // Auszug: gilt per Stichtag (Ende des Tages) → nur spätere Transaktionen
        return txs.filter { $0.date > snapshot.date }
    }

    public static func compute(accountID: UUID, accountCurrency: String, snapshots: [PositionSnapshot],
                               transactions: [InvestmentTransaction], securities: [Security], quotes: [PriceQuote],
                               converter: CurrencyConverter, asOf: LocalDate) -> PortfolioSummary {
        let base = snapshots.filter { $0.accountID == accountID && $0.date <= asOf }
            .max { $0.date != $1.date ? $0.date < $1.date : ($0.editSequence ?? 0) < ($1.editSequence ?? 0) }
        let secByID = Dictionary(uniqueKeysWithValues: securities.map { ($0.id, $0) })
        var states: [String: PositionState] = [:]
        var order: [String] = []

        func ensure(_ key: String, securityID: UUID?, name: String, isin: String?, currency: String) {
            guard states[key] == nil else { return }
            let sec = securityID.flatMap { secByID[$0] }
            states[key] = PositionState(id: key, securityID: securityID, name: sec?.name ?? name, isin: sec?.isin ?? isin, symbol: sec?.symbol,
                                        assetClass: key.hasPrefix("cash") ? .cash : (sec?.assetClass ?? .other), isCash: key.hasPrefix("cash"),
                                        quantity: 0, costBasis: key.hasPrefix("cash") ? nil : .zero(currency), price: nil, priceCurrency: currency,
                                        priceDate: nil, priceSource: nil, priceChange: nil, marketValue: .zero(currency), marketValueBase: nil,
                                        realizedGain: .zero(currency), dividends: .zero(currency), fees: .zero(currency))
            order.append(key)
        }

        // 1. Ausgangsstand
        if let base {
            for p in base.positions {
                let key = key(securityID: p.securityID, name: p.name)
                ensure(key, securityID: p.securityID, name: p.name, isin: p.isin, currency: p.marketValue.currency)
                var s = states[key]!
                if s.isCash {
                    s.marketValue = s.marketValue.currency == p.marketValue.currency ? s.marketValue + p.marketValue : p.marketValue
                    s.quantity = 1
                } else {
                    s.quantity += p.quantity
                    s.costBasis = p.costBasis   // unbekannt bleibt unbekannt
                    if let price = p.price { s.price = price; s.priceDate = base.date; s.priceSource = "Auszug" }
                    else if p.quantity > 0 { s.price = p.marketValue.decimalValue / p.quantity; s.priceDate = base.date; s.priceSource = "Auszug" }
                    s.priceCurrency = p.marketValue.currency
                    s.marketValue = p.marketValue
                }
                states[key] = s
            }
        }

        // 2. Transaktionen danach
        let accountTx = transactions.filter { $0.accountID == accountID && $0.date <= asOf }.sorted { $0.date < $1.date }
        for t in pendingTransactions(accountTx, after: base) {
            let cur = t.grossAmount.currency
            func cash(_ delta: Money) {
                // Mehrwährungsdepot: jede Währung hat ihre eigene Liquidität (nie Währungen ohne Umrechnung zusammenzählen)
                let existing = states["cash"]?.marketValue.currency
                let key = delta.currency == (existing ?? accountCurrency) ? "cash" : "cash:" + delta.currency
                ensure(key, securityID: nil, name: key == "cash" ? "Liquidität" : "Liquidität \(delta.currency)", isin: nil, currency: delta.currency)
                var c = states[key]!
                if c.marketValue.currency == delta.currency { c.marketValue += delta } else if c.marketValue.isZero { c.marketValue = delta }
                c.quantity = 1
                states[key] = c
            }
            switch t.type {
            case .buy, .sell:
                guard let sid = t.securityID else { continue }
                let key = sid.uuidString
                ensure(key, securityID: sid, name: secByID[sid]?.name ?? "Wertschrift", isin: nil, currency: cur)
                var s = states[key]!
                if t.type == .buy {
                    if s.quantity == 0 && s.costBasis == nil { s.costBasis = .zero(cur) }
                    s.quantity += t.quantity
                    if let c = s.costBasis, c.currency == cur { s.costBasis = c + t.grossAmount + t.fee }
                    cash(-(t.grossAmount + t.fee))
                } else {
                    let sold = min(t.quantity, s.quantity)
                    if let c = s.costBasis, s.quantity > 0, c.currency == cur {
                        let out = c.multiplied(by: sold / s.quantity)
                        s.realizedGain += t.grossAmount - t.fee - out
                        s.costBasis = c - out
                    }
                    s.quantity -= sold
                    cash(t.grossAmount - t.fee)
                }
                s.fees += t.fee
                if let p = t.pricePerUnit { s.price = p; s.priceDate = t.date; s.priceSource = "Transaktion"; s.priceCurrency = cur }
                states[key] = s
            case .dividend, .distribution, .interest:
                if let sid = t.securityID, var s = states[sid.uuidString] { s.dividends += t.grossAmount - t.fee; states[sid.uuidString] = s }
                cash(t.grossAmount - t.fee)
            case .withholdingTax, .fee:
                if let sid = t.securityID, var s = states[sid.uuidString] { s.fees += t.grossAmount; states[sid.uuidString] = s }
                cash(-t.grossAmount)
            case .deposit:
                cash(t.grossAmount)
            case .withdrawal:
                cash(-t.grossAmount)
            }
        }

        // 3. Aktuelle Kurse und Werte
        var acc = MoneyAccumulator(converter: converter)
        var unconvertible: [String] = []
        for key in order {
            guard var s = states[key] else { continue }
            if !s.isCash, let sid = s.securityID {
                let qs = quotes.filter { $0.securityID == sid && $0.date <= asOf }.sorted { $0.date != $1.date ? $0.date < $1.date : $0.recordedAt < $1.recordedAt }
                if let latest = qs.last, latest.date >= (s.priceDate ?? latest.date) {
                    s.price = latest.price
                    s.priceCurrency = latest.currency
                    s.priceDate = latest.date
                    s.priceSource = latest.source
                    if let previous = qs.dropLast().last(where: { $0.date < latest.date && $0.currency == latest.currency }), previous.price > 0 {
                        s.priceChange = (latest.price - previous.price) / previous.price
                    }
                }
                if let price = s.price { s.marketValue = Money(s.quantity * price, currency: s.priceCurrency) }
            }
            s.marketValueBase = converter.convert(s.marketValue)
            if s.marketValueBase == nil && !s.marketValue.isZero { unconvertible.append(s.marketValue.currency) }
            if let v = s.marketValueBase { acc.add(v) }
            states[key] = s
        }
        let total = acc.total
        var result: [PositionState] = order.compactMap { states[$0] }.filter { $0.isCash ? !$0.marketValue.isZero : $0.quantity != 0 }
        for i in result.indices {
            if let v = result[i].marketValueBase, total.isPositive { result[i].weight = v.doubleValue / total.doubleValue }
        }
        result.sort { ($0.isCash ? 1 : 0, -$0.weight) < ($1.isCash ? 1 : 0, -$1.weight) }

        let base0 = Money.zero(converter.baseCurrency)
        func sum(_ f: (PositionState) -> Money?) -> Money {
            result.compactMap(f).compactMap { converter.convert($0) }.reduce(base0, +)
        }
        let invested = sum { $0.isCash || $0.unrealizedGain == nil ? nil : $0.costBasis }
        let unrealized = sum { $0.unrealizedGain }
        return PortfolioSummary(positions: result, baseSnapshot: base, total: total, invested: invested, unrealizedGain: unrealized,
                                realizedGain: sum { $0.realizedGain }, dividends: sum { $0.dividends },
                                cash: sum { $0.isCash ? $0.marketValue : nil }, unconvertible: Array(Set(unconvertible)).sorted())
    }

    /// Nächste Änderungsnummer für ein Depot.
    public static func nextSequence(for accountID: UUID, in snapshots: [PositionSnapshot]) -> Int {
        (snapshots.filter { $0.accountID == accountID }.compactMap(\.editSequence).max() ?? 0) + 1
    }

    /// Erzeugt einen neuen Stand aus dem aktuellen Zustand (für manuelle Bearbeitungen).
    public static func snapshot(from summary: PortfolioSummary, accountID: UUID, date: LocalDate,
                                appliedTransactionIDs: [UUID], note: String, sequence: Int = 1) -> PositionSnapshot {
        let positions = summary.positions.map { s in
            PositionSnapshot.Position(securityID: s.securityID, name: s.isCash ? "Liquidität" : s.name, isin: s.isin,
                                      quantity: s.isCash ? 1 : s.quantity, price: s.isCash ? nil : s.price,
                                      marketValue: s.marketValue, costBasis: s.costBasis)
        }
        var snap = PositionSnapshot(accountID: accountID, date: date, positions: positions)
        snap.appliedTransactionIDs = appliedTransactionIDs
        snap.editNote = note
        snap.editedAt = Date()
        snap.editSequence = sequence
        return snap
    }
}
