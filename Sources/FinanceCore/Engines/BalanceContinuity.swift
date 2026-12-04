import Foundation

/// Abweichung zwischen zwei Auszügen: Saldo des früheren Auszugs + alle Buchungen dazwischen ≠ Saldo des späteren Auszugs.
/// Ursache sind fast immer fehlende oder doppelt eingelesene Buchungen.
public struct BalanceGap: Hashable, Sendable {
    public var accountID: UUID
    public var from: LocalDate
    public var to: LocalDate
    /// Saldo gemäss Auszug am Ende.
    public var reported: Money
    /// Saldo aus früherem Auszug + Buchungen.
    public var expected: Money
    public var bookingCount: Int
    /// Buchungen, deren Betrag genau der Differenz entspricht und die einen Zwilling haben – vermutlich doppelt.
    public var suspectedDuplicates: [UUID]

    /// Positiv: Die Buchungen ergeben zu wenig (z. B. doppelte Belastung oder fehlende Gutschrift).
    public var difference: Money { reported - expected }
}

/// Stimmt jeder Auszug mit den Buchungen seit dem vorherigen Auszug überein? So fallen fehlende und doppelte
/// Buchungen auf, bevor sie Budget und Vermögen verfälschen.
public enum BalanceContinuity {

    /// Kontoarten, deren Wert sich durch Buchungen allein erklären lässt (nicht Depot/Vorsorge mit Kursschwankungen).
    public static func isCheckable(_ type: AccountType) -> Bool {
        [.checking, .savings, .creditCard, .cash].contains(type)
    }

    public static func gaps(for account: Account, snapshots: [BalanceSnapshot], transactions: [Transaction],
                            toleranceMinorUnits: Int64 = 1) -> [BalanceGap] {
        guard isCheckable(account.type) else { return [] }
        // Bestätigte Stände (Auszug oder manuell) in Kontowährung, je Tag der zuletzt erfasste
        var byDate: [LocalDate: BalanceSnapshot] = [:]
        for s in snapshots where s.accountID == account.id && s.balance.currency == account.currency
            && (s.source == .statement || s.source == .manual) {
            byDate[s.date] = s
        }
        let points = byDate.values.sorted { $0.date < $1.date }
        guard points.count >= 2 else { return [] }
        let own = transactions.filter { $0.accountID == account.id && $0.amount.currency == account.currency }
        // Buchungen gehören zum Auszug, aus dem sie stammen – auch wenn ihr Datum davor liegt
        // (Kreditkarte: Kauf vom 24.10. erscheint erst auf der Rechnung bis 24.11.).
        var statementDate: [UUID: LocalDate] = [:]
        for p in points { if let doc = p.documentID { statementDate[doc] = p.date } }
        func effectiveDate(_ t: Transaction) -> LocalDate {
            t.sourceDocumentID.flatMap { statementDate[$0] } ?? t.bookingDate
        }
        var gaps: [BalanceGap] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let between = own.filter { effectiveDate($0) > a.date && effectiveDate($0) <= b.date }
            let expected = between.reduce(a.balance) { $0 + $1.amount }
            let diff = b.balance - expected
            guard abs(diff.minorUnits) > toleranceMinorUnits else { continue }
            // Doppelt? Buchung mit Betrag = −Differenz, die mindestens zweimal (±5 Tage) vorkommt
            let target = -diff.minorUnits
            let candidates = between.filter { $0.amount.minorUnits == target }
            let twins = candidates.filter { c in
                candidates.contains { $0.id != c.id && abs($0.bookingDate.days(until: c.bookingDate)) <= 5 }
            }
            gaps.append(BalanceGap(accountID: account.id, from: a.date, to: b.date, reported: b.balance, expected: expected,
                                   bookingCount: between.count, suspectedDuplicates: twins.map(\.id)))
        }
        return gaps
    }
}
