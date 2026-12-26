import XCTest
@testable import FinanceCore

/// Version 0.40 – Anforderung des Auftraggebers (Dezember 2026): „Ich möchte so und so viel sparen, bis dann und dann.
/// Passe mir das Budget so an, dass das eintrifft. Nicht verhandelbar sind z. B. Miete oder Krankenkasse.“
/// Die App macht einen Vorschlag, der Benutzer nimmt ihn an oder nicht.
final class BudgetGoalPlannerTests: XCTestCase {
    let dec = YearMonth(2026, 12)
    let budgets: [String: Money] = ["wohnen": .chf(1500), "krankenkasse": .chf(400), "lebensmittel": .chf(600),
                                    "ausgang": .chf(400), "kleidung": .chf(200), "restaurants": .chf(200)]   // 3'300
    var input: BudgetGoalPlanner.Input {
        BudgetGoalPlanner.Input(income: .chf(5000), budgets: budgets, locked: ["wohnen", "krankenkasse"],
                                floors: ["lebensmittel": .chf(480), "ausgang": .chf(160), "kleidung": .chf(80), "restaurants": .chf(80)],
                                reserved: .chf(700), month: dec)   // frei: 5'000 − 3'300 − 700 = 1'000
    }

    func testTargetWithinRoomNeedsNoChange() {
        let t = SavingsTarget(name: "Velo", amount: .chf(3000), deadline: YearMonth(2027, 5), start: dec)   // 6 Monate → 500
        let p = BudgetGoalPlanner.plan(target: t, input: input)
        XCTAssertEqual(p.monthlyNeed, .chf(500))
        XCTAssertEqual(p.months, 6)
        XCTAssertTrue(p.feasible)
        XCTAssertTrue(p.changes.isEmpty)
        XCTAssertEqual(p.surplus, .chf(500))
    }

    func testTargetCutsOnlyFlexibleCategoriesRespectingFloors() {
        // 9'000 bis Mai (6 Monate) → 1'500 pro Monat, frei sind 1'000 → 500 kürzen
        let t = SavingsTarget(name: "Ferien Japan", amount: .chf(9000), deadline: YearMonth(2027, 5), start: dec)
        let p = BudgetGoalPlanner.plan(target: t, input: input)
        XCTAssertTrue(p.feasible)
        XCTAssertEqual(p.monthlyNeed, .chf(1500))
        XCTAssertFalse(p.changes.contains { $0.categoryID == "wohnen" || $0.categoryID == "krankenkasse" }, "Nicht verhandelbar")
        XCTAssertEqual(p.changes.reduce(Money.zero()) { $0 + $1.delta }, .chf(-500))
        for c in p.changes { XCTAssertGreaterThanOrEqual(c.to, input.floors[c.categoryID]!, c.categoryID) }
        XCTAssertTrue(p.changes.allSatisfy { $0.to.minorUnits % 500 == 0 }, "Runde Beträge (Schritte von CHF 5)")
        XCTAssertEqual(p.availableAfter, .chf(1500))
        // Lebensmittel (Spielraum 120) wird am wenigsten gekürzt, Ausgang (240) am meisten
        let food = p.changes.first { $0.categoryID == "lebensmittel" }?.delta ?? .zero()
        let out = p.changes.first { $0.categoryID == "ausgang" }?.delta ?? .zero()
        XCTAssertLessThan(out, food)
    }

    func testInfeasibleTargetGivesEarliestDateAndReachableAmount() {
        // 20'000 bis Mai → 3'334 pro Monat; maximal möglich: 1'000 + Spielraum 600 = 1'600
        let t = SavingsTarget(name: "Auto", amount: .chf(20000), deadline: YearMonth(2027, 5), start: dec)
        let p = BudgetGoalPlanner.plan(target: t, input: input)
        XCTAssertFalse(p.feasible)
        XCTAssertEqual(p.availableAfter, .chf(1600))
        XCTAssertEqual(p.reachableAmount, .chf(9600), "6 × 1'600")
        XCTAssertEqual(p.earliestDeadline, YearMonth(2027, 12), "20'000 / 1'600 = 12.5 → 13 Monate ab Dezember 2026")
        XCTAssertEqual(p.shortfall, .chf(1734))
    }

