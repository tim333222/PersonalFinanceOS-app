import Foundation

// MARK: - Budget

public struct BudgetStatus: Hashable, Sendable, Identifiable {
    public var id: String { categoryID }
    public let categoryID: String
    public let categoryName: String
    public let budget: Money
    public let actual: Money
    public var remaining: Money { budget - actual }
    public var isOver: Bool { actual > budget }
    public var utilization: Double { budget.minorUnits > 0 ? Double(actual.minorUnits) / Double(budget.minorUnits) : (actual.isZero ? 0 : 1) }
}

public struct BudgetReport: Hashable, Sendable {
    public let month: YearMonth
    public let lines: [BudgetStatus]
    /// Ausgaben in Kategorien ohne Budget.
    public let unbudgeted: [BudgetStatus]
    public let totalBudget: Money
    public let totalActual: Money
    public var totalRemaining: Money { totalBudget - totalActual }
    public let overspentLines: [BudgetStatus]
    public let totalOverspend: Money
    /// Netto-Abweichung über alle Kategorien (positiv = mehr ausgegeben als budgetiert).
    public let netVariance: Money
    public let plannedIncome: Money
    /// Rechnerischer Puffer = Einkommen − Budget − freies Sparziel.
    public let computedBuffer: Money
    public let configuredBuffer: Money
    /// Puffer nach Berücksichtigung der Netto-Abweichung. Negativ = das Sparziel ist in Gefahr –
    /// das Sparziel selbst wird bewusst NICHT automatisch reduziert.
    public var bufferAfterVariance: Money { computedBuffer - netVariance }
    public let freeSavingGoal: Money
    public let pillar3aGoal: Money
    public let pillar3aActual: Money
    /// Tatsächlicher Sparbetrag ohne 3a (Einkommen − Konsum − 3a).
    public let freeSavingActual: Money?
    public let consistencyWarnings: [String]
}

public enum BudgetEngine {

    public static func activeLines(_ lines: [BudgetLine], in month: YearMonth) -> [BudgetLine] {
        // Pro Kategorie: eine Zeitraum-Zeile („nur März“, Plan Januar–April) hat Vorrang, sonst gilt die jüngste normale Zeile.
        let valid = lines.filter { $0.isValid(in: month) }
        let grouped = Dictionary(grouping: valid, by: \.categoryID)
        return grouped.values.compactMap { group -> BudgetLine? in
            let periods = group.filter(\.isPeriod)
            if !periods.isEmpty {
                return periods.max { a, b in
                    a.validFrom != b.validFrom ? a.validFrom < b.validFrom : (a.validTo ?? a.validFrom) > (b.validTo ?? b.validFrom)
                }
            }
            return group.max { $0.validFrom < $1.validFrom }
        }.sorted { ($0.sortOrder, $0.categoryID) < ($1.sortOrder, $1.categoryID) }
    }

