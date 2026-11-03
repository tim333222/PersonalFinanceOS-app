import XCTest
@testable import FinanceCore

func d(_ iso: String) -> LocalDate { LocalDate(iso: iso)! }

/// Die sieben verbindlichen Funktionstests aus Abschnitt 15 der Anforderungen.
final class MandatoryScenarioTests: XCTestCase {

    let categories = DefaultConfiguration.categories
    let converter = CurrencyConverter(baseCurrency: "CHF")

    // MARK: Beispiel 1 – Monatsmiete im Voraus

    func testExample1_RentPaidInNovemberForDecember() {
        let bank = Account(name: "Privatkonto", type: .checking)
        var rent = Transaction(accountID: bank.id, bookingDate: d("2026-11-25"), amount: .chf(-1200),
                               counterparty: "Hausverwaltung Muster AG", purpose: "Miete Dezember")
        let ctx = ClassifierContext(accounts: [bank], categories: categories, rules: [])
        let result = TransactionClassifier.classify(rent, context: ctx)
        XCTAssertEqual(result.categoryID, "wohnen")
        XCTAssertEqual(result.servicePeriod, ServicePeriod.month(YearMonth(2026, 12)))
        TransactionClassifier.apply(result, to: &rent)
        XCTAssertTrue(rent.reviewStatus.isFinal, "Miete mit Monatsangabe wird zugeordnet (mit Hinweis).")

        let cctx = CashflowContext(accounts: [bank], categories: categories, converter: converter)
        let november = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [rent], context: cctx)
        let december = CashflowAnalyzer.summary(for: YearMonth(2026, 12), transactions: [rent], context: cctx)

