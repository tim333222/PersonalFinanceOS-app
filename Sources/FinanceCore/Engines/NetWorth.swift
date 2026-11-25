import Foundation

// MARK: - Kontosaldi

public struct AccountBalance: Hashable, Sendable {
    public let account: Account
    /// Saldo in Kontowährung. Negativ = Verbindlichkeit (z. B. Kreditkarte).
    public let balance: Money
    public let asOf: LocalDate
    /// Herkunft: letzter bestätigter Stand + seither gebuchte Transaktionen.
    public let basis: String
    /// `false`, wenn weder Anfangssaldo noch bestätigter Stand vorhanden sind.
    public let isComplete: Bool
}

public enum BalanceEngine {
    /// Saldo = letzter bestätigter Stand (Auszug/Bewertung) ≤ Stichtag + danach gebuchte Transaktionen.
    public static func balance(of account: Account, at date: LocalDate, snapshots: [BalanceSnapshot],
                               transactions: [Transaction]) -> AccountBalance {
        let snap = snapshots.filter { $0.accountID == account.id && $0.date <= date }.max { $0.date < $1.date }
        var start: Money
        var since: LocalDate?
        var basis: String
        var complete = true
        if let snap {
            start = snap.balance
            since = snap.date
            basis = "\(snap.source.label) per \(snap.date.swissFormatted)"
        } else if let opening = account.openingBalance {
            start = opening
            since = account.openingDate.map { $0.adding(days: -1) }
            basis = "Anfangssaldo"
        } else {
            start = .zero(account.currency)
            basis = "Summe aller Buchungen (kein Anfangssaldo erfasst)"
            complete = false
        }
        let movements = transactions.filter { t in
            t.accountID == account.id && t.bookingDate <= date && (since.map { t.bookingDate > $0 } ?? true)
                && t.amount.currency == account.currency
        }
        let total = movements.reduce(start) { $0 + $1.amount }
        if !movements.isEmpty && snap != nil { basis += " + \(movements.count) Buchungen" }
        return AccountBalance(account: account, balance: total, asOf: date, basis: basis, isComplete: complete)
    }
}

// MARK: - Darlehen

public struct LoanPosition: Hashable, Sendable {
    public let loan: Loan
    public let asOf: LocalDate
    public let disbursed: Money
    public let repaid: Money
    public let writtenOff: Money
    public let outstanding: Money
    public let interestPaid: Money
    /// Rechnerisch aufgelaufener, noch nicht bezahlter Zins (30/360) – als Schätzung gekennzeichnet.
    public let accruedInterestEstimate: Money
    public let nextScheduled: ScheduledRepayment?
    public let overdueScheduled: [ScheduledRepayment]
}

public enum LoanLedger {

    public static func position(of loan: Loan, events: [LoanEvent], asOf date: LocalDate) -> LoanPosition {
        let cur = loan.principal.currency
        let relevant = events.filter { $0.loanID == loan.id && $0.date <= date }
        let explicitDisbursements = relevant.filter { $0.type == .disbursement || $0.type == .increase }
        var disbursed = Money.sum(explicitDisbursements.map(\.amount), currency: cur)
        // Ohne erfasste Auszahlung gilt der Darlehensbetrag ab Auszahlungsdatum als ausbezahlt.
        if explicitDisbursements.isEmpty && loan.disbursementDate <= date { disbursed = loan.principal }
        let repaid = Money.sum(relevant.filter { $0.type == .repayment }.map(\.amount), currency: cur)
        let writtenOff = Money.sum(relevant.filter { $0.type == .writeOff }.map(\.amount), currency: cur)
        let interestPaid = Money.sum(relevant.filter { $0.type == .interestPayment }.map(\.amount), currency: cur)
        let outstanding = disbursed - repaid - writtenOff

        let lastInterest = relevant.filter { $0.type == .interestPayment }.map(\.date).max() ?? loan.disbursementDate
        var accrued = Money.zero(cur)
        if loan.interestRatePercent > 0, outstanding.isPositive, lastInterest < date {
            let days = days360(from: lastInterest, to: date)
            accrued = outstanding.multiplied(by: loan.interestRatePercent / 100 * Decimal(days) / 360)
        }
        let paidIDs = Set(relevant.compactMap(\.scheduledRepaymentID))
        let open = loan.schedule.filter { !paidIDs.contains($0.id) }
        let next = open.filter { $0.dueDate > date }.min { $0.dueDate < $1.dueDate }
        let overdue = open.filter { $0.dueDate <= date }
        return LoanPosition(loan: loan, asOf: date, disbursed: disbursed, repaid: repaid, writtenOff: writtenOff,
                            outstanding: outstanding, interestPaid: interestPaid, accruedInterestEstimate: accrued,
                            nextScheduled: next, overdueScheduled: overdue)
    }

