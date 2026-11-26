import Foundation

/// Cashback von Schweizer Kreditkarten (z. B. Swisscard Cashback, Cembra Certo!, Cumulus- oder Supercard-Karten mit
/// Rückvergütung, Revolut/Yuh-Cashback).
///
/// - Angekündigter oder angesammelter Cashback („Cashback-Guthaben“, „wird im Januar gutgeschrieben“) ist keine
///   Geldbewegung und wird beim Import übersprungen.
/// - Erst die tatsächliche Gutschrift auf einer Abrechnung zählt – und zwar nicht als Einnahme, sondern sie macht
///   jeden Kauf dieser Abrechnung anteilig günstiger (siehe `CashbackAllocator`).
public enum CashbackDetector {
    static let markers: [[String]] = [["CASHBACK"], ["CASH", "BACK"], ["RUECKVERGUETUNG"], ["BONUSGUTSCHRIFT"], ["BONUS", "GUTSCHRIFT"],
                                      ["JAHRESBONUS"], ["UMSATZBONUS"], ["UMSATZRUECKVERGUETUNG"], ["REMISE", "EN", "ARGENT"],
                                      ["REWARD", "GUTSCHRIFT"], ["REWARDS", "GUTSCHRIFT"]]
    /// Künftige oder angekündigte Gutschrift.
    static let futureWords: Set<String> = ["WIRD", "WERDEN", "VORAUSSICHTLICH", "AUSSTEHEND", "PENDENT", "ERWARTET", "NAECHSTE",
                                           "NAECHSTEN", "KOMMENDE", "KOMMENDEN", "ZUKUENFTIG", "ZUKUENFTIGE", "PROGNOSE", "PENDING",
                                           "EXPECTED", "SAMMELN"]
    /// Nur ein Stand, keine Buchung.
    static let statusWords: Set<String> = ["GUTHABEN", "SALDO", "STAND", "ANGESAMMELT", "ANGESAMMELTER", "ANGESAMMELTES",
                                           "KUMULIERT", "TOTAL", "BISHER", "AKTUELL", "AKTUELLER", "VERFUEGBAR", "GESAMMELT",
                                           "GESAMMELTER", "EARNED", "OFFEN", "OFFENER"]
    /// Hinweise auf eine tatsächliche Gutschrift.
    static let creditWords: Set<String> = ["GUTSCHRIFT", "GUTGESCHRIEBEN", "AUSBEZAHLT", "AUSZAHLUNG", "VERGUETET", "CREDIT"]

    public static func mentionsCashback(_ tokens: [String]) -> Bool {
        markers.contains { TextNormalizer.contains(phrase: $0, in: tokens) } || tokens.contains { $0.hasPrefix("CASHBACK") }
    }

    /// Zeile, die nur angesammelten oder künftigen Cashback nennt – keine Geldbewegung.
    public static func isPendingInfoLine(_ text: String) -> Bool {
        let tokens = TextNormalizer.tokens(text)
        guard mentionsCashback(tokens) else { return false }
        if tokens.contains(where: { futureWords.contains($0) }) { return true }
        return tokens.contains(where: { statusWords.contains($0) }) && !tokens.contains(where: { creditWords.contains($0) })
    }

    /// Tatsächlich gutgeschriebene Rückvergütung.
    public static func isCashbackCredit(tokens: [String], amount: Money) -> Bool {
        amount.isPositive && mentionsCashback(tokens) && !isPendingInfoLine(tokens.joined(separator: " "))
    }
}

/// Verteilt Cashback-Gutschriften anteilig auf die Käufe derselben Abrechnung.
///
/// Beispiel: Abrechnung mit Lebensmitteln CHF 300 und Kleidung CHF 100, Cashback CHF 4 → Lebensmittel werden um CHF 3,
/// Kleidung um CHF 1 günstiger. Die Gutschrift selbst zählt danach nicht mehr separat. Exakt auf den Rappen.
/// Die Verteilung wird bei jeder Auswertung neu berechnet und folgt so automatisch späteren Umkategorisierungen.
public enum CashbackAllocator {
    public static let categoryID = "cashback"

    public static func isDistributable(_ t: Transaction) -> Bool {
        t.kind == .refund && t.categoryID == categoryID && t.amount.isPositive
    }

