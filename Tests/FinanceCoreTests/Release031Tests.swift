import XCTest
@testable import FinanceCore

/// Version 0.31: Nicht jede Wertschrift ist ein ETF (Anforderung: Aktien, ETF, Fonds, Obligationen korrekt unterscheiden).
final class AssetClassifierTests: XCTestCase {
    func testClassesFromNames() {
        let cases: [(String, String?, AssetClass)] = [
            ("Alcon Inc.", "CH0432492467", .equity),
            ("NVIDIA Corp.", "US67066G1040", .equity),
            ("Nestle SA", "CH0038863350", .equity),
            ("BP Plc", "GB0007980591", .equity),
            ("Novartis AG Namenaktie", nil, .equity),
            ("Vanguard FTSE All-World UCITS ETF", "IE00BK5BQT80", .etf),
            ("iShares Core SPI", "CH0237935652", .etf),
            ("Swisscanto (CH) Index Equity Fund Switzerland", nil, .fund),
            ("frankly Strategie 95", nil, .fund),
            ("UBS Vitainvest 3a", nil, .fund),
            ("Eidgenossenschaft 1.5% 2030", nil, .bond),
            ("Bitcoin", nil, .crypto),
            ("21Shares Bitcoin ETP", nil, .etf),
            ("Invesco Physical Gold ETC", nil, .commodity),
            ("UBS ETF (CH) Gold", nil, .etf),
            ("Swiss Prime Site Immobilienfonds", nil, .realEstate)
        ]
        for (name, isin, expected) in cases {
            XCTAssertEqual(AssetClassifier.classify(name: name, isin: isin), expected, name)
        }
        XCTAssertEqual(AssetClassifier.classify(name: "Ethereum", symbol: "ETH-CHF"), .crypto)
    }

    func testSectionOfStatementDecidesWhenNameIsUnclear() {
        XCTAssertEqual(AssetClassifier.classify(name: "Roche GS", section: .equity), .equity)
        XCTAssertEqual(AssetClassifier.classify(name: "Unklarer Name", section: .bond), .bond)
        XCTAssertEqual(AssetClassifier.sectionHeading("Aktien"), .equity)
        XCTAssertEqual(AssetClassifier.sectionHeading("ETFs"), .etf)
        XCTAssertEqual(AssetClassifier.sectionHeading("Anleihen"), .bond)
        XCTAssertNil(AssetClassifier.sectionHeading("Alcon Inc. (ISIN: CH0432492467) CHF 5"))
    }

    func testSaxoSectionsAreCarriedToPositions() {
        let lines = [
            "Aktien",
            "Instrument            Menge   Aktueller Preis   Marktwert",
            "Roche GS (ISIN: CH0012032048)   CHF   2   250.00   500.00",
            "ETFs",
            "Instrument            Menge   Aktueller Preis   Marktwert",
            "Vanguard FTSE All-World (ISIN: IE00BK5BQT80)   CHF   10   118.00   1180.00"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions.first?.assetClassHint, .equity)
        XCTAssertEqual(r.positions.last?.assetClassHint, .etf)
    }
}