    /// Zinstage nach europäischer 30/360-Methode (in der Schweiz üblich).
    public static func days360(from a: LocalDate, to b: LocalDate) -> Int {
        let d1 = min(a.day, 30)
        let d2 = min(b.day, 30)
        return (b.year - a.year) * 360 + (b.month - a.month) * 30 + (d2 - d1)
    }
}

// MARK: - Nettovermögen

public struct NetWorthLine: Hashable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    public let amount: Money
    public let note: String?
}

public struct PersonalNetWorth: Hashable, Sendable {
    public let asOf: LocalDate
    public let assets: [NetWorthLine]
    public let liabilities: [NetWorthLine]
    public let totalAssets: Money
    public let totalLiabilities: Money
    /// Nettovermögen ohne Beteiligungswert der GmbH.
    public let netWorth: Money
    public let liquidity: Money
    public let receivablesFromCompany: Money
    public let participationValue: Money?
    public let participationIsEstimate: Bool
    public let participationMethod: ValuationMethod?
    /// Ist die Beteiligung bereits in `netWorth` enthalten?
    public var participationIncluded: Bool = false
    /// Nettovermögen inkl. Beteiligung.
    public var netWorthIncludingParticipation: Money? { participationIncluded ? netWorth : participationValue.map { netWorth + $0 } }
    /// Nettovermögen ohne Beteiligung (für die konsolidierte Sicht).
    public var netWorthExcludingParticipation: Money { participationIncluded ? netWorth - (participationValue ?? .zero(netWorth.currency)) : netWorth }
    public let warnings: [String]
}

public struct CompanyNetWorth: Hashable, Sendable {
    public let statement: CompanyStatement
    public let totalAssets: Money
    public let liabilitiesThirdParty: Money
    /// Verbindlichkeiten gegenüber Gesellschafter gemäss Abschluss.
    public let shareholderLoansPerStatement: Money
    /// Gemäss Darlehensregister per Bilanzstichtag (Abgleich).
    public let shareholderLoansPerRegister: Money
    public let bookEquity: Money
    public let warnings: [String]
}

public struct ConsolidatedNetWorth: Hashable, Sendable {
    public let grossAssets: Money
    public let grossLiabilities: Money
    public let eliminatedIntercompany: Money
    /// Abweichung zwischen privater Forderung (heute) und GmbH-Verbindlichkeit (per Bilanzstichtag).
    public let timingDifference: Money
    public let netWorth: Money
    public let explanation: String
}

public struct NetWorthInput: Sendable {
    public var asOf: LocalDate
    public var balances: [AccountBalance]
    public var loanPositions: [LoanPosition]
    public var company: CompanyProfile?
    public var companyStatement: CompanyStatement?
    public var companyValuation: CompanyValuation?
    public var converter: CurrencyConverter
    /// Wert der GmbH-Anteile (Eigenkapital × Beteiligungsquote) zum Privatvermögen zählen.
    public var includeParticipation: Bool = false
    /// Für andere ausgelegtes Geld, das noch nicht zurückbezahlt ist (Forderung gegenüber Personen).
    public var openAdvances: Money? = nil

    public init(asOf: LocalDate, balances: [AccountBalance], loanPositions: [LoanPosition], company: CompanyProfile? = nil,
                companyStatement: CompanyStatement? = nil, companyValuation: CompanyValuation? = nil, converter: CurrencyConverter,
                includeParticipation: Bool = false, openAdvances: Money? = nil) {
        self.includeParticipation = includeParticipation
        self.openAdvances = openAdvances
        self.asOf = asOf
        self.balances = balances
        self.loanPositions = loanPositions
        self.company = company
        self.companyStatement = companyStatement
        self.companyValuation = companyValuation
        self.converter = converter
    }
}

/// Berechnet privates Nettovermögen, GmbH-Eigenkapital und eine konsolidierte Sicht.
///
/// Regeln gegen Doppelzählungen:
/// - Private Forderungen gegenüber der GmbH sind privat ein Vermögenswert.
/// - Der Beteiligungswert wird **separat** ausgewiesen und nie stillschweigend addiert.
/// - Konsolidiert wird die Forderung gegen die GmbH-Verbindlichkeit eliminiert; der Beteiligungswert
///   wird durch das Eigenkapital der GmbH ersetzt (nicht zusätzlich gezählt).
public enum NetWorthCalculator {

