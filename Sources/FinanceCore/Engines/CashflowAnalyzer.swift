import Foundation

public struct MonthSummary: Hashable, Sendable {
    public let month: YearMonth
    /// Cashflow-Sicht
    public var incomeCash: Money
    public var expensesCash: Money
    /// Wirtschaftliche Sicht (Vorauszahlungen verteilt, Miete im Leistungsmonat)
    public var incomeEconomic: Money
    /// Davon ausserordentlich (Geschenke, Erbschaft, Verkäufe …) – bereits in `incomeEconomic` enthalten.
    public var extraordinaryIncomeEconomic: Money = .zero()
    public var expensesEconomic: Money
    public var fixedExpensesEconomic: Money
    public var variableExpensesEconomic: Money
    public var expensesByCategory: [String: Money]
    /// Vermögensaufbau
    public var pillar3aContributions: Money
    public var investmentNetContributions: Money
    public var loansGrantedNet: Money
    /// Buchungen, die noch im Review-Center liegen (nicht gezählt!)
    public var pendingReviewCount: Int
    public var pendingReviewAmount: Money
    /// Beträge ohne verfügbaren Wechselkurs (nicht gezählt!)
    public var unconvertible: [Money]

    /// Sparbetrag = wirtschaftliches Einkommen − wirtschaftliche Konsumausgaben.
    public var savingsAmount: Money { incomeEconomic - expensesEconomic }

    /// Sparquote = Sparbetrag / Einkommen. `nil`, wenn kein Einkommen vorhanden ist (keine Division durch null).
    public var savingsRate: Decimal? {
        guard incomeEconomic.minorUnits > 0 else { return nil }
        return Decimal(savingsAmount.minorUnits) / Decimal(incomeEconomic.minorUnits)
    }

    /// Reguläres Einkommen ohne ausserordentliche Einnahmen.
    public var regularIncomeEconomic: Money { incomeEconomic - extraordinaryIncomeEconomic }

    /// Sparquote nur aus regulärem Einkommen (ohne Geschenke usw.) – zeigt die nachhaltige Sparleistung.
    public var regularSavingsRate: Decimal? {
        guard regularIncomeEconomic.minorUnits > 0 else { return nil }
        let saved = regularIncomeEconomic - expensesEconomic
        return Decimal(saved.minorUnits) / Decimal(regularIncomeEconomic.minorUnits)
    }

    public var netCashflow: Money { incomeCash - expensesCash }
}

public struct CashflowContext: Sendable {
    public var accounts: [Account]
    public var categories: [FinanceCategory]
    public var converter: CurrencyConverter
    public var scope: EntityRef
    /// Budget nach tatsächlichem Datum (Standard der App): keine automatische Verschiebung oder Verteilung –
    /// nur vom Benutzer festgelegte Zeiträume gelten. `false` = wirtschaftliche Sicht (Leistungsmonat).
    public var budgetByActualDate = false

    public init(accounts: [Account], categories: [FinanceCategory], converter: CurrencyConverter, scope: EntityRef = .person) {
        self.accounts = accounts
        self.categories = categories
        self.converter = converter
        self.scope = scope
    }
}

/// Eine Zeile unter einer Budgetkategorie.
public struct CategoryItem: Hashable, Sendable {
    public let transactionID: UUID
    /// Teil einer Aufteilung (nil = ganze Buchung).
    public let partID: UUID?
    /// Ausgabe positiv, Rückerstattung negativ – Anteil in diesem Monat.
    public let amount: Money
    public let date: LocalDate
    /// Verteilt über mehrere Monate?
    public let spread: ServicePeriod?
}

public enum CashflowAnalyzer {

