import XCTest
@testable import FinanceCore

final class AIExtractionTests: XCTestCase {
    let source = """
    Datum       Text                       Belastung   Gutschrift   Saldo
    03.10.2026  SWICA Krankenversicherung     500.00                4'500.00
    25.10.2026  Lohn Oktober Arbeitgeber AG               4'430.77   8'930.77
    """

    func testValidBookingsAreAccepted() {
        let raw = [RawBooking(date: "03.10.2026", text: "SWICA Krankenversicherung", amount: "500.00", isCredit: false, balance: "4'500.00"),
                   RawBooking(date: "25.10.2026", text: "Lohn Oktober", amount: "4'430.77", isCredit: true, balance: "8'930.77")]
        let r = AIExtractionValidator.bookings(raw, source: source)
        XCTAssertEqual(r.records.map(\.amount), [Decimal(-500), Decimal(string: "4430.77")])
        XCTAssertEqual(r.records[1].balance, Decimal(string: "8930.77"))
        XCTAssertEqual(r.rejected, 0)
    }

    func testInventedValuesAreRejected() {
        let raw = [RawBooking(date: "03.10.2026", text: "SWICA", amount: "550.00", isCredit: false),      // Betrag steht nicht im Text
                   RawBooking(date: "04.10.2026", text: "Migros", amount: "500.00", isCredit: false),     // Datum steht nicht im Text
                   RawBooking(date: "03.10.2026", text: "SWICA", amount: "500.00", isCredit: false),      // gültig
                   RawBooking(date: "03.10.2026", text: "SWICA", amount: "500.00", isCredit: false)]      // Duplikat
        let r = AIExtractionValidator.bookings(raw, source: source)
        XCTAssertEqual(r.records.count, 1)
        XCTAssertEqual(r.rejected, 2)
    }

    func testBalanceNotInTextIsIgnored() {
        let raw = [RawBooking(date: "03.10.2026", text: "SWICA", amount: "500.00", isCredit: false, balance: "9'999.99")]
        XCTAssertNil(AIExtractionValidator.bookings(raw, source: source).records.first?.balance)
    }

    func testPositionsAreValidated() {
        let text = "Vanguard FTSE All-World IE00BK5BQT80 120 118.34 14'200.80\nApple Inc US0378331005 10 230.00 2'300.00"
        let raw = [RawPosition(name: "Vanguard FTSE All-World", isin: "IE00BK5BQT80", quantity: "120", price: "118.34", value: "14'200.80", currency: "CHF"),
                   RawPosition(name: "Apple", isin: "US0378331006", quantity: "10", price: "999.00", value: "2'300.00", currency: "USD"),  // falsche ISIN, falscher Kurs
                   RawPosition(name: "Erfunden AG", isin: nil, quantity: "50", price: nil, value: "7'777.00", currency: nil)]                // Wert nicht im Text
        let r = AIExtractionValidator.positions(raw, source: text)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions[0].isin, "IE00BK5BQT80")
        XCTAssertNil(r.positions[1].isin, "ungültige ISIN entfernt")
        XCTAssertNil(r.positions[1].price, "Kurs passt nicht zu Anzahl × Wert → entfernt")
        XCTAssertEqual(r.rejected, 1)
    }

    func testChunksNeverSplitABookingAndCarryHeader() {
        var lines = ["UBS Kontoauszug", "Datum   Text   Belastung   Gutschrift   Saldo"]
        for d in 1...28 {
            lines.append(String(format: "%02d.10.2026  Einkauf Nummer %d mit etwas Text", d, d) + "   12.50   1'000.00")
            lines.append("    Zusatzzeile zur Buchung \(d)")
        }
        let chunks = StatementChunker.chunks(lines: lines, maxCharacters: 500)
        XCTAssertGreaterThan(chunks.count, 2)
        for c in chunks.dropFirst() {
            XCTAssertTrue(c.hasPrefix("[Spalten]"), "Spaltenüberschrift in jedem Abschnitt")
            let firstLine = c.components(separatedBy: "\n")[1]
            XCTAssertNotNil(StatementTextParser.leadingDate.first(firstLine), "Abschnitt beginnt mit einer Buchung")
        }
        XCTAssertEqual(chunks.joined().components(separatedBy: "Zusatzzeile").count - 1, 28, "nichts verloren")
    }
}