    public static func personal(_ input: NetWorthInput) -> PersonalNetWorth {
        let base = input.converter.baseCurrency
        var buckets: [String: Money] = [:]
        var liabilityBuckets: [String: Money] = [:]
        var warnings: [String] = []
        var liquidity = Money.zero(base)

        func addAsset(_ label: String, _ m: Money) { buckets[label, default: .zero(base)] += m }
        func addLiability(_ label: String, _ m: Money) { liabilityBuckets[label, default: .zero(base)] += m }

        for b in input.balances where b.account.owner.isPerson && !b.account.isArchived {
            guard let value = input.converter.convert(b.balance) else {
                warnings.append("Kein Wechselkurs für \(b.balance.currency) – „\(b.account.name)“ nicht berücksichtigt.")
                continue
            }
            if !b.isComplete { warnings.append("„\(b.account.name)“: \(b.basis).") }
            if value.isNegative {
                let label = b.account.type == .creditCard ? "Kreditkartenverbindlichkeiten" : "Kontoüberzüge / Verbindlichkeiten"
                addLiability(b.account.type == .mortgage || b.account.type == .otherLiability ? "Kredite / Hypotheken" : label, value.magnitude)
                if b.account.type.isLiquid { liquidity += value }
                continue
            }
            switch b.account.type {
            case .checking, .savings:
                addAsset("Bankguthaben", value)
                liquidity += value
            case .cash:
                addAsset("Bargeld", value)
                liquidity += value
            case .brokerage: addAsset("Wertschriftendepots", value)
            case .pillar3a: addAsset("Säule 3a", value)
            case .vestedBenefits: addAsset("Weitere Vorsorgewerte", value)
            case .otherAsset: addAsset("Sonstige Vermögenswerte", value)
            case .creditCard: addAsset("Kreditkarten-Guthaben", value)
            case .otherLiability, .mortgage: addLiability("Kredite / Hypotheken", value.magnitude)
            }
        }

        var receivablesCompany = Money.zero(base)
        for p in input.loanPositions where !p.outstanding.isZero {
            guard let value = input.converter.convert(p.outstanding) else {
                warnings.append("Kein Wechselkurs für Darlehen „\(p.loan.name)“.")
                continue
            }
            if p.loan.creditor.isPerson {
                if p.loan.debtor.companyID != nil {
                    addAsset("Forderungen gegenüber GmbH", value)
                    receivablesCompany += value
                } else {
                    addAsset("Weitere private Forderungen", value)
                }
            } else if p.loan.debtor.isPerson {
                addLiability(p.loan.creditor.companyID != nil ? "Schulden gegenüber GmbH" : "Private Darlehen", value)
            }
        }

        if let adv = input.openAdvances, adv.isPositive, let v = input.converter.convert(adv) {
            addAsset("Ausgelegt für andere", v)
        }
        let assets = buckets.map { NetWorthLine(label: $0.key, amount: $0.value, note: nil) }.sorted { $0.amount > $1.amount }
        let liabilities = liabilityBuckets.map { NetWorthLine(label: $0.key, amount: $0.value, note: nil) }.sorted { $0.amount > $1.amount }
        let totalA = Money.sum(assets.map(\.amount), currency: base)
        let totalL = Money.sum(liabilities.map(\.amount), currency: base)

        var participation: Money?
        var method: ValuationMethod?
        var isEstimate = false
        let ownership = (input.company?.ownershipPercent ?? 100) / 100
        if let valuation = input.companyValuation, let v = input.converter.convert(valuation.value) {
            participation = v.multiplied(by: ownership) // Bewertungen werden für 100 % erfasst
            method = valuation.method
            isEstimate = valuation.isEstimate
        } else if let st = input.companyStatement, let eq = input.converter.convert(st.computedEquity) {
            participation = eq.multiplied(by: ownership)
            method = .bookValue
            isEstimate = false
        }

        var finalAssets = assets
        var finalTotalA = totalA
        let include = input.includeParticipation && participation != nil
        if include, let p = participation {
            let label = "Beteiligung \(input.company?.name ?? "GmbH")" + (method == .bookValue ? (input.companyStatement.map { " (Eigenkapital per \($0.periodEnd.swissFormatted))" } ?? "") : " (Bewertung)")
            finalAssets.append(NetWorthLine(label: label, amount: p, note: isEstimate ? "Schätzung" : nil))
            finalAssets.sort { $0.amount > $1.amount }
            finalTotalA = totalA + p
        }
        var result = PersonalNetWorth(asOf: input.asOf, assets: finalAssets, liabilities: liabilities, totalAssets: finalTotalA,
                                      totalLiabilities: totalL, netWorth: finalTotalA - totalL, liquidity: liquidity,
                                      receivablesFromCompany: receivablesCompany, participationValue: participation,
                                      participationIsEstimate: isEstimate, participationMethod: method, warnings: warnings)
        result.participationIncluded = include
        return result
    }