    public static func report(month: YearMonth, lines: [BudgetLine], categories: [FinanceCategory], summary: MonthSummary,
                              plan: IncomePlan, goals: SavingsGoals, statedTotal: Money? = nil,
                              incomeOverride: Money? = nil, specials: [String: Money] = [:]) -> BudgetReport {
        let base = summary.incomeEconomic.currency
        // Sonderbudgets als zusätzliche Zeilen dieses Monats (Betrag kommt zum normalen Budget dazu)
        var active = activeLines(lines, in: month)
        for (id, amount) in specials where amount.isPositive {
            if let i = active.firstIndex(where: { $0.categoryID == id }) {
                active[i].monthlyAmount = active[i].monthlyAmount + amount
            } else {
                active.append(BudgetLine(categoryID: id, monthlyAmount: amount, validFrom: month, validTo: month, sortOrder: 999, kind: .period))
            }
        }
        let names = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let savingsCategories = Set(categories.filter(\.isSavings).map(\.id))

        var statuses: [BudgetStatus] = []
        for line in active {
            let actual: Money
            if savingsCategories.contains(line.categoryID) {
                actual = summary.pillar3aContributions
            } else {
                actual = summary.expensesByCategory[line.categoryID] ?? .zero(base)
            }
            statuses.append(BudgetStatus(categoryID: line.categoryID, categoryName: names[line.categoryID] ?? line.categoryID,
                                         budget: line.monthlyAmount, actual: actual))
        }
        let budgeted = Set(active.map(\.categoryID))
        let unbudgeted = summary.expensesByCategory
            .filter { !budgeted.contains($0.key) && !$0.value.isZero }
            .map { BudgetStatus(categoryID: $0.key, categoryName: names[$0.key] ?? "Ohne Kategorie", budget: .zero(base), actual: $0.value) }
            .sorted { $0.actual > $1.actual }

        let totalBudget = Money.sum(statuses.map(\.budget), currency: base)
        let totalActual = Money.sum(statuses.map(\.actual), currency: base) + Money.sum(unbudgeted.map(\.actual), currency: base)
        let over = statuses.filter(\.isOver)
        let overspend = Money.sum(over.map { $0.actual - $0.budget }, currency: base) + Money.sum(unbudgeted.map(\.actual), currency: base)
        // Für einen Zeitraum festgelegtes Einkommen („Januar bis Mai 3'300“) ersetzt das normale Einkommen
        let income = incomeOverride ?? plan.budgetableMonthlyIncome
        let computedBuffer = income - totalBudget - goals.freeSavingMonthly

        var warnings: [String] = []
        if let stated = statedTotal, stated != totalBudget {
            warnings.append("Die Summe der Budgetpositionen beträgt \(totalBudget.formatted()), nicht \(stated.formatted()) wie ursprünglich angegeben.")
        }
        if computedBuffer != goals.bufferMonthly {
            warnings.append("Rechnerischer Puffer (Einkommen \(income.formatted()) − Budget \(totalBudget.formatted()) − freies Sparen \(goals.freeSavingMonthly.formatted())) = \(computedBuffer.formatted()); als Ziel hinterlegt sind \(goals.bufferMonthly.formatted()).")
        }
        let freeActual: Money? = summary.incomeEconomic.isZero ? nil : summary.savingsAmount - summary.pillar3aContributions

        return BudgetReport(month: month, lines: statuses, unbudgeted: unbudgeted, totalBudget: totalBudget,
                            totalActual: totalActual, overspentLines: over, totalOverspend: overspend,
                            netVariance: totalActual - totalBudget, plannedIncome: income, computedBuffer: computedBuffer,
                            configuredBuffer: goals.bufferMonthly, freeSavingGoal: goals.freeSavingMonthly,
                            pillar3aGoal: goals.pillar3aMonthly, pillar3aActual: summary.pillar3aContributions,
                            freeSavingActual: freeActual, consistencyWarnings: warnings)
    }
}

// MARK: - Prognosen

public struct ScenarioAssumption: Hashable, Codable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Annahme Jahresrendite investierter Vermögenswerte in Prozent. Vom Benutzer festzulegen.
    public var annualReturnPercent: Decimal
    /// Faktor auf den historischen Sparbetrag (1.0 = wie bisher).
    public var savingsFactor: Decimal

    public init(name: String, annualReturnPercent: Decimal, savingsFactor: Decimal) {
        self.name = name
        self.annualReturnPercent = annualReturnPercent
        self.savingsFactor = savingsFactor
    }
}

public struct ForecastAssumptions: Hashable, Codable, Sendable {
    public var scenarios: [ScenarioAssumption]
    /// Anzahl vergangener Monate für den durchschnittlichen Sparbetrag.
    public var historyMonths: Int
    /// Wurden die Renditeannahmen vom Benutzer bewusst gesetzt?
    public var confirmedByUser: Bool

    public init(scenarios: [ScenarioAssumption], historyMonths: Int = 6, confirmedByUser: Bool = false) {
        self.scenarios = scenarios
        self.historyMonths = historyMonths
        self.confirmedByUser = confirmedByUser
    }

    /// Ausgangswerte. Die Renditen sind KEINE Prognose, sondern bearbeitbare Platzhalter,
    /// bis der Benutzer eigene Annahmen bestätigt (wird in der App deutlich angezeigt).
    public static let defaults = ForecastAssumptions(scenarios: [
        ScenarioAssumption(name: "Konservativ", annualReturnPercent: 0, savingsFactor: Decimal(string: "0.8")!),
        ScenarioAssumption(name: "Neutral", annualReturnPercent: 0, savingsFactor: 1),
        ScenarioAssumption(name: "Optimistisch", annualReturnPercent: 0, savingsFactor: Decimal(string: "1.1")!)
    ])
}