    public static func summary(for month: YearMonth, transactions: [Transaction], context: CashflowContext) -> MonthSummary {
        let base = context.converter.baseCurrency
        let categoryByID = Dictionary(uniqueKeysWithValues: context.categories.map { ($0.id, $0) })
        // Ausgaben zählen im Zahlungsmonat; verteilt werden nur periodische Rechnungen oder auf Wunsch
        // Cashback-Gutschriften machen die Käufe ihrer Abrechnung anteilig günstiger (statt als Gutschrift separat zu zählen)
        let scoped = prepared(transactions, context: context, categoryByID: categoryByID)
        let accountByID = Dictionary(uniqueKeysWithValues: context.accounts.map { ($0.id, $0) })
        let transactionByID = Dictionary(scoped.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var incomeCash = MoneyAccumulator(converter: context.converter)
        var expensesCash = MoneyAccumulator(converter: context.converter)
        var incomeEco = MoneyAccumulator(converter: context.converter)
        var extraordinaryEco = MoneyAccumulator(converter: context.converter)
        var expensesEco = MoneyAccumulator(converter: context.converter)
        var fixedEco = MoneyAccumulator(converter: context.converter)
        var variableEco = MoneyAccumulator(converter: context.converter)
        var pillar = MoneyAccumulator(converter: context.converter)
        var invest = MoneyAccumulator(converter: context.converter)
        var loans = MoneyAccumulator(converter: context.converter)
        var pending = MoneyAccumulator(converter: context.converter)
        var pendingCount = 0
        var byCategory: [String: MoneyAccumulator] = [:]

        // Cashflow-Sicht
        for t in scoped where AccrualEngine.cashMonth(of: t) == month {
            switch t.kind.flowClass {
            case .income: incomeCash.add(t.amount)
            case .consumption: expensesCash.add(-t.amount)
            case .pending:
                pendingCount += 1
                pending.add(t.amount)
            case .wealthShift:
                switch t.kind {
                case .loanGranted: loans.add(t.amount.magnitude)
                case .loanRepaymentReceived: loans.add(-t.amount.magnitude)
                default: break
                }
            case .neutral: break
            }
        }

        // Wirtschaftliche Sicht (bzw. tatsächliches Datum) – auch Sparen/Anlegen, damit eine Einzahlung auf Wunsch
        // auf mehrere Monate verteilt werden kann (z. B. CHF 1'000 in die 3a auf 4 Monate)
        for a in AccrualEngine.allocations(in: month, from: scoped) {
            if a.kind == .pillar3aContribution, let t = transactionByID[a.transactionID] {
                // Nur die abgehende Seite zählen; die eingehende Seite auf dem 3a-Konto ist dieselbe Einzahlung.
                if t.amount.isNegative || t.linkedTransactionID == nil { pillar.add(a.amount.magnitude) }
                continue
            }
            if a.kind == .investmentTransfer, let t = transactionByID[a.transactionID] {
                if let acc = accountByID[t.accountID], !acc.type.isInvestment { invest.add(-a.amount) }
                continue
            }
            switch a.kind.flowClass {
            case .income:
                incomeEco.add(a.amount)
                if let id = a.categoryID, categoryByID[id]?.isExtraordinary == true { extraordinaryEco.add(a.amount) }
            case .consumption:
                let expense = -a.amount
                expensesEco.add(expense)
                let cat = a.categoryID.flatMap { categoryByID[$0] }
                if cat?.nature == .fixed { fixedEco.add(expense) } else { variableEco.add(expense) }
                byCategory[a.categoryID ?? "ohne_kategorie", default: MoneyAccumulator(converter: context.converter)].add(expense)
            default: break
            }
        }

        let unconvertible = [incomeCash, expensesCash, incomeEco, expensesEco].flatMap(\.unconvertible)
        return MonthSummary(
            month: month,
            incomeCash: incomeCash.total, expensesCash: expensesCash.total,
            incomeEconomic: incomeEco.total, extraordinaryIncomeEconomic: extraordinaryEco.total, expensesEconomic: expensesEco.total,
            fixedExpensesEconomic: fixedEco.total, variableExpensesEconomic: variableEco.total,
            expensesByCategory: byCategory.mapValues(\.total),
            pillar3aContributions: pillar.total, investmentNetContributions: invest.total,
            loansGrantedNet: loans.total,
            pendingReviewCount: pendingCount, pendingReviewAmount: pending.total,
            unconvertible: unconvertible
        )
    }

    /// Buchungen, wie alle Auswertungen sie sehen: Bereich gefiltert, Aufteilungen in Teile zerlegt, Cashback verteilt,
    /// Zeitpunkt gemäss Einstellung (tatsächliches Datum bzw. Abgrenzung).
    static func prepared(_ transactions: [Transaction], context: CashflowContext, categoryByID: [String: FinanceCategory]) -> [Transaction] {
        CashbackAllocator.distribute(TransactionSplitter.expand(transactions.filter { $0.scope == context.scope }))
            .map { context.budgetByActualDate ? AccrualEngine.actualDated($0) : AccrualEngine.effective($0, categories: categoryByID) }
    }

    /// Was zählt in einer Kategorie in diesem Monat? Genau dieselbe Rechnung wie `summary` – für die Liste unter einer Budgetkategorie.
    /// `transactionID` ist die ursprüngliche Buchung (auch bei Teilen einer Aufteilung), `amount` der Ausgabenanteil (positiv).
    public static func categoryItems(for month: YearMonth, categoryID: String, transactions: [Transaction],
                                     context: CashflowContext) -> [CategoryItem] {
        let categoryByID = Dictionary(uniqueKeysWithValues: context.categories.map { ($0.id, $0) })
        let scoped = prepared(transactions, context: context, categoryByID: categoryByID)
        let parents = TransactionSplitter.parentIndex(transactions)
        let byID = Dictionary(scoped.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var items: [CategoryItem] = []
        for a in AccrualEngine.allocations(in: month, from: scoped) where a.kind.flowClass == .consumption {
            guard (a.categoryID ?? "ohne_kategorie") == categoryID, let t = byID[a.transactionID] else { continue }
            let p = t.servicePeriod
            items.append(CategoryItem(transactionID: parents[a.transactionID] ?? a.transactionID,
                                      partID: parents[a.transactionID] == nil ? nil : a.transactionID,
                                      amount: -a.amount, date: t.economicDate,
                                      spread: p.flatMap { $0.spansMultipleMonths ? $0 : nil }))
        }
        return items.sorted { $0.date > $1.date }
    }

    public static func summaries(_ months: [YearMonth], transactions: [Transaction], context: CashflowContext) -> [MonthSummary] {
        months.map { summary(for: $0, transactions: transactions, context: context) }
    }

    /// Jahresausgaben je Kategorie (wirtschaftlich).
    public static func annualExpensesByCategory(year: Int, transactions: [Transaction], context: CashflowContext) -> [String: Money] {
        var result: [String: Money] = [:]
        for month in YearMonth.range(YearMonth(year, 1), YearMonth(year, 12)) {
            let s = summary(for: month, transactions: transactions, context: context)
            for (cat, value) in s.expensesByCategory {
                result[cat, default: .zero(context.converter.baseCurrency)] += value
            }
        }
        return result
    }
}

// MARK: - Einkommen und 13. Monatslohn

public struct IncomeMonth: Hashable, Sendable {
    public let month: YearMonth
    public let actualTotal: Money
    public let regularSalary: Money
    public let thirteenthSalary: Money
    public let otherIncome: Money
    /// Geschenke, Erbschaften, Verkäufe … – nicht im normalisierten Durchschnitt.
    public let extraordinaryIncome: Money
}

public struct IncomeAnalysis: Hashable, Sendable {
    public let months: [IncomeMonth]
    /// Durchschnitt pro Monat über die betrachteten Monate (inkl. 13. Monatslohn).
    public let normalizedMonthlyAverage: Money
    /// Erwarteter 13. Monatslohn gemäss Plan, falls im Zeitraum noch nicht erhalten.
    public let expectedThirteenthOutstanding: Money
}

public enum IncomeNormalizer {
    /// Unterscheidet tatsächlichen Zahlungseingang, regulären Lohn, 13. Monatslohn und
    /// normalisierten Monatsdurchschnitt.
    public static func analyze(months: [YearMonth], transactions: [Transaction], plan: IncomePlan,
                               converter: CurrencyConverter, extraordinaryCategoryIDs: Set<String> = []) -> IncomeAnalysis {
        let base = converter.baseCurrency
        var result: [IncomeMonth] = []
        var total = Money.zero(base)
        var thirteenthReceived = Money.zero(base)
        for month in months {
            var regular = Money.zero(base)
            var thirteenth = Money.zero(base)
            var other = Money.zero(base)
            var extraordinary = Money.zero(base)
            for t in transactions where t.scope == .person && t.kind.flowClass == .income && t.cashDate.yearMonth == month {
                guard let value = converter.convert(t.amount) else { continue }
                if t.categoryID == "lohn" {
                    if t.isThirteenthSalary {
                        // Ist der 13. zusammen mit dem regulären Lohn ausbezahlt, wird der reguläre Anteil abgezogen.
                        let regularPart = plan.regularMonthlySalaryPayment
                        if value.minorUnits > regularPart.minorUnits * 3 / 2 {
                            regular += regularPart
                            thirteenth += value - regularPart
                        } else {
                            thirteenth += value
                        }
                    } else {
                        regular += value
                    }
                } else if let c = t.categoryID, extraordinaryCategoryIDs.contains(c) {
                    extraordinary += value
                } else {
                    other += value
                }
            }
            let sum = regular + thirteenth + other
            total += sum
            thirteenthReceived += thirteenth
            result.append(IncomeMonth(month: month, actualTotal: sum + extraordinary, regularSalary: regular, thirteenthSalary: thirteenth,
                                      otherIncome: other, extraordinaryIncome: extraordinary))
        }
        let average = months.isEmpty ? Money.zero(base) : Money(minorUnits: total.minorUnits / Int64(months.count), currency: base)
        let expected = plan.salaryPaymentsPerYear > 12 ? plan.regularMonthlySalaryPayment : .zero(base)
        let outstanding = thirteenthReceived.minorUnits > 0 ? Money.zero(base) : expected
        return IncomeAnalysis(months: result, normalizedMonthlyAverage: average, expectedThirteenthOutstanding: outstanding)
    }
}
