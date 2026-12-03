import XCTest
@testable import FinanceCore

/// Version 0.34 – Anforderung des Auftraggebers (Dezember 2026): Sammelzahlungen (z. B. ZKB E-Banking fasst mehrere
/// Zahlungen eines Tages zusammen) müssen auf mehrere Kategorien aufgeteilt werden können. Unter einer Budgetkategorie
/// erscheinen genau die Buchungen, die dort zählen. Die Belege-Checkliste blockiert nicht wegen Konten ohne Monatsauszug.
final class SplitTransactionTests: XCTestCase {
    let categories = DefaultConfiguration.categories
    let converter = CurrencyConverter(baseCurrency: "CHF")
    let bank = Account(name: "ZKB Privatkonto", type: .checking)
    let pillar = Account(name: "frankly 3a", type: .pillar3a)

    func ctx() -> CashflowContext {
        var c = CashflowContext(accounts: [bank, pillar], categories: categories, converter: converter)
        c.budgetByActualDate = true
        return c
    }

    func collective() -> Transaction {
        Transaction(accountID: bank.id, bookingDate: d("2026-11-25"), amount: .chf(-2100), counterparty: "E-Banking Sammelauftrag",
                    purpose: "3 Zahlungen", kind: .expense, categoryID: "wohnen", reviewStatus: .confirmed)
    }

    func testSplitCountsEachPartInItsCategory() {
        var t = collective()
        t.splits = [TransactionSplit(amount: .chf(-1500), kind: .expense, categoryID: "wohnen"),
                    TransactionSplit(amount: .chf(-420), kind: .expense, categoryID: "krankenkasse"),
                    TransactionSplit(amount: .chf(-180), kind: .expense, categoryID: "haushalt")]
        XCTAssertNil(TransactionSplitter.validate(t, splits: t.splits!))
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t], context: ctx())
        XCTAssertEqual(s.expensesByCategory["wohnen"], .chf(1500))
        XCTAssertEqual(s.expensesByCategory["krankenkasse"], .chf(420))
        XCTAssertEqual(s.expensesByCategory["haushalt"], .chf(180))
        XCTAssertEqual(s.expensesEconomic, .chf(2100), "Total bleibt gleich")
        XCTAssertEqual(s.expensesCash, .chf(2100))
    }

    func testInvalidSplitCountsAsWhole() {
        var t = collective()
        t.splits = [TransactionSplit(amount: .chf(-1500), kind: .expense, categoryID: "wohnen"),
                    TransactionSplit(amount: .chf(-400), kind: .expense, categoryID: "krankenkasse")]
        XCTAssertNotNil(TransactionSplitter.validate(t, splits: t.splits!), "CHF 200 fehlen")
        XCTAssertEqual(TransactionSplitter.remainder(of: t, splits: t.splits!), .chf(-200))
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t], context: ctx())
        XCTAssertEqual(s.expensesByCategory["wohnen"], .chf(2100), "Ungültige Aufteilung → Buchung zählt ganz, nichts geht verloren")
        XCTAssertNil(s.expensesByCategory["krankenkasse"])
    }

    func testSplitRejectsWrongDirectionAndSinglePart() {
        let t = collective()
        XCTAssertNotNil(TransactionSplitter.validate(t, splits: [TransactionSplit(amount: .chf(-2100), kind: .expense, categoryID: "wohnen")]))
        XCTAssertNotNil(TransactionSplitter.validate(t, splits: [TransactionSplit(amount: .chf(-2200), kind: .expense, categoryID: "wohnen"),
                                                                 TransactionSplit(amount: .chf(100), kind: .expense, categoryID: "haushalt")]))
    }

    func testSplitPartAsPillar3aIsSavingNotExpense() {
        var t = collective()
        t.splits = [TransactionSplit(amount: .chf(-1500), kind: .expense, categoryID: "wohnen"),
                    TransactionSplit(amount: .chf(-600), kind: .pillar3aContribution)]
        let s = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t], context: ctx())
        XCTAssertEqual(s.expensesEconomic, .chf(1500))
        XCTAssertEqual(s.pillar3aContributions, .chf(600))
    }

    func testCategoryItemsMatchBudgetAndPointToOriginal() {
        var t = collective()
        let rentPart = TransactionSplit(amount: .chf(-1500), kind: .expense, categoryID: "wohnen")
        t.splits = [rentPart, TransactionSplit(amount: .chf(-600), kind: .expense, categoryID: "krankenkasse")]
        let groceries = Transaction(accountID: bank.id, bookingDate: d("2026-11-03"), amount: .chf(-80), counterparty: "Coop",
                                    kind: .expense, categoryID: "lebensmittel", reviewStatus: .confirmed)
        let items = CashflowAnalyzer.categoryItems(for: YearMonth(2026, 11), categoryID: "wohnen", transactions: [t, groceries], context: ctx())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.transactionID, t.id, "Zeigt auf die ursprüngliche Buchung")
        XCTAssertEqual(items.first?.partID, rentPart.id)
        XCTAssertEqual(items.first?.amount, .chf(1500))
        let food = CashflowAnalyzer.categoryItems(for: YearMonth(2026, 11), categoryID: "lebensmittel", transactions: [t, groceries], context: ctx())
        XCTAssertEqual(food.map(\.transactionID), [groceries.id])
        XCTAssertNil(food.first?.partID)
    }

    func testCategoryItemsShowSpreadShareAndActualDate() {
        var premium = Transaction(accountID: bank.id, bookingDate: d("2026-11-10"), servicePeriod: ServicePeriod(start: d("2026-11-01"), end: d("2027-02-28")),
                                  amount: .chf(-400), counterparty: "Mobiliar", kind: .expense, categoryID: "versicherungen", reviewStatus: .confirmed)
        premium.servicePeriodManual = true
        let dec = CashflowAnalyzer.categoryItems(for: YearMonth(2026, 12), categoryID: "versicherungen", transactions: [premium], context: ctx())
        XCTAssertEqual(dec.first?.amount, .chf(100))
        XCTAssertNotNil(dec.first?.spread)
        // Unbestätigte Buchungen zählen nicht
        var open = premium
        open.id = UUID(); open.kind = .unclassified; open.reviewStatus = .needsReview; open.servicePeriod = nil
        XCTAssertEqual(CashflowAnalyzer.categoryItems(for: YearMonth(2026, 11), categoryID: "versicherungen", transactions: [open], context: ctx()).count, 0)
    }

    func testEvenPartsSumExactly() {
        let t = Transaction(accountID: bank.id, bookingDate: d("2026-11-25"), amount: .chf(-100.01), kind: .expense, reviewStatus: .confirmed)
        let parts = TransactionSplitter.evenParts(of: t, count: 3)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts.reduce(Int64(0)) { $0 + $1.amount.minorUnits }, -10001)
    }

    func testOldDataWithoutNewFieldsStillDecodes() throws {
        // Buchung ohne „splits“
        let t = collective()
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
        json.removeValue(forKey: "splits")
        let back = try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.splits)
        XCTAssertEqual(back.amount, t.amount)
        // Teil ohne Art → Ausgabe
        let part = try JSONDecoder().decode(TransactionSplit.self, from: Data(#"{"amount":{"minorUnits":-500,"currency":"CHF"}}"#.utf8))
        XCTAssertEqual(part.kind, .expense)
        // Konto ohne Auszugsintervall
        var acc = try JSONSerialization.jsonObject(with: JSONEncoder().encode(bank)) as! [String: Any]
        acc.removeValue(forKey: "statementIntervalMonths")
        XCTAssertNil(try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: acc)).statementIntervalMonths)
        // Einstellungen ohne Bestätigungen
        let s = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(["baseCurrency": "CHF"]))
        XCTAssertEqual(s.coverageConfirmed, [])
    }
}

