import XCTest
@testable import FinanceCore

/// Revolut (oder Wise, Yuh …) per Kreditkarte aufladen: Umbuchung zwischen eigenen Konten – weder Ausgabe noch Einnahme.
final class WalletTopUpTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let revolutInst = Institution(name: "Revolut", kind: .bank)
    let card = Account(name: "Swisscard Kreditkarte ··1004", type: .creditCard)
    var revolut: Account { Account(name: "Revolut Konto", institutionID: revolutInst.id, type: .checking) }

    func classify(_ t: Transaction, accounts: [Account]) -> ClassificationResult {
        var ctx = ClassifierContext(accounts: accounts, categories: cats, rules: [])
        ctx.institutions = [revolutInst]
        return TransactionClassifier.classify(t, context: ctx)
    }
    func tx(_ account: Account, _ amount: Decimal, _ text: String) -> Transaction {
        Transaction(accountID: account.id, bookingDate: LocalDate(iso: "2026-11-12")!, amount: .chf(amount), counterparty: text, purpose: "")
    }

    func testCardChargeToOwnRevolutIsTransfer() {
        let rev = revolut
        let r = classify(tx(card, -200, "REVOLUT**1004* DUBLIN"), accounts: [card, rev])
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.confidence, .high)
        XCTAssertEqual(r.linkedAccountID, rev.id)
    }

    func testCardChargeWithoutRevolutAccountAsks() {
        var t = tx(card, -200, "REVOLUT**1004* DUBLIN")
        TransactionClassifier.apply(classify(t, accounts: [card]), to: &t)
        XCTAssertEqual(t.reviewStatus, .needsReview, "ohne Revolut-Konto nicht stillschweigend")
        XCTAssertEqual(t.suggestedKind, .internalTransfer, "aber Vorschlag: Umbuchung, nicht Ausgabe")
    }

    func testTopUpOnRevolutSideIsTransferLinkedToCard() {
        let rev = revolut
        let r = classify(tx(rev, 200, "Top-Up by *1004"), accounts: [card, rev])
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.confidence, .high)
        XCTAssertEqual(r.linkedAccountID, card.id, "Karte über Endziffern 1004 gefunden")
    }

    func testRevolutSpendingStaysExpense() {
        let rev = revolut
        let r = classify(tx(rev, -45, "Migros Zuerich"), accounts: [card, rev])
        XCTAssertEqual(r.kind, .expense, "Einkäufe mit der Revolut-Karte bleiben Ausgaben")
    }

    func testBothSidesCountNothing() {
        let rev = revolut
        var a = tx(card, -200, "REVOLUT**1004* DUBLIN"); a.kind = .internalTransfer; a.reviewStatus = .confirmed
        var b = tx(rev, 200, "Top-Up by *1004"); b.kind = .internalTransfer; b.reviewStatus = .confirmed
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [a, b],
                                         context: CashflowContext(accounts: [card, rev], categories: cats, converter: CurrencyConverter()))
        XCTAssertEqual(s.expensesEconomic, .zero())
        XCTAssertEqual(s.incomeEconomic, .zero())
    }

    func testAufladungIsNoVoucher() {
        XCTAssertFalse(VoucherDetector.isVoucher(TextNormalizer.tokens("Revolut Aufladung")))
        XCTAssertFalse(VoucherDetector.isVoucher(TextNormalizer.tokens("Handy Guthaben aufladen")))
        XCTAssertTrue(VoucherDetector.isVoucher(TextNormalizer.tokens("POINZ AG Gutschein")))
    }

    func testRevolutCSVExport() {
        let csv = """
        Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance
        TOPUP,Current,2026-11-12 09:14:02,2026-11-12 09:14:05,Top-Up by *1004,200.00,0.00,CHF,COMPLETED,200.00
        CARD_PAYMENT,Current,2026-11-13 18:30:11,2026-11-14 08:02:40,Migros,-45.50,0.00,CHF,COMPLETED,154.50
        CARD_PAYMENT,Current,2026-11-15 12:00:00,,Zalando,-80.00,0.00,CHF,REVERTED,154.50
        EXCHANGE,Current,2026-11-16 10:00:00,2026-11-16 10:00:01,Exchanged to EUR,-50.00,0.50,CHF,COMPLETED,104.00
        """
        let table = CSVParser.parse(csv)
        let layout = TabularImporter.analyzeLayout(table)
        let records = TabularImporter.records(from: table, layout: layout)
        XCTAssertEqual(records.count, 3, "stornierte Zeile (REVERTED) übersprungen")
        XCTAssertEqual(records[0].bookingDate, LocalDate(iso: "2026-11-12"))
        XCTAssertEqual(records[1].bookingDate, LocalDate(iso: "2026-11-14"), "Abschlussdatum als Buchungsdatum")
        XCTAssertEqual(records[1].transactionDate, LocalDate(iso: "2026-11-13"))
        XCTAssertEqual(records[2].amount, Decimal(string: "-50.50"), "Gebühr wird mitbelastet")
        XCTAssertEqual(records[0].amount, 200)
    }
}
