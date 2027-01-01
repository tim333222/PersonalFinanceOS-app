import Foundation
import FinanceCore
import FinanceStore

/// Steuerprognose aus den Daten der App: Lohn bisher + Plan für die restlichen Monate, Nebenerwerb, Erträge,
/// Säule 3a, Vermögen. Rechnet lokal mit den hinterlegten Tarifen (Aargau, Aarau, Bund).
extension AppModel {

    struct TaxBasis {
        var input: SwissTax.Input
        /// Was wie in die Schätzung einfliesst (für die Anzeige).
        var lines: [(label: String, value: Money, note: String)]
        var isProjection: Bool
    }

    /// Grundlage der Steuerprognose (zwischengespeichert bis zum nächsten Neuladen der Daten).
    func taxBasis(year: Int) -> TaxBasis {
        if let cached = taxBasisCache[year] { return cached }
        let basis = computeTaxBasis(year: year)
        taxBasisCache[year] = basis
        return basis
    }

    private func computeTaxBasis(year: Int) -> TaxBasis {
        let profile = settings.taxProfile
        var input = SwissTax.Input(year: year)
        input.status = profile.status
        input.children = profile.children
        input.confession = profile.confession
        input.hasPensionFund = profile.hasPensionFund
        input.commute = profile.commutePerYear
        input.mealsAway = profile.mealsAway
        input.otherDeductions = profile.otherDeductions
        input.rates = profile.rates(year: year)

        let current = year == today.year
        let inYear = transactions.filter { $0.bookingDate.year == year && $0.scope.isPerson && $0.reviewStatus != .needsReview }
        func sum(_ list: [Transaction]) -> Decimal { list.reduce(Decimal(0)) { $0 + $1.amount.decimalValue } }
        var lines: [(label: String, value: Money, note: String)] = []

        // Lohn
        let salary = inYear.filter { $0.amount.isPositive && ($0.categoryID == "lohn" || $0.isThirteenthSalary) }
        let salaryMonths = Set(salary.map(\.bookingDate.month)).count
        let plannedSalary = settings.incomePlan.normalizedNetSalary.decimalValue
        let ytdSalary = sum(salary)
        if current || year > today.year {
            input.netSalary = TaxForecast.annualize(ytd: ytdSalary, monthly: plannedSalary, monthsCovered: year > today.year ? 0 : salaryMonths)
            lines.append(("Nettolohn", Money(input.netSalary, currency: base),
                          salaryMonths > 0 ? "\(Money(ytdSalary, currency: base).formatted(fractionDigits: 0)) bisher (\(salaryMonths) Monat\(salaryMonths == 1 ? "" : "e")) + Plan für die übrigen Monate"
                                           : "gemäss Einkommensplan × 12"))
        } else {
            input.netSalary = salary.isEmpty ? plannedSalary * 12 : ytdSalary
            lines.append(("Nettolohn", Money(input.netSalary, currency: base), salary.isEmpty ? "gemäss Einkommensplan × 12" : "gebuchte Lohnzahlungen"))
        }
        // Nebenerwerb und übrige Einkünfte
        let side = inYear.filter { $0.amount.isPositive && ["nebenverdienst", "einkommen_sonstiges"].contains($0.categoryID ?? "") }
        let plannedSide = settings.incomePlan.lines.filter { $0.kind == .sideIncomeGross || $0.kind == .other }.reduce(Decimal(0)) { $0 + $1.monthlyAmount.decimalValue }
        let sideMonths = Set(side.map(\.bookingDate.month)).count
        input.otherIncome = current ? TaxForecast.annualize(ytd: sum(side), monthly: plannedSide, monthsCovered: max(sideMonths, today.month - 1)) : sum(side)
        if input.otherIncome > 0 { lines.append(("Nebenerwerb und übrige Einkünfte", Money(input.otherIncome, currency: base), current ? "bisher + Plan" : "gebucht")) }
        // Vermögenserträge: E-Steuerauszug des Jahres, sonst gebuchte Zinsen/Dividenden
        let etax = taxStatements.filter { $0.taxYear == year }.compactMap(\.statement)
        if !etax.isEmpty {
            input.capitalIncome = etax.reduce(Decimal(0)) { $0 + $1.totalGrossRevenueA + $1.totalGrossRevenueB }
            lines.append(("Zinsen und Dividenden (brutto)", Money(input.capitalIncome, currency: base), "gemäss E-Steuerauszug"))
        } else {
            let capital = inYear.filter { $0.amount.isPositive && ($0.kind == .dividendReceived || $0.kind == .loanInterestReceived || $0.categoryID == "zinsertrag") }
            input.capitalIncome = sum(capital)
            if input.capitalIncome > 0 { lines.append(("Zinsen und Dividenden", Money(input.capitalIncome, currency: base), "gebucht (netto – der E-Steuerauszug liefert später die Bruttowerte)")) }
        }
        // Säule 3a
        let pillarAccounts = Set(accounts.filter { $0.type == .pillar3a }.map(\.id))
        let into3a = inYear.filter { $0.kind == .pillar3aContribution }
        let paid = into3a.filter { pillarAccounts.contains($0.accountID) && $0.amount.isPositive }
        let paid3a = paid.isEmpty ? -sum(into3a.filter { $0.amount.isNegative }) : sum(paid)
        let planned3a = current ? settings.savingsGoals.pillar3aMonthly.decimalValue * Decimal(max(0, 12 - today.month + 1)) : 0
        input.pillar3a = paid3a + (current ? max(0, planned3a - 0) : 0)
        if input.pillar3a > 0 {
            lines.append(("Säule 3a", Money(input.pillar3a, currency: base), current ? "\(Money(paid3a, currency: base).formatted(fractionDigits: 0)) einbezahlt + Plan" : "einbezahlt"))
        }
        // Vermögen (ohne Säule 3a und Freizügigkeit – steuerfrei)
        let asOf = year < today.year ? (LocalDate(year: year, month: 12, day: 31) ?? today) : today
        let nw = personalNetWorth(at: asOf)
        var acc = MoneyAccumulator(converter: converter)
        for b in balances(at: asOf) where [.pillar3a, .vestedBenefits].contains(b.account.type) && b.account.owner.isPerson { acc.add(b.balance) }
        let wealth = (nw.netWorthIncludingParticipation ?? nw.netWorth) - acc.total
        input.wealth = max(0, wealth.decimalValue)
        lines.append(("Vermögen", Money(input.wealth, currency: base), "Nettovermögen per \(asOf.swissFormatted) ohne Säule 3a/Freizügigkeit"))
        return TaxBasis(input: input, lines: lines, isProjection: current)
    }

    func taxEstimate(year: Int) -> SwissTax.Result { SwissTax.estimate(taxBasis(year: year).input) }

    /// Wie viel von dieser Einnahme ungefähr an Steuern geht (Grenzsteuersatz).
    func taxShare(of amount: Money, year: Int) -> Money {
        let rate = SwissTax.marginalRate(taxBasis(year: year).input)
        return Money(amount.decimalValue * rate, currency: amount.currency)
    }

    func saveTaxProfile(_ p: TaxProfile) {
        var s = settings
        s.taxProfile = p
        save(s, reason: "Steuerangaben geändert")
    }
}
