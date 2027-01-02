import Foundation
import FinanceCore
import FinanceStore

/// Monat nachvollziehen, Jahresabschluss und Überschuss-Planung. Alle Zahlen rechnet die App; Änderungen laufen
/// über Budget-Zuteilungen bzw. Einstellungen (Audit-Trail, Rückgängig).
extension AppModel {

    // MARK: Monat nachvollziehen

    /// Bewegung eines Kontos im Monat: Anfang + Eingänge − Ausgänge = Ende (Abweichung = Korrektur durch einen Auszugsstand).
    struct AccountMovement: Identifiable {
        let account: Account
        let start: Money
        let inflow: Money
        let outflow: Money
        let end: Money
        let count: Int
        var id: UUID { account.id }
        /// Unterschied zwischen nachgerechnetem und ausgewiesenem Endstand (z. B. Auszugsstand, Kursänderung im Depot).
        var adjustment: Money { end - (start + inflow + outflow) }
    }

    func accountMovements(_ month: YearMonth) -> [AccountMovement] {
        let before = balances(at: month.firstDay.adding(days: -1))
        let after = balances(at: month.lastDay)
        let tx = balanceTransactions.filter { $0.bookingDate.yearMonth == month }
        return after.filter { $0.account.owner.isPerson }.compactMap { a in
            let own = tx.filter { $0.accountID == a.account.id && $0.amount.currency == a.balance.currency }
            let start = before.first { $0.account.id == a.account.id }?.balance ?? .zero(a.balance.currency)
            let inflow = Money.sum(own.map(\.amount).filter(\.isPositive), currency: a.balance.currency)
            let outflow = Money.sum(own.map(\.amount).filter(\.isNegative), currency: a.balance.currency)
            guard !own.isEmpty || !start.isZero || !a.balance.isZero else { return nil }
            return AccountMovement(account: a.account, start: start, inflow: inflow, outflow: outflow, end: a.balance, count: own.count)
        }
        .sorted { ($0.account.type.rawValue, $0.account.name) < ($1.account.type.rawValue, $1.account.name) }
    }

    /// Einnahmen des Monats (wirtschaftlich, privat), neueste zuerst.
    func monthIncomes(_ month: YearMonth) -> [Transaction] {
        let person = transactions.filter { $0.scope.isPerson && $0.reviewStatus != .needsReview }
        let ids = Set(AccrualEngine.allocations(in: month, from: person).filter { $0.kind.flowClass == .income }.map(\.transactionID))
        return person.filter { ids.contains($0.id) }.sorted { $0.bookingDate > $1.bookingDate }
    }

    /// Was nicht als Einnahme oder Ausgabe zählt: Umbuchungen, Kartenzahlungen, Säule 3a, Depot, Darlehen, Auslagen.
    struct NeutralGroup: Identifiable {
        let kind: TransactionKind
        let transactions: [Transaction]
        var id: String { kind.rawValue }
        /// Summe der Abgänge (jede Umbuchung nur einmal gezählt).
        var outgoing: Money { Money.sum(transactions.map(\.amount).filter(\.isNegative).map(\.magnitude), currency: transactions.first?.amount.currency ?? "CHF") }
        var incoming: Money { Money.sum(transactions.map(\.amount).filter(\.isPositive), currency: transactions.first?.amount.currency ?? "CHF") }
    }

    func neutralGroups(_ month: YearMonth) -> [NeutralGroup] {
        let list = transactions.filter { $0.scope.isPerson && $0.cashDate.yearMonth == month && [.neutral, .wealthShift].contains($0.kind.flowClass) }
        return Dictionary(grouping: list, by: \.kind).map { NeutralGroup(kind: $0.key, transactions: $0.value.sorted { $0.bookingDate > $1.bookingDate }) }
            .sorted { $0.transactions.count > $1.transactions.count }
    }

    /// Noch ungeprüfte Buchungen des Monats (zählen nicht, bis sie bestätigt sind).
    func pendingInMonth(_ month: YearMonth) -> [Transaction] {
        transactions.filter { $0.reviewStatus == .needsReview && $0.bookingDate.yearMonth == month }
    }

    // MARK: Jahresabschluss

    func yearReview(_ year: Int) -> ClosingPlanner.YearReview {
        let months = YearMonth.range(YearMonth(year, 1), YearMonth(year, 12)).filter { $0 <= today.yearMonth }
        return ClosingPlanner.review(year: year, summaries: months.map { monthSummary($0) }, currency: base)
    }

