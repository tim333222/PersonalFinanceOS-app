import XCTest
@testable import FinanceCore

// Anforderung 2.3 (2.1.2027): Monats- und Jahresabschluss übersichtlicher; „Schwamm drüber“, heilen, entscheiden, wie viel
// vom Überschuss ins neue Jahr mitgeht; Überschuss planen (Säule 3a, Depot …) mit möglichem Effekt.

final class ClosingPlannerTests: XCTestCase {
    private func pot(_ id: String, _ rest: Decimal) -> ClosingPlanner.Pot { .init(id: id, rest: .chf(rest)) }

    func testDeficitsAreOffsetWithRestsLargestFirst() {
        let deficits = [pot("lebensmittel", -192.51), pot("ferien", -401.23), pot("benzin", -20)]
        let rests = [pot("ausgang", 6.24), pot("oev", 10), pot("arzt", 500)]
        let t = ClosingPlanner.offset(deficits: deficits, rests: rests)
        // Ferien (grösstes Defizit) aus Arzt (grösster Rest), dann Lebensmittel aus dem Rest von Arzt (98.77) + ÖV + Ausgang
        XCTAssertEqual(t.first, .init(from: "arzt", to: "ferien", amount: .chf(Decimal(string: "401.23")!)))
        let toFood = t.filter { $0.to == "lebensmittel" }
        XCTAssertEqual(Money.sum(toFood.map(\.amount)), .chf(Decimal(string: "115.01")!), "98.77 + 10 + 6.24 – mehr Rest gibt es nicht")
        XCTAssertTrue(t.filter { $0.to == "benzin" }.isEmpty, "alle Reste aufgebraucht")
        XCTAssertEqual(ClosingPlanner.uncovered(deficits: deficits, after: t), .chf(Decimal(string: "97.50")!), "77.50 Lebensmittel + 20 Benzin")
        // Nie mehr verteilen, als übrig ist
        XCTAssertEqual(Money.sum(t.map(\.amount)), .chf(Decimal(string: "516.24")!))
    }

    func testOffsetWithoutRestsChangesNothing() {
        XCTAssertTrue(ClosingPlanner.offset(deficits: [pot("a", -50)], rests: []).isEmpty)
        XCTAssertTrue(ClosingPlanner.offset(deficits: [], rests: [pot("b", 50)]).isEmpty)
    }

    func testYearReview() {
        func month(_ m: Int, income: Decimal, expenses: Decimal, gift: Decimal = 0, p3a: Decimal = 0) -> MonthSummary {
            MonthSummary(month: YearMonth(2026, m), incomeCash: .chf(income), expensesCash: .chf(expenses), incomeEconomic: .chf(income),
                         extraordinaryIncomeEconomic: .chf(gift), expensesEconomic: .chf(expenses), fixedExpensesEconomic: .chf(expenses / 2),
                         variableExpensesEconomic: .chf(expenses / 2), expensesByCategory: ["lebensmittel": .chf(expenses / 2), "wohnen": .chf(expenses / 2)],
                         pillar3aContributions: .chf(p3a), investmentNetContributions: .zero(), loansGrantedNet: .zero(),
                         pendingReviewCount: 0, pendingReviewAmount: .zero(), unconvertible: [])
        }
        let empty = MonthSummary(month: YearMonth(2026, 1), incomeCash: .zero(), expensesCash: .zero(), incomeEconomic: .zero(),
                                 expensesEconomic: .zero(), fixedExpensesEconomic: .zero(), variableExpensesEconomic: .zero(), expensesByCategory: [:],
                                 pillar3aContributions: .zero(), investmentNetContributions: .zero(), loansGrantedNet: .zero(),
                                 pendingReviewCount: 0, pendingReviewAmount: .zero(), unconvertible: [])
        let r = ClosingPlanner.review(year: 2026, summaries: [empty, month(11, income: 4_800, expenses: 3_000, p3a: 600),
                                                              month(12, income: 5_300, expenses: 4_100, gift: 500),
                                                              month(12, income: 1, expenses: 0).withYear(2025)])
        XCTAssertEqual(r.months, 2, "leere Monate und andere Jahre zählen nicht")
        XCTAssertEqual(r.income, .chf(10_100))
        XCTAssertEqual(r.expenses, .chf(7_100))
        XCTAssertEqual(r.savings, .chf(3_000))
        XCTAssertEqual(r.extraordinaryIncome, .chf(500))
        XCTAssertEqual(r.pillar3a, .chf(600))
        XCTAssertEqual(r.averageMonthlyExpenses, .chf(3_550))
        XCTAssertEqual(r.bestMonth?.month, YearMonth(2026, 11))
        XCTAssertEqual(r.worstMonth?.month, YearMonth(2026, 12))
        XCTAssertEqual(r.expensesByCategory["lebensmittel"], .chf(3_550))
    }

