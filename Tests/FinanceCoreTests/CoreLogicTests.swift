import XCTest
@testable import FinanceCore

final class DuplicateDetectionTests: XCTestCase {
    let account = Account(name: "Privatkonto", type: .checking)

    func tx(_ date: String, _ amount: Decimal, _ cp: String, _ purpose: String = "", ext: String? = nil) -> Transaction {
        Transaction(accountID: account.id, externalID: ext, bookingDate: d(date), amount: .chf(amount), counterparty: cp, purpose: purpose)
    }

    func testSameStatementImportedTwiceIsFullyDetected() {
        let statement = [tx("2026-11-01", -12.5, "Coop"), tx("2026-11-02", -60, "SBB"), tx("2026-11-25", 4430.77, "Arbeitgeber AG", "Lohn")]
        let reimport = statement.map { var c = $0; c.id = UUID(); return c }
        let matches = DuplicateDetector.detect(incoming: reimport, existing: statement)
        XCTAssertEqual(matches.count, 3)
        XCTAssertTrue(matches.allSatisfy { $0.level == .certain })
    }

    func testIdenticalPurchasesSameDayAreCountedAsMultiset() {
        // Bestand: 2× Kaffee am selben Tag. Neuer, überlappender Auszug: 3× Kaffee → 2 Duplikate, 1 neu.
        let existing = [tx("2026-11-03", -4.5, "Café Bar"), tx("2026-11-03", -4.5, "Café Bar")]
        let incoming = [tx("2026-11-03", -4.5, "Café Bar"), tx("2026-11-03", -4.5, "Café Bar"), tx("2026-11-03", -4.5, "Café Bar")]
        let matches = DuplicateDetector.detect(incoming: incoming, existing: existing)
        XCTAssertEqual(matches.filter { $0.level == .certain }.count, 2)
        XCTAssertEqual(Set(matches.map(\.existingID)).count, 2, "Jede Bestandsbuchung wird höchstens einmal zugeordnet")
    }

    func testOverlappingPeriodsOnlyNewTransactionsRemain() {
        let october = [tx("2026-10-28", -20, "Migros"), tx("2026-10-30", -35, "Shell")]
        let overlapping = [tx("2026-10-30", -35, "Shell"), tx("2026-11-02", -18, "Migros")]
        let matches = DuplicateDetector.detect(incoming: overlapping, existing: october)
        XCTAssertEqual(matches.map(\.incomingIndex), [0])
    }

    func testExternalIDWins() {
        let existing = [tx("2026-11-01", -100, "A", ext: "TX-1")]
        let incoming = [tx("2026-11-02", -100, "A geändert", ext: "TX-1")]
        XCTAssertEqual(DuplicateDetector.detect(incoming: incoming, existing: existing).first?.level, .certain)
    }

    func testFuzzyDuplicateIsOnlyFlagged() {
        let existing = [tx("2026-11-01", -89.9, "Digitec Galaxus AG", "Bestellung 123")]
        let incoming = [tx("2026-11-03", -89.9, "DIGITEC GALAXUS", "Bestellung 123")]
        let m = DuplicateDetector.detect(incoming: incoming, existing: existing)
        XCTAssertEqual(m.first?.level, .probable, "Wird angezeigt, nicht blind verworfen")
    }

    func testDifferentAccountsAreNeverDuplicates() {
        let other = Account(name: "Sparkonto", type: .savings)
        let existing = [tx("2026-11-01", -50, "X")]
        var inc = tx("2026-11-01", -50, "X")
        inc.accountID = other.id
        XCTAssertTrue(DuplicateDetector.detect(incoming: [inc], existing: existing).isEmpty)
    }
}

final class AllocationTests: XCTestCase {
    func testLargestRemainderKeepsEveryRappen() {
        let parts = Money.chf(1000).allocate(weights: [1, 1, 1])
        XCTAssertEqual(parts.map(\.minorUnits), [33334, 33333, 33333])
        XCTAssertEqual(Money.sum(parts), .chf(1000))
    }