    func testAlreadySavedLowersMonthlyNeed() {
        let t = SavingsTarget(name: "Ferien", amount: .chf(3000), deadline: YearMonth(2027, 5), start: dec, saved: .chf(600))
        XCTAssertEqual(t.monthlyNeed(from: dec), .chf(400))
        XCTAssertEqual(SavingsTarget(name: "x", amount: .chf(1000), deadline: YearMonth(2027, 2), start: dec).monthlyNeed(from: dec), .chf(334),
                       "Aufrunden auf ganze Franken, damit das Ziel sicher erreicht wird")
    }

    func testFlexibilityDefaultsAndOverrides() {
        let cats = DefaultConfiguration.categories
        func cat(_ id: String) -> FinanceCategory? { cats.first { $0.id == id } }
        XCTAssertTrue(BudgetFlexibility.isLocked(cat("wohnen"), id: "wohnen", overrides: [:]), "Fixkosten standardmässig gesperrt")
        XCTAssertFalse(BudgetFlexibility.isLocked(cat("telekom"), id: "telekom", overrides: ["telekom": false]), "Benutzer gibt Handy-Abo frei")
        XCTAssertTrue(BudgetFlexibility.isLocked(cat("lebensmittel"), id: "lebensmittel", overrides: ["lebensmittel": true]))
        // Seit 0.57 (Anforderung des Auftraggebers, 26.12.2026): realistische Schweizer Untergrenzen statt fester Prozentsätze –
        // Lebensmittel nie unter CHF 250 (wird zuletzt gekürzt), Ausgang/Ferien dürfen bis null.
        XCTAssertEqual(BudgetFlexibility.floor(for: cat("lebensmittel"), id: "lebensmittel", budget: .chf(600)), .chf(250), "Grundbedarf nie unter das Minimum")
        XCTAssertEqual(BudgetFlexibility.floor(for: cat("ausgang"), id: "ausgang", budget: .chf(400)), .chf(0))
    }

    func testOldSettingsDecodeWithoutTargets() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(["baseCurrency": "CHF"]))
        XCTAssertTrue(s.savingsTargets.isEmpty)
        XCTAssertTrue(s.budgetLockOverrides.isEmpty)
        let t = SavingsTarget(name: "Ferien", amount: .chf(3000), deadline: YearMonth(2027, 5), start: dec)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as! [String: Any]
        json.removeValue(forKey: "monthlyPlan"); json.removeValue(forKey: "saved")
        let back = try JSONDecoder().decode(SavingsTarget.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.saved, .zero())
    }
}