    func testStartBudgetFirstClearsDeficitsThenByWeight() {
        let d = [pot("ferien", -120), pot("benzin", -30)]
        let w: [(id: String, weight: Money)] = [("lebensmittel", .chf(600)), ("ausgang", .chf(200))]
        let r = ClosingPlanner.distributeStart(amount: .chf(550), deficits: d, weights: w)
        XCTAssertEqual(r.map(\.id), ["ferien", "benzin", "lebensmittel", "ausgang"])
        XCTAssertEqual(r.map(\.amount), [.chf(120), .chf(30), .chf(300), .chf(100)], "400 im Verhältnis 3:1")
        XCTAssertEqual(Money.sum(r.map(\.amount)), .chf(550))
        // Reicht es nicht für alle Defizite: grösstes zuerst
        XCTAssertEqual(ClosingPlanner.distributeStart(amount: .chf(100), deficits: d, weights: w).map(\.amount), [.chf(100)])
        XCTAssertTrue(ClosingPlanner.distributeStart(amount: .zero(), deficits: d, weights: w).isEmpty)
    }
}

final class SurplusPlannerTests: XCTestCase {
    private func d(_ s: String) -> Decimal { Decimal(string: s)! }

    func testGrowthCompoundsYearly() {
        XCTAssertEqual(SurplusPlanner.growth(10_000, annualReturnPercent: 5, years: 2), [10_000, 10_500, 11_025])
        XCTAssertEqual(SurplusPlanner.growth(1_000, annualReturnPercent: 0, years: 3), [1_000, 1_000, 1_000, 1_000])
        XCTAssertEqual(SurplusPlanner.growth(1_000, annualReturnPercent: -10, years: 1), [1_000, 900])
    }

    func testPlanEffectWithTaxSavingAndRoomLimit() {
        var plan = SurplusPlanner.Plan(year: 2027, horizonYears: 10)
        plan.amounts = [.pillar3a: 8_000, .depot: 5_000, .savings: 2_000, .startBudget: 1_000]
        plan.returns = [.pillar3a: 2, .depot: 5, .savings: 0]
        var asked: Decimal = 0
        let r = SurplusPlanner.evaluate(plan, pillar3aRoom: 7_373) { amount in asked = amount; return amount * d("0.2") }
        XCTAssertEqual(asked, 7_373, "Steuerersparnis nur bis zum Höchstbetrag")
        XCTAssertEqual(r.taxSaving3a, d("1474.6"))
        XCTAssertEqual(r.pillar3aRoomAfter, -627, "über dem Höchstbetrag")
        XCTAssertEqual(r.invested, 15_000, "Startguthaben wird ausgegeben, nicht angelegt")
        let depot = r.lines.first { $0.vehicle == .depot }
        XCTAssertEqual(depot?.values.count, 11)
        XCTAssertEqual(depot?.values[1], 5_250)
        XCTAssertEqual(r.lines.first { $0.vehicle == .savings }?.final, 2_000)
        XCTAssertEqual(r.value(afterYears: 0), 15_000)
        XCTAssertGreaterThan(r.totalEffect, r.taxSaving3a)
    }

    func testZeroReturnsShowOnlyTaxEffect() {
        var plan = SurplusPlanner.Plan(year: 2027)
        plan.amounts = [.pillar3a: 3_000]
        let r = SurplusPlanner.evaluate(plan, pillar3aRoom: 7_373) { _ in 600 }
        XCTAssertEqual(r.finalValue, 3_000, "Rendite 0 % (Annahme des Benutzers fehlt)")
        XCTAssertEqual(r.totalEffect, 600)
    }

    func testPlanIsStoredTolerantly() throws {
        var plan = SurplusPlanner.Plan(year: 2027)
        plan.amounts = [.depot: 4_000]
        plan.returns = [.depot: 4]
        let back = try JSONDecoder().decode(SurplusPlanner.Plan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(back, plan)
        let old = try JSONDecoder().decode(SurplusPlanner.Plan.self, from: Data(#"{"year":2027,"amounts":{"depot":100,"krypto":5}}"#.utf8))
        XCTAssertEqual(old.amount(.depot), 100, "unbekannte Anlageformen werden ignoriert")
        XCTAssertEqual(old.horizonYears, 10)
    }

    func testEmergencyReserve() {
        XCTAssertEqual(SurplusPlanner.emergencyReserve(monthlyExpenses: .chf(3_550)), .chf(10_650))
    }
}

private extension MonthSummary {
    func withYear(_ y: Int) -> MonthSummary {
        MonthSummary(month: YearMonth(y, month.month), incomeCash: incomeCash, expensesCash: expensesCash, incomeEconomic: incomeEconomic,
                     extraordinaryIncomeEconomic: extraordinaryIncomeEconomic, expensesEconomic: expensesEconomic,
                     fixedExpensesEconomic: fixedExpensesEconomic, variableExpensesEconomic: variableExpensesEconomic,
                     expensesByCategory: expensesByCategory, pillar3aContributions: pillar3aContributions,
                     investmentNetContributions: investmentNetContributions, loansGrantedNet: loansGrantedNet,
                     pendingReviewCount: pendingReviewCount, pendingReviewAmount: pendingReviewAmount, unconvertible: unconvertible)
    }
}
