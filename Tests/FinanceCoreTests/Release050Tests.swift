import XCTest
@testable import FinanceCore

/// Version 0.50 – Befehlspalette (⌘K): Bereiche, Aktionen, Kategorien und Buchungen schnell finden.
final class QuickMatchTests: XCTestCase {

    func testPrefixAndUmlautsMatch() {
        XCTAssertEqual(QuickMatch.score("budg", in: "Budget"), 800)
        XCTAssertEqual(QuickMatch.score("säule", in: "Säule 3a"), 800)
        XCTAssertEqual(QuickMatch.score("rueck", in: "Rückzahlung"), 800)
        XCTAssertEqual(QuickMatch.score("RÜCK", in: "rueckzahlung"), 800)
    }

    func testExactBeatsPrefixBeatsWordBeatsContains() {
        let exact = QuickMatch.score("konten", in: "Konten")!
        let prefix = QuickMatch.score("kont", in: "Konten")!
        let word = QuickMatch.score("vermögen", in: "Netto Vermögen")!
        let inside = QuickMatch.score("mögen", in: "Nettovermögen")!
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, word)
        XCTAssertGreaterThan(word, inside)
    }

    func testInitialsAndSubsequence() {
        XCTAssertEqual(QuickMatch.score("gz", in: "Geld zurück"), 250)
        XCTAssertEqual(QuickMatch.score("invst", in: "Investitionen"), 190)
        XCTAssertNil(QuickMatch.score("wohnen", in: "Restaurant"))
        XCTAssertNil(QuickMatch.score("xy", in: "Budget"))
    }

    func testMultiWordQuery() {
        XCTAssertEqual(QuickMatch.score("säu kon", in: "Säule 3a Konto VIAC"), 300)
        XCTAssertEqual(QuickMatch.score("", in: "Budget"), 0)
        XCTAssertEqual(QuickMatch.score("rest", in: ["Ausgang", "Restaurant"]), 800)
    }
}