    func testPartialMonthsAreWeightedAndSumIsExact() {
        let p = ServicePeriod(start: d("2026-03-15"), end: d("2027-03-14"))!
        let t = Transaction(accountID: UUID(), bookingDate: d("2026-03-10"), servicePeriod: p, amount: .chf(-999.99), kind: .expense)
        let a = AccrualEngine.economicAllocations(for: t)
        XCTAssertEqual(a.count, 13)
        XCTAssertEqual(Money.sum(a.map(\.amount)), .chf(-999.99))
        XCTAssertLessThan(abs(a.first!.amount.minorUnits), abs(a[1].amount.minorUnits), "Angebrochener Monat wiegt weniger")
    }

    func testCreditCardPurchaseUsesTransactionDate() {
        let t = Transaction(accountID: UUID(), transactionDate: d("2026-10-30"), bookingDate: d("2026-11-02"), amount: .chf(-40), kind: .expense)
        XCTAssertEqual(AccrualEngine.economicAllocations(for: t).first?.month, YearMonth(2026, 10))
        XCTAssertEqual(AccrualEngine.cashMonth(of: t), YearMonth(2026, 11))
    }

    func testBudgetMonthOverride() {
        let t = Transaction(accountID: UUID(), bookingDate: d("2026-11-30"), budgetMonthOverride: YearMonth(2026, 12), amount: .chf(-10), kind: .expense)
        XCTAssertEqual(AccrualEngine.economicAllocations(for: t).first?.month, YearMonth(2026, 12))
    }

    func testDateArithmetic() {
        XCTAssertEqual(d("2024-02-28").adding(days: 1), d("2024-02-29"))
        XCTAssertEqual(d("2026-12-31").adding(days: 1), d("2027-01-01"))
        XCTAssertEqual(d("2026-01-31").adding(months: 1), d("2026-02-28"))
        XCTAssertEqual(LocalDate(julianDay: d("2026-11-03").julianDay), d("2026-11-03"))
    }
}

final class TransferAndSavingsTests: XCTestCase {
    let categories = DefaultConfiguration.categories
    let converter = CurrencyConverter()

    func testInternalTransferIsNeitherIncomeNorExpense() {
        let a = Account(name: "Privat", type: .checking, iban: "CH5604835012345678009")
        let b = Account(name: "Sparkonto", type: .savings, iban: "CH9300762011623852957")
        let ctx = ClassifierContext(accounts: [a, b], categories: categories, rules: [])
        var out = Transaction(accountID: a.id, bookingDate: d("2026-11-10"), amount: .chf(-2000), counterparty: "Max Muster",
                              counterpartyIBAN: "CH93 0076 2011 6238 5295 7", purpose: "Sparen")
        TransactionClassifier.apply(TransactionClassifier.classify(out, context: ctx), to: &out)
        XCTAssertEqual(out.kind, .internalTransfer)
        XCTAssertEqual(out.linkedAccountID, b.id)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [out],
                                         context: CashflowContext(accounts: [a, b], categories: categories, converter: converter))
        XCTAssertEqual(s.expensesCash, .zero())
        XCTAssertEqual(s.incomeCash, .zero())
    }

    func testSavingsRate() {
        let acc = Account(name: "Privat", type: .checking)
        let txs = [
            Transaction(accountID: acc.id, bookingDate: d("2026-11-25"), amount: .chf(5150), kind: .income, categoryID: "lohn", reviewStatus: .confirmed),
            Transaction(accountID: acc.id, bookingDate: d("2026-11-05"), amount: .chf(-3000), kind: .expense, categoryID: "lebensmittel", reviewStatus: .confirmed),
            Transaction(accountID: acc.id, bookingDate: d("2026-11-06"), amount: .chf(100), kind: .refund, categoryID: "lebensmittel", reviewStatus: .confirmed)
        ]
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: txs,
                                         context: CashflowContext(accounts: [acc], categories: categories, converter: converter))
        XCTAssertEqual(s.expensesEconomic, .chf(2900), "Rückerstattung reduziert die Ausgaben")
        XCTAssertEqual(s.savingsAmount, .chf(2250))
        XCTAssertEqual(s.savingsRate!.rounded(4), Decimal(string: "0.4369"))
        let empty = CashflowAnalyzer.summary(for: YearMonth(2026, 10), transactions: txs,
                                             context: CashflowContext(accounts: [acc], categories: categories, converter: converter))
        XCTAssertNil(empty.savingsRate, "Keine Division durch null ohne Einkommen")
    }

    func testForeignCurrencyWithoutRateIsReportedNotGuessed() {
        let acc = Account(name: "EUR", type: .checking, currency: "EUR")
        let t = Transaction(accountID: acc.id, bookingDate: d("2026-11-01"), amount: Money(-50, currency: "EUR"), kind: .expense, reviewStatus: .confirmed)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t],
                                         context: CashflowContext(accounts: [acc], categories: categories, converter: converter))
        XCTAssertEqual(s.expensesEconomic, .zero())
        XCTAssertFalse(s.unconvertible.isEmpty)
    }

    func testThirteenthSalaryNormalization() {
        let plan = DefaultConfiguration.incomePlan
        XCTAssertEqual(plan.budgetableMonthlyIncome, .chf(5150))
        XCTAssertEqual(plan.regularMonthlySalaryPayment, .chf(Decimal(string: "4430.77")!))
        let acc = Account(name: "Privat", type: .checking)
        var txs: [Transaction] = []
        for m in 1...12 {
            txs.append(Transaction(accountID: acc.id, bookingDate: LocalDate(year: 2026, month: m, day: 25)!, amount: .chf(Decimal(string: "4430.77")!),
                                   kind: .income, categoryID: "lohn", reviewStatus: .confirmed))
        }
        txs.append(Transaction(accountID: acc.id, bookingDate: d("2026-11-25"), amount: .chf(Decimal(string: "4430.77")!), kind: .income,
                               categoryID: "lohn", isThirteenthSalary: true, reviewStatus: .confirmed))
        let analysis = IncomeNormalizer.analyze(months: YearMonth.range(YearMonth(2026, 1), YearMonth(2026, 12)), transactions: txs,
                                                plan: plan, converter: converter)
        XCTAssertEqual(analysis.months[10].thirteenthSalary, .chf(Decimal(string: "4430.77")!))
        XCTAssertEqual(analysis.months[10].actualTotal, .chf(Decimal(string: "8861.54")!), "Realer Cashflow November")
        XCTAssertEqual(analysis.normalizedMonthlyAverage, .chf(Decimal(string: "4800.00")!), "Normalisierter Monatsdurchschnitt")
        XCTAssertEqual(analysis.expectedThirteenthOutstanding, .zero())
    }
}

