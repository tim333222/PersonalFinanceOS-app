import XCTest
@testable import FinanceCore

final class LayoutRendererTests: XCTestCase {

    /// Zeichen in zufälliger Reihenfolge (wie PDF-Text oft geliefert wird) → wieder saubere Zeilen.
    func testRowsAreRebuiltFromScatteredGlyphs() {
        func word(_ text: String, x: Double, y: Double) -> [Glyph] {
            text.enumerated().map { i, ch in
                Glyph(text: String(ch), minX: x + Double(i) * 5, maxX: x + Double(i) * 5 + 4.6, midY: y, height: 9)
            }
        }
        var glyphs = word("Datum", x: 40, y: 700) + word("Belastung", x: 300, y: 700) + word("Gutschrift", x: 400, y: 700)
            + word("01.10.2026", x: 40, y: 686) + word("Migros", x: 110, y: 686) + word("183.50", x: 310, y: 686)
            + word("02.10.2026", x: 40, y: 672) + word("Lohn", x: 110, y: 672) + word("4'430.77", x: 400, y: 672)
        glyphs.shuffle()
        let lines = LayoutRenderer.lines(from: glyphs)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].trimmingCharacters(in: .whitespaces).hasPrefix("01.10.2026"))
        XCTAssertTrue(lines[1].contains("Migros"))
        // Spaltentreue: Betrag steht unter „Belastung“
        let headerPos = lines[0].range(of: "Belastung").map { lines[0].distance(from: lines[0].startIndex, to: $0.lowerBound) }
        let amountPos = lines[1].range(of: "183.50").map { lines[1].distance(from: lines[1].startIndex, to: $0.lowerBound) }
        XCTAssertNotNil(headerPos)
        XCTAssertLessThan(abs((headerPos ?? 0) - (amountPos ?? 999)), 8)
    }
}

extension LayoutRendererTests {
    func testWordGlyphsKeepSpacesAndColumns() {
        let words = [
            Glyph(text: "Migros", minX: 100, maxX: 128, midY: 600, height: 11),
            Glyph(text: "Zuerich", minX: 130, maxX: 160, midY: 600, height: 11),
            Glyph(text: "14'200.80", minX: 515, maxX: 555, midY: 600, height: 11)
        ]
        let line = LayoutRenderer.lines(from: words, glyphsAreWords: true).first ?? ""
        XCTAssertNotNil(line.range(of: #"Migros\s+Zuerich"#, options: .regularExpression), "Wörter bleiben getrennt")
        XCTAssertFalse(line.contains("MigrosZuerich"))
        XCTAssertTrue(line.hasSuffix("14'200.80"), "Zahl bleibt ganz")
    }
}

final class ColumnSignTests: XCTestCase {

    func testDebitAndCreditColumnsDecideTheSign() {
        // Ohne Saldo und ohne Stichworte: nur die Spalte entscheidet
        let lines = [
            "Datum       Text                         Belastung      Gutschrift",
            "01.10.2026  Kauf Fachhandel AG              250.00",
            "05.10.2026  Rückzahlung Versicherer                         80.00",
            "09.10.2026  Überweisung Max                 120.00"
        ]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.records.map(\.amount), [Decimal(-250), Decimal(80), Decimal(-120)])
        XCTAssertTrue(r.records.allSatisfy { $0.issues.isEmpty }, "Keine geschätzten Vorzeichen")
    }

    func testBalanceColumnIsNotTakenAsAmount() {
        let lines = [
            "Saldovortrag                                                         1'000.00",
            "Datum       Text                  Belastung   Gutschrift   Valuta       Saldo",
            "01.10.2026  Migros                   183.50                01.10.2026     816.50",
            "25.10.2026  Lohn                                4'430.77   25.10.2026   5'247.27",
            "Schlusssaldo                                                         5'247.27"
        ]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.records.count, 2)
        XCTAssertEqual(r.records[0].amount, Decimal(string: "-183.50"))
        XCTAssertEqual(r.records[0].balance, Decimal(string: "816.50"))
        XCTAssertEqual(r.records[1].amount, Decimal(string: "4430.77"))
        XCTAssertEqual(r.reconciliation?.isBalanced, true)
    }
}

final class PortfolioParserTests: XCTestCase {

    func testISINChecksum() {
        XCTAssertTrue(PortfolioTextParser.isValidISIN("IE00BK5BQT80"))
        XCTAssertTrue(PortfolioTextParser.isValidISIN("US0378331005"))
        XCTAssertTrue(PortfolioTextParser.isValidISIN("CH0237935652"))
        XCTAssertFalse(PortfolioTextParser.isValidISIN("US0378331006"), "falsche Prüfziffer")
        XCTAssertFalse(PortfolioTextParser.isValidISIN("CH9300762011"), "IBAN-Anfang ist keine ISIN")
    }

