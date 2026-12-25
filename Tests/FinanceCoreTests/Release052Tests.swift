import XCTest
@testable import FinanceCore

/// Version 0.52 – Rückmeldung des Auftraggebers zur Monatskarte auf der Startseite (25.12.2026): „Dezember abgeschlossen“,
/// obwohl der Monat noch läuft, Differenzen ohne erkennbaren Grund, alle Konten als fehlend. Die Regeln sind jetzt testbar.
final class MonthProgressTests: XCTestCase {
    let dec25 = LocalDate(year: 2026, month: 12, day: 25)!
    let nov = YearMonth(2026, 11), dec = YearMonth(2026, 12)

    func testRunningMonthIsNeverClosedAndNeedsNoStatements() {
        let p = MonthProgress(month: dec, phase: .running, requiredAccounts: 5, missingAccounts: 5, openReview: 0, openGaps: 0, closed: true)
        XCTAssertFalse(p.closed, "ein laufender Monat kann nicht abgeschlossen sein")
        XCTAssertEqual(p.state(.documents), .later)
        XCTAssertEqual(p.state(.close), .later)
        XCTAssertNil(p.next, "nichts zu tun, solange der Monat läuft und alles geprüft ist")
        XCTAssertEqual(p.activeSteps, [.review, .reconcile])
        XCTAssertEqual(p.doneCount, 2)
    }

    func testRunningMonthShowsOpenReviewFirst() {
        let p = MonthProgress(month: dec, phase: .running, requiredAccounts: 3, missingAccounts: 3, openReview: 2, openGaps: 1, closed: false)
        XCTAssertEqual(p.next, .review)
        XCTAssertEqual(p.doneCount, 0)
    }

    func testDueMonthOrder() {
        var p = MonthProgress(month: nov, phase: .due, requiredAccounts: 3, missingAccounts: 1, openReview: 2, openGaps: 1, closed: false)
        XCTAssertEqual(p.next, .documents)
        p = MonthProgress(month: nov, phase: .due, requiredAccounts: 3, missingAccounts: 0, openReview: 2, openGaps: 1, closed: false)
        XCTAssertEqual(p.next, .review)
        p = MonthProgress(month: nov, phase: .due, requiredAccounts: 3, missingAccounts: 0, openReview: 0, openGaps: 1, closed: false)
        XCTAssertEqual(p.next, .reconcile)
        p = MonthProgress(month: nov, phase: .due, requiredAccounts: 3, missingAccounts: 0, openReview: 0, openGaps: 0, closed: false)
        XCTAssertEqual(p.next, .close)
        p = MonthProgress(month: nov, phase: .due, requiredAccounts: 3, missingAccounts: 0, openReview: 0, openGaps: 0, closed: true)
        XCTAssertNil(p.next)
        XCTAssertEqual(p.doneCount, 4)
    }

    func testTargetIsOldestUnclosedPastMonth() {
        let t = MonthProgress.target(today: dec25, trackingStart: YearMonth(2026, 10), closedMonths: [YearMonth(2026, 10)])
        XCTAssertEqual(t.month, nov)
        XCTAssertEqual(t.phase, .due)
    }

    func testLaterCloseDoesNotCloseEarlierMonth() {
        // Dezember abgeschlossen, November nicht → November bleibt fällig
        let t = MonthProgress.target(today: LocalDate(year: 2027, month: 1, day: 5)!, trackingStart: nov, closedMonths: [dec])
        XCTAssertEqual(t.month, nov)
        XCTAssertEqual(t.phase, .due)
    }

    func testCurrentMonthRunningUntil28th() {
        let t = MonthProgress.target(today: dec25, trackingStart: nov, closedMonths: [nov])
        XCTAssertEqual(t.month, dec)
        XCTAssertEqual(t.phase, .running)
        let late = MonthProgress.target(today: LocalDate(year: 2026, month: 12, day: 28)!, trackingStart: nov, closedMonths: [nov])
        XCTAssertEqual(late.phase, .due)
        XCTAssertEqual(late.month, dec)
    }