final class NetWorthAndLoanTests: XCTestCase {
    let converter = CurrencyConverter()

    func testParticipationIsSeparateAndNeverAddedSilently() {
        let company = CompanyProfile(name: "Muster GmbH")
        let bank = Account(name: "Privat", type: .checking, openingBalance: .chf(30000), openingDate: d("2026-01-01"))
        let loan = Loan(name: "Schuldschein", creditor: .person, debtor: .company(company.id), principal: .chf(20000), disbursementDate: d("2025-06-01"))
        let statement = CompanyStatement(companyID: company.id, periodStart: d("2025-01-01"), periodEnd: d("2025-12-31"),
                                         cash: .chf(45000), receivables: .chf(15000), liabilitiesThirdParty: .chf(10000),
                                         shareholderLoans: .chf(20000), reportedEquity: .chf(30000))
        let asOf = d("2026-11-30")
        let bal = BalanceEngine.balance(of: bank, at: asOf, snapshots: [], transactions: [])
        let pos = LoanLedger.position(of: loan, events: [], asOf: asOf)
        let personal = NetWorthCalculator.personal(NetWorthInput(asOf: asOf, balances: [bal], loanPositions: [pos], company: company,
                                                                 companyStatement: statement, converter: converter))
        XCTAssertEqual(personal.netWorth, .chf(50000), "Bank 30'000 + Forderung 20'000; Beteiligung NICHT enthalten")
        XCTAssertEqual(personal.participationValue, .chf(30000), "Buchwert separat ausgewiesen")
        XCTAssertEqual(personal.netWorthIncludingParticipation, .chf(80000))

        let posAtStatement = LoanLedger.position(of: loan, events: [], asOf: statement.periodEnd)
        let companyNW = NetWorthCalculator.company(statement, loanPositionsAtStatementDate: [posAtStatement])
        XCTAssertTrue(companyNW.warnings.isEmpty)
        let cons = NetWorthCalculator.consolidated(personal: personal, company: companyNW, ownershipPercent: 100, converter: converter)
        XCTAssertEqual(cons.netWorth, .chf(80000), "Konsolidiert: Forderung eliminiert, Eigenkapital statt Beteiligung")
        XCTAssertEqual(cons.grossAssets, .chf(90000), "30'000 Bank + 60'000 GmbH-Aktiven, Forderung eliminiert")
        XCTAssertEqual(cons.grossLiabilities, .chf(10000), "Nur Drittschulden der GmbH")
    }

