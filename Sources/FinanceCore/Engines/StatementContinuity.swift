import Foundation

/// Periode und Salden eines importierten Auszugs.
public struct StatementPeriod: Hashable, Codable, Sendable {
    public var start: LocalDate
    public var end: LocalDate
    public var opening: Money?
    public var closing: Money?

    public init(start: LocalDate, end: LocalDate, opening: Money?, closing: Money?) {
        self.start = start
        self.end = end
        self.opening = opening
        self.closing = closing
    }

    /// Periode und Salden aus einem Auszug ableiten: bevorzugt die Angaben im Kopf, sonst aus den Buchungen.
    public static func derive(meta: StatementMeta?, records: [ParsedRecord], currency: String) -> StatementPeriod? {
        let dated = records.filter { $0.bookingDate != nil }.sorted { $0.bookingDate! < $1.bookingDate! }
        guard let start = meta?.periodStart ?? dated.first?.bookingDate,
              let end = meta?.periodEnd ?? dated.last?.bookingDate, start <= end else { return nil }
        var opening = meta?.openingBalance.map { Money($0, currency: currency) }
        var closing = meta?.closingBalance.map { Money($0, currency: currency) }
        // CSV mit Saldospalte: Anfang = Saldo nach erster Buchung minus deren Betrag
        if opening == nil, let first = dated.first(where: { $0.balance != nil && $0.amount != nil }),
           first.bookingDate == dated.first?.bookingDate, let b = first.balance, let a = first.amount {
            opening = Money(b - a, currency: currency)
        }
        if closing == nil, let last = dated.last(where: { $0.balance != nil }), last.bookingDate == dated.last?.bookingDate {
            closing = last.balance.map { Money($0, currency: currency) }
        }
        return StatementPeriod(start: start, end: end, opening: opening, closing: closing)
    }
}

public enum ContinuityStatus: String, Codable, Sendable {
    /// Erster Auszug dieses Kontos – setzt den Anfangswert.
    case first
    /// Schliesst lückenlos an den vorherigen Auszug an (Saldo stimmt oder nicht prüfbar).
    case continuous
    /// Zeitliche Lücke zum vorherigen Auszug.
    case gap
    /// Überschneidet sich mit einem früheren Auszug (Duplikate wurden übersprungen).
    case overlap
    /// Schliesst zeitlich an, aber Schlusssaldo vorher ≠ Anfangssaldo jetzt.
    case balanceMismatch
    /// Älterer Auszug, der vor allen bisherigen liegt – neuer Anfangswert.
    case earlier

    public var isProblem: Bool { self == .gap || self == .balanceMismatch }
}

public struct ContinuityResult: Hashable, Sendable {
    public let status: ContinuityStatus
    public let message: String
    /// Soll der Anfangssaldo dieses Auszugs als Startwert des Kontos gespeichert werden?
    public let setsStartingValue: Bool
}

/// Prüft, wie ein neuer Auszug an die bisherigen Auszüge desselben Kontos anschliesst.
public enum StatementContinuity {

    /// Toleranz für Lücken: Auszüge enden oft am Monatsletzten bzw. letzten Bankwerktag.
    public static let gapToleranceDays = 4

    /// - Parameter toleranceDays: Erlaubte Lücke. Bei Zeiträumen, die nur aus Buchungsdaten abgeleitet sind
    ///   (CSV ohne Periode, Kreditkartenrechnungen), liegen zwischen zwei Auszügen naturgemäss buchungsfreie Tage.
    public static func evaluate(_ new: StatementPeriod, previous: [StatementPeriod], toleranceDays: Int = gapToleranceDays) -> ContinuityResult {
        let p = "\(new.start.swissFormatted)–\(new.end.swissFormatted)"
        guard !previous.isEmpty else {
            let start = new.opening.map { " Anfangswert \($0.formatted()) per \(new.start.swissFormatted) gesetzt." } ?? ""
            return ContinuityResult(status: .first, message: "Erster Auszug für dieses Konto (\(p)).\(start)", setsStartingValue: new.opening != nil)
        }
        let sorted = previous.sorted { $0.start < $1.start }
        if let overlapping = sorted.first(where: { $0.start <= new.end && new.start <= $0.end }) {
            return ContinuityResult(status: .overlap,
                                    message: "Überschneidet sich mit dem Auszug \(overlapping.start.swissFormatted)–\(overlapping.end.swissFormatted) – doppelte Buchungen wurden übersprungen.",
                                    setsStartingValue: false)
        }
        if let earliest = sorted.first, new.end < earliest.start {
            let gapDays = new.end.days(until: earliest.start) - 1
            var msg = "Älterer Auszug (\(p)) ergänzt – Startwert des Kontos vorverlegt."
            if gapDays > toleranceDays { msg += " Danach fehlt der Zeitraum bis \(earliest.start.adding(days: -1).swissFormatted)." }
            return ContinuityResult(status: .earlier, message: msg, setsStartingValue: new.opening != nil)
        }
        // Vorgänger: letzter Auszug, der vor dem neuen endet
        guard let before = sorted.last(where: { $0.end < new.start }) else {
            return ContinuityResult(status: .continuous, message: "Auszug \(p) übernommen.", setsStartingValue: false)
        }
        let gapDays = before.end.days(until: new.start) - 1
        if gapDays > toleranceDays {
            return ContinuityResult(status: .gap,
                                    message: "Lücke: Zwischen \(before.end.adding(days: 1).swissFormatted) und \(new.start.adding(days: -1).swissFormatted) fehlt ein Auszug. Buchungen dieses Zeitraums sind noch nicht erfasst.",
                                    setsStartingValue: false)
        }
        if let closing = before.closing, let opening = new.opening, closing.currency == opening.currency {
            if closing == opening {
                return ContinuityResult(status: .continuous,
                                        message: "Fortsetzung: schliesst lückenlos an den Auszug bis \(before.end.swissFormatted) an – Saldo \(opening.formatted()) stimmt.",
                                        setsStartingValue: false)
            }
            return ContinuityResult(status: .balanceMismatch,
                                    message: "Saldo passt nicht: Vorheriger Auszug endete mit \(closing.formatted()), dieser beginnt mit \(opening.formatted()) (Differenz \((opening - closing).formatted())).",
                                    setsStartingValue: false)
        }
        return ContinuityResult(status: .continuous, message: "Fortsetzung: schliesst zeitlich an den Auszug bis \(before.end.swissFormatted) an.",
                                setsStartingValue: false)
    }
}
