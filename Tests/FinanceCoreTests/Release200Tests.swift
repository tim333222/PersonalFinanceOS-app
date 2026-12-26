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

    func testExtendKeepsEarlierMonths() {
        let odd = BudgetSpecial(name: "Kurs", categoryID: "bildung", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 3))
        let longer = odd.extended()
        XCTAssertEqual(longer.to, ym(2027, 4))
        XCTAssertEqual(longer.total, .chf(1333))
        for m in [ym(2027, 1), ym(2027, 2), ym(2027, 3)] { XCTAssertEqual(longer.share(in: m), odd.share(in: m), "\(m) unverändert") }
        XCTAssertEqual(longer.share(in: ym(2027, 4)), .chf(333))
        let single = BudgetSpecial(name: "Geschenk", categoryID: "ferien", total: .chf(Decimal(string: "120.50")!), from: ym(2027, 5), to: ym(2027, 5))
        XCTAssertEqual(single.extended().share(in: ym(2027, 5)), single.share(in: ym(2027, 5)))
        XCTAssertEqual(single.extended(by: 2).total, .chf(Decimal(string: "360.50")!))
    }

    func testLeftoversSharedWithoutDoubleCounting() {
        let ski = BudgetSpecial(name: "Ski", categoryID: "ferien", total: .chf(400), from: ym(2027, 1), to: ym(2027, 2))
        let london = BudgetSpecial(name: "London", categoryID: "ferien", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 4))
        // Februar: zugeteilt Ski 400, London 500; im Topf 700 → Ski (endet früher) 400, London 300
        let feb = BudgetSpecial.leftovers(rest: .chf(700), specials: [london, ski], through: ym(2027, 2))
        XCTAssertEqual(feb[ski.id], .chf(400))
        XCTAssertEqual(feb[london.id], .chf(300))
        // Mehr im Topf als zugeteilt: der Rest gehört zum normalen Budget
        let more = BudgetSpecial.leftovers(rest: .chf(1200), specials: [london, ski], through: ym(2027, 2))
        XCTAssertEqual(more[ski.id], .chf(400))
        XCTAssertEqual(more[london.id], .chf(500))
        let over = BudgetSpecial.leftovers(rest: .chf(-50), specials: [london], through: ym(2027, 2))
        XCTAssertEqual(over[london.id], .chf(0), "überzogener Topf: nichts übrig")
    }
}

/// 2.0: „Schnell budgetieren“ und Jahresplan.
final class BudgetQuickFillAndYearPlanTests: XCTestCase {
    func ym(_ y: Int, _ m: Int) -> YearMonth { YearMonth(y, m) }

    func testQuickFillRoundsUpAndKeepsRealisticMinimum() {
        let spent: [[String: Money]] = [["restaurants": .chf(Decimal(string: "120.30")!), "lebensmittel": .chf(80)],
                                         ["restaurants": .chf(60)], ["restaurants": .chf(90), "lebensmittel": .chf(420)]]
        let last = BudgetQuickFill.values(.lastSpent, ids: ["restaurants", "lebensmittel"], previousBudget: [:], spent: spent)
        XCTAssertEqual(last["restaurants"], .chf(121), "auf ganze Franken aufgerundet")
        XCTAssertEqual(last["lebensmittel"], .chf(250), "nie unter die realistische Untergrenze")
        let avg = BudgetQuickFill.values(.averageSpent, ids: ["restaurants", "lebensmittel"], previousBudget: [:], spent: spent)
        XCTAssertEqual(avg["restaurants"], .chf(91), "(120.30 + 60 + 90) / 3 = 90.10 → 91")
        XCTAssertEqual(avg["lebensmittel"], .chf(250), "(80 + 0 + 420) / 3 = 166.67 → Untergrenze 250")
        let prev = BudgetQuickFill.values(.lastBudget, ids: ["restaurants", "ferien"], previousBudget: ["restaurants": .chf(150)], spent: spent)
        XCTAssertEqual(prev, ["restaurants": .chf(150)], "ohne Vormonatsbudget bleibt die Kategorie, wie sie ist")
        XCTAssertTrue(BudgetQuickFill.values(.lastSpent, ids: ["restaurants"], previousBudget: [:], spent: []).isEmpty)
    }

    func testYearPlanShowsPeriodsSpecialsAndIncome() {
        let lines = [BudgetLine(categoryID: "ferien", monthlyAmount: .chf(100), validFrom: ym(2026, 1), sortOrder: 2),
                     BudgetLine(categoryID: "ferien", monthlyAmount: .chf(0), validFrom: ym(2027, 1), validTo: ym(2027, 4), sortOrder: 2, kind: .period),
                     BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(400), validFrom: ym(2026, 1), sortOrder: 1)]
        let specials = [BudgetSpecial(name: "London", categoryID: "ferien", total: .chf(1000), from: ym(2027, 1), to: ym(2027, 4)),
                        BudgetSpecial(name: "Auto", categoryID: "autowartung", total: .chf(800), from: ym(2027, 1), to: ym(2027, 4))]
        let months = (0..<6).map { ym(2027, 1).adding($0) }
        let plan = BudgetYearPlan.build(months: months, lines: lines, specials: specials) { $0 <= ym(2027, 4) ? .chf(3300) : .chf(5000) }
        XCTAssertEqual(plan.categoryIDs, ["lebensmittel", "ferien", "autowartung"])
        XCTAssertEqual(plan.cell("ferien", ym(2027, 2)), BudgetYearPlan.Cell(budget: .chf(0), special: .chf(250), isPeriod: true))
        XCTAssertEqual(plan.cell("ferien", ym(2027, 5))?.total, .chf(100), "nach dem Plan wieder das normale Budget")
        XCTAssertEqual(plan.cell("autowartung", ym(2027, 1))?.total, .chf(200))
        XCTAssertNil(plan.cell("autowartung", ym(2027, 5)), "Sonderbudget ausgelaufen")
        XCTAssertEqual(plan.total(ym(2027, 1)), .chf(850))
        XCTAssertEqual(plan.income[ym(2027, 4)], .chf(3300))
        XCTAssertEqual(plan.income[ym(2027, 5)], .chf(5000))
    }
}

