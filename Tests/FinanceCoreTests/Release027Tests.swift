import XCTest
@testable import FinanceCore

/// Version 0.27: Saxo-Positionen mit umbrochenen Namen und Fremdwährungen (Anforderung: alle Positionen eines
/// Saxo-Auszugs erkennen; Marktwert in CHF, Kurs in Instrumentwährung).
final class SaxoPortfolioTests: XCTestCase {

    // Echter Aufbau eines Saxo-Auszugs (Abschnitt „Aktien“), Werte aus einem Beispiel des Auftraggebers.
    static let header = [
        "Aktien",
        "Instrument            Instrument     Menge   Umrechnungskurs   Eröffnungskurs/-   Aktueller Preis   Kursänderung in %   Nicht        Marktwert   Marktwert %",
        "                      enwährung                                preis                                                  realisierter G/V"
    ]
    static let alconNumbers = "                      CHF            5       1.00000           64.40000           64.04000          -0.56 %             -1.80        320.20      1.80 %"
    static let bpLine = "BP Plc (ISIN: GB0007980591)   EUR   20       0.91747            6.51900            6.82900           4.76 %              6.25        125.31      0.71 %"
    static let nestleNumbers = "                      CHF            2       1.00000           78.64000           86.52000          10.02 %             15.76        173.04      0.98 %"
    static let nvidiaNumbers = "                      USD            3       0.84711          165.76000          156.67000          -5.48 %            -18.98        398.15      2.24 %"

    func assertSaxoSample(_ r: PortfolioParseResult, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.positions.count, 4, "alle vier Positionen", file: file, line: line)
        guard r.positions.count == 4 else { return }
        let byISIN = Dictionary(uniqueKeysWithValues: r.positions.compactMap { p in p.isin.map { ($0, p) } })
        let alcon = byISIN["CH0432492467"], bp = byISIN["GB0007980591"], nestle = byISIN["CH0038863350"], nvidia = byISIN["US67066G1040"]
        XCTAssertEqual(alcon?.name, "Alcon Inc.", file: file, line: line)
        XCTAssertEqual(alcon?.quantity, 5, file: file, line: line)
        XCTAssertEqual(alcon?.price, Decimal(string: "64.04"), "aktueller Preis, nicht Eröffnungskurs", file: file, line: line)
        XCTAssertEqual(alcon?.marketValue, Decimal(string: "320.20"), file: file, line: line)
        XCTAssertEqual(alcon?.marketValueCurrency, "CHF", file: file, line: line)

        XCTAssertEqual(bp?.name, "BP Plc", file: file, line: line)
        XCTAssertEqual(bp?.quantity, 20, file: file, line: line)
        XCTAssertEqual(bp?.price, Decimal(string: "6.829"), file: file, line: line)
        XCTAssertEqual(bp?.currency, "EUR", "Kurs in Instrumentwährung", file: file, line: line)
        XCTAssertEqual(bp?.marketValue, Decimal(string: "125.31"), file: file, line: line)
        XCTAssertEqual(bp?.marketValueCurrency, "CHF", "Saxo weist den Marktwert in CHF aus", file: file, line: line)

        XCTAssertEqual(nestle?.name, "Nestle SA", file: file, line: line)
        XCTAssertEqual(nestle?.quantity, 2, file: file, line: line)
        XCTAssertEqual(nestle?.marketValue, Decimal(string: "173.04"), file: file, line: line)

        XCTAssertEqual(nvidia?.name, "NVIDIA Corp.", file: file, line: line)
        XCTAssertEqual(nvidia?.quantity, 3, file: file, line: line)
        XCTAssertEqual(nvidia?.price, Decimal(string: "156.67"), file: file, line: line)
        XCTAssertEqual(nvidia?.currency, "USD", file: file, line: line)
        XCTAssertEqual(nvidia?.marketValue, Decimal(string: "398.15"), file: file, line: line)
        XCTAssertEqual(nvidia?.marketValueCurrency, "CHF", file: file, line: line)

        let sum = r.positions.compactMap(\.marketValue).reduce(Decimal(0), +)
        XCTAssertEqual(sum, Decimal(string: "1016.70"), "Summe in CHF", file: file, line: line)
    }

    /// PDF-Text, bei dem die Zahlen zwischen den beiden Namenszeilen stehen (vertikal zentriert).
    func testSaxoWrappedNamesNumbersInBetween() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:", Self.alconNumbers, "CH0432492467)",
            Self.bpLine,
            "Nestle SA (ISIN:", Self.nestleNumbers, "CH0038863350)",
            "NVIDIA Corp. (ISIN:", Self.nvidiaNumbers, "US67066G1040)"
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// PDF-Text, bei dem die Zahlen auf der ersten Namenszeile stehen und die ISIN darunter.
    func testSaxoWrappedNamesNumbersOnFirstLine() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:" + Self.alconNumbers, "CH0432492467)",
            Self.bpLine,
            "Nestle SA (ISIN:" + Self.nestleNumbers, "CH0038863350)",
            "NVIDIA Corp. (ISIN:" + Self.nvidiaNumbers, "US67066G1040)"
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// PDF-Text mit Name, ISIN und Zahlen in je eigener Zeile.
    func testSaxoNameIsinNumbersOnSeparateLines() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:", "CH0432492467)", Self.alconNumbers,
            Self.bpLine,
            "Nestle SA (ISIN:", "CH0038863350)", Self.nestleNumbers,
            "NVIDIA Corp. (ISIN:", "US67066G1040)", Self.nvidiaNumbers
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// Alles auf einer Zeile.
    func testSaxoSingleLineRows() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN: CH0432492467)" + Self.alconNumbers,
            Self.bpLine,
            "Nestle SA (ISIN: CH0038863350)" + Self.nestleNumbers,
            "NVIDIA Corp. (ISIN: US67066G1040)" + Self.nvidiaNumbers
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// Unbekannte Börse oder Kürzel in Grossbuchstaben: Position bleibt erhalten (nur ohne Ticker).
    func testUnknownExchangeKeepsPosition() {
        let lines = [
            "Instrument            Symbol        Menge     Kurs     Marktwert",
            "Some Dublin ETF       ABCD:XDUB        10     5.00        50.00",
            "Vanguard FTSE All-World VWRL:XSWX       4   118.00       472.00"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions.first?.quantity, 10)
        XCTAssertNil(r.positions.first?.symbol)
        XCTAssertEqual(r.positions.last?.symbol, "VWRL.SW")
    }

    /// Umrechnungskurs wird nicht mit einem Kurs verwechselt.
    func testConvertedTupleUsesPlausibleRate() {
        let nums: [Decimal] = [20, Decimal(string: "0.91747")!, Decimal(string: "6.519")!, Decimal(string: "6.829")!,
                               Decimal(string: "4.76")!, Decimal(string: "6.25")!, Decimal(string: "125.31")!, Decimal(string: "0.71")!]
        let t = PortfolioTextParser.bestConvertedTuple(nums, currency: "EUR")
        XCTAssertEqual(t?.q, 20)
        XCTAssertEqual(t?.p, Decimal(string: "6.829"))
        XCTAssertEqual(t?.fx, Decimal(string: "0.91747"))
        XCTAssertEqual(t?.v, Decimal(string: "125.31"))
    }
}