    func testNothingBeforeTrackingStart() {
        let t = MonthProgress.target(today: dec25, trackingStart: dec, closedMonths: [])
        XCTAssertEqual(t.month, dec)
        XCTAssertEqual(t.phase, .running, "vor dem Startmonat wird nichts abgeschlossen")
    }

    func testMigrationNeverClosesRunningMonth() {
        // Bisher: „letzter Abschluss = Dezember“ am 25. Dezember (zu früh) → nur bis November übernehmen
        XCTAssertEqual(MonthProgress.migratedClosedMonths(lastCheckIn: dec, trackingStart: nov, today: dec25), [nov])
        XCTAssertEqual(MonthProgress.migratedClosedMonths(lastCheckIn: nil, trackingStart: nov, today: dec25), [])
        XCTAssertEqual(MonthProgress.migratedClosedMonths(lastCheckIn: YearMonth(2026, 10), trackingStart: nil, today: dec25), [YearMonth(2026, 10)])
    }

    func testDepotAndPillar3aStatementsAreOptional() {
        XCTAssertTrue(MonthProgress.requiresStatement(Account(name: "ZKB Privatkonto", type: .checking)))
        XCTAssertTrue(MonthProgress.requiresStatement(Account(name: "Swisscard", type: .creditCard)))
        XCTAssertTrue(MonthProgress.requiresStatement(Account(name: "Sparkonto", type: .savings)))
        XCTAssertFalse(MonthProgress.requiresStatement(Account(name: "Saxo", type: .brokerage)))
        XCTAssertFalse(MonthProgress.requiresStatement(Account(name: "frankly", type: .pillar3a)))
        var quarterly = Account(name: "Saxo", type: .brokerage)
        quarterly.statementIntervalMonths = 3
        XCTAssertTrue(MonthProgress.requiresStatement(quarterly), "ausdrücklich gesetzter Rhythmus gilt")
    }
}

final class BalanceContinuity052Tests: XCTestCase {
    let account = Account(name: "ZKB Privatkonto", type: .checking)
    func d(_ s: String) -> LocalDate { LocalDate(iso: s)! }
    func snap(_ date: String, _ amount: Decimal, _ source: SnapshotSource = .statement) -> BalanceSnapshot {
        BalanceSnapshot(accountID: account.id, date: d(date), balance: .chf(amount), source: source)
    }
    func tx(_ date: String, _ amount: Decimal) -> Transaction {
        Transaction(accountID: account.id, bookingDate: d(date), amount: .chf(amount), counterparty: "X", purpose: "")
    }

    func testManualBalanceBetweenStatementsIsIgnored() {
        // Bei der Einrichtung am 15.11. von Hand erfasst – unklar, ob die Buchung vom 15.11. schon drin war
        let snaps = [snap("2026-10-31", 1000), snap("2026-11-15", 900, .manual), snap("2026-11-30", 700)]
        let gaps = BalanceContinuity.gaps(for: account, snapshots: snaps, transactions: [tx("2026-11-15", -100), tx("2026-11-20", -200)])
        XCTAssertEqual(gaps, [], "mit zwei Auszügen zählen nur die Auszüge")
    }

    func testManualBalanceStillUsedWithOnlyOneStatement() {
        let snaps = [snap("2026-10-31", 1000, .manual), snap("2026-11-30", 700)]
        let gaps = BalanceContinuity.gaps(for: account, snapshots: snaps, transactions: [tx("2026-11-20", -200)])
        XCTAssertEqual(gaps.first?.difference, .chf(-100))
    }