/// 2.0: bestehende Pläne aus 0.56–0.58 (Beispiel des Auftraggebers: Januar–April, London 1'000 usw.) werden ohne Datenverlust
/// umgestellt – Budget im Plan-Monat bleibt gleich hoch, nur jetzt als „laufend + Sonderbudget“.
final class BudgetTwoMigrationTests: XCTestCase {
    func ym(_ y: Int, _ m: Int) -> YearMonth { YearMonth(y, m) }

    func testOldPlanBecomesPeriodLinesPlusSpecials() {
        let plan = SpecialBudgetPlan(from: ym(2027, 1), to: ym(2027, 4),
                                     specials: [SpecialBudget(name: "Auto", amount: .chf(800), categoryID: "autowartung"),
                                                SpecialBudget(name: "Ski", amount: .chf(400), categoryID: "ferien"),
                                                SpecialBudget(name: "London", amount: .chf(1000), categoryID: "ferien")],
                                     leftover: .release, enabledAccumulate: ["ferien"])
        let regular = BudgetLine(categoryID: "ferien", monthlyAmount: .chf(100), validFrom: ym(2026, 1))
        // 0.58: Ferien im Plan = 0 laufend + (400 + 1000) / 4 = 350; Auto = 20 laufend + 200
        let ferienPlan = BudgetLine(categoryID: "ferien", monthlyAmount: .chf(350), validFrom: ym(2027, 1), validTo: ym(2027, 4))
        let autoPlan = BudgetLine(categoryID: "autowartung", monthlyAmount: .chf(220), validFrom: ym(2027, 1), validTo: ym(2027, 4))
        let lebensmittelPlan = BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(250), validFrom: ym(2027, 1), validTo: ym(2027, 4))
        let r = BudgetTwoMigration.migrate(plans: [plan], lines: [regular, ferienPlan, autoPlan, lebensmittelPlan])
        let lines = BudgetLineEditor.applying(BudgetLineEditor.Edit(), to: [regular, ferienPlan, autoPlan, lebensmittelPlan])
            .map { l in r.changedLines.first { $0.id == l.id } ?? l }
        XCTAssertEqual(BudgetLineEditor.amount("ferien", in: ym(2027, 2), lines: lines), .chf(0))
        XCTAssertEqual(BudgetLineEditor.amount("autowartung", in: ym(2027, 2), lines: lines), .chf(20))
        XCTAssertEqual(BudgetLineEditor.amount("lebensmittel", in: ym(2027, 2), lines: lines), .chf(250))
        XCTAssertTrue(r.changedLines.allSatisfy(\.isPeriod))
        XCTAssertEqual(r.specials.count, 3)
        XCTAssertTrue(r.specials.allSatisfy { $0.planID == plan.id && $0.leftover == .release && $0.from == ym(2027, 1) && $0.to == ym(2027, 4) })
        // Gesamtbudget im Plan-Monat unverändert: laufend + Sonderbudget-Anteile
        let shares = BudgetSpecial.shares(r.specials, in: ym(2027, 2))
        XCTAssertEqual(shares["ferien"], .chf(350))
        XCTAssertEqual(shares["autowartung"], .chf(200))
        XCTAssertEqual(r.plans.first?.migrated, true)
        XCTAssertEqual(r.plans.first?.specialIDs.count, 3)
        XCTAssertEqual(r.plans.first?.enabledAccumulate, [])
        XCTAssertEqual(r.accumulateResets.map(\.id), ["ferien"])
        XCTAssertEqual(BudgetLineEditor.amount("ferien", in: ym(2027, 5), lines: lines), .chf(100), "nach dem Plan wieder normal")
        // Zweimal ausführen ändert nichts mehr
        let again = BudgetTwoMigration.migrate(plans: r.plans, lines: lines)
        XCTAssertTrue(again.changedLines.isEmpty && again.specials.isEmpty)
    }
}

/// 2.0: Sonderbudget im Gespräch auch ohne Startmonat („bis April“ = ab jetzt bis April).
final class SpecialUntilMonthParserTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let dec = YearMonth(2026, 12)

    func testSpecialUntilMonthStartsNow() {
        let i = BudgetIntentParser.parse("Sonderbudget für London 1000 bis April (Ferien)", categories: cats, today: dec)
        XCTAssertEqual(i.periodFrom, dec)
        XCTAssertEqual(i.periodTo, YearMonth(2027, 4))
        XCTAssertEqual(i.specials.count, 1)
        XCTAssertEqual(i.specials.first?.amount, .chf(1000))
        XCTAssertEqual(i.specials.first?.categoryID, "ferien")
        XCTAssertNil(i.deadline, "kein Sparziel mit Termin")
        XCTAssertNil(i.targetAmount)
    }

    func testSavingGoalWithDeadlineUnchanged() {
        let i = BudgetIntentParser.parse("Bis April 2'000 für London sparen", categories: cats, today: dec)
        XCTAssertNil(i.periodFrom, "ohne „Sonderbudget“ bleibt es ein Sparziel")
        XCTAssertEqual(i.targetAmount, .chf(2000))
        XCTAssertEqual(i.deadline, YearMonth(2027, 4))
    }
}