    func testManualValuationIsMarkedAsEstimate() {
        let company = CompanyProfile(name: "Muster GmbH")
        let valuation = CompanyValuation(companyID: company.id, date: d("2026-06-30"), method: .manualEstimate, value: .chf(120000))
        let p = NetWorthCalculator.personal(NetWorthInput(asOf: d("2026-11-30"), balances: [], loanPositions: [], company: company,
                                                          companyValuation: valuation, converter: converter))
        XCTAssertTrue(p.participationIsEstimate)
        XCTAssertEqual(p.participationValue, .chf(120000))
        XCTAssertEqual(p.netWorth, .zero(), "Schätzung fliesst nicht ins Nettovermögen")
    }

    func testRegisterMismatchIsWarned() {
        let company = CompanyProfile(name: "Muster GmbH")
        let loan = Loan(name: "S", creditor: .person, debtor: .company(company.id), principal: .chf(20000), disbursementDate: d("2025-06-01"))
        let st = CompanyStatement(companyID: company.id, periodStart: d("2025-01-01"), periodEnd: d("2025-12-31"), cash: .chf(50000), shareholderLoans: .chf(15000))
        let c = NetWorthCalculator.company(st, loanPositionsAtStatementDate: [LoanLedger.position(of: loan, events: [], asOf: st.periodEnd)])
        XCTAssertFalse(c.warnings.isEmpty)
    }

    func testLoanRepaymentsAndInterest() {
        let loan = Loan(name: "S", creditor: .person, debtor: .company(UUID()), principal: .chf(20000), disbursementDate: d("2026-01-01"),
                        interestRatePercent: 2)
        let events = [
            LoanEvent(loanID: loan.id, date: d("2026-03-31"), type: .repayment, amount: .chf(5000)),
            LoanEvent(loanID: loan.id, date: d("2026-03-31"), type: .interestPayment, amount: .chf(100))
        ]
        let p = LoanLedger.position(of: loan, events: events, asOf: d("2026-09-30"))
        XCTAssertEqual(p.outstanding, .chf(15000))
        XCTAssertEqual(p.interestPaid, .chf(100))
        // 30/360: 31.03. → 30.09. = 180 Tage; 15'000 × 2 % × 180/360 = 150
        XCTAssertEqual(p.accruedInterestEstimate, .chf(150))
    }

    func testCreditCardBalanceIsLiability() {
        let card = Account(name: "Visa", type: .creditCard, openingBalance: .zero(), openingDate: d("2026-11-01"))
        let t = Transaction(accountID: card.id, bookingDate: d("2026-11-10"), amount: .chf(-300), kind: .expense)
        let bal = BalanceEngine.balance(of: card, at: d("2026-11-30"), snapshots: [], transactions: [t])
        let nw = NetWorthCalculator.personal(NetWorthInput(asOf: d("2026-11-30"), balances: [bal], loanPositions: [], converter: converter))
        XCTAssertEqual(nw.totalLiabilities, .chf(300))
        XCTAssertEqual(nw.netWorth, .chf(-300))
    }
}

