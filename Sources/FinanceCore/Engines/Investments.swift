import Foundation

public struct Holding: Hashable, Sendable, Identifiable {
    public var id: UUID { security.id }
    public let security: Security
    public let quantity: Decimal
    /// Einstandswert (Durchschnittskostenmethode, inkl. Kaufgebühren) in Wertschriftenwährung.
    public let costBasis: Money
    public let averageCost: Decimal?
    public let marketPrice: Decimal?
    public let priceDate: LocalDate?
    public let priceSource: String?
    public let priceIsDelayed: Bool
    public let marketValue: Money?
    public let unrealizedGain: Money?
    public let unrealizedGainPercent: Decimal?
    public let realizedGain: Money
    public let dividends: Money
    public let fees: Money

    /// Kurs älter als `staleAfterDays` Tage oder gar nicht vorhanden.
    public func isStale(asOf date: LocalDate, staleAfterDays: Int = 4) -> Bool {
        guard let priceDate else { return true }
        return priceDate.days(until: date) > staleAfterDays
    }
}

public enum PortfolioEngine {

    /// Bestände nach Durchschnittskostenmethode.
    public static func holdings(transactions: [InvestmentTransaction], securities: [Security], quotes: [PriceQuote],
                                asOf date: LocalDate) -> [Holding] {
        let bySecurity = Dictionary(grouping: transactions.filter { $0.securityID != nil && $0.date <= date }) { $0.securityID! }
        return securities.compactMap { security -> Holding? in
            guard let txs = bySecurity[security.id] else { return nil }
            let cur = security.currency
            var qty = Decimal(0)
            var cost = Decimal(0)
            var realized = Decimal(0)
            var dividends = Decimal(0)
            var fees = Decimal(0)
            for t in txs.sorted(by: { $0.date < $1.date }) {
                let gross = t.grossAmount.decimalValue
                let fee = t.fee.decimalValue
                fees += fee
                switch t.type {
                case .buy:
                    qty += t.quantity
                    cost += gross + fee
                case .sell:
                    guard qty > 0 else { continue }
                    let soldQty = min(t.quantity, qty)
                    let avg = cost / qty
                    let costOut = avg * soldQty
                    realized += gross - fee - costOut
                    qty -= soldQty
                    cost -= costOut
                case .dividend, .distribution:
                    dividends += gross - fee
                case .withholdingTax:
                    dividends -= gross
                case .fee, .deposit, .withdrawal, .interest:
                    break
                }
            }
            let quote = quotes.filter { $0.securityID == security.id && $0.date <= date }.max { $0.date < $1.date }
            var marketValue: Money?
            var unrealized: Money?
            var unrealizedPct: Decimal?
            if let quote, quote.currency == cur {
                let mv = Money(qty * quote.price, currency: cur)
                marketValue = mv
                let gain = mv - Money(cost, currency: cur)
                unrealized = gain
                if cost > 0 { unrealizedPct = gain.decimalValue / cost }
            }
            return Holding(security: security, quantity: qty, costBasis: Money(cost, currency: cur),
                           averageCost: qty > 0 ? cost / qty : nil, marketPrice: quote?.price, priceDate: quote?.date,
                           priceSource: quote?.source, priceIsDelayed: quote?.isDelayed ?? true, marketValue: marketValue,
                           unrealizedGain: unrealized, unrealizedGainPercent: unrealizedPct,
                           realizedGain: Money(realized, currency: cur), dividends: Money(dividends, currency: cur),
                           fees: Money(fees, currency: cur))
        }
    }
}

// MARK: - Performance

public struct ExternalFlow: Hashable, Sendable {
    public let date: LocalDate
    /// Positiv = Einzahlung ins Depot, negativ = Auszahlung.
    public let amount: Money

    public init(date: LocalDate, amount: Money) {
        self.date = date
        self.amount = amount
    }
}

public struct PerformanceResult: Hashable, Sendable {
    public let startValue: Money
    public let endValue: Money
    public let netExternalFlows: Money
    /// Anlageerfolg = Endwert − Anfangswert − Nettoeinzahlungen (Einzahlungen sind kein Ertrag).
    public let investmentGain: Money
    /// Modified-Dietz-Rendite (geldgewichtet, Einzahlungen zeitanteilig berücksichtigt).
    public let modifiedDietzReturn: Decimal?
}

public enum PerformanceEngine {

    /// Trennt Anlageperformance sauber von Ein- und Auszahlungen.
    /// Beispiel: Depot 20'000 → 22'000 ohne Einzahlungen = +2'000 Anlageerfolg (+10 %), kein Einkommen.
    public static func performance(startDate: LocalDate, startValue: Money, endDate: LocalDate, endValue: Money,
                                   flows: [ExternalFlow]) -> PerformanceResult {
        let cur = startValue.currency
        let inPeriod = flows.filter { $0.date > startDate && $0.date <= endDate && $0.amount.currency == cur }
        let net = Money.sum(inPeriod.map(\.amount), currency: cur)
        let gain = endValue - startValue - net
        let totalDays = Decimal(max(startDate.days(until: endDate), 1))
        var weighted = Decimal(0)
        for f in inPeriod {
            let w = Decimal(f.date.days(until: endDate)) / totalDays
            weighted += f.amount.decimalValue * w
        }
        let denominator = startValue.decimalValue + weighted
        let r: Decimal? = denominator > 0 ? gain.decimalValue / denominator : nil
        return PerformanceResult(startValue: startValue, endValue: endValue, netExternalFlows: net,
                                 investmentGain: gain, modifiedDietzReturn: r)
    }
}

// MARK: - Säule 3a

public struct Pillar3aYear: Hashable, Sendable, Identifiable {
    public var id: Int { year }
    public let year: Int
    public let contributions: Money
    public let limit: Money?
    public var remainingRoom: Money? { limit.map { $0 - contributions } }
    public var exceedsLimit: Bool { limit.map { contributions > $0 } ?? false }

    public init(year: Int, contributions: Money, limit: Money?) {
        self.year = year
        self.contributions = contributions
        self.limit = limit
    }
}

public enum Pillar3aEngine {
    /// Steuerlich relevante Einzahlungen je Kalenderjahr (Zahlungsdatum ist massgebend).
    /// Jede Einzahlung wird genau einmal gezählt: die Belastung auf dem Bankkonto oder – falls diese
    /// nicht importiert ist – die Gutschrift auf dem 3a-Konto.
    public static func contributionsByYear(transactions: [Transaction], limits: [Int: Money],
                                           currency: String = "CHF") -> [Pillar3aYear] {
        var byYear: [Int: Money] = [:]
        for t in transactions where t.kind == .pillar3aContribution && t.scope == .person && t.amount.currency == currency {
            let counts = t.amount.isNegative || t.linkedTransactionID == nil
            guard counts else { continue }
            byYear[t.cashDate.year, default: .zero(currency)] += t.amount.magnitude
        }
        return byYear.keys.sorted().map { Pillar3aYear(year: $0, contributions: byYear[$0]!, limit: limits[$0]) }
    }
}
