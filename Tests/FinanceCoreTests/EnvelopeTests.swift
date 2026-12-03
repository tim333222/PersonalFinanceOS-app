import XCTest
@testable import FinanceCore

final class EnvelopeTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let sep = YearMonth(2026, 9), oct = YearMonth(2026, 10), nov = YearMonth(2026, 11)
    var lines: [BudgetLine] { [BudgetLine(categoryID: "ausgang", monthlyAmount: .chf(200), validFrom: YearMonth(2026, 1)),
                               BudgetLine(categoryID: "ferien", monthlyAmount: .chf(150), validFrom: YearMonth(2026, 1)),
                               BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(500), validFrom: YearMonth(2026, 1))] }
    func spending(_ m: YearMonth) -> [String: Money] {
        switch m.month {
        case 9: return ["ausgang": .chf(280), "lebensmittel": .chf(450)]      // Ausgang 80 überzogen
        case 10: return ["ausgang": .chf(150), "ferien": .chf(0), "lebensmittel": .chf(480)]
        default: return [:]
        }
    }
    func run(_ target: YearMonth, _ lines: [BudgetLine]? = nil, _ alloc: [BudgetAllocation] = []) -> EnvelopeMonth {
        EnvelopeEngine.compute(target: target, start: sep, budgetLines: lines ?? self.lines, categories: cats, allocations: alloc,
                               accumulate: ["ferien"], spending: spending)
    }

    func testDeficitCarriesIntoNextMonth() {
        let o = run(oct)
        XCTAssertEqual(o.line("ausgang")?.carryIn, .chf(-80), "September 80 überzogen")
        XCTAssertEqual(o.line("ausgang")?.available, .chf(120))
        XCTAssertEqual(o.line("ausgang")?.rest, .chf(-30), "150 ausgegeben bei 120 verfügbar")
        XCTAssertEqual(run(nov).line("ausgang")?.carryIn, .chf(-30), "Defizit zieht weiter, bis es geheilt ist")
    }

    func testSurplusOnlyAccumulatesWhereWanted() {
        XCTAssertEqual(run(nov).line("ferien")?.carryIn, .chf(300), "Ferien: 2 × 150 angespart")
        XCTAssertEqual(run(nov).line("ferien")?.available, .chf(450))
        XCTAssertEqual(run(oct).line("lebensmittel")?.carryIn, .zero(), "Lebensmittel-Rest verfällt")
    }

    func testHealWithGiftAndCategoryTransfer() {
        let gift = UUID()
        let alloc = [BudgetAllocation(month: oct, categoryID: "ausgang", amount: .chf(50), source: .extraordinaryIncome(gift)),
                     BudgetAllocation(month: oct, categoryID: "ausgang", amount: .chf(20), source: .category("lebensmittel"))]
        let o = run(oct, nil, alloc)
        XCTAssertEqual(o.line("ausgang")?.rest, .chf(40), "−30 + 50 + 20 = geheilt")
        XCTAssertEqual(o.line("lebensmittel")?.allocated, .chf(-20), "Umschichtung reduziert die Quelle")
        XCTAssertEqual(run(nov, nil, alloc).line("ausgang")?.carryIn, .zero(), "geheilt → kein Defizit mehr im November")
    }

    func testBudgetIncreaseContinuesTheRule() {
        var l = lines
        l[0].validTo = YearMonth(2026, 9)
        l.append(BudgetLine(categoryID: "ausgang", monthlyAmount: .chf(300), validFrom: oct))
        let o = run(oct, l)
        XCTAssertEqual(o.line("ausgang")?.budget, .chf(300))
        XCTAssertEqual(o.line("ausgang")?.carryIn, .chf(-80), "Defizit aus September bleibt")
        XCTAssertEqual(o.line("ausgang")?.rest, .chf(70), "300 − 80 − 150")
    }

    func testAccumulateChangeIsNeverRetroactive() {
        var settings = AppSettings()
        // Ab 0.33 werden Reste standardmässig übertragen; hier geht es um das spätere Einschalten einer einzelnen Kategorie
        settings.envelopeCarryAll = false
        settings.envelopeAccumulate = []
        settings.envelopeAccumulateFrom = ["lebensmittel": oct]
        let n = EnvelopeEngine.compute(target: nov, start: sep, budgetLines: lines, categories: cats, allocations: [],
                                       accumulates: { settings.accumulates($0, in: $1) }, spending: spending)
        XCTAssertEqual(n.line("lebensmittel")?.carryIn, .chf(20), "nur der Oktober-Rest (500 − 480), nicht der September-Rest")
    }

    func testOneTimeSurplusCarry() {
        let alloc = [BudgetAllocation(month: nov, categoryID: "lebensmittel", amount: .chf(20), source: .surplus(oct))]
        XCTAssertEqual(run(nov, nil, alloc).line("lebensmittel")?.available, .chf(520))
    }

    func testRemainingOfGift() {
        let gift = Transaction(accountID: UUID(), bookingDate: LocalDate(iso: "2026-10-10")!, amount: .chf(200), counterparty: "Grosi", purpose: "Geschenk")
        let alloc = [BudgetAllocation(month: oct, categoryID: "ausgang", amount: .chf(50), source: .extraordinaryIncome(gift.id))]
        XCTAssertEqual(EnvelopeEngine.remaining(of: gift, allocations: alloc), .chf(150))
    }
}
