import Foundation

/// Erkennt Zeilen, die einen Kontostand angeben („Kontostand per 04.11.2026“, „Saldo per …“, „Schlusssaldo“) –
/// das sind keine Geldbewegungen und dürfen nie als Einnahme oder Ausgabe gezählt werden.
public enum BalanceLineDetector {

    /// Beginnt der Text so, ist es ein Stand.
    static let prefixes = ["KONTOSTAND", "SALDO PER", "SALDO AM", "SALDO VOM", "SALDO ZU", "SALDOVORTRAG", "SALDO VORTRAG",
                           "SCHLUSSSALDO", "ANFANGSSALDO", "ENDSALDO", "NEUER SALDO", "ALTER SALDO", "AKTUELLER SALDO",
                           "VERFUEGBARER SALDO", "BUCHUNGSSALDO", "TOTAL SALDO", "GUTHABEN PER", "GUTHABEN AM", "STAND PER",
                           "KONTOSALDO", "OPENING BALANCE", "CLOSING BALANCE", "BALANCE AS OF", "BALANCE BROUGHT FORWARD",
                           "SALDO LETZTE RECHNUNG", "SALDO VORHERIGE RECHNUNG", "VERFUEGBAR", "VERFUEGBARER BETRAG", "AKTUELLER KONTOSTAND"]
    /// Kommen diese Begriffe in einem kurzen Text vor, ist es ebenfalls ein Stand.
    static let shortTextMarkers = ["KONTOSTAND", "SALDO PER", "SALDOVORTRAG", "SCHLUSSSALDO", "ANFANGSSALDO", "NEUER SALDO",
                                   "ALTER SALDO", "ENDSALDO", "KONTOSALDO"]
    /// Hinweise auf einen Anfangsstand (gilt für das Ende des Vortags).
    static let openingMarkers = ["VORTRAG", "ANFANGS", "ALTER SALDO", "OPENING", "BROUGHT FORWARD", "LETZTE RECHNUNG", "VORHERIGE RECHNUNG"]

    public static func isBalanceLine(_ text: String) -> Bool {
        let n = TextNormalizer.normalize(text)
        guard !n.isEmpty else { return false }
        if prefixes.contains(where: { n.hasPrefix($0) }) { return true }
        let words = n.split(separator: " ").count
        return words <= 7 && shortTextMarkers.contains { n.contains($0) }
    }

    public static func isOpening(_ text: String) -> Bool {
        let n = TextNormalizer.normalize(text)
        return openingMarkers.contains { n.contains($0) }
    }

    /// Stand für einen Kontotyp: Bei Kreditkarten ist ein ausgewiesener Saldo eine Schuld (negativ).
    public static func balanceValue(from record: ParsedRecord, accountType: AccountType) -> Decimal? {
        let raw = record.balance ?? record.amount
        guard let raw else { return nil }
        let magnitude = raw < 0 ? -raw : raw
        return accountType == .creditCard ? -magnitude : magnitude
    }
}
