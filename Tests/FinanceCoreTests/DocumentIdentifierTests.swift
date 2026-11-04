import XCTest
@testable import FinanceCore

final class DocumentIdentifierTests: XCTestCase {

    let swisscard = """
    Swisscard AECS GmbH · Postfach · 8810 Horgen
    Monatsrechnung vom 25.10.2026
    Kartennummer 3742 XXXXXX X1004
    Karteninhaber Tim Muster
    Saldo letzte Rechnung 812.40
    Einkaufsdatum Buchungsdatum Beschreibung Betrag CHF
    02.10.2026 03.10.2026 MIGROS ZUERICH 86.40
    05.10.2026 06.10.2026 BOOKING.COM AMSTERDAM EUR 120.00 0.9350 112.20
    10.10.2026 10.10.2026 IHRE ZAHLUNG - DANKE 812.40-
    14.10.2026 15.10.2026 SBB CFF FFS 58.00
    Neuer Saldo 256.60
    Zahlbar bis 20.11.2026
    """

    let saxo = """
    Saxo Bank (Schweiz) AG
    Depotauszug per 31.10.2026
    Account ID: 8764521
    Positionen
    Vanguard FTSE All-World UCITS ETF  IE00BK5BQT80  120  118.34  14'200.80
    Total Portfolio CHF 22'418.35
    """

    let frankly = """
    frankly Vorsorge · Zürcher Kantonalbank
    Vermögensausweis Säule 3a per 30.09.2026
    Vorsorgekonto Nr. 1100-5521.889
    Vorsorgeguthaben CHF 15'512.40
    """

    let bank = """
    UBS Switzerland AG
    Kontoauszug 01.10.2026 - 31.10.2026
    IBAN CH93 0076 2011 6238 5295 7 Privatkonto
    Saldovortrag 2'000.00
    01.10.2026 Migros Online 183.50 1'816.50
    Schlusssaldo 1'816.50
    """

    func testSwisscardIsRecognizedAsCreditCard() {
        let id = DocumentIdentifier.identify(text: swisscard, fileName: "Rechnung_Oktober.pdf", hasTransactions: true, hasPositions: false)
        XCTAssertEqual(id.institution?.name, "Swisscard")
        XCTAssertEqual(id.kind, .creditCardStatement)
        XCTAssertEqual(id.cardLast4, "1004")
        XCTAssertEqual(id.suggestedAccountName, "Swisscard Kreditkarte ··1004")
        XCTAssertTrue(id.identifiers.contains("card:SWISSCARD:1004"))
        XCTAssertNotEqual(id.confidence, .low)
    }

    func testCreditCardLinesAreExpensesAndPaymentsAreCredits() {
        let r = StatementTextParser.parse(lines: swisscard.components(separatedBy: "\n"), mode: .creditCard)
        XCTAssertEqual(r.records.count, 4)
        XCTAssertEqual(r.records[0].amount, Decimal(string: "-86.40"), "Einkauf = Ausgabe")
        XCTAssertEqual(r.records[0].transactionDate, LocalDate(iso: "2026-10-02"), "Einkaufsdatum")
        XCTAssertEqual(r.records[0].bookingDate, LocalDate(iso: "2026-10-03"), "Buchungsdatum")
        XCTAssertEqual(r.records[1].amount, Decimal(string: "-112.20"), "Fremdwährung: Betrag in CHF")
        XCTAssertEqual(r.records[2].amount, Decimal(string: "812.40"), "Zahlung = Eingang")
        XCTAssertEqual(r.reconciliation?.isBalanced, true, "812.40 − 86.40 − 112.20 + 812.40 − 58.00 = Saldo 256.60")
    }

