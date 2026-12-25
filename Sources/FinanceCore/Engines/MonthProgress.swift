import Foundation

/// Der Monat als Ablauf: Belege → Durchsehen → Abstimmen → Abschliessen.
/// Reine Regeln ohne UI – so lässt sich der Fahrplan der Startseite verlässlich testen.
///
/// Grundsätze:
/// - Ein laufender Monat kann nicht „abgeschlossen“ sein und braucht noch keine Auszüge.
/// - Fällig ist der älteste vergangene Monat seit Start, der noch nicht abgeschlossen ist (ab dem 28. auch der laufende).
/// - Abgeschlossene Monate werden einzeln gespeichert – ein späterer Abschluss schliesst nie einen früheren mit.
public struct MonthProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case running, due }
    public enum Step: Int, CaseIterable, Sendable { case documents, review, reconcile, close }
    public enum StepState: Equatable, Sendable {
        case done
        case todo
        /// Erst nach Monatsende möglich.
        case later
    }

    public let month: YearMonth
    public let phase: Phase
    /// Konten, deren Auszug für den Monat zwingend ist, und wie viele davon fehlen.
    public let requiredAccounts: Int
    public let missingAccounts: Int
    public let openReview: Int
    public let openGaps: Int
    public let closed: Bool

    public init(month: YearMonth, phase: Phase, requiredAccounts: Int, missingAccounts: Int, openReview: Int, openGaps: Int, closed: Bool) {
        self.month = month
        self.phase = phase
        self.requiredAccounts = requiredAccounts
        self.missingAccounts = min(missingAccounts, requiredAccounts)
        self.openReview = openReview
        self.openGaps = openGaps
        // Ein laufender Monat ist nie abgeschlossen
        self.closed = phase == .due && closed
    }

    public func state(_ step: Step) -> StepState {
        switch step {
        case .documents:
            if phase == .running { return .later }
            return missingAccounts == 0 ? .done : .todo
        case .review:
            return openReview == 0 ? .done : .todo
        case .reconcile:
            return openGaps == 0 ? .done : .todo
        case .close:
            if phase == .running { return .later }
            return closed ? .done : .todo
        }
    }

    /// Nächster Schritt in fester Reihenfolge; `nil` = nichts zu tun.
    public var next: Step? { Step.allCases.first { state($0) == .todo } }

    /// Fortschritt nur über die Schritte, die jetzt überhaupt möglich sind.
    public var activeSteps: [Step] { Step.allCases.filter { state($0) != .later } }
    public var doneCount: Int { activeSteps.filter { state($0) == .done }.count }

    /// Welcher Monat steht an?
    /// - Parameters:
    ///   - trackingStart: erster Monat, den die App führt (davor wird nichts abgeschlossen).
    ///   - closedMonths: einzeln abgeschlossene Monate.
    ///   - earlyCloseDay: ab diesem Tag darf der laufende Monat schon abgeschlossen werden.
    public static func target(today: LocalDate, trackingStart: YearMonth?, closedMonths: Set<YearMonth>,
                              earlyCloseDay: Int = 28) -> (month: YearMonth, phase: Phase) {
        let current = today.yearMonth
        let first = trackingStart ?? current.previous
        if first < current {
            var m = first
            while m < current {
                if !closedMonths.contains(m) { return (m, .due) }
                m = m.next
            }
        }
        if today.day >= earlyCloseDay && !closedMonths.contains(current) && (trackingStart.map { $0 <= current } ?? true) {
            return (current, .due)
        }
        return (current, .running)
    }

    /// Bisher wurde nur „letzter abgeschlossener Monat“ gespeichert. Übernahme: alle Monate seit Start bis dorthin,
    /// höchstens aber bis zum Vormonat von `today` – ein laufender Monat gilt nie als abgeschlossen.
    public static func migratedClosedMonths(lastCheckIn: YearMonth?, trackingStart: YearMonth?, today: LocalDate) -> [YearMonth] {
        guard let last = lastCheckIn else { return [] }
        let end = min(last, today.yearMonth.previous)
        var m = trackingStart ?? end
        var out: [YearMonth] = []
        while m <= end {
            out.append(m)
            m = m.next
        }
        return out
    }

    /// Muss für dieses Konto jeden Monat ein Auszug vorliegen? Depot und Vorsorge liefern meist nur Quartals- oder
    /// Jahresauszüge – ihr Stand ist freiwillig, ausser der Benutzer hat ausdrücklich einen Rhythmus festgelegt.
    public static func requiresStatement(_ account: Account) -> Bool {
        switch account.type {
        case .brokerage, .pillar3a, .vestedBenefits, .otherAsset, .otherLiability, .mortgage, .cash:
            return account.statementIntervalMonths != nil
        default:
            return true
        }
    }
}
