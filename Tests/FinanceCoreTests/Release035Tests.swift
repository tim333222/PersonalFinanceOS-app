import XCTest
@testable import FinanceCore

/// Version 0.35 – Anforderung des Auftraggebers (Dezember 2026): „Ich will höchstens so und so viel ausgeben. Wenn ich einen
/// neuen Budgetposten beifüge, müssen die anderen angepasst werden – abgesehen von Fixkosten.“
final class BudgetCapTests: XCTestCase {
    let fixed: Set<String> = ["wohnen", "krankenkasse"]
    var current: [String: Money] {
        ["wohnen": .chf(1500), "krankenkasse": .chf(400), "lebensmittel": .chf(600), "ausgang": .chf(300), "kleider": .chf(100)]
    }   // Total 2'900

    func testNewPostReducesVariablePostsProportionallyFixedUntouched() {
        let outcome = BudgetRebalancer.propose(current: current, fixed: fixed, cap: .chf(3000), categoryID: "velo", newAmount: .chf(200))
        guard case .adjust(let changes, let free) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertFalse(changes.contains { fixed.contains($0.categoryID) }, "Fixkosten bleiben")
        XCTAssertFalse(changes.contains { $0.categoryID == "velo" })
        var after = current; after["velo"] = .chf(200)
        for c in changes { after[c.categoryID] = c.to }
        XCTAssertLessThanOrEqual(BudgetRebalancer.total(after, currency: "CHF"), .chf(3000), "Limit eingehalten")
        XCTAssertGreaterThanOrEqual(free, .zero())
        // 1'000 variabel → 900: je 10 % weniger
        XCTAssertEqual(after["lebensmittel"], .chf(540))
        XCTAssertEqual(after["ausgang"], .chf(270))
        XCTAssertEqual(after["kleider"], .chf(90))
        XCTAssertEqual(after["wohnen"], .chf(1500))
    }

    func testFitsWithinCapNoChange() {
        let outcome = BudgetRebalancer.propose(current: current, fixed: fixed, cap: .chf(3000), categoryID: "velo", newAmount: .chf(50))
        XCTAssertEqual(outcome, .fits(free: .chf(50)))
    }

    func testRaisingFixedCostReducesVariablePosts() {
        let outcome = BudgetRebalancer.propose(current: current, fixed: fixed, cap: .chf(2900), categoryID: "wohnen", newAmount: .chf(1600))
        guard case .adjust(let changes, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(changes.reduce(Money.zero()) { $0 + $1.delta }, .chf(-100))
        XCTAssertFalse(changes.contains { $0.categoryID == "krankenkasse" })
    }

    func testImpossibleWhenFixedCostsAloneExceedCap() {
        let outcome = BudgetRebalancer.propose(current: current, fixed: fixed, cap: .chf(2000), categoryID: "velo", newAmount: .chf(200))
        XCTAssertEqual(outcome, .exceeds(by: .chf(1100)))
    }

    func testAmountsAreWholeFrancsAndNeverExceedCap() {
        let odd: [String: Money] = ["a": .chf(333.33), "b": .chf(333.33), "c": .chf(333.34)]
        let outcome = BudgetRebalancer.propose(current: odd, fixed: [], cap: .chf(1000), categoryID: "d", newAmount: .chf(1))
        guard case .adjust(let changes, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(changes.allSatisfy { $0.to.minorUnits % 100 == 0 })
        var after = odd; after["d"] = .chf(1)
        for c in changes { after[c.categoryID] = c.to }
        XCTAssertLessThanOrEqual(BudgetRebalancer.total(after, currency: "CHF"), .chf(1000))
    }

    func testFillUpDistributesFreeMoneyOnlyToVariable() {
        let changes = BudgetRebalancer.fillUp(current: current, fixed: fixed, cap: .chf(3000))
        XCTAssertEqual(changes.reduce(Money.zero()) { $0 + $1.delta }, .chf(100))
        XCTAssertFalse(changes.contains { fixed.contains($0.categoryID) })
    }

    func testSettingsDecodeWithoutCap() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(["baseCurrency": "CHF"]))
        XCTAssertNil(s.spendingCap)
        XCTAssertTrue(s.budgetAutoAdjust)
    }
}

/// Version 0.35 – Kreditkarten sauber: Zahlung vom Bankkonto und Gutschrift auf der Karte sind dieselbe Zahlung,
/// Zwischensummen und Seitenüberträge der Kartenrechnung sind weder Buchung noch Kontostand.
final class CardPaymentTests: XCTestCase {
    let bank = Account(name: "ZKB Privatkonto", type: .checking)
    let swisscard = Account(name: "Swisscard Kreditkarte", type: .creditCard)
    let other = Account(name: "Visa UBS", type: .creditCard)

    func payment(_ amount: Decimal = 812.40, on day: String = "2026-11-28", linked: UUID? = nil) -> Transaction {
        Transaction(accountID: bank.id, bookingDate: d(day), amount: .chf(-amount), counterparty: "SWISSCARD AECS GMBH", purpose: "eBill Rechnung",
                    kind: .creditCardSettlement, linkedAccountID: linked, reviewStatus: .confirmed)
    }
    func cardCredit(_ amount: Decimal = 812.40, on day: String) -> Transaction {
        Transaction(accountID: swisscard.id, bookingDate: d(day), amount: .chf(amount), counterparty: "Ihre Zahlung – Danke",
                    kind: .creditCardSettlement, reviewStatus: .confirmed)
    }