        XCTAssertEqual(november.expensesCash, .chf(1200), "Cashflow November: −1'200")
        XCTAssertEqual(november.expensesEconomic, .zero(), "November-Ausgabenstatistik: keine Mietbelastung aus dieser Zahlung")
        XCTAssertNil(november.expensesByCategory["wohnen"])
        XCTAssertEqual(december.expensesEconomic, .chf(1200), "Wirtschaftliche Ausgabe Dezember: 1'200")
        XCTAssertEqual(december.expensesByCategory["wohnen"], .chf(1200))
        XCTAssertEqual(december.expensesCash, .zero(), "Im Dezember fliesst kein Geld ab")
    }

    // MARK: Beispiel 2 – Jahresversicherung

    func testExample2_AnnualInsuranceSpreadOverTwelveMonths() {
        let bank = Account(name: "Privatkonto", type: .checking)
        let insurance = Transaction(accountID: bank.id, bookingDate: d("2026-12-15"), servicePeriod: .year(2027),
                                    amount: .chf(-1200), counterparty: "Mobiliar", purpose: "Hausrat 01.01.-31.12.2027",
                                    kind: .expense, categoryID: "versicherungen", reviewStatus: .confirmed)
        let allocations = AccrualEngine.economicAllocations(for: insurance)
        XCTAssertEqual(allocations.count, 12)
        XCTAssertTrue(allocations.allSatisfy { $0.amount == .chf(-100) }, "CHF 100 pro Monat")
        XCTAssertEqual(Money.sum(allocations.map(\.amount)), .chf(-1200), "Summe exakt erhalten")

        let cctx = CashflowContext(accounts: [bank], categories: categories, converter: converter)
        let dec = CashflowAnalyzer.summary(for: YearMonth(2026, 12), transactions: [insurance], context: cctx)
        XCTAssertEqual(dec.expensesCash, .chf(1200), "Tatsächlicher Zahlungsabfluss im Zahlungsmonat")
        XCTAssertEqual(dec.expensesEconomic, .zero())
        let mar = CashflowAnalyzer.summary(for: YearMonth(2027, 3), transactions: [insurance], context: cctx)
        XCTAssertEqual(mar.expensesEconomic, .chf(100))

        let reminders = ReminderEngine.suggestedReminders(transactions: [insurance], loans: [], existing: [])
        XCTAssertEqual(reminders.count, 1, "Erinnerung an die nächste Verlängerung")
        XCTAssertEqual(reminders.first?.dueDate, d("2027-12-01"))

        XCTAssertEqual(AccrualEngine.prepaidRemaining(of: insurance, asOf: d("2027-03-31")), .chf(900))
    }

    func testExample2b_ExtractedPeriodFromText() {
        let found = PeriodExtractor.extract(from: "SWICA 01.01.–31.12.2027 CHF 3'600", paymentDate: d("2026-12-20"))
        XCTAssertEqual(found?.period, .year(2027))
        XCTAssertEqual(found?.explicitness, .explicitRange)
    }

    // MARK: Beispiel 3 – Kreditkarte

    func testExample3_CreditCardIsNotCountedTwice() {
        let bank = Account(name: "Privatkonto", type: .checking, iban: "CH93 0076 2011 6238 5295 7")
        let card = Account(name: "Visa", type: .creditCard)
        let ctx = ClassifierContext(accounts: [bank, card], categories: categories, rules: [])

        var purchase = Transaction(accountID: card.id, bookingDate: d("2026-11-10"), amount: .chf(-80), counterparty: "Coop", purpose: "Coop Zürich HB")
        var debit = Transaction(accountID: bank.id, bookingDate: d("2026-11-28"), amount: .chf(-80), counterparty: "Viseca Card Services SA", purpose: "Kreditkartenabrechnung Oktober/November")
        var settlement = Transaction(accountID: card.id, bookingDate: d("2026-11-29"), amount: .chf(80), counterparty: "", purpose: "Ihre Zahlung - Danke")
        for i in [0, 1, 2] {
            switch i {
            case 0: TransactionClassifier.apply(TransactionClassifier.classify(purchase, context: ctx), to: &purchase)
            case 1: TransactionClassifier.apply(TransactionClassifier.classify(debit, context: ctx), to: &debit)
            default: TransactionClassifier.apply(TransactionClassifier.classify(settlement, context: ctx), to: &settlement)
            }
        }
        XCTAssertEqual(purchase.kind, .expense)
        XCTAssertEqual(purchase.categoryID, "lebensmittel")
        XCTAssertEqual(debit.kind, .creditCardSettlement, "Bankabbuchung ist Kreditkartenausgleich")
        XCTAssertEqual(settlement.kind, .creditCardSettlement)

        let cctx = CashflowContext(accounts: [bank, card], categories: categories, converter: converter)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [purchase, debit, settlement], context: cctx)
        XCTAssertEqual(s.expensesEconomic, .chf(80), "Gesamtausgaben CHF 80, nicht 160")
        XCTAssertEqual(s.expensesCash, .chf(80))
        XCTAssertEqual(s.expensesByCategory["lebensmittel"], .chf(80))

        // Transfer-Matcher verknüpft beide Seiten des Ausgleichs.
        let pairs = TransferMatcher.findPairs(in: [purchase, debit, settlement], accounts: [bank, card])
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.suggestedKind, .creditCardSettlement)
    }

    // MARK: Beispiel 4 – Darlehen an die eigene GmbH

    func testExample4_LoanToOwnCompany() {
        let company = CompanyProfile(name: "Muster GmbH", matchKeywords: ["Muster GmbH"])
        let privateBank = Account(name: "Privatkonto", owner: .person, type: .checking)
        let companyBank = Account(name: "GmbH Konto", owner: .company(company.id), type: .checking)
        let snapshots = [
            BalanceSnapshot(accountID: privateBank.id, date: d("2026-10-31"), balance: .chf(50000), source: .statement),
            BalanceSnapshot(accountID: companyBank.id, date: d("2026-10-31"), balance: .chf(5000), source: .statement)
        ]
        let out = Transaction(accountID: privateBank.id, bookingDate: d("2026-11-05"), amount: .chf(-10000),
                              counterparty: "Muster GmbH", purpose: "Darlehen gemäss Schuldschein", kind: .loanGranted,
                              reviewStatus: .confirmed)
        let inc = Transaction(accountID: companyBank.id, bookingDate: d("2026-11-05"), amount: .chf(10000),
                              counterparty: "Max Muster", purpose: "Darlehen Gesellschafter", kind: .loanTaken,
                              scope: .company(company.id), reviewStatus: .confirmed)
        let loan = Loan(name: "Schuldschein 2026", creditor: .person, debtor: .company(company.id), principal: .chf(10000),
                        disbursementDate: d("2026-11-05"), interestRatePercent: 0)
        let asOf = d("2026-11-30")

        let privateBalance = BalanceEngine.balance(of: privateBank, at: asOf, snapshots: snapshots, transactions: [out, inc])
        let companyBalance = BalanceEngine.balance(of: companyBank, at: asOf, snapshots: snapshots, transactions: [out, inc])
        XCTAssertEqual(privateBalance.balance, .chf(40000), "Privates Bankvermögen −10'000")
        XCTAssertEqual(companyBalance.balance, .chf(15000), "GmbH-Bankvermögen +10'000")

        let position = LoanLedger.position(of: loan, events: [], asOf: asOf)
        XCTAssertEqual(position.outstanding, .chf(10000), "Private Forderung +10'000")

        let personal = NetWorthCalculator.personal(NetWorthInput(asOf: asOf, balances: [privateBalance, companyBalance],
                                                                 loanPositions: [position], company: company, converter: converter))
        XCTAssertEqual(personal.receivablesFromCompany, .chf(10000))
        XCTAssertEqual(personal.netWorth, .chf(50000), "Privates Nettovermögen unverändert (Bank 40'000 + Forderung 10'000)")

        let statement = CompanyStatement(companyID: company.id, periodStart: d("2026-01-01"), periodEnd: asOf, isInterim: true,
                                         cash: companyBalance.balance, shareholderLoans: .chf(10000))
        let companyNW = NetWorthCalculator.company(statement, loanPositionsAtStatementDate: [position])
        XCTAssertEqual(companyNW.shareholderLoansPerStatement, .chf(10000), "GmbH-Verbindlichkeit +10'000")
        XCTAssertEqual(companyNW.bookEquity, .chf(5000))
        XCTAssertTrue(companyNW.warnings.isEmpty)

        let consolidated = NetWorthCalculator.consolidated(personal: personal, company: companyNW, ownershipPercent: 100, converter: converter)
        XCTAssertEqual(consolidated.eliminatedIntercompany, .chf(10000))
        XCTAssertEqual(consolidated.netWorth, .chf(55000))
        XCTAssertEqual(consolidated.grossAssets - consolidated.grossLiabilities, consolidated.netWorth)
        XCTAssertEqual(consolidated.timingDifference, .zero())

        let cctx = CashflowContext(accounts: [privateBank, companyBank], categories: categories, converter: converter)
        let summary = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [out, inc], context: cctx)
        XCTAssertEqual(summary.expensesEconomic, .zero(), "Keine private Konsumausgabe")
        XCTAssertEqual(summary.expensesCash, .zero())
        XCTAssertEqual(summary.loansGrantedNet, .chf(10000))
    }

    func testExample4b_PaymentToOwnCompanyIsAskedNotGuessed() {
        let company = CompanyProfile(name: "Muster GmbH")
        let bank = Account(name: "Privatkonto", type: .checking)
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-11-05"), amount: .chf(-10000), counterparty: "Muster GmbH", purpose: "Überweisung")
        let r = TransactionClassifier.classify(t, context: ClassifierContext(accounts: [bank], categories: categories, rules: [], companies: [company]))
        XCTAssertEqual(r.confidence, .low)
        XCTAssertTrue(r.questions.contains { $0.type == .companyFlow })
    }

    // MARK: Beispiel 5 – Unklare Zahlung und Lernen

    func testExample5_UnknownPaymentGoesToReviewAndIsLearned() {
        let bank = Account(name: "Privatkonto", type: .checking)
        var rules: [CategorizationRule] = []
        var t = Transaction(accountID: bank.id, bookingDate: d("2026-11-12"), amount: .chf(-450), counterparty: "Atelier Holzwerk Lenz", purpose: "Rechnung 4711")
        let ctx = { ClassifierContext(accounts: [bank], categories: self.categories, rules: rules) }

        let r = TransactionClassifier.classify(t, context: ctx())
        XCTAssertEqual(r.confidence, .low)
        TransactionClassifier.apply(r, to: &t)
        XCTAssertEqual(t.reviewStatus, .needsReview, "Landet im Review-Center")
        XCTAssertEqual(t.kind, .unclassified, "Bei geringer Sicherheit nicht endgültig zugeordnet")
        XCTAssertNil(t.categoryID)
        XCTAssertNotNil(t.suggestedKind, "Software schlägt dennoch etwas vor")

        let cctx = CashflowContext(accounts: [bank], categories: categories, converter: converter)
        let pending = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t], context: cctx)
        XCTAssertEqual(pending.expensesEconomic, .zero(), "Ungeprüfte Buchung wird nicht stillschweigend gezählt")
        XCTAssertEqual(pending.pendingReviewCount, 1)

        // Benutzer bestätigt
        t.kind = .expense
        t.categoryID = "haushalt"
        t.reviewStatus = .confirmed
        RuleLearner.learn(from: t, rules: &rules)
        XCTAssertEqual(rules.count, 1)

        let next = Transaction(accountID: bank.id, bookingDate: d("2026-12-03"), amount: .chf(-430), counterparty: "Atelier Holzwerk Lenz", purpose: "Rechnung 4790")
        let r2 = TransactionClassifier.classify(next, context: ctx())
        XCTAssertEqual(r2.categoryID, "haushalt", "Gelernte Zuordnung wird vorgeschlagen")
        XCTAssertGreaterThanOrEqual(r2.confidence, .medium)

        var confirmed2 = next
        confirmed2.kind = .expense
        confirmed2.categoryID = "haushalt"
        RuleLearner.learn(from: confirmed2, rules: &rules)
        XCTAssertEqual(TransactionClassifier.classify(next, context: ctx()).confidence, .high, "Nach zwei gleichen Bestätigungen: hohe Sicherheit")
    }

    // MARK: Beispiel 6 – Säule 3a

    func testExample6_Pillar3aContribution() {
        let bank = Account(name: "Privatkonto", type: .checking, openingBalance: .chf(5000), openingDate: d("2026-01-01"))
        let pillar = Account(name: "frankly 3a", type: .pillar3a, openingBalance: .chf(10000), openingDate: d("2026-01-01"))
        var txs = [
            Transaction(accountID: bank.id, bookingDate: d("2026-11-02"), amount: .chf(-250), counterparty: "frankly", purpose: "Einzahlung 3a"),
            Transaction(accountID: pillar.id, bookingDate: d("2026-11-03"), amount: .chf(250), counterparty: "Max Muster", purpose: "Einzahlung")
        ]
        let pairs = TransferMatcher.findPairs(in: txs, accounts: [bank, pillar])
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs[0].suggestedKind, .pillar3aContribution)
        TransferMatcher.apply(pairs[0], to: &txs)

        let asOf = d("2026-11-30")
        let bankBal = BalanceEngine.balance(of: bank, at: asOf, snapshots: [], transactions: txs)
        let pillarBal = BalanceEngine.balance(of: pillar, at: asOf, snapshots: [], transactions: txs)
        XCTAssertEqual(bankBal.balance, .chf(4750), "Bankkonto −250")
        XCTAssertEqual(pillarBal.balance, .chf(10250), "Säule 3a +250")

        let nw = NetWorthCalculator.personal(NetWorthInput(asOf: asOf, balances: [bankBal, pillarBal], loanPositions: [], converter: converter))
        XCTAssertEqual(nw.netWorth, .chf(15000), "Vermögen unverändert – reine Umschichtung")

        let cctx = CashflowContext(accounts: [bank, pillar], categories: categories, converter: converter)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: txs, context: cctx)
        XCTAssertEqual(s.expensesEconomic, .zero(), "Keine Konsumausgabe")
        XCTAssertEqual(s.pillar3aContributions, .chf(250), "Genau einmal gezählt")

        let years = Pillar3aEngine.contributionsByYear(transactions: txs, limits: DefaultConfiguration.pillar3aMaxContribution)
        XCTAssertEqual(years.first?.contributions, .chf(250), "Steuerlicher Jahresüberblick")
        XCTAssertEqual(years.first?.remainingRoom, .chf(7008))
    }

    // MARK: Beispiel 7 – Depotentwicklung

    func testExample7_DepotPerformanceIsNotIncome() {
        let saxo = Account(name: "Saxo Depot", type: .brokerage)
        let snapshots = [
            BalanceSnapshot(accountID: saxo.id, date: d("2026-01-01"), balance: .chf(20000), source: .valuation),
            BalanceSnapshot(accountID: saxo.id, date: d("2026-11-01"), balance: .chf(22000), source: .valuation)
        ]
        let before = BalanceEngine.balance(of: saxo, at: d("2026-01-31"), snapshots: snapshots, transactions: [])
        let after = BalanceEngine.balance(of: saxo, at: d("2026-11-30"), snapshots: snapshots, transactions: [])
        let nwBefore = NetWorthCalculator.personal(NetWorthInput(asOf: d("2026-01-31"), balances: [before], loanPositions: [], converter: converter))
        let nwAfter = NetWorthCalculator.personal(NetWorthInput(asOf: d("2026-11-30"), balances: [after], loanPositions: [], converter: converter))
        XCTAssertEqual(nwAfter.netWorth - nwBefore.netWorth, .chf(2000), "Vermögensentwicklung +2'000")

        let perf = PerformanceEngine.performance(startDate: d("2026-01-01"), startValue: .chf(20000), endDate: d("2026-11-01"),
                                                 endValue: .chf(22000), flows: [])
        XCTAssertEqual(perf.investmentGain, .chf(2000))
        XCTAssertEqual(perf.modifiedDietzReturn, Decimal(string: "0.1"))

        // Mit Einzahlung: Einzahlung ist kein Anlageerfolg.
        let withDeposit = PerformanceEngine.performance(startDate: d("2026-01-01"), startValue: .chf(20000), endDate: d("2026-11-01"),
                                                        endValue: .chf(22000), flows: [ExternalFlow(date: d("2026-06-01"), amount: .chf(1000))])
        XCTAssertEqual(withDeposit.investmentGain, .chf(1000), "Performance getrennt von Ein- und Auszahlungen")

        let cctx = CashflowContext(accounts: [saxo], categories: categories, converter: converter)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [], context: cctx)
        XCTAssertEqual(s.incomeEconomic, .zero(), "Keine künstliche Verbuchung als Lohneinkommen")
    }
}