    func testSaxoDepotStatement() {
        let id = DocumentIdentifier.identify(text: saxo, fileName: "statement.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertEqual(id.institution?.name, "Saxo")
        XCTAssertEqual(id.kind, .depotStatement)
        XCTAssertEqual(id.accountNumber, "8764521")
        XCTAssertEqual(id.statementDate, LocalDate(iso: "2026-10-31"))
        XCTAssertEqual(id.suggestedAccountName, "Saxo Depot")
        let total = DocumentIdentifier.totalValue(lines: saxo.components(separatedBy: "\n"))
        XCTAssertEqual(total?.value, Decimal(string: "22418.35"), "Gesamtwert, nicht eine Einzelposition")
    }

    func testSaxoPositionsFileByFileName() {
        let id = DocumentIdentifier.identify(text: "Instrument ISIN Anzahl Kurs Marktwert", fileName: "SaxoTraderGO_Positions_2026-10-31.xlsx",
                                             hasTransactions: false, hasPositions: true)
        XCTAssertEqual(id.institution?.name, "Saxo")
        XCTAssertEqual(id.kind, .depotStatement)
    }

    func testFranklyPillar3a() {
        let id = DocumentIdentifier.identify(text: frankly, fileName: "frankly.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertEqual(id.institution?.name, "frankly", "frankly vor ZKB, weil zuerst genannt")
        XCTAssertEqual(id.kind, .pillar3aStatement)
        XCTAssertEqual(id.statementDate, LocalDate(iso: "2026-09-30"))
        XCTAssertEqual(id.accountNumber, "1100-5521.889", "„Nr.“ mit Leerzeichen")
        XCTAssertEqual(DocumentIdentifier.totalValue(lines: frankly.components(separatedBy: "\n"))?.value, Decimal(string: "15512.40"))
    }

    func testBankStatementWithIBAN() {
        let id = DocumentIdentifier.identify(text: bank, fileName: "Auszug.pdf", hasTransactions: true, hasPositions: false)
        XCTAssertEqual(id.institution?.name, "UBS")
        XCTAssertEqual(id.kind, .bankStatement)
        XCTAssertEqual(id.iban, "CH9300762011623852957")
        XCTAssertEqual(id.suggestedAccountName, "UBS Konto ··2957")
        XCTAssertEqual(id.confidence, .high)
    }

    func testIBANWithWideSpacingFromPDFLayout() {
        let text = "UBS Switzerland AG\nKontoauszug\nIBAN     CH56       0483       5012      3456      7800      9     Privatkonto"
        let id = DocumentIdentifier.identify(text: text, fileName: "a.pdf", hasTransactions: true, hasPositions: false)
        XCTAssertEqual(id.iban, "CH5604835012345678009")
    }

    func testCompanyStatementAndHolder() {
        let text = """
        Muster Consulting GmbH, Zürich
        Jahresrechnung 2025 – Bilanz per 31.12.2025
        Aktiven
        Flüssige Mittel 45'230
        Total Aktiven 61'930
        Passiven
        Total Eigenkapital 30'500
        Erfolgsrechnung 2025
        """
        let id = DocumentIdentifier.identify(text: text, fileName: "Jahresrechnung.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertEqual(id.kind, .companyStatement)
        XCTAssertEqual(id.companyHolder, "Muster Consulting GmbH")
    }

    func testLoanAgreement() {
        let text = """
        Schuldschein
        Darlehensgeber: Tim Muster
        Darlehensnehmer: Muster Consulting GmbH
        Darlehensbetrag CHF 20'000.00, Zins 1.5 % p.a., ausbezahlt am 15.01.2026
        """
        let id = DocumentIdentifier.identify(text: text, fileName: "Schuldschein.pdf", hasTransactions: false, hasPositions: false,
                                             companyNames: ["Muster Consulting GmbH"])
        XCTAssertEqual(id.kind, .loanAgreement)
        XCTAssertEqual(id.companyHolder, "Muster Consulting GmbH")
        let terms = DocumentIdentifier.loanTerms(text: text)
        XCTAssertEqual(terms.principal, 20000)
        XCTAssertEqual(terms.ratePercent, Decimal(string: "1.5"))
        XCTAssertEqual(terms.date, LocalDate(iso: "2026-01-15"))
    }

    func testUnknownDocument() {
        let id = DocumentIdentifier.identify(text: "Einladung zum Grillfest am Samstag", fileName: "einladung.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertEqual(id.kind, .unknown)
        XCTAssertEqual(id.confidence, .low)
    }
}
