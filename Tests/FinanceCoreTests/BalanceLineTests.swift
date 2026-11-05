import XCTest
@testable import FinanceCore

final class BalanceLineTests: XCTestCase {

    func testRecognizesBalanceLines() {
        XCTAssertTrue(BalanceLineDetector.isBalanceLine("Kontostand per 04.11.2026"), "Fall aus dem Bildschirmfoto")
        XCTAssertTrue(BalanceLineDetector.isBalanceLine("Saldo per 31.10.2026"))
        XCTAssertTrue(BalanceLineDetector.isBalanceLine("Saldovortrag"))
        XCTAssertTrue(BalanceLineDetector.isBalanceLine("Schlusssaldo"))
        XCTAssertTrue(BalanceLineDetector.isBalanceLine("Ihr Kontostand"))
        XCTAssertTrue(BalanceLineDetector.isOpening("Saldovortrag"))
        XCTAssertFalse(BalanceLineDetector.isOpening("Kontostand per 04.11.2026"))
    }

    func testRealTransactionsStayTransactions() {
        XCTAssertFalse(BalanceLineDetector.isBalanceLine("Übertrag auf Sparkonto"))
        XCTAssertFalse(BalanceLineDetector.isBalanceLine("Saldo Kreditkarte Swisscard Zahlung"))
        XCTAssertFalse(BalanceLineDetector.isBalanceLine("Migros Zürich"))
        XCTAssertFalse(BalanceLineDetector.isBalanceLine("Lohn Oktober Arbeitgeber AG"))
    }

    func testPlannerTurnsBalanceRowIntoSnapshot() {
        let account = Account(name: "Raiffeisen Konto", type: .checking)
        let records = [
            ParsedRecord(rowNumber: 1, bookingDate: LocalDate(iso: "2026-11-02"), amount: -120, counterparty: "Migros", purpose: "Migros"),
            ParsedRecord(rowNumber: 2, bookingDate: LocalDate(iso: "2026-11-04"), amount: Decimal(string: "1915.21"),
                         counterparty: "Kontostand per 04.11.2026", purpose: "Kontostand per 04.11.2026")
        ]
        let plan = ImportPlanner.plan(records: records, account: account, existing: [],
                                      context: ClassifierContext(accounts: [account], categories: DefaultConfiguration.categories, rules: []),
                                      documentID: nil, batchID: UUID())
        XCTAssertEqual(plan.candidates.count, 1, "nur Migros ist eine Buchung")
        XCTAssertEqual(plan.balanceSnapshot?.balance, .chf(Decimal(string: "1915.21")!))
        XCTAssertEqual(plan.balanceSnapshot?.date, LocalDate(iso: "2026-11-04"))
        XCTAssertTrue(plan.warnings.contains { $0.contains("Kontostand-Zeile") })
    }

    func testCreditCardBalanceIsDebt() {
        let card = Account(name: "Swisscard", type: .creditCard)
        let r = ParsedRecord(rowNumber: 1, bookingDate: LocalDate(iso: "2026-10-25"), amount: Decimal(string: "256.60"),
                             counterparty: "Neuer Saldo", purpose: "Neuer Saldo")
        XCTAssertEqual(BalanceLineDetector.balanceValue(from: r, accountType: card.type), Decimal(string: "-256.60"))
    }

    func testAIBookingThatIsABalanceIsDropped() {
        let source = "04.11.2026 Kontostand per 04.11.2026 1'915.21"
        let r = AIExtractionValidator.bookings([RawBooking(date: "04.11.2026", text: "Kontostand per 04.11.2026", amount: "1'915.21", isCredit: true)],
                                               source: source)
        XCTAssertTrue(r.records.isEmpty)
    }
}
