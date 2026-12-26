import XCTest
@testable import FinanceCore

/// Version 0.57 – Anforderung des Auftraggebers (26.12.2026): „CHF 45 für Lebensmittel für einen ganzen Monat geht in der Schweiz
/// nicht auf, egal wie günstig man isst – Ferien/Geschenke kann man stärker herunterfahren.“ Und: „Ich bin Student, ich kann auch
/// sparen – Realismus ist wichtiger als Armutsgrenzen, einfach so, dass es aufgeht.“
final class SwissRealismTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)
    func cat(_ id: String) -> FinanceCategory? { cats.first { $0.id == id } }

    func testFloorsAreRealisticNotPovertyLevels() {
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("lebensmittel"), id: "lebensmittel", budget: .chf(400)), .chf(250))
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("lebensmittel"), id: "lebensmittel", budget: .chf(200)), .chf(200), "nie über dem heutigen Budget")
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("ferien"), id: "ferien", budget: .chf(300)), .zero())
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("geschenke_gemacht"), id: "geschenke_gemacht", budget: .chf(80)), .zero())
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("telekom"), id: "telekom", budget: .chf(70)), .chf(35), "halbieren, mindestens 30")
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("kleidung"), id: "kleidung", budget: .chf(40)), .chf(30))
        XCTAssertEqual(SwissLivingCosts.floor(for: cat("steuern"), id: "steuern", budget: .chf(200)), .chf(200), "Steuern lassen sich nicht kürzen")
    }

    func testHolidaysAndLeisureAreCutFirst() {
        let budgets: [String: Money] = ["lebensmittel": .chf(400), "ferien": .chf(200), "ausgang": .chf(200), "kleidung": .chf(100)]
        var floors: [String: Money] = [:], tiers: [String: Int] = [:]
        for (id, b) in budgets { floors[id] = SwissLivingCosts.floor(for: cat(id), id: id, budget: b); tiers[id] = SwissLivingCosts.tier(for: cat(id), id: id) }
        let r = SwissLivingCosts.cut(.chf(300), budgets: budgets, candidates: budgets.keys.sorted(), floors: floors, tiers: tiers)
        XCTAssertEqual(r.cut, .chf(300))
        XCTAssertNil(r.budgets["lebensmittel"], "Lebensmittel bleiben, solange Ferien/Ausgang reichen")
        XCTAssertNil(r.budgets["kleidung"])
        XCTAssertEqual(r.budgets["ferien"], .chf(50))
        XCTAssertEqual(r.budgets["ausgang"], .chf(50))
        // Mehr als Freizeit hergibt: dann Kleidung, Lebensmittel zuletzt – nie unter CHF 250
        let big = SwissLivingCosts.cut(.chf(800), budgets: budgets, candidates: budgets.keys.sorted(), floors: floors, tiers: tiers)
        XCTAssertEqual(big.budgets["lebensmittel"], .chf(250))
        XCTAssertEqual(big.budgets["kleidung"], .chf(50))
        XCTAssertEqual(big.cut, .chf(600), "mehr geht realistisch nicht")
    }

    func testGoalPlannerNeverPlansFortyFiveFrancsFood() {
        let budgets: [String: Money] = ["wohnen": .chf(1200), "lebensmittel": .chf(400), "ferien": .chf(100), "ausgang": .chf(400), "restaurants": .chf(100)]
        var floors: [String: Money] = [:], tiers: [String: Int] = [:]
        for (id, b) in budgets { floors[id] = SwissLivingCosts.floor(for: cat(id), id: id, budget: b); tiers[id] = SwissLivingCosts.tier(for: cat(id), id: id) }
        let input = BudgetGoalPlanner.Input(income: .chf(2500), budgets: budgets, locked: ["wohnen"], floors: floors, reserved: .zero(), month: dec, tiers: tiers)
        let target = SavingsTarget(name: "Sparen", amount: .chf(13200), deadline: dec.adding(11), start: dec)   // 1'100 pro Monat
        let plan = BudgetGoalPlanner.plan(target: target, input: input)
        let to = Dictionary(uniqueKeysWithValues: plan.changes.map { ($0.categoryID, $0.to) })
        XCTAssertFalse(plan.feasible, "geht nicht auf – ehrlich gesagt statt geschönt")
        XCTAssertEqual(to["lebensmittel"], .chf(250))
        XCTAssertEqual(to["ferien"], .zero())
        XCTAssertEqual(to["ausgang"], .zero())
        XCTAssertGreaterThanOrEqual(to["lebensmittel"] ?? .chf(400), .chf(250))
    }

    func testPeriodPlanRespectsFloorsAndSaysSo() {
        var input = PeriodPlanner.Input(from: YearMonth(2027, 1), to: YearMonth(2027, 4), income: .chf(3300), spendingCap: .chf(1300), specials: [],
                                        statedSavings: nil, statedMonths: nil,
                                        budgets: ["wohnen": .chf(800), "krankenkasse": .chf(300), "lebensmittel": .chf(400), "ferien": .chf(100), "ausgang": .chf(200)],
                                        locked: ["wohnen", "krankenkasse"], reserved: .zero())
        for (id, b) in input.budgets { input.floors[id] = SwissLivingCosts.floor(for: cat(id), id: id, budget: b); input.tiers[id] = SwissLivingCosts.tier(for: cat(id), id: id) }
        input.names = ["lebensmittel": "Lebensmittel"]
        let r = PeriodPlanner.plan(input)
        XCTAssertEqual(r.periodBudgets["lebensmittel"], .chf(250), "nicht CHF 45")
        XCTAssertEqual(r.periodBudgets["ferien"], .zero())
        XCTAssertEqual(r.periodBudgets["ausgang"], .zero())
        XCTAssertEqual(r.regularAfter, .chf(1350), "realistisches Minimum statt 1'300")
        XCTAssertTrue(r.notes.contains { $0.contains("Realistisch") }, "\(r.notes)")
    }

    func testUserPinBelowMinimumIsFlagged() {
        XCTAssertNotNil(SwissLivingCosts.realismNote(id: "lebensmittel", amount: .chf(45), name: "Lebensmittel"))
        XCTAssertNil(SwissLivingCosts.realismNote(id: "lebensmittel", amount: .chf(300), name: "Lebensmittel"))
        XCTAssertNil(SwissLivingCosts.realismNote(id: "ferien", amount: .zero(), name: "Ferien"))
    }
}