    func testSaxoPortfolioStatement() {
        let lines = [
            "Saxo Bank (Schweiz) AG                     Portfolio-Auszug per 31.10.2026",
            "Instrument                         Symbol       ISIN            Anzahl       Kurs   Marktwert CHF",
            "Vanguard FTSE All-World UCITS ETF  VWRL:xswx    IE00BK5BQT80       120     118.34      14'200.80",
            "iShares Core SPI ETF               CHSPI:xswx   CH0237935652        40     165.10       6'604.00",
            "Cash                                                                                    1'613.55",
            "Total Portfolio                                                                   CHF  22'418.35"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions[0].isin, "IE00BK5BQT80")
        XCTAssertEqual(r.positions[0].symbol, "VWRL.SW", "Saxo-Kürzel → Yahoo-Ticker")
        XCTAssertEqual(r.positions[0].quantity, 120)
        XCTAssertEqual(r.positions[0].price, Decimal(string: "118.34"))
        XCTAssertEqual(r.positions[0].marketValue, Decimal(string: "14200.80"))
        XCTAssertTrue(r.positions[0].name.hasPrefix("Vanguard FTSE All-World"))
        XCTAssertEqual(r.cash, Decimal(string: "1613.55"))
        XCTAssertEqual(r.total, Decimal(string: "22418.35"))
        XCTAssertTrue(r.isConsistent, "14'200.80 + 6'604.00 + 1'613.55 = 22'418.35")
        XCTAssertEqual(r.confidence, .high)
    }

    func testMultiLineRowsAndDerivedCash() {
        // Name auf einer Zeile, Zahlen auf der nächsten (häufig bei Bank-PDFs)
        let lines = [
            "Wertschriftenbestand per 30.09.2026",
            "Apple Inc.",
            "US0378331005   USD   10   230.00   2'300.00",
            "Total Vermögen   2'500.00"
        ]
        let r = PortfolioTextParser.parse(lines: lines, defaultCurrency: "USD")
        XCTAssertEqual(r.positions.count, 1)
        XCTAssertEqual(r.positions[0].name, "Apple Inc.")
        XCTAssertEqual(r.positions[0].quantity, 10)
        XCTAssertEqual(r.positions[0].marketValue, 2300)
        XCTAssertEqual(r.cash, 200, "Liquidität aus Differenz zum Gesamtwert")
        XCTAssertTrue(r.cashIsDerived)
    }

    func testYuhWithCrypto() {
        let lines = [
            "Yuh · Vermögensübersicht per 31.10.2026",
            "Titel                     Anzahl        Kurs CHF       Wert CHF",
            "Tesla Inc. US88160R1014     3.5         280.40          981.40",
            "Bitcoin BTC                 0.025     58'200.00        1'455.00",
            "Total                                                 2'436.40"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions[0].quantity, Decimal(string: "3.5"))
        XCTAssertEqual(r.positions[1].symbol, "BTC-CHF")
        XCTAssertEqual(r.positions[1].quantity, Decimal(string: "0.025"))
        XCTAssertEqual(r.positions[1].marketValue, 1455)
        XCTAssertTrue(r.isConsistent)
    }
}

final class ContinuityTests: XCTestCase {
    func p(_ s: String, _ e: String, _ o: Decimal?, _ c: Decimal?) -> StatementPeriod {
        StatementPeriod(start: LocalDate(iso: s)!, end: LocalDate(iso: e)!, opening: o.map { .chf($0) }, closing: c.map { .chf($0) })
    }

    func testFirstStatementSetsStartingValue() {
        let r = StatementContinuity.evaluate(p("2026-10-01", "2026-10-31", 5000, 4500), previous: [])
        XCTAssertEqual(r.status, .first)
        XCTAssertTrue(r.setsStartingValue)
    }

    func testContinuationWithMatchingBalance() {
        let r = StatementContinuity.evaluate(p("2026-11-01", "2026-11-30", 4500, 4200), previous: [p("2026-10-01", "2026-10-31", 5000, 4500)])
        XCTAssertEqual(r.status, .continuous)
        XCTAssertTrue(r.message.contains("stimmt"))
    }

    func testBalanceMismatch() {
        let r = StatementContinuity.evaluate(p("2026-11-01", "2026-11-30", 4400, 4200), previous: [p("2026-10-01", "2026-10-31", 5000, 4500)])
        XCTAssertEqual(r.status, .balanceMismatch)
    }

    func testGapIsReported() {
        let r = StatementContinuity.evaluate(p("2027-01-01", "2027-01-31", 4000, 3900), previous: [p("2026-10-01", "2026-10-31", 5000, 4500)])
        XCTAssertEqual(r.status, .gap)
        XCTAssertTrue(r.message.contains("01.11.2026"))
    }

    func testOlderStatementBecomesNewStart() {
        let r = StatementContinuity.evaluate(p("2026-09-01", "2026-09-30", 5200, 5000), previous: [p("2026-10-01", "2026-10-31", 5000, 4500)])
        XCTAssertEqual(r.status, .earlier)
        XCTAssertTrue(r.setsStartingValue)
    }

    func testPeriodFromCSVWithBalanceColumn() {
        let records = [
            ParsedRecord(rowNumber: 1, bookingDate: LocalDate(iso: "2026-10-02"), amount: -100, balance: 900),
            ParsedRecord(rowNumber: 2, bookingDate: LocalDate(iso: "2026-10-20"), amount: 50, balance: 950)
        ]
        let period = StatementPeriod.derive(meta: nil, records: records, currency: "CHF")
        XCTAssertEqual(period?.opening, .chf(1000))
        XCTAssertEqual(period?.closing, .chf(950))
    }
}