    /// Käufe, auf die eine Gutschrift verteilt wird: gleiche Abrechnung (Dokument oder Import) auf demselben Konto;
    /// ohne Dokument die Käufe der 45 Tage davor auf demselben Konto.
    public static func basis(for cashback: Transaction, in transactions: [Transaction]) -> [Transaction] {
        let group = cashback.sourceDocumentID ?? cashback.importBatchID
        return transactions.filter { t in
            guard t.id != cashback.id, t.accountID == cashback.accountID, t.kind == .expense, t.amount.isNegative,
                  t.amount.currency == cashback.amount.currency else { return false }
            if let group { return (t.sourceDocumentID ?? t.importBatchID) == group }
            let days = t.cashDate.days(until: cashback.cashDate)
            return days >= 0 && days <= 45
        }
    }

    /// Gekürzte Beträge je Kauf (Rappen) und nicht verteilbarer Rest je Gutschrift.
    static func plan(_ transactions: [Transaction]) -> (reductions: [UUID: Int64], rests: [UUID: Int64]) {
        var reductions: [UUID: Int64] = [:]
        var rests: [UUID: Int64] = [:]
        for cashback in transactions where isDistributable(cashback) {
            let basis = basis(for: cashback, in: transactions)
            let total = basis.reduce(Int64(0)) { $0 + abs($1.amount.minorUnits) }
            guard total > 0 else { continue }
            let distributable = min(cashback.amount.minorUnits, total)
            let weights = basis.map { Decimal(abs($0.amount.minorUnits)) }
            let parts = Money(minorUnits: distributable, currency: cashback.amount.currency).allocate(weights: weights)
            for (t, part) in zip(basis, parts) { reductions[t.id, default: 0] += part.minorUnits }
            rests[cashback.id] = cashback.amount.minorUnits - distributable
        }
        return (reductions, rests)
    }

    /// Buchungen für Auswertungen: Käufe um ihren Cashback-Anteil reduziert, verteilte Gutschriften entfernt.
    public static func distribute(_ transactions: [Transaction]) -> [Transaction] {
        guard transactions.contains(where: isDistributable) else { return transactions }
        let (reductions, rests) = plan(transactions)
        guard !rests.isEmpty else { return transactions }
        return transactions.compactMap { t in
            if let rest = rests[t.id] {
                guard rest > 0 else { return nil }
                var c = t
                c.amount = Money(minorUnits: rest, currency: t.amount.currency)
                return c
            }
            if let r = reductions[t.id], r != 0 {
                var c = t
                c.amount = Money(minorUnits: t.amount.minorUnits + r, currency: t.amount.currency)
                return c
            }
            return t
        }
    }

    /// Cashback-Anteil eines Kaufs (positiv), z. B. für „davon Cashback CHF 0.84“ in der Detailansicht.
    public static func share(of t: Transaction, in transactions: [Transaction]) -> Money? {
        guard t.kind == .expense, transactions.contains(where: isDistributable) else { return nil }
        let r = plan(transactions).reductions[t.id] ?? 0
        return r > 0 ? Money(minorUnits: r, currency: t.amount.currency) : nil
    }
}

/// Bargeldbezug am Automaten: Umbuchung auf das eigene Bargeld, keine Ausgabe (sofern ein Bargeld-Konto geführt wird).
public enum CashWithdrawalDetector {
    static let phrases: [[String]] = [["BANCOMAT"], ["GELDAUTOMAT"], ["BARGELDBEZUG"], ["BARBEZUG"], ["BARGELD", "BEZUG"],
                                      ["BEZUG", "BARGELD"], ["POSTOMAT"], ["ATM"], ["CASH", "WITHDRAWAL"], ["GELDBEZUG"],
                                      ["BAR", "BEZUG"], ["RETRAIT"], ["BANCOMATBEZUG"], ["BARAUSZAHLUNG"]]
    static let feeWords: Set<String> = ["GEBUEHR", "GEBUEHREN", "KOMMISSION", "FEE", "SPESEN", "PREIS", "ZUSCHLAG"]

    public static func isWithdrawal(_ tokens: [String], amount: Money) -> Bool {
        amount.isNegative
            && phrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
            && !tokens.contains { feeWords.contains($0) || $0.hasSuffix("GEBUEHR") }
    }
}
