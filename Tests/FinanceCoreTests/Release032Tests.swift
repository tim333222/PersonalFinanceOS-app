import XCTest
@testable import FinanceCore

/// Version 0.32: Revolut-Auszüge (englisches Datum, Währung hinter dem Betrag, leere Gebührenspalten) werden gelesen.
/// Anforderung: Auszüge aller Konten des Benutzers erkennen (Neobank Revolut).
final class RevolutStatementTests: XCTestCase {
    static let rows = [
        "Nov 1, 2026   Top-up by *1411   Top up   150.00 CHF   150.35 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 2, 2026   Migros   Merchant   -12.75 CHF   137.60 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 2, 2026   Southern Railway   Merchant   -23.57 CHF   114.03 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 3, 2026   Denner   Merchant   -24.50 CHF   89.53 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 4, 2026   Lidl   Merchant   -11.97 CHF   77.56 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 5, 2026   Migros   Merchant   -6.05 CHF   71.51 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 6, 2026   NS   Merchant   -17.97 CHF   53.54 CHF   0.00 CHF   0.00 CHF   0.00 CHF",
        "Nov 8, 2026   OVpay   Merchant   -4.76 CHF   48.78 CHF   0.00 CHF   0.00 CHF   0.00 CHF"
    ]
    static let expected: [Decimal] = [150, Decimal(string: "-12.75")!, Decimal(string: "-23.57")!, Decimal(string: "-24.50")!,
                                      Decimal(string: "-11.97")!, Decimal(string: "-6.05")!, Decimal(string: "-17.97")!, Decimal(string: "-4.76")!]

    func check(_ lines: [String], file: StaticString = #filePath, line: UInt = #line) {
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.records.count, 8, "alle 8 Buchungen", file: file, line: line)
        XCTAssertEqual(r.records.compactMap(\.amount), Self.expected, file: file, line: line)
        XCTAssertEqual(r.records.first?.bookingDate, LocalDate(iso: "2026-11-01"), file: file, line: line)
        XCTAssertEqual(r.records.last?.balance, Decimal(string: "48.78"), "Saldo, nicht die leere Gebührenspalte", file: file, line: line)
        XCTAssertTrue(r.records.allSatisfy { $0.issues.isEmpty }, "kein unsicheres Vorzeichen: \(r.records.flatMap(\.issues))", file: file, line: line)
    }

    func testRevolutRowsWithOpeningBalance() {
        check(["Revolut Bank UAB", "CHF Statement", "Opening balance 0.35 CHF"] + Self.rows + ["Closing balance 48.78 CHF"])
    }

    func testRevolutRowsWithoutOpeningBalanceAndWrappedCurrency() {
        // PDF-Text: „CHF“ der umbrochenen Spalten auf eigener Zeile
        var lines = ["Revolut Bank UAB", "Date   Description   Type   Amount   Balance"]
        for row in Self.rows { lines.append(row.replacingOccurrences(of: "150.00 CHF   150.35 CHF", with: "150.00   150.35")); lines.append("CHF CHF") }
        check(lines)
    }

    func testInternationalFormats() {
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("Nov 1, 2026 Migros"), "01.11.2026 Migros")
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("3 Dec 2026 Coop"), "03.12.2026 Coop")
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("1. November 2026 Lohn"), "01.11.2026 Lohn")
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("Rent -1,234.50 CHF"), "Rent -1'234.50 CHF")
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("CHF CHF"), "")
        XCTAssertEqual(StatementTextParser.normalizeInternationalFormats("02.11.2026 Coop 12,50"), "02.11.2026 Coop 12,50", "Schweizer Format unverändert")
    }

    func testRevolutTopUpFromOwnCardIsTransferAndTransitIsOEV() {
        let revolut = Account(name: "Revolut", type: .checking)
        let card = Account(name: "Visa", type: .creditCard, cardLast4: "1411")
        let ctx = ClassifierContext(accounts: [revolut, card], categories: DefaultConfiguration.categories, rules: [])
        let topUp = Transaction(accountID: revolut.id, bookingDate: LocalDate(iso: "2026-11-01")!, amount: .chf(150), counterparty: "Top-up by *1411 Top up", purpose: "")
        let r = TransactionClassifier.classify(topUp, context: ctx)
        XCTAssertEqual(r.kind, .internalTransfer, "Aufladung per eigener Karte ist keine Einnahme")
        XCTAssertEqual(r.linkedAccountID, card.id)
        for name in ["NS", "OVpay", "Southern Railway"] {
            let t = Transaction(accountID: revolut.id, bookingDate: LocalDate(iso: "2026-11-02")!, amount: .chf(-10), counterparty: "\(name) Merchant", purpose: "")
            XCTAssertEqual(TransactionClassifier.classify(t, context: ctx).categoryID, "oev", name)
        }
    }
}
