import XCTest
@testable import FinanceCore

/// Fälle aus der Praxis: Gutschein (Poinz), Geld an/von Personen, eigene Notiz „Was war das?“.
final class ImportWalkthroughTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let account = Account(name: "Privat", type: .checking)
    var context: ClassifierContext { ClassifierContext(accounts: [account], categories: cats, rules: []) }

    func tx(_ amount: Decimal, _ counterparty: String, _ purpose: String = "", date: String = "2026-11-10") -> Transaction {
        Transaction(accountID: account.id, bookingDate: LocalDate(iso: date)!, amount: .chf(amount), counterparty: counterparty, purpose: purpose)
    }
    func classified(_ t: Transaction) -> Transaction {
        var c = t
        TransactionClassifier.apply(TransactionClassifier.classify(t, context: context), to: &c)
        return c
    }

    // MARK: Gutschein

    func testPoinzVoucherAsksWhatItWasFor() {
        let t = classified(tx(-150, "POINZ AG", "Gutschein"))
        XCTAssertEqual(t.reviewStatus, .needsReview, "nie stillschweigend als Ausgabe ohne Kategorie")
        XCTAssertEqual(t.kind, .unclassified)
        XCTAssertTrue(t.openQuestions.contains { $0.type == .voucher })
    }

    func testLearnedVoucherRuleWins() {
        var confirmed = tx(-150, "POINZ AG", "Gutschein")
        confirmed.kind = .expense
        confirmed.categoryID = "lebensmittel"
        confirmed.reviewStatus = .confirmed
        var rules: [CategorizationRule] = []
        _ = RuleLearner.learn(from: confirmed, rules: &rules, alwaysUse: false)
        let ctx = ClassifierContext(accounts: [account], categories: cats, rules: rules)
        let r = TransactionClassifier.classify(tx(-80, "POINZ AG", "Gutschein"), context: ctx)
        XCTAssertEqual(r.categoryID, "lebensmittel", "nächster Poinz-Kauf landet bei Lebensmittel")
    }

    // MARK: Personen

    func testTwintToPersonIsDetected() {
        let p = PersonTransferDetector.detect(counterparty: "TWINT", purpose: "Senden an Lisa Muster")
        XCTAssertEqual(p?.name, "Lisa Muster")
        XCTAssertEqual(PersonTransferDetector.detect(counterparty: "Lisa Muster", purpose: "")?.name, "Lisa Muster")
        XCTAssertNil(PersonTransferDetector.detect(counterparty: "Migros Zuerich", purpose: ""), "Händler ist keine Person")
        XCTAssertNil(PersonTransferDetector.detect(counterparty: "Muster Consulting GmbH", purpose: ""))
        XCTAssertNil(PersonTransferDetector.detect(counterparty: "TWINT", purpose: "Coop Pronto Bern"), "TWINT-Zahlung im Laden")
    }

    func testPersonTransferNeedsDecision() {
        let t = classified(tx(-60, "TWINT", "Senden an Lisa Muster"))
        XCTAssertEqual(t.person, "Lisa Muster")
        XCTAssertEqual(t.reviewStatus, .needsReview)
        XCTAssertEqual(t.suggestedKind, .personalAdvance)
        XCTAssertTrue(t.openQuestions.contains { $0.type == .personTransfer })
    }

    func testAdvanceAndRepaymentNetOutAndAreNoExpense() {
        var out = tx(-60, "TWINT", "Senden an Lisa Muster", date: "2026-11-10")
        out.kind = .personalAdvance; out.person = "Lisa Muster"; out.reviewStatus = .confirmed
        var back = tx(60, "TWINT", "Empfangen von Muster Lisa", date: "2026-11-18")
        back.kind = .personalAdvanceRepaid; back.person = "Muster Lisa"; back.reviewStatus = .confirmed
        let mid = PersonalAdvanceLedger.open([out], asOf: LocalDate(iso: "2026-11-15")!)
        XCTAssertEqual(mid.first?.open, .chf(60), "Lisa schuldet 60")
        XCTAssertTrue(PersonalAdvanceLedger.open([out, back], asOf: LocalDate(iso: "2026-11-30")!).isEmpty, "Reihenfolge der Namen egal – ausgeglichen")
        let ctx = CashflowContext(accounts: [account], categories: cats, converter: CurrencyConverter())
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [out, back], context: ctx)
        XCTAssertEqual(s.expensesEconomic, .zero(), "Auslage ist keine Ausgabe")
        XCTAssertEqual(s.incomeEconomic, .zero(), "Rückzahlung ist keine Einnahme")
    }

    func testOpenAdvanceCountsAsAsset() {
        let b = BalanceEngine.balance(of: account, at: LocalDate(iso: "2026-11-30")!,
                                      snapshots: [BalanceSnapshot(accountID: account.id, date: LocalDate(iso: "2026-11-01")!, balance: .chf(1000), source: .statement)],
                                      transactions: [])
        var input = NetWorthInput(asOf: LocalDate(iso: "2026-11-30")!, balances: [b], loanPositions: [], converter: CurrencyConverter())
        input.openAdvances = .chf(60)
        let nw = NetWorthCalculator.personal(input)
        XCTAssertEqual(nw.netWorth, .chf(1060))
        XCTAssertTrue(nw.assets.contains { $0.label == "Ausgelegt für andere" })
    }

    func testSplitBillRepaymentReducesCategory() {
        var dinner = tx(-120, "Restaurant Helvetia")
        dinner.kind = .expense; dinner.categoryID = "restaurants"; dinner.reviewStatus = .confirmed
        var share = tx(40, "TWINT", "Empfangen von Max Meier")
        share.kind = .refund; share.categoryID = "restaurants"; share.reviewStatus = .confirmed
        let ctx = CashflowContext(accounts: [account], categories: cats, converter: CurrencyConverter())
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [dinner, share], context: ctx)
        XCTAssertEqual(s.expensesByCategory["restaurants"], .chf(80), "nur dein Anteil zählt")
    }

    // MARK: Notiz „Was war das?“

    func testNoteInterpretation() {
        let voucher = NoteInterpreter.interpret("Lebensmittelgutscheine für Migros", amount: .chf(-150), categories: cats)
        XCTAssertEqual(voucher?.kind, .expense)
        XCTAssertEqual(voucher?.categoryID, "lebensmittel")

        let lent = NoteInterpreter.interpret("für Lisa ausgelegt, kommt zurück", amount: .chf(-60), categories: cats)
        XCTAssertEqual(lent?.kind, .personalAdvance)
        XCTAssertNil(lent?.categoryID)

        let repaid = NoteInterpreter.interpret("Lisa hat zurückbezahlt", amount: .chf(60), categories: cats)
        XCTAssertEqual(repaid?.kind, .personalAdvanceRepaid)

        let split = NoteInterpreter.interpret("Anteil Znacht geteilt", amount: .chf(40), categories: cats)
        XCTAssertEqual(split?.kind, .refund)
        XCTAssertEqual(split?.categoryID, "restaurants")

        let own = NoteInterpreter.interpret("Umbuchung aufs Sparkonto", amount: .chf(-500), categories: cats)
        XCTAssertEqual(own?.kind, .internalTransfer)

        let gift = NoteInterpreter.interpret("Geschenk für Mama", amount: .chf(-50), categories: cats)
        XCTAssertEqual(gift?.categoryID, "geschenke_gemacht")

        XCTAssertNil(NoteInterpreter.interpret("xy", amount: .chf(-5), categories: cats))
    }

    func testOldTransactionWithoutPersonDecodes() throws {
        let t = tx(-10, "Test")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
        json.removeValue(forKey: "person")
        XCTAssertNil(try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json)).person)
    }
}