final class InvestmentTests: XCTestCase {
    func testAverageCostHoldingAndRealizedGain() {
        let acc = UUID()
        let sec = Security(name: "Vanguard FTSE All-World", isin: "IE00BK5BQT80", symbol: "VWRL", currency: "CHF")
        let txs = [
            InvestmentTransaction(accountID: acc, securityID: sec.id, date: d("2026-01-10"), type: .buy, quantity: 10, pricePerUnit: 100, grossAmount: .chf(1000), fee: .chf(10)),
            InvestmentTransaction(accountID: acc, securityID: sec.id, date: d("2026-03-10"), type: .buy, quantity: 10, pricePerUnit: 120, grossAmount: .chf(1200)),
            InvestmentTransaction(accountID: acc, securityID: sec.id, date: d("2026-06-10"), type: .sell, quantity: 5, pricePerUnit: 130, grossAmount: .chf(650), fee: .chf(5)),
            InvestmentTransaction(accountID: acc, securityID: sec.id, date: d("2026-07-01"), type: .dividend, grossAmount: .chf(30))
        ]
        let quote = PriceQuote(securityID: sec.id, date: d("2026-11-02"), price: 140, currency: "CHF", source: "Test")
        let h = PortfolioEngine.holdings(transactions: txs, securities: [sec], quotes: [quote], asOf: d("2026-11-03")).first!
        XCTAssertEqual(h.quantity, 15)
        XCTAssertEqual(h.costBasis, .chf(Decimal(string: "1657.50")!))
        XCTAssertEqual(h.realizedGain, .chf(Decimal(string: "92.50")!))
        XCTAssertEqual(h.marketValue, .chf(2100))
        XCTAssertEqual(h.unrealizedGain, .chf(Decimal(string: "442.50")!))
        XCTAssertEqual(h.dividends, .chf(30))
        XCTAssertEqual(h.fees, .chf(15))
        XCTAssertFalse(h.isStale(asOf: d("2026-11-03")))
        XCTAssertTrue(h.isStale(asOf: d("2026-11-20")), "Veraltete Kurse werden gekennzeichnet")
    }

    func testModifiedDietzWithWithdrawal() {
        let r = PerformanceEngine.performance(startDate: d("2026-01-01"), startValue: .chf(10000), endDate: d("2026-12-31"),
                                              endValue: .chf(9000), flows: [ExternalFlow(date: d("2026-07-01"), amount: .chf(-2000))])
        XCTAssertEqual(r.investmentGain, .chf(1000), "Auszahlung ist kein Verlust")
        XCTAssertGreaterThan(r.modifiedDietzReturn!, 0)
    }
}

final class ParsingTests: XCTestCase {

    func testNumberFormats() {
        XCTAssertEqual(NumberParser.parse("1'234.50"), Decimal(string: "1234.50"))
        XCTAssertEqual(NumberParser.parse("1’234.50"), Decimal(string: "1234.50"))
        XCTAssertEqual(NumberParser.parse("-1.234,50"), Decimal(string: "-1234.50"))
        XCTAssertEqual(NumberParser.parse("123.00-"), Decimal(string: "-123"))
        XCTAssertEqual(NumberParser.parse("(45.00)"), Decimal(string: "-45"))
        XCTAssertEqual(NumberParser.parse("CHF 3'600.00"), Decimal(string: "3600"))
        XCTAssertEqual(NumberParser.parse("1.234", style: .commaDecimal), Decimal(string: "1234"))
        XCTAssertNil(NumberParser.parse("abc"))
    }

    func testDateDetection() {
        XCTAssertEqual(DateParser.detect(["01.11.2026", "15.11.2026"]), .dmyDot)
        XCTAssertEqual(DateParser.detect(["2026-11-01"]), .ymdDash)
        XCTAssertEqual(DateParser.detect(["11/25/2026", "11/02/2026"]), .mdySlash)
        XCTAssertEqual(DateParser.detect(["25/11/2026"]), .dmySlash)
        XCTAssertEqual(DateParser.parse("46000", format: .excelSerial), d("2025-12-09"))
    }

