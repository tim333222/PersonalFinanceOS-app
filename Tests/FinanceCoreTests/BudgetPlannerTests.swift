import XCTest
@testable import FinanceCore

final class BudgetPlannerTests: XCTestCase {

    func profile() -> SetupProfile {
        var p = SetupProfile()
        p.salaryPerPayment = .chf(Decimal(string: "4430.77")!)
        p.salaryPayments = 13
        p.sideIncomeGross = .chf(500)
        p.sideIncomeReservePercent = 30
        func set(_ cat: String, _ amount: Decimal, _ interval: CostInterval = .monthly) {
            if let i = p.fixedCosts.firstIndex(where: { $0.categoryID == cat }) {
                p.fixedCosts[i].amount = .chf(amount)
                p.fixedCosts[i].interval = interval
                p.fixedCosts[i].isActive = true
            }
        }
        set("wohnen", 1200)
        set("krankenkasse", 500)
        set("telekom", 70)
        set("parkplatz", 200)
        set("autoversicherung", 1680, .yearly)
        p.savingsAmount = .chf(1000)
        p.pillar3aMonthly = .chf(250)
        p.bufferPercent = 5
        return p
    }

    func testIncomeFromYourOriginalNumbers() {
        let p = profile()
        XCTAssertEqual(p.normalizedSalary, .chf(4800), "4'430.77 × 13 / 12 = 4'800")
        XCTAssertEqual(p.sideIncomeReserve, .chf(150), "30 % von 500")
        XCTAssertEqual(p.budgetableIncome, .chf(5150))
        XCTAssertEqual(p.fixedMonthlyTotal, .chf(2110), "1'200 + 500 + 70 + 200 + 1'680/12")
    }

    func testProposalBalancesExactly() {
        let proposal = BudgetPlanner.propose(profile(), month: YearMonth(2026, 11))
        XCTAssertTrue(proposal.warnings.isEmpty)
        // Einkommen = Budget (Fix + 3a + variabel) + freies Sparen + Puffer – auf den Rappen
        XCTAssertEqual(proposal.totalBudget + proposal.freeSaving + proposal.buffer, proposal.income)
        XCTAssertEqual(proposal.lines.first { $0.categoryID == "autoversicherung" }?.amount, .chf(140), "Jahresbetrag monatlich verteilt")
        XCTAssertEqual(proposal.lines.first { $0.categoryID == "saeule3a" }?.amount, .chf(250))
        XCTAssertTrue(proposal.lines.filter { $0.kind == .variable }.allSatisfy { $0.amount.minorUnits % 1000 == 0 }, "auf CHF 10 gerundet")
        XCTAssertEqual(proposal.plannedSavingsRate.map { $0.rounded(3) }, Decimal(string: "0.243"), "(1'000 + 250) / 5'150")
    }

    func testPrioritiesShiftMoney() {
        var p = profile()
        let normal = BudgetPlanner.propose(p, month: YearMonth(2026, 11)).lines.first { $0.categoryID == "ausgang" }!.amount
        p.priorities["ausgang"] = .important
        let important = BudgetPlanner.propose(p, month: YearMonth(2026, 11)).lines.first { $0.categoryID == "ausgang" }!.amount
        XCTAssertGreaterThan(important, normal)
    }

    func testWishBecomesMonthlySaving() {
        var p = profile()
        p.wishes = [Wish(name: "Ferien Japan", amount: .chf(3000), targetMonth: YearMonth(2027, 9), categoryID: "ferien")]
        let proposal = BudgetPlanner.propose(p, month: YearMonth(2026, 11))
        XCTAssertEqual(proposal.wishesTotal, .chf(300), "3'000 in 10 Monaten")
        XCTAssertEqual(proposal.totalBudget + proposal.freeSaving + proposal.buffer, proposal.income)
    }

    func testDeficitIsWarned() {
        var p = profile()
        p.savingsAmount = .chf(4000)
        let proposal = BudgetPlanner.propose(p, month: YearMonth(2026, 11))
        XCTAssertFalse(proposal.warnings.isEmpty)
        XCTAssertEqual(proposal.variableAvailable, .zero())
    }

    func testOldSettingsWithoutSetupProfileStillLoad() throws {
        let json = #"{"baseCurrency":"CHF","ownerName":"Tim"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertNil(s.setupProfile)
        XCTAssertEqual(s.ownerName, "Tim")
    }
}
