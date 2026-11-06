import Foundation

/// Liest Bildschirmfotos aus Banking-Apps und E-Banking (per Texterkennung).
///
/// Anders als Kontoauszüge haben Bildschirmfotos meist:
/// - Datumsüberschriften („Heute“, „Gestern“, „Mo., 4. November“, „04.11.2026“) statt eines Datums pro Zeile,
/// - Händler und Betrag auf getrennten Zeilen,
/// - Beträge mit Vorzeichen („−CHF 23.40“, „+ 1'200.00“),
/// - oft keine Jahreszahl (wird aus dem Aufnahmedatum ergänzt).
public enum ScreenshotStatementParser {

    static let monthNames: [(String, Int)] = [
        ("JANUAR", 1), ("JAN", 1), ("FEBRUAR", 2), ("FEB", 2), ("MAERZ", 3), ("MARZ", 3), ("MAR", 3), ("APRIL", 4), ("APR", 4),
        ("MAI", 5), ("JUNI", 6), ("JUN", 6), ("JULI", 7), ("JUL", 7), ("AUGUST", 8), ("AUG", 8), ("SEPTEMBER", 9), ("SEPT", 9), ("SEP", 9),
        ("OKTOBER", 10), ("OKT", 10), ("NOVEMBER", 11), ("NOV", 11), ("DEZEMBER", 12), ("DEZ", 12)
    ]
    static let weekdays = ["MONTAG", "DIENSTAG", "MITTWOCH", "DONNERSTAG", "FREITAG", "SAMSTAG", "SONNTAG",
                           "MO", "DI", "MI", "DO", "FR", "SA", "SO"]
    static let signedAmount = RX(#"(?:^|[\s(])([−–\-+])?\s?(?:CHF|EUR|USD|Fr\.)?\s?([−–\-+])?\s?(\d{1,3}(?:['’ ]\d{3})*[.,]\d{2})(?![\d])(?:\s?(?:CHF|EUR|USD))?"#)
    static let numericDate = RX(#"\b(\d{1,2})\.(\d{1,2})\.(?:(\d{4}|\d{2})\b)?"#)
    static let wordDate = RX(#"\b(\d{1,2})\.?\s+([A-Za-zÄÖÜäöü]{3,9})\.?(?:\s+(\d{4}))?"#)
    static let creditWords = ["GUTSCHRIFT", "LOHN", "GEHALT", "ZAHLUNGSEINGANG", "EINGANG", "RUECKZAHLUNG", "RUECKERSTATTUNG",
                              "TWINT VON", "UEBERWEISUNG VON", "EINZAHLUNG", "ZINS"]

    /// Datum aus einer Zeile (Überschrift oder Zeilenanfang). Ohne Jahr: Jahr der Aufnahme, nie in der Zukunft.
    public static func date(in line: String, reference: LocalDate) -> LocalDate? {
        let n = TextNormalizer.normalize(line)
        if n.hasPrefix("HEUTE") { return reference }
        if n.hasPrefix("GESTERN") { return reference.adding(days: -1) }
        if n.hasPrefix("VORGESTERN") { return reference.adding(days: -2) }
        func make(_ d: Int, _ m: Int, _ y: Int?) -> LocalDate? {
            if let y { return LocalDate(year: y < 100 ? 2000 + y : y, month: m, day: d) }
            guard let candidate = LocalDate(year: reference.year, month: m, day: d) else { return nil }
            return candidate > reference.adding(days: 1) ? LocalDate(year: reference.year - 1, month: m, day: d) : candidate
        }
        if let g = numericDate.first(line), let d = g[1].flatMap({ Int($0) }), let m = g[2].flatMap({ Int($0) }), (1...12).contains(m) {
            return make(d, m, g[3].flatMap { Int($0) })
        }
        for match in wordDate.matches(line) {
            guard let d = match.groups[1].flatMap({ Int($0) }), let word = match.groups[2] else { continue }
            let w = TextNormalizer.normalize(word)
            guard let month = monthNames.first(where: { w == $0.0 || (w.count >= 3 && w.hasPrefix($0.0) && $0.0.count >= 3) })?.1 else { continue }
            return make(d, month, match.groups[3].flatMap { Int($0) })
        }
        return nil
    }

    /// Ist die Zeile im Wesentlichen nur eine Datumsüberschrift?
    static func isDateHeader(_ line: String, reference: LocalDate) -> Bool {
        guard date(in: line, reference: reference) != nil else { return false }
        var rest = TextNormalizer.normalize(line)
        for w in weekdays + monthNames.map(\.0) + ["HEUTE", "GESTERN", "VORGESTERN"] {
            rest = rest.replacingOccurrences(of: w, with: "")
        }
        rest = rest.filter { $0.isLetter }
        return rest.count <= 2
    }

    public static func parse(lines: [String], reference: LocalDate, currency: String = "CHF") -> [ParsedRecord] {
        var records: [ParsedRecord] = []
        var current: LocalDate?
        var pending: [String] = []
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s{2,}"#, with: "  ", options: .regularExpression)
            guard !line.isEmpty else { continue }
            let amounts = signedAmount.matches(line)
            if amounts.isEmpty {
                if isDateHeader(line, reference: reference) {
                    current = date(in: line, reference: reference)
                    pending = []
                } else if line.contains(where: \.isLetter) {
                    pending.append(line)
                    if pending.count > 2 { pending.removeFirst() }
                }
                continue
            }
            // Zeile mit Betrag: Datum am Zeilenanfang hat Vorrang vor der Überschrift
            var date = current
            if let d = ScreenshotStatementParser.date(in: String(line.prefix(16)), reference: reference),
               numericDate.first(String(line.prefix(16))) != nil || wordDate.first(String(line.prefix(16))) != nil {
                date = d
            }
            guard let m = amounts.last, let numberText = m.groups[3], let magnitude = NumberParser.parse(numberText) else { continue }
            let sign = (m.groups[1] ?? m.groups[2] ?? "")
            var text = line
            if let r = Range(m.range, in: line) { text.removeSubrange(r) }
            text = numericDate.replacingMatches(in: text, with: " ")
            text = text.replacingOccurrences(of: "CHF", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " -–−+·|:"))
            if text.filter(\.isLetter).count < 3, let p = pending.last { text = p }
            if text.filter(\.isLetter).count < 2 && pending.isEmpty { continue }
            // Kontostand oben auf dem Bildschirmfoto (vor der ersten Datumsüberschrift) gilt per Aufnahmedatum
            guard let bookingDate = date ?? (BalanceLineDetector.isBalanceLine(text) ? reference : nil) else { continue }
            var record = ParsedRecord(rowNumber: i + 1, bookingDate: bookingDate, currency: currency, counterparty: text, purpose: text,
                                      raw: ["Bildschirmfoto": line])
            let n = TextNormalizer.normalize(text)
            switch sign {
            case "−", "–", "-": record.amount = -magnitude
            case "+": record.amount = magnitude
            default:
                let credit = creditWords.contains { n.contains($0) }
                record.amount = credit ? magnitude : -magnitude
                if !BalanceLineDetector.isBalanceLine(text) {
                    record.issues.append("Vorzeichen auf dem Bildschirmfoto nicht erkennbar – als \(credit ? "Gutschrift" : "Belastung") angenommen.")
                }
            }
            records.append(record)
            pending = []
        }
        return records
    }
}