    public static func company(_ statement: CompanyStatement, loanPositionsAtStatementDate: [LoanPosition]) -> CompanyNetWorth {
        let register = Money.sum(loanPositionsAtStatementDate
            .filter { $0.loan.debtor.companyID == statement.companyID && $0.loan.creditor.isPerson && $0.outstanding.currency == statement.currency }
            .map(\.outstanding), currency: statement.currency)
        var warnings: [String] = []
        if let diff = statement.equityDifference, !diff.isZero {
            warnings.append("Ausgewiesenes Eigenkapital weicht um \(diff.formatted()) vom rechnerischen Eigenkapital ab – bitte Abschlusszahlen prüfen.")
        }
        if register != statement.shareholderLoans {
            warnings.append("Gesellschafterdarlehen gemäss Abschluss (\(statement.shareholderLoans.formatted())) und gemäss Darlehensregister per \(statement.periodEnd.swissFormatted) (\(register.formatted())) stimmen nicht überein.")
        }
        return CompanyNetWorth(statement: statement, totalAssets: statement.totalAssets,
                               liabilitiesThirdParty: statement.liabilitiesThirdParty,
                               shareholderLoansPerStatement: statement.shareholderLoans,
                               shareholderLoansPerRegister: register, bookEquity: statement.computedEquity, warnings: warnings)
    }

    /// Konsolidierte Sicht Privatperson + GmbH (Equity-Methode mit Eliminierung der konzerninternen Darlehen).
    public static func consolidated(personal: PersonalNetWorth, company: CompanyNetWorth?, ownershipPercent: Decimal,
                                    converter: CurrencyConverter) -> ConsolidatedNetWorth {
        let base = converter.baseCurrency
        guard let company,
              let companyAssets = converter.convert(company.totalAssets),
              let company3rd = converter.convert(company.liabilitiesThirdParty),
              let companySL = converter.convert(company.shareholderLoansPerStatement) else {
            return ConsolidatedNetWorth(grossAssets: personal.totalAssets, grossLiabilities: personal.totalLiabilities,
                                        eliminatedIntercompany: .zero(base), timingDifference: .zero(base),
                                        netWorth: personal.netWorthExcludingParticipation,
                                        explanation: "Keine GmbH-Bilanz erfasst – konsolidierte Sicht entspricht der privaten Sicht.")
        }
        let share = ownershipPercent / 100
        let receivable = personal.receivablesFromCompany
        let eliminated = min(receivable, companySL.multiplied(by: share))
        let personalAssetsExcl = personal.participationIncluded ? personal.totalAssets - (personal.participationValue ?? .zero(base)) : personal.totalAssets
        let grossAssets = personalAssetsExcl - receivable + companyAssets.multiplied(by: share)
        let grossLiabilities = personal.totalLiabilities + company3rd.multiplied(by: share) + companySL.multiplied(by: share) - eliminated
        // Konsolidiertes Nettovermögen = privates Nettovermögen (ohne Beteiligung) + Anteil Eigenkapital GmbH.
        let equityShare = (companyAssets - company3rd - companySL).multiplied(by: share)
        let net = personal.netWorthExcludingParticipation + equityShare
        // Ist die Forderung heute höher als die Verbindlichkeit im (älteren) Abschluss, bleibt eine
        // zeitliche Differenz: Darlehen nach dem Bilanzstichtag sind in der GmbH-Bilanz noch nicht enthalten.
        let timing = receivable - eliminated
        let check = grossAssets - grossLiabilities - net
        var explanation = "Forderung gegenüber GmbH (\(receivable.formatted())) gegen Gesellschafterdarlehen der GmbH eliminiert; Beteiligungswert durch Eigenkapital ersetzt."
        if !timing.isZero {
            explanation += " Zeitliche Differenz \(timing.formatted()): Darlehen nach dem Bilanzstichtag – für eine exakte Sicht einen Zwischenabschluss erfassen."
        }
        if !check.isZero && check != -timing {
            explanation += " Rundungsdifferenz \(check.formatted())."
        }
        return ConsolidatedNetWorth(grossAssets: grossAssets, grossLiabilities: grossLiabilities,
                                    eliminatedIntercompany: eliminated, timingDifference: timing, netWorth: net, explanation: explanation)
    }
}