public struct ForecastPoint: Hashable, Sendable {
    public let month: YearMonth
    public let value: Money
}

public struct ScenarioForecast: Hashable, Sendable, Identifiable {
    public var id: String { scenario.name }
    public let scenario: ScenarioAssumption
    public let points: [ForecastPoint]
    public let inOneYear: Money
    public let inFiveYears: Money
}

public struct LiquidityForecast: Hashable, Sendable {
    public let endOfMonth: Money
    public let endOfYear: Money
    public let assumptions: [String]
}

public enum ForecastEngine {

    /// Nettovermögen in die Zukunft fortschreiben.
    /// - investedShare: Anteil des Vermögens, auf den die Renditeannahme angewendet wird (Depots, 3a).
    public static func netWorth(start: Money, invested: Money, monthlySavings: Money, from month: YearMonth,
                                scenario: ScenarioAssumption, months: Int = 60) -> ScenarioForecast {
        let cur = start.currency
        let monthlyRate = scenario.annualReturnPercent / 100 / 12
        let savings = monthlySavings.multiplied(by: scenario.savingsFactor)
        var investedValue = invested.decimalValue
        var otherValue = (start - invested).decimalValue
        var points: [ForecastPoint] = [ForecastPoint(month: month, value: start)]
        for i in 1...max(months, 1) {
            investedValue += investedValue * monthlyRate
            otherValue += savings.decimalValue
            points.append(ForecastPoint(month: month.adding(i), value: Money(investedValue + otherValue, currency: cur)))
        }
        let one = points[min(12, points.count - 1)].value
        let five = points[min(60, points.count - 1)].value
        return ScenarioForecast(scenario: scenario, points: points, inOneYear: one, inFiveYears: five)
    }

    /// Erwartete Liquidität Ende Monat und Ende Jahr auf Basis von Ist-Daten und Budgetplan.
    public static func liquidity(currentLiquidity: Money, today: LocalDate, currentMonth: MonthSummary,
                                 budget: BudgetReport, plan: IncomePlan, goals: SavingsGoals,
                                 thirteenthOutstanding: Money) -> LiquidityForecast {
        let cur = currentLiquidity.currency
        var notes: [String] = []
        // Der Plan rechnet mit normalisiertem Lohn (inkl. 1/13). Ausbezahlt werden aber 12 reguläre Löhne
        // plus der 13. als Einmalzahlung – für die Liquidität zählt der tatsächliche Zahlungsfluss.
        let normalizedGap = plan.salaryPaymentsPerYear > 12
            ? plan.normalizedNetSalary - plan.regularMonthlySalaryPayment : .zero(cur)
        let regularMonthCash = plan.budgetableMonthlyIncome - normalizedGap
        var plannedCashThisMonth = regularMonthCash
        if today.month == plan.thirteenthSalaryMonth { plannedCashThisMonth += thirteenthOutstanding }

        let incomeMissing = max(plannedCashThisMonth - currentMonth.incomeCash, .zero(cur))
        let spendingLeft = Money.sum(budget.lines.filter { !$0.isOver && $0.categoryID != "saeule3a" }
            .map { max($0.remaining, .zero(cur)) }, currency: cur)
        let pillarLeft = max(goals.pillar3aMonthly - currentMonth.pillar3aContributions, .zero(cur))
        let endOfMonth = currentLiquidity + incomeMissing - spendingLeft - pillarLeft
        notes.append("Noch erwarteter Zahlungseingang diesen Monat: \(incomeMissing.formatted()) (Plan als Cashflow minus bereits eingegangen).")
        notes.append("Noch nicht verbrauchtes Budget, das voraussichtlich ausgegeben wird: \(spendingLeft.formatted()).")
        notes.append("Noch offene 3a-Einzahlung diesen Monat: \(pillarLeft.formatted()).")

        let monthsLeft = 12 - today.month
        let monthlySurplus = regularMonthCash - budget.totalBudget
        var endOfYear = endOfMonth + monthlySurplus.multiplied(by: Decimal(monthsLeft))
        notes.append("Pro Folgemonat: Zahlungseingang gemäss Plan − Budget = \(monthlySurplus.formatted()) × \(monthsLeft) Monate.")
        if today.month < plan.thirteenthSalaryMonth && !thirteenthOutstanding.isZero {
            endOfYear += thirteenthOutstanding
            notes.append("13. Monatslohn \(thirteenthOutstanding.formatted()) als Einmalzahlung im \(YearMonth.germanMonthNames[plan.thirteenthSalaryMonth - 1]) berücksichtigt.")
        }
        notes.append("Freies Sparen bleibt in dieser Sicht auf den Konten (Liquidität); Überträge ins Depot reduzieren sie.")
        return LiquidityForecast(endOfMonth: endOfMonth, endOfYear: endOfYear, assumptions: notes)
    }
}