final class StatementCoverageTests: XCTestCase {
    let nov = YearMonth(2026, 11)

    func testDataUntilMonthEndIsComplete() {
        let a = Account(name: "ZKB Privatkonto", type: .checking)
        XCTAssertEqual(StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-11-30"), statementEnds: [], confirmed: []), .complete)
        XCTAssertEqual(StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-11-12"), statementEnds: [d("2026-11-30")], confirmed: []), .complete,
                       "Auszug bis 30.11. eingelesen, auch wenn die letzte Buchung früher war")
        XCTAssertEqual(StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-11-12"), statementEnds: [], confirmed: []), .missing(d("2026-11-12")))
    }

    func testSavingsAccountWithQuarterlyStatementNotDueInNovember() {
        var a = Account(name: "Raiffeisen Sparkonto", type: .savings)
        a.statementIntervalMonths = 3
        XCTAssertEqual(StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-09-30"), statementEnds: [], confirmed: []), .notDue(intervalMonths: 3))
        XCTAssertFalse(StatementCoverage.state(for: a, month: YearMonth(2026, 12), lastDataDate: d("2026-09-30"), statementEnds: [], confirmed: []).isComplete,
                       "Im Dezember (Quartalsende) wird der Auszug erwartet")
    }

    func testUserConfirmationCompletesMonth() {
        let a = Account(name: "ZKB Sparkonto", type: .savings)
        let key = StatementCoverage.confirmationKey(a.id, nov)
        XCTAssertEqual(StatementCoverage.state(for: a, month: nov, lastDataDate: nil, statementEnds: [], confirmed: [key]), .confirmed)
        XCTAssertFalse(StatementCoverage.state(for: a, month: YearMonth(2026, 12), lastDataDate: nil, statementEnds: [], confirmed: [key]).isComplete,
                       "Bestätigung gilt nur für diesen Monat")
    }

    func testCreditCardCycleEndingInMonthDoesNotBlock() {
        let a = Account(name: "Swisscard Kreditkarte", type: .creditCard)
        let state = StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-11-19"), statementEnds: [d("2026-11-20")], confirmed: [])
        XCTAssertEqual(state, .cycleClosed(d("2026-11-20")))
        XCTAssertTrue(state.isComplete)
        // Abrechnung vom Oktober reicht nicht
        XCTAssertFalse(StatementCoverage.state(for: a, month: nov, lastDataDate: d("2026-10-19"), statementEnds: [d("2026-10-20")], confirmed: []).isComplete)
    }
}
