import XCTest
@testable import FinanceCore

/// Version 0.55 – Beispiel des Auftraggebers (26.12.2026): „Ich werde Januar bis Mai 3300 CHF Einnahmen haben. Ich will davon nur
/// 1300 CHF ausgeben (inkl. Miete und Krankenkasse etc). Dann Sonderbudget in diesen 4 Monaten: fürs Auto CHF 800, für Skifahren
/// (also Ferien) CHF 400, für Tunesien-Ferien CHF 1000, für London CHF 1000 (Ferien). Den Rest … je 1200 CHF pro Monat will ich sparen.“
/// Vorher: „Ziel CHF 3'300“, „Ferien 400 pro Monat“, falsche Monatszahl. Jetzt: Zeitraum-Plan mit Kontrolle der Angaben.
final class PeriodPlanTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)
    static let sentence = "ich werde Januar bis Mai 3300CHF einnahmen haben. Ich will davon nur 1300CHF ausgeben (inkl. Miete und Krankenkasse etc). Dann Sonderbudget in diesen 4 Monaten: fürs Auto CHF800, für Skifahre (also Ferien) CHF 400, Für Tunesien-Ferien CHF 1000, für London CHF 1000 (ferien). Den rest des Geldes der übrig bleibt (in diesen4 monaten je 1200chf pro monat will ich sparen)!"

    func testUserSentenceIsUnderstood() {
        let i = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        XCTAssertEqual(i.periodFrom, YearMonth(2027, 1))
        XCTAssertEqual(i.periodTo, YearMonth(2027, 5))
        XCTAssertEqual(i.statedMonths, 4)
        XCTAssertEqual(i.incomeNew, .chf(3300), "Einnahmen, kein Sparziel")
        XCTAssertEqual(i.incomeFrom, YearMonth(2027, 1))
        XCTAssertNil(i.targetAmount)
        XCTAssertNil(i.deadline)
        XCTAssertEqual(i.spendingCap, .chf(1300))
        XCTAssertEqual(i.monthlyAmount, .chf(1200))
        XCTAssertTrue(i.categoryAmounts.isEmpty, "Sonderbudgets sind keine Monatsbeträge je Kategorie")
        XCTAssertEqual(i.specials.map(\.amount), [.chf(800), .chf(400), .chf(1000), .chf(1000)])
        XCTAssertEqual(i.specials.map(\.categoryID), ["autowartung", "ferien", "ferien", "ferien"])
        XCTAssertEqual(i.specials.map(\.name), ["Auto", "Skifahre", "Tunesien-ferien", "London"])
        XCTAssertNil(i.goalName)
    }

    func planInput(_ intent: BudgetIntent, to: YearMonth? = nil) -> PeriodPlanner.Input {
        PeriodPlanner.Input(from: intent.periodFrom!, to: to ?? intent.periodTo!, income: intent.incomeNew!, spendingCap: intent.spendingCap,
                            specials: intent.specials, statedSavings: intent.monthlyAmount, statedMonths: intent.statedMonths,
                            budgets: ["wohnen": .chf(700), "krankenkasse": .chf(300), "lebensmittel": .chf(400), "ausgang": .chf(200), "kleidung": .chf(100)],
                            locked: ["wohnen", "krankenkasse"], reserved: .zero())
    }

    func testPlanChecksTheNumbers() {
        let i = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        let r = PeriodPlanner.plan(planInput(i))
        XCTAssertEqual(r.months, 5)
        XCTAssertEqual(r.regularBefore, .chf(1700))
        XCTAssertEqual(r.regularAfter, .chf(1300), "aufs Limit gebracht")
        XCTAssertEqual(r.fixedTotal, .chf(1000))
        XCTAssertEqual(r.specialsTotal, .chf(3200))
        XCTAssertEqual(r.specialsByCategory, ["autowartung": .chf(160), "ferien": .chf(480)])
        XCTAssertEqual(r.savingsPerMonth, .chf(1360), "3'300 − 1'300 − 640")
        XCTAssertEqual(r.monthsMatchingStatedSavings, 4, "die genannten 1'200 passen zu 4 Monaten")
        XCTAssertTrue(r.notes.contains { $0.contains("5 Monate") }, "\(r.notes)")
        XCTAssertEqual(r.periodBudgets["ferien"], .chf(480))
        XCTAssertEqual(r.periodBudgets["wohnen"], .chf(700), "Fixkosten bleiben")
        XCTAssertTrue(r.feasible)
        // Mit 4 Monaten geht die Rechnung genau auf
        let four = PeriodPlanner.plan(planInput(i, to: YearMonth(2027, 4)))
        XCTAssertEqual(four.savingsPerMonth, .chf(1200))
        XCTAssertNil(four.monthsMatchingStatedSavings)
    }

    func testFixedCostsAboveCapAreReported() {
        var input = planInput(BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec))
        input.spendingCap = .chf(900)
        let r = PeriodPlanner.plan(input)
        XCTAssertFalse(r.feasible)
        XCTAssertTrue(r.notes.contains { $0.contains("nicht verhandelbaren") })
    }

    func testFollowUpChangesSpecialAndPeriod() {
        let i = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        let f = BudgetIntentParser.parse("Sonderbudget: London 800", categories: cats, today: dec)
        XCTAssertEqual(f.specials.first?.name, "London")
        let u = i.updated(with: f)
        XCTAssertEqual(u.specials.first { $0.name == "London" }?.amount, .chf(800))
        XCTAssertEqual(u.specials.count, 4)
        let p = i.updated(with: BudgetIntentParser.parse("Januar bis April", categories: cats, today: dec))
        XCTAssertEqual(p.periodTo, YearMonth(2027, 4))
    }

    func testIncomeOverrideInReport() {
        var s = AppSettings()
        s.incomePeriods = [IncomePeriod(from: YearMonth(2027, 1), to: YearMonth(2027, 5), monthlyAmount: .chf(3300))]
        XCTAssertEqual(s.incomeOverride(for: YearMonth(2027, 3)), .chf(3300))
        XCTAssertNil(s.incomeOverride(for: YearMonth(2027, 6)))
    }

    func testPinsInPeriodLowerFixedCosts() {
        let i = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        let f = BudgetIntentParser.parse("Sonderbudget: Wohnung 500", categories: cats, today: dec)
        XCTAssertEqual(f.categoryAmounts, ["wohnen": .chf(500)], "Kategoriename → Vorgabe, kein Sonderbudget")
        XCTAssertTrue(f.specials.isEmpty)
        var input = planInput(i.updated(with: f))
        input.pins = i.updated(with: f).categoryAmounts
        let r = PeriodPlanner.plan(input)
        XCTAssertEqual(r.fixedTotal, .chf(800), "Wohnung 500 + Krankenkasse 300")
        XCTAssertEqual(r.regularAfter, .chf(1300))
        XCTAssertEqual(r.periodBudgets["wohnen"], .chf(500))
    }

    // Version 0.56 – Rückfrage „perfekt genau, und dann Ende April wenn Geld übrig in den Sonderbudgets wird das zurück ins allg.
    // gegeben“ machte aus dem Plan ein Sparziel mit Fantasiezahlen. Jetzt: nur die Regel für den Rest, sonst nichts.
    func testLeftoverFollowUpChangesNothingElse() {
        let msg = "perfekt genau, und dann ende april wenn geld übrig in den sonderbudgets wird das zurück ins allg. gegeben"
        let f = BudgetIntentParser.parse("Sonderbudget: " + msg, categories: cats, today: dec)
        XCTAssertEqual(f.specialLeftover, .release)
        XCTAssertNil(f.targetAmount)
        XCTAssertNil(f.monthlyAmount)
        XCTAssertNil(f.spendingCap)
        XCTAssertTrue(f.lockCategories.isEmpty && f.flexibleCategories.isEmpty, "\(f.lockCategories) \(f.flexibleCategories)")
        XCTAssertTrue(f.specials.isEmpty && f.categoryAmounts.isEmpty)
        let base = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        let u = base.updated(with: f)
        XCTAssertEqual(u.specials, base.specials)
        XCTAssertEqual(u.spendingCap, base.spendingCap)
        XCTAssertEqual(u.specialLeftover, .release)
        XCTAssertNil(BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec).specialLeftover, "„Rest sparen“ ist keine Regel für Sonderbudgets")
    }

    func testAcknowledgement() {
        XCTAssertTrue(BudgetIntentParser.isAcknowledgement("perfekt, danke!"))
        XCTAssertTrue(BudgetIntentParser.isAcknowledgement("passt so"))
        XCTAssertFalse(BudgetIntentParser.isAcknowledgement("perfekt aber Ausgang 200"))
    }

    func testSpecialPlanLifecycle() {
        let i = BudgetIntentParser.parse(Self.sentence, categories: cats, today: dec)
        let plan = SpecialBudgetPlan(from: YearMonth(2027, 1), to: YearMonth(2027, 4), specials: i.specials, leftover: .release)
        XCTAssertEqual(plan.totalsByCategory, ["autowartung": .chf(800), "ferien": .chf(2400)])
        XCTAssertEqual(SpecialBudgetPlan.active(in: YearMonth(2027, 2), [plan]).count, 1)
        XCTAssertEqual(SpecialBudgetPlan.ending(in: YearMonth(2027, 4), [plan]).count, 1)
        XCTAssertTrue(SpecialBudgetPlan.ending(in: YearMonth(2027, 3), [plan]).isEmpty)
        var done = plan
        done.resolved = true
        XCTAssertTrue(SpecialBudgetPlan.ending(in: YearMonth(2027, 4), [done]).isEmpty)
        // Speichern/Laden übersteht ein Update
        let data = try! JSONEncoder().encode([plan])
        XCTAssertEqual(try! JSONDecoder().decode([SpecialBudgetPlan].self, from: data), [plan])
    }
}