    func testAcceptedGapIsResolvedUntilAmountChanges() {
        let snaps = [snap("2026-10-31", 1000), snap("2026-11-30", 700)]
        let gaps = BalanceContinuity.gaps(for: account, snapshots: snaps, transactions: [tx("2026-11-20", -299.95)])
        XCTAssertEqual(gaps.count, 1)
        let accepted: Set<String> = [BalanceContinuity.key(gaps[0])]
        XCTAssertEqual(BalanceContinuity.unresolved(gaps, accepted: accepted), [])
        let changed = BalanceContinuity.gaps(for: account, snapshots: snaps, transactions: [tx("2026-11-20", -250)])
        XCTAssertEqual(BalanceContinuity.unresolved(changed, accepted: accepted).count, 1, "anderer Betrag → wieder offen")
    }
}

/// Version 0.53 – Rückmeldung zur Revolut-Abstimmung (Differenz CHF +203.60, Saldo nach Buchungen negativ):
/// ausstehende/stornierte Abschnitte im PDF sind keine Buchungen; die App nennt Buchungen, die die Differenz erklären.
final class RevolutPendingTests: XCTestCase {
    func testPendingAndRevertedSectionsAreSkipped() {
        let lines = [
            "Revolut Bank UAB", "CHF Kontoauszug",
            "Kontotransaktionen vom 1. November 2026 bis 28. November 2026",
            "Nov 2, 2026   Migros   Merchant   -12.75 CHF   87.25 CHF",
            "Nov 3, 2026   Denner   Merchant   -24.50 CHF   62.75 CHF",
            "Ausstehend vom 26. November 2026 bis 28. November 2026",
            "Nov 27, 2026   Zalando   Merchant   -203.60 CHF",
            "Rückgängig gemacht vom 1. November 2026 bis 28. November 2026",
            "Nov 10, 2026   Hotel Bern   Merchant   -150.00 CHF",
            "Account transactions from November 28, 2026 to November 28, 2026",
            "Nov 28, 2026   Coop   Merchant   -2.75 CHF   60.00 CHF"
        ]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.records.compactMap(\.amount), [Decimal(string: "-12.75")!, Decimal(string: "-24.50")!, Decimal(string: "-2.75")!])
        XCTAssertTrue(r.warnings.contains { $0.contains("2 ausstehende oder stornierte") }, "\(r.warnings)")
    }

    func testWrappedTextStartingWithPendingIsNotASection() {
        XCTAssertFalse(StatementTextParser.isIgnoredSectionHeading("PENDING PAYMENT ZALANDO"))
        XCTAssertTrue(StatementTextParser.isIgnoredSectionHeading("PENDING FROM 25 11 2026 TO 28 11 2026"))
        XCTAssertTrue(StatementTextParser.isIgnoredSectionHeading("RUECKGAENGIG GEMACHT VOM 01 11 2026"))
    }

    func testCandidatesExplainTheGap() {
        let account = Account(name: "Revolut", type: .checking)
        func d(_ s: String) -> LocalDate { LocalDate(iso: s)! }
        let snaps = [BalanceSnapshot(accountID: account.id, date: d("2026-10-31"), balance: .chf(100), source: .statement),
                     BalanceSnapshot(accountID: account.id, date: d("2026-11-28"), balance: .chf(Decimal(string: "37.19")!), source: .statement)]
        let zalando = Transaction(accountID: account.id, bookingDate: d("2026-11-27"), amount: .chf(Decimal(string: "-203.60")!), counterparty: "Zalando", purpose: "")
        let coop = Transaction(accountID: account.id, bookingDate: d("2026-11-05"), amount: .chf(Decimal(string: "-62.81")!), counterparty: "Coop", purpose: "")
        let gaps = BalanceContinuity.gaps(for: account, snapshots: snaps, transactions: [zalando, coop])
        XCTAssertEqual(gaps.first?.difference, .chf(Decimal(string: "203.60")!))
        let c = BalanceContinuity.candidates(for: gaps[0], transactions: [zalando, coop], snapshots: snaps)
        XCTAssertEqual(c.map { $0.map(\.id) }, [[zalando.id]])
    }
}
