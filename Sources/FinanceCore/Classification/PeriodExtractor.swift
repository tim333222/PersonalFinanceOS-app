import Foundation

/// Erkennt Leistungszeiträume in Zahlungstexten, z. B.
/// „SWICA 01.01.–31.12.2027“, „Miete Dezember“, „Prämie 12/2026“, „Q1 2027“, „Jahresbeitrag 2027“.
public enum PeriodExtractor {

    public enum Explicitness: Int, Comparable, Sendable {
        /// Nur ein Monatsname ohne Jahr – Jahr wurde aus dem Zahlungsdatum abgeleitet.
        case inferredMonth = 0
        /// Jahres- oder Monatsangabe mit Jahr („Jahresbeitrag 2027“, „12/2026“, „Q1 2027“).
        case keyword = 1
        /// Explizite Datumsspanne („01.01.–31.12.2027“).
        case explicitRange = 2

        public static func < (l: Explicitness, r: Explicitness) -> Bool { l.rawValue < r.rawValue }
    }

    public struct Result: Hashable, Sendable {
        public let period: ServicePeriod
        public let explicitness: Explicitness
        public let matchedText: String
    }

    private static let dottedRange = RX(#"(\d{1,2})\.(\d{1,2})\.(\d{2,4})?\s*(?:-|–|—|bis)\s*(\d{1,2})\.(\d{1,2})\.(\d{2,4})"#)
    private static let isoRange = RX(#"(\d{4})-(\d{2})-(\d{2})\s*(?:-|–|—|bis)\s*(\d{4})-(\d{2})-(\d{2})"#)
    private static let monthYear = RX(#"(?<![\d.])(0?[1-9]|1[0-2])[./](20\d{2})(?![\d.])"#)
    private static let quarter = RX(#"\bQ([1-4])\s*[/ -]?\s*(20\d{2})\b"#)

    static let monthTokens: [String: Int] = [
        "JANUAR": 1, "JAN": 1, "JANUARY": 1, "JANVIER": 1,
        "FEBRUAR": 2, "FEB": 2, "FEBRUARY": 2, "FEVRIER": 2,
        "MAERZ": 3, "MARZ": 3, "MRZ": 3, "MAR": 3, "MARCH": 3, "MARS": 3,
        "APRIL": 4, "APR": 4, "AVRIL": 4,
        "MAI": 5, "MAY": 5,
        "JUNI": 6, "JUN": 6, "JUNE": 6, "JUIN": 6,
        "JULI": 7, "JUL": 7, "JULY": 7, "JUILLET": 7,
        "AUGUST": 8, "AUG": 8, "AOUT": 8,
        "SEPTEMBER": 9, "SEPT": 9, "SEP": 9, "SEPTEMBRE": 9,
        "OKTOBER": 10, "OKT": 10, "OCTOBER": 10, "OCT": 10, "OCTOBRE": 10,
        "NOVEMBER": 11, "NOV": 11, "NOVEMBRE": 11,
        "DEZEMBER": 12, "DEZ": 12, "DECEMBER": 12, "DEC": 12, "DECEMBRE": 12
    ]

    static let annualKeywords: Set<String> = [
        "JAHRESPRAEMIE", "JAHRESBEITRAG", "JAHRESABO", "JAHRESABONNEMENT", "JAHRESGEBUEHR",
        "JAHRESRECHNUNG", "JAHRESMITGLIEDSCHAFT", "JAEHRLICH", "JAHRESLIZENZ", "ANNUAL", "YEARLY", "ANNUEL", "ANNUELLE"
    ]

    /// Enthält der Text einen Hinweis auf eine Jahreszahlung, ohne dass der Zeitraum eindeutig ist?
    public static func mentionsAnnualPayment(_ text: String) -> Bool {
        !annualKeywords.isDisjoint(with: TextNormalizer.tokens(text))
    }

    /// - Parameters:
    ///   - text: Zahlungsempfänger und Verwendungszweck.
    ///   - paymentDate: Zahlungsdatum (zur Ableitung fehlender Jahreszahlen).
    ///   - allowMonthNames: Monatsnamen ohne Jahr nur bei typischerweise periodischen Kategorien auswerten
    ///     (sonst wird z. B. „Restaurant Mai“ fälschlich als Leistungsmonat erkannt).
    public static func extract(from text: String, paymentDate: LocalDate, allowMonthNames: Bool = true) -> Result? {
        if let r = extractDottedRange(text) { return r }
        if let r = extractISORange(text) { return r }
        if let r = extractQuarter(text) { return r }
        if let r = extractMonthYear(text) { return r }
        if let r = extractAnnualWithYear(text) { return r }
        if allowMonthNames, let r = extractMonthName(text, paymentDate: paymentDate) { return r }
        return nil
    }

    static func normalizeYear(_ s: String?) -> Int? {
        guard let s, let v = Int(s) else { return nil }
        return v < 100 ? 2000 + v : v
    }

    static func extractDottedRange(_ text: String) -> Result? {
        for m in dottedRange.matches(text) {
            let g = m.groups
            guard let sd = Int(g[1] ?? ""), let sm = Int(g[2] ?? ""),
                  let ed = Int(g[4] ?? ""), let em = Int(g[5] ?? ""),
                  let ey = normalizeYear(g[6]) else { continue }
            var sy = normalizeYear(g[3]) ?? ey
            if g[3] == nil && (sm, sd) > (em, ed) { sy = ey - 1 }
            guard let start = LocalDate(year: sy, month: sm, day: sd),
                  let end = LocalDate(year: ey, month: em, day: ed),
                  let period = ServicePeriod(start: start, end: end) else { continue }
            return Result(period: period, explicitness: .explicitRange, matchedText: g[0] ?? "")
        }
        return nil
    }

    static func extractISORange(_ text: String) -> Result? {
        guard let g = isoRange.first(text),
              let start = LocalDate(iso: "\(g[1] ?? "")-\(g[2] ?? "")-\(g[3] ?? "")"),
              let end = LocalDate(iso: "\(g[4] ?? "")-\(g[5] ?? "")-\(g[6] ?? "")"),
              let period = ServicePeriod(start: start, end: end) else { return nil }
        return Result(period: period, explicitness: .explicitRange, matchedText: g[0] ?? "")
    }

    static func extractQuarter(_ text: String) -> Result? {
        guard let g = quarter.first(text), let q = Int(g[1] ?? ""), let y = Int(g[2] ?? "") else { return nil }
        let first = YearMonth(y, (q - 1) * 3 + 1)
        let last = first.adding(2)
        guard let p = ServicePeriod(start: first.firstDay, end: last.lastDay) else { return nil }
        return Result(period: p, explicitness: .keyword, matchedText: g[0] ?? "")
    }

    static func extractMonthYear(_ text: String) -> Result? {
        guard let g = monthYear.first(text), let m = Int(g[1] ?? ""), let y = Int(g[2] ?? "") else { return nil }
        return Result(period: .month(YearMonth(y, m)), explicitness: .keyword, matchedText: g[0] ?? "")
    }

    static func extractAnnualWithYear(_ text: String) -> Result? {
        let tokens = TextNormalizer.tokens(text)
        guard !annualKeywords.isDisjoint(with: tokens) else { return nil }
        for token in tokens {
            if token.count == 4, let y = Int(token), (2000...2100).contains(y) {
                return Result(period: .year(y), explicitness: .keyword, matchedText: "\(y)")
            }
        }
        return nil
    }

    static func extractMonthName(_ text: String, paymentDate: LocalDate) -> Result? {
        let tokens = TextNormalizer.tokens(text)
        for (i, token) in tokens.enumerated() {
            guard let month = monthTokens[token] else { continue }
            // Jahreszahl direkt nach dem Monatsnamen?
            if i + 1 < tokens.count, tokens[i + 1].count == 4, let y = Int(tokens[i + 1]), (2000...2100).contains(y) {
                return Result(period: .month(YearMonth(y, month)), explicitness: .keyword, matchedText: "\(token) \(y)")
            }
            // Jahr ableiten: der Monat, der dem Zahlungsmonat am nächsten liegt (bevorzugt in der Zukunft,
            // da periodische Zahlungen meist im Voraus erfolgen). Dezember-Miete im November → gleiches Jahr,
            // Januar-Miete im Dezember → Folgejahr.
            let pay = paymentDate.yearMonth
            let candidates = [pay.year - 1, pay.year, pay.year + 1].map { YearMonth($0, month) }
            let best = candidates.min { a, b in
                score(pay.months(until: a)) < score(pay.months(until: b))
            }!
            return Result(period: .month(best), explicitness: .inferredMonth, matchedText: token)
        }
        return nil
    }

    /// Abstand mit leichter Bevorzugung zukünftiger Monate.
    private static func score(_ diff: Int) -> Double { diff >= 0 ? Double(diff) : Double(-diff) + 0.5 }
}
