import XCTest
@testable import FinanceCore

/// Version 0.26: Erkennung gängiger Schweizer Händler, Lernen über alle Filialen, Cashback, Bargeld, GmbH-Auslagen.
final class SwissRecognitionTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let bank = Account(name: "Privatkonto", type: .checking)
    let card = Account(name: "Swisscard Kreditkarte ··1004", type: .creditCard)

    func d(_ s: String) -> LocalDate { LocalDate(iso: s)! }
    func tx(_ account: Account, _ amount: Decimal, _ counterparty: String, _ purpose: String = "", date: String = "2026-11-12") -> Transaction {
        Transaction(accountID: account.id, bookingDate: d(date), amount: .chf(amount), counterparty: counterparty, purpose: purpose)
    }
    func classify(_ t: Transaction, rules: [CategorizationRule] = [], accounts: [Account]? = nil) -> ClassificationResult {
        TransactionClassifier.classify(t, context: ClassifierContext(accounts: accounts ?? [bank, card], categories: cats, rules: rules))
    }

    // MARK: Grundwissen

    func testCommonSwissMerchantsAreKnown() {
        let expectations: [(String, String)] = [
            ("BESTSECRET GMBH", "kleidung"), ("PAYPAL *BESTSECRET 35314369001", "kleidung"), ("COOP-4512 BASEL ST. JOHANN", "lebensmittel"),
            ("MIGROS M ZUERICH", "lebensmittel"), ("LIDL0145 WINTERTHUR", "lebensmittel"), ("Aldi Suisse 077", "lebensmittel"),
            ("DENNER AG", "lebensmittel"), ("Zalando SE", "kleidung"), ("Swisscom (Schweiz) AG", "telekom"), ("SBB CFF FFS", "oev"),
            ("Helsana Versicherungen AG", "krankenkasse"), ("NETFLIX.COM", "abos"), ("Restaurant Linde", "restaurants"),
            ("AMAVITA APOTHEKE BAHNHOF", "arzt"), ("IKEA AG", "haushalt"), ("Galaxus.ch", "kleidung")
        ]
        for (text, category) in expectations {
            let r = classify(tx(card, -42, text))
            XCTAssertEqual(r.categoryID, category, "„\(text)“")
            XCTAssertNotEqual(r.kind, .unclassified, "„\(text)“")
        }
    }

    func testMigrosBankIsNoGroceryPurchase() {
        let r = classify(tx(bank, -1500, "Migros Bank AG", "Hypothekarzins"))
        XCTAssertNotEqual(r.categoryID, "lebensmittel", "Migros Bank ist kein Einkauf")
        XCTAssertEqual(r.confidence, .low)
    }

    func testReadableMerchantNames() {
        XCTAssertEqual(MerchantNameCleaner.displayName(counterparty: "PAYPAL *BESTSECRET 35314369001", purpose: ""), "BestSecret")
        XCTAssertEqual(MerchantNameCleaner.displayName(counterparty: "COOP-4512 BASEL ST. JOHANN", purpose: ""), "Coop")
        XCTAssertEqual(MerchantNameCleaner.displayName(counterparty: "RESTAURANT LINDE 8001 ZUERICH CHE", purpose: ""), "Restaurant Linde")
        XCTAssertEqual(MerchantNameCleaner.displayName(counterparty: "PayPal Europe S.a.r.l. et Cie S.C.A", purpose: "BestSecret GmbH 1043"), "BestSecret")
        XCTAssertEqual(MerchantNameCleaner.displayName(counterparty: "TWINT", purpose: "Café Bistro Muster"), "Café Bistro Muster")
    }

    func testHealthInsurerCreditIsRefundOfDoctorCosts() {
        let r = classify(tx(bank, 180, "SWICA Krankenversicherung", "Leistungsabrechnung"))
        XCTAssertEqual(r.kind, .refund)
        XCTAssertEqual(r.categoryID, "arzt", "Krankenkasse erstattet Arztkosten – reduziert die Arztkosten, nicht die Prämie")
    }

    func testReturnFromShopIsRefund() {
        let r = classify(tx(card, Decimal(string: "89.90")!, "ZALANDO SE", "Gutschrift Retoure"))
        XCTAssertEqual(r.kind, .refund)
        XCTAssertEqual(r.categoryID, "kleidung")
    }

    func testMissingCategoryFallsBackToSameGroup() {
        var custom = cats.filter { $0.id != "lebensmittel" }
        custom.append(FinanceCategory(id: "einkauf_eigen", name: "Einkäufe", group: .essen))
        let r = TransactionClassifier.classify(tx(card, -30, "Coop"), context: ClassifierContext(accounts: [card], categories: custom, rules: []))
        XCTAssertEqual(r.categoryID, "einkauf_eigen", "eigene Kategorie derselben Gruppe statt einer nicht existierenden")
    }

    // MARK: Lernen

    func testOneConfirmationCountsForAllBranches() {
        var rules: [CategorizationRule] = []
        var first = tx(card, -55, "COOP-4512 BASEL ST. JOHANN")
        first.kind = .expense; first.categoryID = "haushalt"; first.reviewStatus = .confirmed
        RuleLearner.learn(from: first, rules: &rules)
        let other = tx(card, -12, "Coop 1234 Zürich HB")
        XCTAssertEqual(TextNormalizer.merchantKey(counterparty: first.counterparty, purpose: ""),
                       TextNormalizer.merchantKey(counterparty: other.counterparty, purpose: ""), "gleicher Schlüssel für alle Filialen")
        let r = classify(other, rules: rules)
        XCTAssertEqual(r.categoryID, "haushalt", "die eigene Entscheidung schlägt das Grundwissen")
    }

    func testProcessorPrefixDoesNotSplitLearning() {
        XCTAssertEqual(TextNormalizer.merchantKey(counterparty: "SUMUP *CAFE LINDE", purpose: ""),
                       TextNormalizer.merchantKey(counterparty: "Cafe Linde", purpose: ""))
        XCTAssertEqual(TextNormalizer.merchantKey(counterparty: "Kartenzahlung", purpose: "Atelier Holzwerk Lenz"), "ATELIER HOLZWERK LENZ",
                       "allgemeine Gegenpartei → Händler aus dem Text")
    }

    func testRulesLearnedBeforeUpdateStillWork() {
        // Regel aus Version 0.25 (alter Schlüssel) wird weiterhin gefunden und beim nächsten Lernen übernommen
        let t = tx(bank, -40, "Velo Huber Zug")
        let legacy = TextNormalizer.legacyMerchantKey(counterparty: t.counterparty, purpose: t.purpose)
        var old = CategorizationRule(merchantKey: legacy)
        old.categoryCounts = ["autowartung": 3]
        old.kindCounts = [TransactionKind.expense.rawValue: 3]
        var rules = [old]
        XCTAssertNotEqual(legacy, TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose), "Schlüssel hat sich geändert")
        XCTAssertNotNil(RuleLookup.rule(for: t, in: rules))
        var confirmed = t
        confirmed.kind = .expense; confirmed.categoryID = "autowartung"
        RuleLearner.learn(from: confirmed, rules: &rules)
        XCTAssertEqual(rules.count, 1, "keine doppelte Regel")
        XCTAssertEqual(rules[0].totalConfirmations, 4)
        XCTAssertEqual(rules[0].merchantKey, TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose))
    }

    func testSimilarLearnedMerchantIsSuggested() {
        var rules: [CategorizationRule] = []
        var a = tx(card, -18, "Velowerkstatt Huber")
        a.kind = .expense; a.categoryID = "autowartung"
        RuleLearner.learn(from: a, rules: &rules)
        RuleLearner.learn(from: a, rules: &rules)
        let r = classify(tx(card, -25, "Velowerkstatt Huber Filiale Ost"), rules: rules)
        XCTAssertEqual(r.categoryID, "autowartung")
        XCTAssertLessThanOrEqual(r.confidence, .medium, "nur ähnlich – zur Prüfung vorschlagen")
    }

    // MARK: Personen

    func testExplicitTwintToPersonWithMerchantLikeSurname() {
        XCTAssertEqual(PersonTransferDetector.detect(counterparty: "TWINT", purpose: "Senden an Marco Landi")?.name, "Marco Landi")
        XCTAssertNil(PersonTransferDetector.detect(counterparty: "TWINT", purpose: "Landi Winterthur"), "Zahlung im Laden")
    }

    // MARK: Bargeld

    func testCashWithdrawalIsTransferToCash() {
        let cash = Account(name: "Bargeld", type: .cash)
        let r = classify(tx(bank, -200, "Bancomat Bezug", "UBS Zürich HB"), accounts: [bank, cash])
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.linkedAccountID, cash.id)
        let fee = classify(tx(card, -5, "Bargeldbezug Gebühr"), accounts: [card, cash])
        XCTAssertNotEqual(fee.kind, .internalTransfer, "Gebühr ist keine Umbuchung")
    }

    // MARK: Cashback

    func testPendingCashbackIsIgnored() {
        XCTAssertTrue(CashbackDetector.isPendingInfoLine("Ihr Cashback-Guthaben: CHF 12.40"))
        XCTAssertTrue(CashbackDetector.isPendingInfoLine("Cashback wird im Januar 2027 gutgeschrieben"))
        XCTAssertFalse(CashbackDetector.isPendingInfoLine("Cashback Gutschrift 2026"))
        XCTAssertFalse(CashbackDetector.isPendingInfoLine("COOP-4512 BASEL"))

        let records = [
            ParsedRecord(rowNumber: 1, bookingDate: d("2026-11-03"), amount: -100, counterparty: "COOP-4512 BASEL"),
            ParsedRecord(rowNumber: 2, bookingDate: d("2026-11-30"), amount: Decimal(string: "12.40"), counterparty: "Angesammeltes Cashback-Guthaben")
        ]
        let plan = ImportPlanner.plan(records: records, account: card, existing: [],
                                      context: ClassifierContext(accounts: [card], categories: cats, rules: []),
                                      documentID: nil, batchID: UUID())
        XCTAssertEqual(plan.candidates.count, 1, "angesammelter Cashback ist keine Buchung")
        XCTAssertTrue(plan.warnings.contains { $0.contains("Cashback") })
    }

    func testCashbackCreditIsRecognized() {
        let r = classify(tx(card, Decimal(string: "12.40")!, "Cashback Gutschrift"))
        XCTAssertEqual(r.kind, .refund)
        XCTAssertEqual(r.categoryID, CashbackAllocator.categoryID)
        XCTAssertEqual(r.confidence, .high)
    }

    func testCashbackIsSpreadProportionallyOverTheStatement() {
        let doc = UUID()
        func purchase(_ amount: Decimal, _ cat: String) -> Transaction {
            var t = tx(card, amount, "Händler", date: "2026-11-10")
            t.kind = .expense; t.categoryID = cat; t.reviewStatus = .confirmed; t.sourceDocumentID = doc
            return t
        }
        let food = purchase(-300, "lebensmittel")
        let clothes = purchase(-100, "kleidung")
        var cashback = tx(card, 4, "Cashback Gutschrift", date: "2026-11-20")
        cashback.kind = .refund; cashback.categoryID = CashbackAllocator.categoryID; cashback.reviewStatus = .confirmed
        cashback.sourceDocumentID = doc
        var otherStatement = purchase(-50, "lebensmittel")
        otherStatement.sourceDocumentID = UUID()

        let all = [food, clothes, cashback, otherStatement]
        let adjusted = CashbackAllocator.distribute(all)
        XCTAssertEqual(adjusted.first { $0.id == food.id }?.amount, .chf(-297), "300 von 400 → 3.00 Cashback")
        XCTAssertEqual(adjusted.first { $0.id == clothes.id }?.amount, .chf(-99), "100 von 400 → 1.00 Cashback")
        XCTAssertEqual(adjusted.first { $0.id == otherStatement.id }?.amount, .chf(-50), "andere Abrechnung bleibt unberührt")
        XCTAssertNil(adjusted.first { $0.id == cashback.id }, "Gutschrift zählt nicht zusätzlich")
        XCTAssertEqual(CashbackAllocator.share(of: food, in: all), .chf(3))

        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: all,
                                         context: CashflowContext(accounts: [card], categories: cats, converter: CurrencyConverter()))
        XCTAssertEqual(s.expensesByCategory["lebensmittel"], .chf(347))
        XCTAssertEqual(s.expensesByCategory["kleidung"], .chf(99))
        XCTAssertEqual(s.expensesEconomic, .chf(446), "450 Käufe − 4 Cashback")
        XCTAssertEqual(s.incomeEconomic, .zero(), "Cashback ist keine Einnahme")
    }

    func testCashbackSplitIsExactToTheRappen() {
        let doc = UUID()
        let purchases = ["-33.33", "-33.33", "-33.34"].map { Decimal(string: $0)! }.map { amount -> Transaction in
            var t = tx(card, amount, "Händler"); t.kind = .expense; t.categoryID = "lebensmittel"; t.sourceDocumentID = doc
            return t
        }
        var cashback = tx(card, 1, "Cashback"); cashback.kind = .refund; cashback.categoryID = CashbackAllocator.categoryID
        cashback.sourceDocumentID = doc
        let adjusted = CashbackAllocator.distribute(purchases + [cashback])
        let before = Money.sum(purchases.map(\.amount))
        let after = Money.sum(adjusted.map(\.amount))
        XCTAssertEqual(after - before, .chf(1), "kein Rappen verloren")
    }

    // MARK: GmbH

    func testNoteForCompanyMakesItNeutral() {
        let out = NoteInterpreter.interpret("für die GmbH bezahlt", amount: .chf(-120), categories: cats)
        XCTAssertEqual(out?.kind, .personalAdvance)
        XCTAssertEqual(out?.forCompany, true)
        let back = NoteInterpreter.interpret("Spesen Rückerstattung GmbH", amount: .chf(120), categories: cats)
        XCTAssertEqual(back?.kind, .personalAdvanceRepaid)
    }

    func testCompanyAdvanceAndRefundCountNothing() {
        var out = tx(bank, -120, "Digitec Galaxus AG"); out.kind = .personalAdvance; out.person = "Muster GmbH"; out.reviewStatus = .confirmed
        var back = tx(bank, 120, "Muster GmbH", date: "2026-11-28"); back.kind = .personalAdvanceRepaid; back.person = "Muster GmbH"
        back.reviewStatus = .confirmed
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [out, back],
                                         context: CashflowContext(accounts: [bank], categories: cats, converter: CurrencyConverter()))
        XCTAssertEqual(s.expensesEconomic, .zero(), "Auslage für die GmbH ist keine Ausgabe")
        XCTAssertEqual(s.incomeEconomic, .zero(), "Rückerstattung der GmbH ist keine Einnahme")
        XCTAssertTrue(PersonalAdvanceLedger.open([out, back], asOf: d("2026-11-30")).isEmpty, "ausgeglichen")
        XCTAssertEqual(PersonalAdvanceLedger.open([out], asOf: d("2026-11-30")).first?.open, .chf(120), "GmbH schuldet dir 120")
    }
}
