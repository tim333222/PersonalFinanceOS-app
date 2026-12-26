import XCTest
@testable import FinanceCore

/// Version 2.0 – Anforderung des Auftraggebers (26.12.2026): „Es muss besser alles angepasst werden können, die Budgets einfacher,
/// Sonderbudgets als Option, die auslaufen.“ Budgets lassen sich für einen Monat, ab einem Monat oder für einen Zeitraum ändern;
/// Sonderbudgets sind eine eigene Schicht, die zum normalen Budget dazukommt und am Ende sauber ausläuft.
final class BudgetLineEditorTests: XCTestCase {
    func ym(_ y: Int, _ m: Int) -> YearMonth { YearMonth(y, m) }
    lazy var base = BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(400), validFrom: ym(2026, 11))

    func apply(_ amount: Money?, _ scope: BudgetScope, to lines: [BudgetLine]) -> [BudgetLine] {
        BudgetLineEditor.applying(BudgetLineEditor.set(amount, categoryID: "lebensmittel", scope: scope, lines: lines, sortOrder: 5), to: lines)
    }
    func amount(_ lines: [BudgetLine], _ y: Int, _ m: Int) -> Money? { BudgetLineEditor.amount("lebensmittel", in: ym(y, m), lines: lines) }

    func testOnlyThisMonth() {
        let lines = apply(.chf(600), .month(ym(2027, 3)), to: [base])
        XCTAssertEqual(amount(lines, 2027, 2), .chf(400))
        XCTAssertEqual(amount(lines, 2027, 3), .chf(600))
        XCTAssertEqual(amount(lines, 2027, 4), .chf(400), "danach wieder wie vorher")
    }

    func testPeriodThenPermanentChange() {
        var lines = apply(.chf(300), .period(ym(2027, 1), ym(2027, 4)), to: [base])
        XCTAssertEqual(amount(lines, 2027, 2), .chf(300))
        XCTAssertEqual(amount(lines, 2027, 5), .chf(400))
        lines = apply(.chf(500), .from(ym(2027, 3)), to: lines)
        XCTAssertEqual(amount(lines, 2026, 12), .chf(400))
        XCTAssertEqual(amount(lines, 2027, 2), .chf(300), "Zeitraum vor der Änderung bleibt")
        XCTAssertEqual(amount(lines, 2027, 3), .chf(500), "ab März dauerhaft – auch im laufenden Zeitraum")
        XCTAssertEqual(amount(lines, 2027, 8), .chf(500))
    }

    func testPermanentChangeReplacesLaterPlainChanges() {
        let later = BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(450), validFrom: ym(2027, 6))
        let lines = apply(.chf(500), .from(ym(2027, 3)), to: [base, later])
        XCTAssertEqual(amount(lines, 2027, 2), .chf(400))
        XCTAssertEqual(amount(lines, 2027, 7), .chf(500))
        XCTAssertEqual(lines.filter { $0.categoryID == "lebensmittel" && $0.validTo == nil }.count, 1, "genau eine offene Zeile")
    }

    func testPermanentChangeKeepsFuturePeriod() {
        var lines = apply(.chf(250), .period(ym(2027, 7), ym(2027, 8)), to: [base])
        lines = apply(.chf(500), .from(ym(2027, 3)), to: lines)
        XCTAssertEqual(amount(lines, 2027, 7), .chf(250), "späterer Zeitraum (Sommer) bleibt")
        XCTAssertEqual(amount(lines, 2027, 9), .chf(500))
    }

    func testOverlappingPeriodIsTrimmed() {
        var lines = apply(.chf(300), .period(ym(2027, 1), ym(2027, 5)), to: [base])
        lines = apply(.chf(250), .period(ym(2027, 1), ym(2027, 4)), to: lines)
        XCTAssertEqual(amount(lines, 2027, 2), .chf(250))
        XCTAssertEqual(amount(lines, 2027, 5), .chf(300), "nur der bearbeitete Zeitraum ändert sich")
        lines = apply(.chf(200), .month(ym(2027, 2)), to: lines)
        XCTAssertEqual(amount(lines, 2027, 1), .chf(250))
        XCTAssertEqual(amount(lines, 2027, 2), .chf(200))
        XCTAssertEqual(amount(lines, 2027, 3), .chf(250), "Zeitraum wird geteilt")
    }

    func testRemoveBudget() {
        var lines = apply(nil, .from(ym(2027, 3)), to: [base])
        XCTAssertEqual(amount(lines, 2027, 2), .chf(400))
        XCTAssertNil(amount(lines, 2027, 3))
        lines = apply(nil, .month(ym(2027, 1)), to: [base])
        XCTAssertEqual(amount(lines, 2027, 1), .zero(), "in diesem Monat kein Budget")
        XCTAssertEqual(amount(lines, 2027, 2), .chf(400))
    }

    func testEditReportsOriginalsForUndo() {
        let edit = BudgetLineEditor.set(.chf(500), categoryID: "lebensmittel", scope: .from(ym(2027, 3)), lines: [base], sortOrder: 0)
        XCTAssertEqual(edit.originals, [base])
        XCTAssertEqual(edit.created.count, 1)
        let undone = BudgetLineEditor.applying(BudgetLineEditor.Edit(save: edit.originals, delete: edit.save.filter { edit.created.contains($0.id) }),
                                               to: BudgetLineEditor.applying(edit, to: [base]))
        XCTAssertEqual(amount(undone, 2027, 5), .chf(400))
    }

    func testOldLinesWithoutKindBehaveAsBefore() throws {
        let json = #"{"id":"6F9A1B2C-3D4E-5F60-7182-93A4B5C6D7E8","categoryID":"ferien","monthlyAmount":{"minorUnits":10000,"currency":"CHF"},"validFrom":"2026-11","sortOrder":3}"#
        let line = try JSONDecoder().decode(BudgetLine.self, from: Data(json.utf8))
        XCTAssertNil(line.kind)
        XCTAssertFalse(line.isPeriod)
        let newer = BudgetLine(categoryID: "ferien", monthlyAmount: .chf(150), validFrom: ym(2027, 2))
        XCTAssertEqual(BudgetEngine.activeLines([line, newer], in: ym(2027, 3)).first?.monthlyAmount, .chf(150))
    }
}

