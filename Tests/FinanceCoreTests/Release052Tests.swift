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