    func testSwissBankCSVWithPreambleAndDebitCreditColumns() {
        let csv = """
        Kontoauszug;;;;;
        IBAN;CH93 0076 2011 6238 5295 7;;;;
        ;;;;;
        Buchungsdatum;Valuta;Buchungstext;Belastung;Gutschrift;Saldo
        01.11.2026;01.11.2026;"Migros Online, Zürich";183.50;;"1'816.50"
        03.11.2026;03.11.2026;SBB AG Bern;60.00;;1'756.50
        25.11.2026;25.11.2026;Lohn November Arbeitgeber AG;;4'430.77;6'187.27
        """
        let table = CSVParser.parse(csv)
        XCTAssertEqual(table.delimiter, ";")
        let layout = TabularImporter.analyzeLayout(table)
        XCTAssertEqual(layout.headerRowIndex, 3)
        XCTAssertEqual(layout.dateFormat, .dmyDot)
        let records = TabularImporter.records(from: table, layout: layout)
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0].amount, Decimal(string: "-183.50"))
        XCTAssertEqual(records[0].counterparty, "Migros Online")
        XCTAssertEqual(records[2].amount, Decimal(string: "4430.77"))
        XCTAssertEqual(records[1].balance, Decimal(string: "1756.50"))
        XCTAssertEqual(records[0].valueDate, d("2026-11-01"))
    }

    func testCreditCardCSVWithPositiveExpensesIsInverted() {
        let csv = """
        Datum,Beschreibung,Betrag,Währung
        2026-11-02,COOP-1234 ZUERICH,23.40,CHF
        2026-11-05,SBB CFF FFS,8.80,CHF
        2026-11-08,NETFLIX.COM,18.90,CHF
        2026-11-28,IHRE ZAHLUNG - DANKE,-51.10,CHF
        """
        let table = CSVParser.parse(csv)
        let layout = TabularImporter.analyzeLayout(table, isCreditCard: true)
        XCTAssertEqual(layout.signConvention, .invert)
        let r = TabularImporter.records(from: table, layout: layout)
        XCTAssertEqual(r[0].amount, Decimal(string: "-23.40"))
        XCTAssertEqual(r[3].amount, Decimal(string: "51.10"))
    }

    func testStatementTextWithBalanceBasedSignsReconciles() {
        let lines = [
            "Kontoauszug 01.11.2026 - 30.11.2026",
            "IBAN CH93 0076 2011 6238 5295 7",
            "Saldovortrag 2'000.00",
            "01.11.2026 Migros Online 183.50 1'816.50",
            "Zürich",
            "03.11.2026 SBB AG 60.00 1'756.50",
            "25.11.2026 Lohn November 4'430.77 6'187.27",
            "Schlusssaldo 6'187.27"
        ]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.meta.iban, "CH9300762011623852957")
        XCTAssertEqual(r.meta.periodEnd, d("2026-11-30"))
        XCTAssertEqual(r.records.count, 3)
        XCTAssertEqual(r.records[0].amount, Decimal(string: "-183.50"))
        XCTAssertEqual(r.records[2].amount, Decimal(string: "4430.77"))
        XCTAssertTrue(r.records[0].purpose.contains("Zürich"), "Fortsetzungszeile angehängt")
        XCTAssertEqual(r.reconciliation?.isBalanced, true)
    }

    func testStatementReconciliationDetectsMissingLine() {
        let lines = ["Saldovortrag 1'000.00", "02.11.2026 Coop 50.00 950.00", "Schlusssaldo 900.00"]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.reconciliation?.isBalanced, false)
        XCTAssertFalse(r.warnings.isEmpty)
    }

    func testCompanyFiguresIgnoreDates() {
        let lines = ["Bilanz per 31.12.2025", "Flüssige Mittel 45'230 38'100", "Darlehen Gesellschafter 20'000 20'000",
                     "Total Eigenkapital 31.12.2025 30'500", "Jahresgewinn 12'400 9'800"]
        let f = CompanyStatementExtractor.extract(lines: lines)
        XCTAssertEqual(f.first { $0.figure == .cash }?.value, 45230)
        XCTAssertEqual(f.first { $0.figure == .shareholderLoans }?.value, 20000)
        XCTAssertEqual(f.first { $0.figure == .equity }?.value, 30500)
        XCTAssertEqual(f.first { $0.figure == .netIncome }?.value, 12400)
    }

    func testPeriodExtraction() {
        let pay = d("2026-11-25")
        XCTAssertEqual(PeriodExtractor.extract(from: "Prämie 2027-01-01 bis 2027-06-30", paymentDate: pay)?.period,
                       ServicePeriod(start: d("2027-01-01"), end: d("2027-06-30")))
        XCTAssertEqual(PeriodExtractor.extract(from: "Prämie 12/2026", paymentDate: pay)?.period, .month(YearMonth(2026, 12)))
        XCTAssertEqual(PeriodExtractor.extract(from: "Jahresbeitrag 2027", paymentDate: pay)?.period, .year(2027))
        XCTAssertEqual(PeriodExtractor.extract(from: "Q1 2027", paymentDate: pay)?.period,
                       ServicePeriod(start: d("2027-01-01"), end: d("2027-03-31")))
        XCTAssertEqual(PeriodExtractor.extract(from: "Miete Januar", paymentDate: d("2026-12-24"))?.period, .month(YearMonth(2027, 1)))
        XCTAssertNil(PeriodExtractor.extract(from: "Rechnung vom 15.11.2026", paymentDate: pay), "Einzeldatum ist kein Zeitraum")
    }
}

