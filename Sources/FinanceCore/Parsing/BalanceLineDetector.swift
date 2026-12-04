import Foundation

/// Erkennt Zeilen, die einen Kontostand angeben („Kontostand per 04.11.2026“, „Saldo per …“, „Schlusssaldo“) –
/// das sind keine Geldbewegungen und dürfen nie als Einnahme oder Ausgabe gezählt werden.
public enum BalanceLineDetector {

    /// Beginnt der Text so, ist es ein Stand.
    static let prefixes = ["KONTOSTAND", "SALDO PER", "SALDO AM", "SALDO VOM", "SALDO ZU", "SALDOVORTRAG", "SALDO VORTRAG",
                           "SCHLUSSSALDO", "ANFANGSSALDO", "ENDSALDO", "NEUER SALDO", "ALTER SALDO", "AKTUELLER SALDO",
                           "VERFUEGBARER SALDO", "BUCHUNGSSALDO", "TOTAL SALDO", "GUTHABEN PER", "GUTHABEN AM", "STAND PER",
                           "KONTOSALDO", "OPENING BALANCE", "CLOSING BALANCE", "BALANCE AS OF", "BALANCE BROUGHT FORWARD",
                           "SALDO LETZTE RECHNUNG", "SALDO VORHERIGE RECHNUNG", "VERFUEGBAR", "VERFUEGBARER BETRAG", "AKTUELLER KONTOSTAND",
                           // Kreditkartenrechnungen (Swisscard, Viseca, Cornèrcard …)
                           "TOTAL ZU UNSEREN GUNSTEN", "TOTAL ZU IHREN GUNSTEN", "RECHNUNGSBETRAG", "TOTAL RECHNUNGSBETRAG",
                           "NEUER RECHNUNGSSALDO", "RECHNUNGSSALDO", "SALDO VORMONAT", "VORHERIGER SALDO", "SALDO DER LETZTEN RECHNUNG"]
    /// Zwischensummen und Zahlungshinweise – weder Buchung noch Kontostand.
    static let summaryPrefixes = ["ZWISCHENTOTAL", "ZWISCHENSUMME", "MINDESTZAHLUNG", "MINIMALZAHLUNG", "MINDESTBETRAG", "ZAHLBAR BIS",
                                  "TOTAL EINKAEUFE", "TOTAL BELASTUNGEN", "TOTAL GUTSCHRIFTEN", "TOTAL TRANSAKTIONEN", "TOTAL KARTE",
                                  "TOTAL AUSGABEN", "SUMME BELASTUNGEN", "SUMME GUTSCHRIFTEN"]
    /// Kommen diese Begriffe in einem kurzen Text vor, ist es ebenfalls ein Stand.
    static let shortTextMarkers = ["KONTOSTAND", "SALDO PER", "SALDOVORTRAG", "SCHLUSSSALDO", "ANFANGSSALDO", "NEUER SALDO",
                                   "ALTER SALDO", "ENDSALDO", "KONTOSALDO"]
    /// Hinweise auf einen Anfangsstand (gilt für das Ende des Vortags).
    static let openingMarkers = ["VORTRAG", "ANFANGS", "ALTER SALDO", "OPENING", "BROUGHT FORWARD", "LETZTE RECHNUNG", "VORHERIGE RECHNUNG",
                                 "LETZTEN RECHNUNG", "SALDO VORMONAT", "VORHERIGER SALDO"]
    /// Kartensaldo zugunsten des Karteninhabers (Guthaben, z. B. nach Rückerstattung) – dann kein Minus.
    static let cardCreditMarkers = ["ZU IHREN GUNSTEN", "GUTHABEN", "IN YOUR FAVOUR", "CREDIT BALANCE"]

    public static func isBalanceLine(_ text: String) -> Bool {
        let n = TextNormalizer.normalize(text)
        guard !n.isEmpty else { return false }
        if prefixes.contains(where: { n.hasPrefix($0) }) { return true }
        let words = n.split(separator: " ").count
        return words <= 7 && shortTextMarkers.contains { n.contains($0) }
    }

    /// Zwischensumme oder Zahlungshinweis. Auf Kreditkartenrechnungen ist auch ein Seitenübertrag nur eine Summe der Käufe.
    public static func isSummaryLine(_ text: String, accountType: AccountType) -> Bool {
        let n = TextNormalizer.normalize(text)
        guard !n.isEmpty else { return false }
        if summaryPrefixes.contains(where: { n.hasPrefix($0) }) { return true }
        return accountType == .creditCard && StatementTextParser.isCarryOverLine(n)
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
        guard accountType == .creditCard else { return magnitude }
        let text = TextNormalizer.normalize("\(record.counterparty) \(record.purpose)")
        return cardCreditMarkers.contains { text.contains($0) } ? magnitude : -magnitude
    }
}