    /// Nettovermögen zu Jahresbeginn (bzw. zu Beginn der Aufzeichnung, falls später) und am Jahresende (privat).
    func netWorthChange(_ year: Int) -> (start: Money, end: Money, since: LocalDate) {
        var start = LocalDate(year: year - 1, month: 12, day: 31) ?? today
        // Aufzeichnung beginnt erst im Lauf des Jahres: ab dem Tag vor dem ersten Monat mit Daten vergleichen
        let first = envelopeStart
        if first.year == year, first.month > 1 { start = first.firstDay.adding(days: -1) }
        let end = min(LocalDate(year: year, month: 12, day: 31) ?? today, today)
        return (personalNetWorth(at: start).netWorth, personalNetWorth(at: end).netWorth, start)
    }

    /// Stand der Töpfe am Jahresende (Dezember): Defizite und angesparte Reste, die ins neue Jahr gehen.
    func potsAtYearEnd(_ year: Int) -> (deficits: [EnvelopeLine], savedUp: [EnvelopeLine]) {
        let dec = envelope(YearMonth(year, 12))
        return (dec.lines.filter(\.isOver), dec.lines.filter { $0.rest.isPositive && $0.carryOut.isPositive })
    }

    func isYearClosed(_ year: Int) -> Bool { settings.closedYears.contains(year) }

    func closeYear(_ year: Int) {
        var s = settings
        if !s.closedYears.contains(year) { s.closedYears.append(year); s.closedYears.sort() }
        save(s, reason: "Jahresabschluss \(year)")
    }

    /// Startguthaben für den Januar des neuen Jahres als Zuteilungen (aus dem Ersparten).
    func applyStartBudget(_ parts: [(id: String, amount: Money)], year: Int) {
        let january = YearMonth(year, 1)
        for p in parts where p.amount.isPositive {
            allocate(BudgetAllocation(month: january, categoryID: p.id, amount: p.amount, source: .reserve, note: "Startguthaben \(year)"))
        }
    }

    /// Startguthaben eines Jahres wieder entfernen.
    func removeStartBudget(year: Int) {
        for a in budgetAllocations where a.month == YearMonth(year, 1) && a.note == "Startguthaben \(year)" { removeAllocation(a) }
    }

    /// Bereits zugeteiltes Startguthaben für ein Jahr.
    func startBudget(year: Int) -> Money {
        Money.sum(budgetAllocations.filter { $0.month == YearMonth(year, 1) && $0.note == "Startguthaben \(year)" }.map(\.amount), currency: base)
    }

    // MARK: Überschuss planen

    /// Noch möglicher 3a-Betrag im Jahr (Höchstbetrag minus bereits einbezahlt und geplant).
    func pillar3aRoom(year: Int) -> Decimal {
        let input = taxBasis(year: year).input
        let lim = SwissTax.limits(year: year)
        let earned = input.netSalary + input.sideIncome + input.otherIncome
        let max3a = input.hasPensionFund ? lim.pillar3aWithPensionFund : min(earned * 20 / 100, lim.pillar3aWithoutPensionFundMax)
        return max(0, max3a - max(0, input.pillar3a))
    }

    /// Steuerersparnis, wenn im Jahr zusätzlich `amount` in die Säule 3a fliesst (Kanton, Gemeinde, Kirche, Bund).
    func taxSaving3a(year: Int, amount: Decimal) -> Decimal {
        let input = taxBasis(year: year).input
        var more = input
        more.pillar3a += amount
        return max(0, SwissTax.estimate(input).total - SwissTax.estimate(more).total)
    }

    /// Verfügbare Liquidität heute (Konten und Bargeld) – Ausgangspunkt für die Planung.
    var liquidityNow: Money { personalNetWorth(at: today).liquidity }

    func saveSurplusPlan(_ plan: SurplusPlanner.Plan) {
        var s = settings
        s.surplusPlan = plan
        save(s, reason: "Überschuss-Plan \(plan.year) gespeichert")
    }

    /// Vorschlag für die Renditeannahme: die bestätigte Annahme „Neutral“ der Prognosen, sonst 0 %.
    var assumedReturnPercent: Decimal {
        guard settings.forecast.confirmedByUser else { return 0 }
        return settings.forecast.scenarios.first { $0.name == "Neutral" }?.annualReturnPercent ?? 0
    }
}