final class ClassifierTests: XCTestCase {
    let categories = DefaultConfiguration.categories

    func testSwicaAnnualPrepaymentFromSpecification() {
        let bank = Account(name: "Privat", type: .checking)
        var t = Transaction(accountID: bank.id, bookingDate: d("2026-12-20"), amount: .chf(-3600), counterparty: "SWICA", purpose: "SWICA 01.01.–31.12.2027")
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: []))
        XCTAssertEqual(r.categoryID, "krankenkasse")
        XCTAssertEqual(r.servicePeriod, .year(2027))
        XCTAssertEqual(r.confidence, .high)
        TransactionClassifier.apply(r, to: &t)
        XCTAssertTrue(t.isPrepayment)
        XCTAssertTrue(AccrualEngine.economicAllocations(for: t).allSatisfy { $0.amount == .chf(-300) }, "Monatlicher Budgetanteil CHF 300")
    }

    func testMigrosOnlineHighConfidence() {
        let bank = Account(name: "Privat", type: .checking)
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-11-03"), amount: .chf(-183.5), counterparty: "MIGROS ONLINE", purpose: "")
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: []))
        XCTAssertEqual(r.categoryID, "lebensmittel")
        XCTAssertEqual(r.kind, .expense)
        XCTAssertEqual(r.confidence, .high)
        XCTAssertFalse(r.reasons.isEmpty, "Begründung wird angezeigt")
    }

    func testSerafeWithoutPeriodAsksForPeriod() {
        let bank = Account(name: "Privat", type: .checking)
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-03-10"), amount: .chf(-335), counterparty: "SERAFE AG", purpose: "Rechnung 2026-1234")
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: []))
        XCTAssertEqual(r.confidence, .low)
        XCTAssertTrue(r.questions.contains { $0.type == .servicePeriod })
    }

    func testSwisscomUnusualAmountIsReviewed() {
        let bank = Account(name: "Privat", type: .checking)
        var rules: [CategorizationRule] = []
        for m in 1...3 {
            let t = Transaction(accountID: bank.id, bookingDate: LocalDate(year: 2026, month: m, day: 28)!, amount: .chf(-70), counterparty: "Swisscom",
                                kind: .expense, categoryID: "telekom", recurrence: .monthly, reviewStatus: .confirmed)
            RuleLearner.learn(from: t, rules: &rules)
        }
        let big = Transaction(accountID: bank.id, bookingDate: d("2026-11-28"), amount: .chf(-890), counterparty: "Swisscom")
        let r = TransactionClassifier.classify(big, context: ClassifierContext(accounts: [bank], categories: categories, rules: rules))
        XCTAssertEqual(r.categoryID, "telekom")
        XCTAssertEqual(r.confidence, .low)
        XCTAssertTrue(r.questions.contains { $0.type == .amountAnomaly })
    }

    func testMixedMerchantIsNotForced() {
        let bank = Account(name: "Privat", type: .checking)
        var rules: [CategorizationRule] = []
        for (i, cat) in ["lebensmittel", "haushalt", "kleidung"].enumerated() {
            let t = Transaction(accountID: bank.id, bookingDate: LocalDate(year: 2026, month: i + 1, day: 5)!, amount: .chf(-50), counterparty: "Manor AG",
                                kind: .expense, categoryID: cat, reviewStatus: .confirmed)
            RuleLearner.learn(from: t, rules: &rules)
        }
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-11-05"), amount: .chf(-45), counterparty: "Manor AG")
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: rules))
        XCTAssertEqual(r.confidence, .low, "Händler mit wechselnden Kategorien wird nicht blind zugeordnet")
    }

    func testPinnedRuleAlwaysWins() {
        let bank = Account(name: "Privat", type: .checking)
        var rules: [CategorizationRule] = []
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-11-05"), amount: .chf(-12), counterparty: "SBB AG", kind: .expense, categoryID: "oev")
        RuleLearner.learn(from: t, rules: &rules, alwaysUse: true)
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: rules))
        XCTAssertEqual(r.categoryID, "oev")
        XCTAssertEqual(r.confidence, .high)
    }
}

