import XCTest
@testable import FinanceCore

/// Version 0.42 – Anforderung des Auftraggebers (Dezember 2026): „Ich will mein Budget für die nächsten Monate umstrukturieren,
/// da ich ab Mai weniger Einnahmen habe.“ Die App fragt nach dem Betrag und passt die flexiblen Posten ab Mai an.
final class IncomeChangeTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)

    func parse(_ s: String) -> BudgetIntent { BudgetIntentParser.parse(s, categories: cats, today: dec) }

    func testUserSentenceWithoutAmountAsksForIt() {
        let i = parse("Ich will mein Budget für die nächsten Monate umstrukturieren da ich ab Mai weniger einnahmen habe")
        XCTAssertTrue(i.incomeChangeMentioned)
        XCTAssertEqual(i.incomeLower, true)
        XCTAssertEqual(i.incomeFrom, YearMonth(2027, 5))
        XCTAssertNil(i.incomeNew)
        XCTAssertNil(i.incomeDelta)
        XCTAssertNil(i.deadline, "„ab Mai“ ist kein Spartermin")
        XCTAssertNil(i.targetAmount)
        XCTAssertFalse(i.isEmpty)
        XCTAssertTrue(i.flexibleCategories.isEmpty && i.lockCategories.isEmpty, "„weniger Einnahmen“ macht keine Kategorie flexibel")
        XCTAssertNil(i.goalName, "„für die nächsten Monate“ ist kein Sparzweck")
    }

    func testAbsoluteAndRelativeAmounts() {
        let a = parse("Ab März verdiene ich nur noch 2'900 netto")
        XCTAssertEqual(a.incomeNew, .chf(2900))
        XCTAssertEqual(a.incomeFrom, YearMonth(2027, 3))
        XCTAssertNil(a.targetAmount)
        let b = parse("Ab Mai habe ich 600 weniger Einnahmen, Miete ist fix")
        XCTAssertEqual(b.incomeDelta, .chf(-600))
        XCTAssertEqual(b.lockCategories, ["wohnen"])
        let c = parse("Mein Lohn sinkt ab 05/2027 um 400")
        XCTAssertEqual(c.incomeFrom, YearMonth(2027, 5))
        XCTAssertEqual(c.incomeDelta, .chf(-400))
    }

    func testFitIncomeCutsFlexibleOnly() {
        let input = BudgetGoalPlanner.Input(income: .chf(5000),
                                            budgets: ["wohnen": .chf(1500), "lebensmittel": .chf(600), "ausgang": .chf(400)],
                                            locked: ["wohnen"], floors: ["lebensmittel": .chf(480), "ausgang": .chf(160)],
                                            reserved: .chf(500), month: YearMonth(2027, 5))
        // Neues Einkommen 2'700: 2'500 Budget + 500 Sparen = 3'000 → 300 kürzen
        let p = BudgetGoalPlanner.fitIncome(.chf(2700), input: input)
        XCTAssertTrue(p.feasible)
        XCTAssertEqual(p.changes.reduce(Money.zero()) { $0 + $1.delta }, .chf(-300))
        XCTAssertFalse(p.changes.contains { $0.categoryID == "wohnen" })
        XCTAssertEqual(p.availableAfter, .zero())
        // Passt schon
        XCTAssertTrue(BudgetGoalPlanner.fitIncome(.chf(4000), input: input).changes.isEmpty)
        // Reicht nicht: Spielraum nur 360
        let q = BudgetGoalPlanner.fitIncome(.chf(2000), input: input)
        XCTAssertFalse(q.feasible)
        XCTAssertEqual(q.shortfall, .chf(640))
    }

    func testCoachRoutesQuestionsToAssistantAndWishesToPlanner() {
        let q = "Wie viel habe ich im November für Restaurants ausgegeben?"
        XCTAssertTrue(BudgetIntentParser.looksLikeQuestion(q))
        XCTAssertFalse(parse("Wie war mein Monat").isActionable)
        let wish = "Bis Juni 3'000 für Ferien sparen, Miete ist fix"
        XCTAssertFalse(BudgetIntentParser.looksLikeQuestion(wish))
        XCTAssertTrue(parse(wish).isActionable)
        XCTAssertTrue(parse("Ab Mai verdiene ich 500 weniger").isActionable)
        XCTAssertFalse(parse("Erzähl mir etwas über mein Depot").isActionable)
    }
}
