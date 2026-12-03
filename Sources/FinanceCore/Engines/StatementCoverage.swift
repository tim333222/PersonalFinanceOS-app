import Foundation

/// Liegen für ein Konto alle Daten eines Monats vor? Grundlage der Belege-Checkliste im Monatsablauf.
public enum StatementCoverage {

    public enum State: Hashable, Sendable {
        /// Daten bzw. Auszug bis Monatsende vorhanden.
        case complete
        /// Kreditkarte: Abrechnung endet im Monat (z. B. am 20.) – der Rest kommt mit der nächsten Rechnung.
        case cycleClosed(LocalDate)
        /// Konto liefert nur quartals- oder jahresweise Auszüge – in diesem Monat ist keiner fällig.
        case notDue(intervalMonths: Int)
        /// Vom Benutzer bestätigt (z. B. keine Bewegungen).
        case confirmed
        /// Daten nur bis zu diesem Datum (oder noch gar keine).
        case missing(LocalDate?)

        public var isComplete: Bool { if case .missing = self { return false } else { return true } }
    }

    public static func confirmationKey(_ accountID: UUID, _ month: YearMonth) -> String { "\(accountID.uuidString)|\(month.description)" }

    /// - Parameters:
    ///   - lastDataDate: letzte Buchung oder letzter Saldo des Kontos.
    ///   - statementEnds: Enddaten der eingelesenen Auszugsperioden dieses Kontos.
    public static func state(for account: Account, month: YearMonth, lastDataDate: LocalDate?, statementEnds: [LocalDate],
                             confirmed: Set<String>) -> State {
        let tolerance = month.lastDay.adding(days: -3)
        if let last = lastDataDate, last >= tolerance { return .complete }
        if statementEnds.contains(where: { $0 >= tolerance }) { return .complete }
        if confirmed.contains(confirmationKey(account.id, month)) { return .confirmed }
        let interval = max(1, account.statementIntervalMonths ?? 1)
        if interval > 1 && month.month % interval != 0 { return .notDue(intervalMonths: interval) }
        if account.type == .creditCard,
           let cycleEnd = statementEnds.filter({ $0.yearMonth == month && $0.day >= 10 }).max() {
            return .cycleClosed(cycleEnd)
        }
        return .missing(lastDataDate)
    }
}