final class BudgetTests: XCTestCase {
    func testDefaultBudgetSumAndConsistencyWarnings() {
        let lines = DefaultConfiguration.budgetLines(from: YearMonth(2026, 1))
        let summary = MonthSummary(month: YearMonth(2026, 11), incomeCash: .zero(), expensesCash: .zero(), incomeEconomic: .zero(),
                                   expensesEconomic: .chf(500), fixedExpensesEconomic: .zero(), variableExpensesEconomic: .chf(500),
                                   expensesByCategory: ["ausgang": .chf(500)], pillar3aContributions: .chf(250),
                                   investmentNetContributions: .zero(), loansGrantedNet: .zero(), pendingReviewCount: 0,
                                   pendingReviewAmount: .zero(), unconvertible: [])
        let report = BudgetEngine.report(month: YearMonth(2026, 11), lines: lines, categories: DefaultConfiguration.categories,
                                         summary: summary, plan: DefaultConfiguration.incomePlan, goals: DefaultConfiguration.savingsGoals,
                                         statedTotal: DefaultConfiguration.statedBudgetTotal)
        XCTAssertEqual(report.totalBudget, .chf(3947), "Summe der Positionen")
        XCTAssertEqual(report.computedBuffer, .chf(203))
        XCTAssertEqual(report.consistencyWarnings.count, 2)
        XCTAssertEqual(report.overspentLines.map(\.categoryID), ["ausgang"])
        XCTAssertEqual(report.totalOverspend, .chf(100))
        XCTAssertEqual(report.freeSavingGoal, .chf(1000), "Überschreitung reduziert das Sparziel nicht automatisch")
        XCTAssertEqual(report.lines.first { $0.categoryID == "saeule3a" }?.actual, .chf(250))
    }
}


final class ExtraordinaryIncomeTests: XCTestCase {
    func testGiftCountsAsIncomeButIsReportedSeparately() {
        let cash = Account(name: "Bargeld", type: .cash)
        let bank = Account(name: "Privat", type: .checking)
        let txs = [
            Transaction(accountID: bank.id, bookingDate: d("2026-11-25"), amount: .chf(5000), kind: .income, categoryID: "lohn", reviewStatus: .confirmed),
            Transaction(accountID: cash.id, bookingDate: d("2026-11-12"), amount: .chf(500), counterparty: "Grosi", purpose: "Geburtstagsgeschenk",
                        kind: .income, categoryID: "geschenk_erhalten", recurrence: .oneTime, reviewStatus: .confirmed),
            Transaction(accountID: bank.id, bookingDate: d("2026-11-05"), amount: .chf(-3000), kind: .expense, categoryID: "lebensmittel", reviewStatus: .confirmed)
        ]
        let ctx = CashflowContext(accounts: [cash, bank], categories: DefaultConfiguration.categories, converter: CurrencyConverter())
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: txs, context: ctx)
        XCTAssertEqual(s.incomeEconomic, .chf(5500), "Geschenk ist Einnahme")
        XCTAssertEqual(s.extraordinaryIncomeEconomic, .chf(500), "separat ausgewiesen")
        XCTAssertEqual(s.regularIncomeEconomic, .chf(5000))
        XCTAssertEqual(s.savingsAmount, .chf(2500))
        XCTAssertEqual(s.regularSavingsRate, Decimal(string: "0.4"), "nachhaltige Sparquote ohne Geschenk")

        let ids = Set(DefaultConfiguration.categories.filter(\.isExtraordinary).map(\.id))
        let a = IncomeNormalizer.analyze(months: [YearMonth(2026, 11)], transactions: txs, plan: DefaultConfiguration.incomePlan,
                                         converter: CurrencyConverter(), extraordinaryCategoryIDs: ids)
        XCTAssertEqual(a.months[0].extraordinaryIncome, .chf(500))
        XCTAssertEqual(a.normalizedMonthlyAverage, .chf(5000), "Geschenke verfälschen den Durchschnittslohn nicht")
        XCTAssertEqual(a.months[0].actualTotal, .chf(5500), "realer Zufluss enthält das Geschenk")
    }

    func testOldCategoryJSONWithoutNewFieldsStillDecodes() throws {
        let json = #"{"id":"x","name":"Alt","group":"sonstiges","nature":"variable","isIncome":false,"isSavings":false,"isProvision":false,"isTypicallyPeriodic":false,"isArchived":false}"#
        let c = try JSONDecoder().decode(FinanceCategory.self, from: Data(json.utf8))
        XCTAssertFalse(c.isExtraordinary)
    }
}
