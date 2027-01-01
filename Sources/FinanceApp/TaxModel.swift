import Foundation
import FinanceCore
import FinanceStore

/// Steuerprognose aus den Daten der App: Lohn bisher + Plan für die restlichen Monate, Nebenerwerb, übrige steuerpflichtige
/// Einkünfte, Erträge, Säule 3a, Vermögen. Jede Einnahme ist steuerpflichtig oder steuerfrei (automatisch oder von dir
/// festgelegt) – nur steuerpflichtige zählen. Rechnet lokal mit den hinterlegten Tarifen (Aargau, Aarau, Bund).
extension AppModel {

    struct TaxBasis {
        var input: SwissTax.Input
        /// Was wie in die Schätzung einfliesst (für die Anzeige).
        var lines: [(label: String, value: Money, note: String)]
        var isProjection: Bool
        /// Steuerfreie Einnahmen des Jahres (nicht in der Prognose).
        var taxFree: Money
        var taxFreeCount: Int
        /// Automatisch entschiedene Einnahmen, die du bestätigen solltest.
        var uncertainCount: Int
    }

    /// Eine Einnahme mit ihrem Steuerentscheid.
    struct TaxIncomeItem: Identifiable {
        let transaction: Transaction
        let decision: TaxableIncome.Decision
        var id: UUID { transaction.id }
    }