final class BudgetIntentParserTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)

    func parse(_ s: String) -> BudgetIntent { BudgetIntentParser.parse(s, categories: cats, today: dec) }

    func testFullSentence() {
        let i = parse("Ich möchte bis Juni 5'000 für Ferien in Japan sparen. Miete und Krankenkasse sind nicht verhandelbar, beim Ausgang kann ich kürzen.")
        XCTAssertEqual(i.targetAmount, .chf(5000))
        XCTAssertEqual(i.deadline, YearMonth(2027, 6))
        XCTAssertEqual(i.goalName, "Ferien in japan")
        XCTAssertEqual(Set(i.lockCategories), ["wohnen", "krankenkasse"])
        XCTAssertEqual(i.flexibleCategories, ["ausgang"])
        XCTAssertEqual(i.savingsTarget(today: dec)?.deadline, YearMonth(2027, 6))
    }

    func testDeadlineVariants() {
        XCTAssertEqual(parse("3000 sparen in 6 Monaten").deadline, YearMonth(2027, 5))
        XCTAssertEqual(parse("3000 sparen in 6 Monaten").targetAmount, .chf(3000), "6 ist keine Summe")
        XCTAssertEqual(parse("bis Ende 2027 10k zur Seite legen").deadline, YearMonth(2027, 12))
        XCTAssertEqual(parse("bis Ende 2027 10k zur Seite legen").targetAmount, .chf(10000), "2027 ist kein Betrag, 10k = 10'000")
        XCTAssertEqual(parse("Bis 08/2027 möchte ich CHF 4000 haben").deadline, YearMonth(2027, 8))
        XCTAssertEqual(parse("bis Anfang März 1200 für ein Velo").deadline, YearMonth(2027, 2), "Anfang März = Ende Februar")
        XCTAssertEqual(parse("in einem Jahr 6000 sparen").deadline, YearMonth(2027, 11))
        XCTAssertEqual(parse("bis Juni 2028 20'000 für ein Auto").deadline, YearMonth(2028, 6))
    }

    func testMonthlyCapAndAlreadySaved() {
        let i = parse("Ich will jeden Monat 500 sparen und höchstens 3'500 ausgeben, ich habe schon 1'200.")
        XCTAssertEqual(i.monthlyAmount, .chf(500))
        XCTAssertEqual(i.spendingCap, .chf(3500))
        XCTAssertEqual(i.alreadySaved, .chf(1200))
        XCTAssertNil(i.targetAmount)
        XCTAssertEqual(i.savingsTarget(today: dec)?.amount, .chf(6000), "12 × 500")
        let j = parse("6000 für ein Auto, 500 pro Monat")
        XCTAssertEqual(j.savingsTarget(today: dec)?.deadline, YearMonth(2027, 11), "12 Raten ab Dezember")
        XCTAssertEqual(j.goalName, "Auto")
    }

    func testListOfLockedCategoriesAndSaeule3a() {
        let i = parse("Miete, Krankenkasse und Handy sind fix. Säule 3a bleibt. Bei Kleidern und Restaurants kann ich sparen.")
        XCTAssertEqual(Set(i.lockCategories), ["wohnen", "krankenkasse", "telekom", "saeule3a"])
        XCTAssertEqual(Set(i.flexibleCategories), ["kleidung", "restaurants"])
        XCTAssertNil(i.targetAmount, "„3a“ ist kein Betrag")
    }

    func testGoalCategoryIsNotLocked() {
        let i = parse("Ich will 2000 für Ferien sparen, Miete ist fix")
        XCTAssertEqual(i.lockCategories, ["wohnen"], "Ferien gehört zum Ziel, nicht zur Sperre")
    }

    func testMergeKeepsRuleBasedValues() {
        var ai = BudgetIntent(); ai.targetAmount = .chf(1); ai.deadline = YearMonth(2027, 1); ai.lockCategories = ["wohnen"]
        let merged = parse("5000 sparen").merged(with: ai)
        XCTAssertEqual(merged.targetAmount, .chf(5000))
        XCTAssertEqual(merged.deadline, YearMonth(2027, 1))
        XCTAssertEqual(merged.lockCategories, ["wohnen"])
    }
}

final class BudgetAdvisorTests: XCTestCase {
    func testRaisesConsistentlyOverspentAndLowersUnusedFlexibleBudgets() {
        let budgets: [String: Money] = ["lebensmittel": .chf(400), "kleidung": .chf(150), "wohnen": .chf(1500)]
        let history: [[String: Money]] = [
            ["lebensmittel": .chf(470), "kleidung": .chf(30), "wohnen": .chf(1500)],
            ["lebensmittel": .chf(455), "kleidung": .chf(60), "wohnen": .chf(1500)],
            ["lebensmittel": .chf(490), "kleidung": .chf(20), "wohnen": .chf(1500)]
        ]
        let s = BudgetAdvisor.suggestions(budgets: budgets, history: history, locked: ["wohnen"])
        let food = s.first { $0.categoryID == "lebensmittel" }
        XCTAssertEqual(food?.to, .chf(480), "Schnitt 471.67 → aufgerundet auf 10")
        XCTAssertTrue(food?.isRaise ?? false)
        let clothes = s.first { $0.categoryID == "kleidung" }
        XCTAssertEqual(clothes?.to, .chf(50), "Schnitt 36.67 + 10 % → 50")
        XCTAssertNil(s.first { $0.categoryID == "wohnen" })
    }

    func testSporadicOrUnusedCategoriesAreNotCutToZero() {
        let budgets: [String: Money] = ["ferien": .chf(100), "autowartung": .chf(100), "ausgang": .chf(300)]
        let history: [[String: Money]] = [[:], [:], [:]]
        XCTAssertTrue(BudgetAdvisor.suggestions(budgets: budgets, history: history, locked: []).isEmpty,
                      "Ferien und Reparaturen kommen unregelmässig; ohne Ausgaben keine Kürzung auf null")
    }
}