/// Version 0.58 – „Wenn ich es akzeptiere, muss es das auch übernehmen und speichern.“
final class PlanAcceptanceTests: XCTestCase {
    func testAcceptancePhrases() {
        XCTAssertTrue(BudgetIntentParser.isAcceptance("übernehmen"))
        XCTAssertTrue(BudgetIntentParser.isAcceptance("Ja, bitte so übernehmen"))
        XCTAssertTrue(BudgetIntentParser.isAcceptance("akzeptiert, setz es um"))
        XCTAssertFalse(BudgetIntentParser.isAcceptance("nicht übernehmen"))
        XCTAssertFalse(BudgetIntentParser.isAcceptance("übernehmen aber Ausgang 200"), "mit Betrag ist es eine Änderung")
    }

    func testFreshStartPhrase() {
        let i = BudgetIntentParser.parse("lieber mit sauberem Start, ohne Altlasten", categories: DefaultConfiguration.categories, today: YearMonth(2026, 12))
        XCTAssertTrue(i.freshStart)
    }

    func testOldPlansDecodeWithoutNewFields() throws {
        let json = #"{"id":"9F3C2A6E-1F7B-4C1E-9A43-1D2B3C4D5E6F","from":"2027-01","to":"2027-04","specials":[],"leftover":"release","enabledAccumulate":["ferien"],"resolved":false}"#
        let plan = try JSONDecoder().decode(SpecialBudgetPlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.leftover, .release)
        XCTAssertTrue(plan.createdLineIDs.isEmpty)
        XCTAssertNil(plan.income)
        XCTAssertTrue(plan.overlaps(YearMonth(2027, 3), YearMonth(2027, 6)))
        XCTAssertFalse(plan.overlaps(YearMonth(2027, 5), YearMonth(2027, 6)))
    }
}