    func testUnlinkedPaymentFindsCardByIssuerName() {
        let accounts = [bank, swisscard, other]
        XCTAssertEqual(CardPayments.card(for: payment(), accounts: accounts, institutions: [])?.id, swisscard.id,
                       "„SWISSCARD“ im Text → Swisscard, auch ohne Verknüpfung und mit zwei Karten")
    }

    func testPaymentNotYetOnCardIsMirroredOnce() {
        let mirrors = CardPayments.mirrors(transactions: [payment()], accounts: [bank, swisscard], institutions: [])
        XCTAssertEqual(mirrors.count, 1)
        XCTAssertEqual(mirrors.first?.accountID, swisscard.id)
        XCTAssertEqual(mirrors.first?.amount, .chf(812.40), "Kartenschuld sinkt sofort")
    }

    func testPaymentShownLaterOnCardIsNotCountedTwice() {
        // Karte bucht die Zahlung 12 Tage später (nächste Rechnung)
        let txs = [payment(), cardCredit(on: "2026-12-10")]
        XCTAssertTrue(CardPayments.mirrors(transactions: txs, accounts: [bank, swisscard], institutions: []).isEmpty)
        let pairs = CardPayments.pairs(transactions: txs, accounts: [bank, swisscard], institutions: [])
        XCTAssertEqual(pairs.first?.cardCredit?.accountID, swisscard.id)
    }

    func testOneCardCreditMatchesOnlyOnePayment() {
        // Zwei gleich hohe Zahlungen in zwei Monaten, auf der Karte erst eine sichtbar
        let txs = [payment(on: "2026-10-28"), payment(on: "2026-11-28"), cardCredit(on: "2026-10-30")]
        let mirrors = CardPayments.mirrors(transactions: txs, accounts: [bank, swisscard], institutions: [])
        XCTAssertEqual(mirrors.count, 1)
        XCTAssertEqual(mirrors.first?.bookingDate, d("2026-11-28"))
    }

    func testPaymentsAreNeverExpenses() {
        let ctx = CashflowContext(accounts: [bank, swisscard], categories: DefaultConfiguration.categories, converter: CurrencyConverter(baseCurrency: "CHF"))
        let purchase = Transaction(accountID: swisscard.id, transactionDate: d("2026-11-12"), bookingDate: d("2026-11-14"), amount: .chf(-812.40),
                                   counterparty: "Digitec", kind: .expense, categoryID: "haushalt", reviewStatus: .confirmed)
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [purchase, payment(), cardCredit(on: "2026-11-30")], context: ctx)
        XCTAssertEqual(s.expensesEconomic, .chf(812.40), "Nur der Kauf zählt – Zahlung und Gutschrift sind dieselbe Umbuchung")
        XCTAssertEqual(s.expensesCash, .chf(812.40))
        XCTAssertEqual(s.incomeEconomic, .zero())
    }

    func testCardStatementSummaryLinesAreSkipped() {
        XCTAssertTrue(BalanceLineDetector.isSummaryLine("Übertrag auf nächste Seite", accountType: .creditCard))
        XCTAssertTrue(BalanceLineDetector.isSummaryLine("Übertrag", accountType: .creditCard))
        XCTAssertTrue(BalanceLineDetector.isSummaryLine("Zwischentotal", accountType: .creditCard))
        XCTAssertTrue(BalanceLineDetector.isSummaryLine("Mindestzahlung", accountType: .creditCard))
        XCTAssertFalse(BalanceLineDetector.isSummaryLine("Übertrag", accountType: .checking), "Auf dem Bankauszug ist ein Übertrag ein Kontostand")
        XCTAssertFalse(BalanceLineDetector.isSummaryLine("Kontoübertrag auf Sparkonto", accountType: .checking))
        XCTAssertFalse(BalanceLineDetector.isSummaryLine("Coop Pronto Zürich", accountType: .creditCard))
    }

    func testCardBalanceSign() {
        let debt = ParsedRecord(rowNumber: 1, bookingDate: d("2026-11-20"), amount: 812.40, counterparty: "Total zu unseren Gunsten")
        let credit = ParsedRecord(rowNumber: 2, bookingDate: d("2026-11-20"), amount: 25, counterparty: "Saldo zu Ihren Gunsten")
        XCTAssertTrue(BalanceLineDetector.isBalanceLine(debt.counterparty))
        XCTAssertEqual(BalanceLineDetector.balanceValue(from: debt, accountType: .creditCard), -812.40, "Schuld = negativ")
        XCTAssertEqual(BalanceLineDetector.balanceValue(from: credit, accountType: .creditCard), 25, "Guthaben auf der Karte = positiv")
        XCTAssertTrue(BalanceLineDetector.isOpening("Saldo der letzten Rechnung"))
    }
}