final class BudgetSpecialTests: XCTestCase {
    func ym(_ y: Int, _ m: Int) -> YearMonth { YearMonth(y, m) }

    func testSharesAddUpExactly() {
        let even = BudgetSpecial(name: "London", categoryID: "ferien", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 4))
        XCTAssertEqual((1...4).map { even.share(in: ym(2027, $0)) }, [.chf(250), .chf(250), .chf(250), .chf(250)])
        let odd = BudgetSpecial(name: "Tunesien", categoryID: "ferien", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 3))
        XCTAssertEqual((1...3).map { odd.share(in: ym(2027, $0)) }, [.chf(334), .chf(333), .chf(333)])
        let cents = BudgetSpecial(name: "x", categoryID: "sonstiges", total: .chf(Decimal(string: "100.50")!), from: ym(2027, 1), to: ym(2027, 2))
        XCTAssertEqual(cents.share(in: ym(2027, 1)), .chf(Decimal(string: "50.50")!))
        XCTAssertEqual(cents.share(in: ym(2027, 2)), .chf(50))
        XCTAssertEqual(odd.share(in: ym(2027, 4)), .zero())
    }

    func testEndEarlyKeepsPastShares() {
        let s = BudgetSpecial(name: "Tunesien", categoryID: "ferien", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 3))
        let ended = s.ended(at: ym(2027, 2))
        XCTAssertEqual(ended.total, .chf(667))
        XCTAssertEqual(ended.to, ym(2027, 2))
        XCTAssertEqual(ended.share(in: ym(2027, 1)), s.share(in: ym(2027, 1)))
        XCTAssertEqual(ended.share(in: ym(2027, 2)), s.share(in: ym(2027, 2)))
        XCTAssertEqual(ended.share(in: ym(2027, 3)), .zero())
    }

    func envelope(_ policy: SpecialLeftoverPolicy, aprilSpent: Decimal, month: YearMonth) -> EnvelopeLine? {
        let line = BudgetLine(categoryID: "ferien", monthlyAmount: .chf(100), validFrom: ym(2027, 1))
        let special = BudgetSpecial(name: "London", categoryID: "ferien", total: .chf(800), from: ym(2027, 1), to: ym(2027, 4), leftover: policy)
        return EnvelopeEngine.compute(target: month, start: ym(2027, 1), budgetLines: [line], categories: DefaultConfiguration.categories,
                                      allocations: [], accumulate: [], specials: [special]) { m in
            m == YearMonth(2027, 4) ? ["ferien": .chf(aprilSpent)] : [:]
        }.line("ferien")
    }

    func testMoneyStaysUntilTheEndAndLeftoverGoesBack() {
        // Januar: 100 + 200 Sonderbudget, nichts ausgegeben → bleibt
        XCTAssertEqual(envelope(.release, aprilSpent: 900, month: ym(2027, 1))?.available, .chf(300))
        XCTAssertEqual(envelope(.release, aprilSpent: 900, month: ym(2027, 3))?.available, .chf(900), "angespart bis März")
        let april = envelope(.release, aprilSpent: 900, month: ym(2027, 4))
        XCTAssertEqual(april?.available, .chf(1200))
        XCTAssertEqual(april?.rest, .chf(300))
        // Mai: Rest zurück ins allgemeine Budget → nur das normale Budget
        XCTAssertEqual(envelope(.release, aprilSpent: 900, month: ym(2027, 5))?.available, .chf(100))
        // Rest behalten → im Mai noch verfügbar
        XCTAssertEqual(envelope(.keep, aprilSpent: 900, month: ym(2027, 5))?.available, .chf(400))
        // Überzogen → Defizit läuft wie immer weiter
        XCTAssertEqual(envelope(.release, aprilSpent: 1300, month: ym(2027, 5))?.carryIn, .chf(-100))
    }

    func testSharesByCategoryAndEnding() {
        let a = BudgetSpecial(name: "Ski", categoryID: "ferien", total: .chf(400), from: ym(2027, 1), to: ym(2027, 4))
        let b = BudgetSpecial(name: "Auto", categoryID: "autowartung", total: .chf(800), from: ym(2027, 1), to: ym(2027, 4))
        let c = BudgetSpecial(name: "London", categoryID: "ferien", total: .chf(1000), from: ym(2027, 3), to: ym(2027, 4), resolved: true)
        XCTAssertEqual(BudgetSpecial.shares([a, b, c], in: ym(2027, 3)), ["ferien": .chf(600), "autowartung": .chf(200)])
        XCTAssertEqual(BudgetSpecial.ending(in: ym(2027, 4), [a, b, c]).map(\.name), ["Ski", "Auto"])
    }
}