// MARK: - Wiederkehrende Zahlungen und Erinnerungen

public struct RecurringPattern: Hashable, Sendable, Identifiable {
    public var id: String { merchantKey }
    public let merchantKey: String
    public let recurrence: Recurrence
    public let averageAmount: Money
    public let lastDate: LocalDate
    public let nextExpected: LocalDate
    public let occurrences: Int
}

public enum RecurringDetector {

    public static func detect(_ transactions: [Transaction]) -> [RecurringPattern] {
        let expenses = transactions.filter { $0.amount.isNegative && $0.kind.flowClass == .consumption }
        let groups = Dictionary(grouping: expenses) { TextNormalizer.merchantKey(counterparty: $0.counterparty, purpose: $0.purpose) }
        var result: [RecurringPattern] = []
        for (key, txs) in groups where !key.isEmpty && txs.count >= 2 {
            let sorted = txs.sorted { $0.cashDate < $1.cashDate }
            let gaps = zip(sorted, sorted.dropFirst()).map { $0.cashDate.days(until: $1.cashDate) }
            guard !gaps.isEmpty else { continue }
            let median = gaps.sorted()[gaps.count / 2]
            let recurrence: Recurrence
            switch median {
            case 25...35: recurrence = .monthly
            case 80...100: recurrence = .quarterly
            case 170...200: recurrence = .semiAnnual
            case 340...390: recurrence = .annual
            default: continue
            }
            if recurrence == .monthly && sorted.count < 3 { continue }
            let currency = sorted[0].amount.currency
            let same = sorted.filter { $0.amount.currency == currency }
            let avg = Money(minorUnits: same.map { abs($0.amount.minorUnits) }.reduce(0, +) / Int64(max(same.count, 1)), currency: currency)
            let last = sorted.last!.cashDate
            result.append(RecurringPattern(merchantKey: key, recurrence: recurrence, averageAmount: avg, lastDate: last,
                                           nextExpected: last.adding(days: median), occurrences: sorted.count))
        }
        return result.sorted { $0.nextExpected < $1.nextExpected }
    }
}

public enum ReminderEngine {
    /// Erinnerungen für auslaufende Vorauszahlungen (Versicherung, Abo, Serafe …) und Darlehenstermine.
    public static func suggestedReminders(transactions: [Transaction], loans: [Loan], existing: [Reminder],
                                          leadDays: Int = 30) -> [Reminder] {
        var reminders: [Reminder] = []
        let existingTx = Set(existing.compactMap(\.relatedTransactionID))
        let existingLoanDates = Set(existing.compactMap { r in r.relatedLoanID.map { "\($0)|\(r.dueDate.iso)" } })
        for t in transactions where t.isPrepayment && !existingTx.contains(t.id) {
            guard let period = t.servicePeriod, period.months.count >= 3 else { continue }
            let due = period.end.adding(days: -leadDays)
            reminders.append(Reminder(title: "Verlängerung fällig: \(t.counterparty.isEmpty ? t.purpose : t.counterparty) (Periode endet \(period.end.swissFormatted), zuletzt \(t.amount.magnitude.formatted()))",
                                      dueDate: due, relatedTransactionID: t.id))
        }
        for loan in loans {
            for item in loan.schedule where !existingLoanDates.contains("\(loan.id)|\(item.dueDate.iso)") {
                reminders.append(Reminder(title: "\(item.isInterest ? "Zinszahlung" : "Rückzahlung") \(loan.name): \(item.amount.formatted())",
                                          dueDate: item.dueDate, relatedLoanID: loan.id))
            }
        }
        return reminders
    }
}
