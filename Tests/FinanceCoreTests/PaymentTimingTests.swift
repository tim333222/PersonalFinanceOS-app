import XCTest
@testable import FinanceCore

/// Regel: Ausgaben zählen im Zahlungsmonat – ausser periodische Rechnungen (Fixkosten) oder auf Wunsch verteilt.
final class PaymentTimingTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    var fixed: FinanceCategory { cats.first { $0.nature == .fixed && !$0.isIncome && !$0.isSavings }! }
    var variable: FinanceCategory { cats.first { $0.nature == .variable && !$0.isTypicallyPeriodic && !$0.isIncome && !$0.isSavings }! }
    let account = Account(name: "Privat", type: .checking)
    var context: CashflowContext { CashflowContext(accounts: [account], categories: cats, converter: CurrencyConverter()) }
    let nov = YearMonth(2026, 11)

    func expense(_ amount: Decimal, cat: FinanceCategory, paid: String, period: ServicePeriod?, manual: Bool? = nil) -> Transaction {
        var t = Transaction(accountID: account.id, bookingDate: LocalDate(iso: paid)!, amount: .chf(-amount), counterparty: "Test", purpose: "Test",
                            kind: .expense, categoryID: cat.id)
        t.servicePeriod = period
        t.servicePeriodManual = manual
        t.reviewStatus = .confirmed
        return t
    }
    func spent(_ m: YearMonth, _ ts: [Transaction], _ cat: FinanceCategory) -> Money {
        CashflowAnalyzer.summary(for: m, transactions: ts, context: context).expensesByCategory[cat.id] ?? .zero()
    }

    func testPrepaidTripCountsWhenPaid() {
        let trip = expense(1200, cat: variable, paid: "2026-11-03",
                           period: ServicePeriod(start: LocalDate(iso: "2027-03-12")!, end: LocalDate(iso: "2027-03-19")!))
        XCTAssertEqual(spent(nov, [trip], variable), .chf(1200), "Flug zählt im November (Zahlung)")
        XCTAssertEqual(spent(YearMonth(2027, 3), [trip], variable), .zero(), "nicht im März")
    }

    func testPeriodicBillIsSpread() {
        let bill = expense(360, cat: fixed, paid: "2026-11-05",
                           period: ServicePeriod(start: LocalDate(iso: "2026-10-01")!, end: LocalDate(iso: "2026-12-31")!))
        XCTAssertEqual(spent(nov, [bill], fixed), .chf(120))
        XCTAssertEqual(spent(YearMonth(2026, 10), [bill], fixed), .chf(120))
        XCTAssertEqual(spent(YearMonth(2026, 12), [bill], fixed), .chf(120))
    }

    func testManualDecisionAlwaysWins() {
        let spreadVariable = expense(300, cat: variable, paid: "2026-11-03",
                                     period: ServicePeriod(start: LocalDate(iso: "2026-11-01")!, end: LocalDate(iso: "2027-01-31")!), manual: true)
        XCTAssertEqual(spent(nov, [spreadVariable], variable), .chf(100), "auf Wunsch verteilt")
        let fixedNow = expense(360, cat: fixed, paid: "2026-11-05", period: nil, manual: true)
        XCTAssertEqual(spent(nov, [fixedNow], fixed), .chf(360), "auf Wunsch im Zahlungsmonat")
    }

    func testOldTransactionsWithoutFlagStillDecode() throws {
        let t = expense(10, cat: fixed, paid: "2026-11-05", period: nil)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
        json.removeValue(forKey: "servicePeriodManual")
        let back = try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.servicePeriodManual)
    }
}
