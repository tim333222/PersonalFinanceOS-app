import XCTest
@testable import FinanceCore

/// Version 0.54 – Anforderung des Auftraggebers: „Verdiene so viel, möchte so viel sparen, so viel für Grundlegendes und so viel
/// für diese Kategorien – mach ein Budget“, und danach mit dem Coach hin und her schreiben, bis der Vorschlag passt.
final class BudgetCompositionTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)
    func parse(_ s: String) -> BudgetIntent { BudgetIntentParser.parse(s, categories: cats, today: dec) }

    func testFullBudgetRequestIsUnderstood() {
        let i = parse("Ich verdiene 5'000 im Monat, will 1'000 pro Monat sparen, 2'200 für Grundlegendes, Restaurants 300 und Ausgang 150.")
        XCTAssertEqual(i.incomeNew, .chf(5000))
        XCTAssertEqual(i.monthlyAmount, .chf(1000))
        XCTAssertEqual(i.basicsTotal, .chf(2200))
        XCTAssertEqual(i.categoryAmounts, ["restaurants": .chf(300), "ausgang": .chf(150)])
        XCTAssertNil(i.targetAmount)
        XCTAssertNil(i.goalName, "„Grundlegendes“ ist kein Sparzweck")
        XCTAssertTrue(i.isActionable)
    }

    func testAmountBeforeCategory() {
        let i = parse("150 für Ausgang, Lebensmittel auf 450")
        XCTAssertEqual(i.categoryAmounts, ["ausgang": .chf(150), "lebensmittel": .chf(450)])
    }

    func testSavingGoalForHolidaysStaysAGoal() {
        XCTAssertEqual(parse("Ich will 2000 für Ferien sparen").targetAmount, .chf(2000))
        XCTAssertTrue(parse("Ich will 2000 für Ferien sparen").categoryAmounts.isEmpty)
        XCTAssertTrue(parse("in 6 Monaten 3000 für Ferien").categoryAmounts.isEmpty, "Termin im Satz → Sparziel")
        XCTAssertEqual(parse("6000 für ein Auto, 500 pro Monat").targetAmount, .chf(6000))
    }

    func testFollowUpAdjustsProposal() {
        let base = parse("Ich will 1'000 pro Monat sparen, Restaurants 300")
        let a = base.updated(with: parse("Ausgang lieber 200"))
        XCTAssertEqual(a.categoryAmounts, ["restaurants": .chf(300), "ausgang": .chf(200)])
        XCTAssertEqual(a.monthlyAmount, .chf(1000))
        let b = a.updated(with: parse("nur 800 sparen"))
        XCTAssertEqual(b.monthlyAmount, .chf(800), "bezogen auf den Monatsplan")
        XCTAssertNil(b.targetAmount)
        let c = b.updated(with: parse("Restaurants sind flexibel"))
        XCTAssertNil(c.categoryAmounts["restaurants"], "flexibel hebt die Vorgabe auf")
        XCTAssertTrue(c.flexibleCategories.contains("restaurants"))
    }

    func testComposerSetsPinsAndBalancesTheRest() {
        // Einkommen 4'000; Miete 1'500 fix; Lebensmittel 500, Ausgang 400, Kleider 300, Restaurants 100 flexibel
        let input = BudgetGoalPlanner.Input(income: .chf(4000),
                                            budgets: ["wohnen": .chf(1500), "lebensmittel": .chf(500), "ausgang": .chf(400), "kleidung": .chf(300), "restaurants": .chf(100)],
                                            locked: ["wohnen"],
                                            floors: ["lebensmittel": .chf(400), "ausgang": .chf(160), "kleidung": .chf(120), "restaurants": .chf(40)],
                                            reserved: .zero(), month: dec)
        let target = SavingsTarget(name: "Monatlich", amount: .chf(12000), deadline: dec.adding(11), start: dec)   // 1'000 pro Monat
        let r = BudgetComposer.plan(target: target, input: input, pins: ["restaurants": .chf(300)], basicsTotal: nil, essentials: ["lebensmittel"])
        XCTAssertTrue(r.plan.feasible)
        XCTAssertEqual(r.plan.monthlyNeed, .chf(1000))
        let to = Dictionary(uniqueKeysWithValues: r.plan.changes.map { ($0.categoryID, $0.to) })
        XCTAssertEqual(to["restaurants"], .chf(300), "Vorgabe gesetzt")
        XCTAssertNil(to["wohnen"], "Fixkosten unverändert")
        let total = BudgetRebalancer.total(input.budgets.merging(to) { $1 }, currency: "CHF")
        XCTAssertLessThanOrEqual(total, .chf(3000), "Einkommen − Sparen")
        XCTAssertEqual(r.plan.availableBefore, .chf(1200))
    }

    func testBasicsTotalScalesEssentials() {
        let input = BudgetGoalPlanner.Input(income: .chf(5000), budgets: ["wohnen": .chf(1500), "lebensmittel": .chf(600), "arzt": .chf(200)],
                                            locked: ["wohnen"], floors: [:], reserved: .zero(), month: dec)
        let c = BudgetComposer.compose(input: input, pins: [:], basicsTotal: .chf(2100), essentials: ["lebensmittel", "arzt"])
        XCTAssertEqual(c.input.budgets["wohnen"], .chf(1500))
        XCTAssertEqual(c.input.budgets["lebensmittel"], .chf(450))
        XCTAssertEqual(c.input.budgets["arzt"], .chf(150))
        let tooLow = BudgetComposer.compose(input: input, pins: [:], basicsTotal: .chf(1000), essentials: ["lebensmittel", "arzt"])
        XCTAssertFalse(tooLow.notes.isEmpty, "Fixkosten allein höher als Vorgabe")
    }
}