    /// Alle Einnahmen eines Jahres (ohne solche in der Durchsicht), neueste zuerst.
    func taxIncomeItems(year: Int) -> [TaxIncomeItem] {
        transactions.filter { $0.bookingDate.year == year && $0.reviewStatus != .needsReview }
            .compactMap { t in TaxableIncome.decide(t, category: category(t.categoryID)).map { TaxIncomeItem(transaction: t, decision: $0) } }
            .sorted { $0.transaction.bookingDate > $1.transaction.bookingDate }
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
        profile.apply(to: &input, year: year)

        let current = year == today.year
        let future = year > today.year
        let items = taxIncomeItems(year: year)
        func total(_ list: [TaxIncomeItem]) -> Decimal {
            var acc = MoneyAccumulator(converter: converter)
            for item in list { acc.add(item.transaction.amount) }
            return acc.total.decimalValue
        }
        func money(_ d: Decimal) -> Money { Money(d, currency: base) }
        let taxable = items.filter(\.decision.taxable)
        func bucket(_ b: TaxableIncome.Bucket) -> [TaxIncomeItem] { taxable.filter { $0.decision.bucket == b } }
        var lines: [(label: String, value: Money, note: String)] = []
        let elapsed = future ? 0 : (current ? today.month - 1 : 12)

        // Geplante Einnahmen (Einkommensplan) – steuerfrei markierte Zeilen zählen nicht
        let taxFreePlan = Set(profile.taxFreePlanLines)
        func planned(_ kind: IncomePlanKind) -> Decimal {
            settings.incomePlan.lines.filter { $0.kind == kind && !taxFreePlan.contains($0.id) }.reduce(Decimal(0)) { $0 + $1.monthlyAmount.decimalValue }
        }

        // Lohn
        let salary = bucket(.salary)
        let salaryMonths = Set(salary.map(\.transaction.bookingDate.month)).count
        let plannedSalary = settings.incomePlan.normalizedNetSalary.decimalValue
        let ytdSalary = total(salary)
        if current || future {
            input.netSalary = TaxForecast.annualize(ytd: ytdSalary, monthly: plannedSalary, monthsCovered: future ? 0 : salaryMonths)
            lines.append(("Nettolohn", money(input.netSalary),
                          salaryMonths > 0 && !future ? "\(money(ytdSalary).formatted(fractionDigits: 0)) bisher (\(salaryMonths) Monat\(salaryMonths == 1 ? "" : "e")) + Plan für die übrigen Monate"
                                                      : "gemäss Einkommensplan × 12"))
        } else {
            input.netSalary = salary.isEmpty ? plannedSalary * 12 : ytdSalary
            lines.append(("Nettolohn", money(input.netSalary), salary.isEmpty ? "gemäss Einkommensplan × 12" : "gebuchte Lohnzahlungen"))
        }
        // Nebenerwerb
        let side = bucket(.sideIncome)
        let sideMonths = Set(side.map(\.transaction.bookingDate.month)).count
        input.sideIncome = current || future
            ? TaxForecast.annualize(ytd: total(side), monthly: planned(.sideIncomeGross), monthsCovered: max(sideMonths, elapsed))
            : total(side)
        if input.sideIncome > 0 {
            lines.append(("Nebenerwerb", money(input.sideIncome), (current ? "bisher + Plan" : (future ? "gemäss Plan" : "gebucht")) + " · Pauschalabzug 20 % (800–2'400)"))
        }
        // Übrige steuerpflichtige Einkünfte (Taggelder, Renten, Miete, Boni …)
        let other = bucket(.other)
        let otherMonths = Set(other.map(\.transaction.bookingDate.month)).count
        input.otherIncome = current || future
            ? TaxForecast.annualize(ytd: total(other), monthly: planned(.other), monthsCovered: max(otherMonths, elapsed))
            : total(other)
        if input.otherIncome > 0 {
            lines.append(("Übrige steuerpflichtige Einkünfte", money(input.otherIncome), current ? "bisher + Plan" : (future ? "gemäss Plan" : "gebucht")))
        }
        // Vermögenserträge: E-Steuerauszug des Jahres, sonst gebuchte Zinsen/Dividenden
        let etax = taxStatements.filter { $0.taxYear == year }.compactMap(\.statement)
        if !etax.isEmpty {
            input.capitalIncome = etax.reduce(Decimal(0)) { $0 + $1.totalGrossRevenueA + $1.totalGrossRevenueB }
            input.debtInterest += etax.reduce(Decimal(0)) { $0 + $1.totalDebtInterest }
            lines.append(("Zinsen und Dividenden (brutto)", money(input.capitalIncome), "gemäss E-Steuerauszug"))
        } else {
            input.capitalIncome = total(bucket(.capital))
            if input.capitalIncome > 0 { lines.append(("Zinsen und Dividenden", money(input.capitalIncome), "gebucht (netto – der E-Steuerauszug liefert später die Bruttowerte)")) }
        }
        // Säule 3a
        let pillarAccounts = Set(accounts.filter { $0.type == .pillar3a }.map(\.id))
        let inYear = transactions.filter { $0.bookingDate.year == year && $0.scope.isPerson && $0.reviewStatus != .needsReview }
        let into3a = inYear.filter { $0.kind == .pillar3aContribution }
        func sum(_ list: [Transaction]) -> Decimal { list.reduce(Decimal(0)) { $0 + $1.amount.decimalValue } }
        let paid = into3a.filter { pillarAccounts.contains($0.accountID) && $0.amount.isPositive }
        let paid3a = paid.isEmpty ? -sum(into3a.filter { $0.amount.isNegative }) : sum(paid)
        let remainingMonths = future ? 12 : (current ? max(0, 12 - today.month + 1) : 0)
        input.pillar3a = paid3a + settings.savingsGoals.pillar3aMonthly.decimalValue * Decimal(remainingMonths)
        if input.pillar3a > 0 {
            lines.append(("Säule 3a", money(input.pillar3a), current ? "\(money(paid3a).formatted(fractionDigits: 0)) einbezahlt + Plan" : (future ? "gemäss Plan" : "einbezahlt")))
        }
        // Vermögen (ohne Säule 3a und Freizügigkeit – steuerfrei)
        let asOf = year < today.year ? (LocalDate(year: year, month: 12, day: 31) ?? today) : today
        let nw = personalNetWorth(at: asOf)
        var acc = MoneyAccumulator(converter: converter)
        for b in balances(at: asOf) where [.pillar3a, .vestedBenefits].contains(b.account.type) && b.account.owner.isPerson { acc.add(b.balance) }
        let wealth = (nw.netWorthIncludingParticipation ?? nw.netWorth) - acc.total
        input.wealth = max(0, wealth.decimalValue)
        lines.append(("Vermögen", money(input.wealth), "Nettovermögen per \(asOf.swissFormatted) ohne Säule 3a/Freizügigkeit"))

        let free = items.filter { !$0.decision.taxable }
        return TaxBasis(input: input, lines: lines, isProjection: current || future, taxFree: money(total(free)), taxFreeCount: free.count,
                        uncertainCount: items.filter(\.decision.uncertain).count)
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

    /// Steuerpflicht einer Einnahme festlegen (nil = wieder automatisch). Mit Audit-Trail und Rückgängig.
    func setTaxTreatment(_ id: UUID, _ treatment: TaxTreatment?) {
        guard var t = transactions.first(where: { $0.id == id }), t.taxTreatment != treatment else { return }
        t.taxTreatment = treatment
        update(t, reason: treatment.map { "Für die Steuern als \($0.label) markiert" } ?? "Steuerpflicht wieder automatisch")
    }

    /// Geplante Einnahme (Einkommensplan) als steuerfrei bzw. steuerpflichtig festlegen.
    func setPlanLineTaxFree(_ id: UUID, _ taxFree: Bool) {
        var p = settings.taxProfile
        p.taxFreePlanLines.removeAll { $0 == id }
        if taxFree { p.taxFreePlanLines.append(id) }
        saveTaxProfile(p)
    }
}
