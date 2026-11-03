import Foundation

// MARK: - Zahlen

public enum DecimalStyle: String, Codable, CaseIterable, Sendable {
    /// 1'234.50 oder 1,234.50 oder 1234.50
    case dotDecimal
    /// 1.234,50 oder 1 234,50
    case commaDecimal

    public var label: String { self == .dotDecimal ? "Punkt als Dezimaltrennzeichen (1'234.50)" : "Komma als Dezimaltrennzeichen (1.234,50)" }
}

public enum NumberParser {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// Erkennt das Dezimaltrennzeichen einer ganzen Spalte (robuster als Einzelwerte).
    public static func detectStyle(_ samples: [String]) -> DecimalStyle {
        var dotVotes = 0
        var commaVotes = 0
        for raw in samples {
            let s = clean(raw)
            guard let lastDot = s.lastIndex(of: "."), let lastComma = s.lastIndex(of: ",") else {
                if let i = s.lastIndex(of: ".") {
                    let after = s.distance(from: i, to: s.endIndex) - 1
                    if after != 3 { dotVotes += 1 } else if s.filter({ $0 == "." }).count > 1 { commaVotes += 1 }
                } else if let i = s.lastIndex(of: ",") {
                    let after = s.distance(from: i, to: s.endIndex) - 1
                    if after != 3 { commaVotes += 1 } else if s.filter({ $0 == "," }).count > 1 { dotVotes += 1 }
                }
                continue
            }
            if lastDot > lastComma { dotVotes += 1 } else { commaVotes += 1 }
        }
        return commaVotes > dotVotes ? .commaDecimal : .dotDecimal
    }

    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for token in ["CHF", "EUR", "USD", "GBP", "Fr.", "SFr.", "€", "$"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        s = s.replacingOccurrences(of: "\u{2212}", with: "-") // typografisches Minus
        s = s.filter { !"'’ʼ\u{00A0}\u{202F} ".contains($0) }
        return s
    }

    /// Parst Beträge wie „1'234.50“, „-1.234,50“, „123.00-“, „(45.00)“, „+12“.
    public static func parse(_ raw: String, style: DecimalStyle? = nil) -> Decimal? {
        var s = clean(raw)
        guard !s.isEmpty else { return nil }
        var negative = false
        if s.hasPrefix("(") && s.hasSuffix(")") { negative = true; s = String(s.dropFirst().dropLast()) }
        if s.hasSuffix("-") { negative = true; s = String(s.dropLast()) }
        if s.hasPrefix("-") { negative.toggle(); s = String(s.dropFirst()) }
        if s.hasPrefix("+") { s = String(s.dropFirst()) }
        let effective = style ?? detectStyle([s])
        switch effective {
        case .dotDecimal: s = s.replacingOccurrences(of: ",", with: "")
        case .commaDecimal:
            s = s.replacingOccurrences(of: ".", with: "")
            s = s.replacingOccurrences(of: ",", with: ".")
        }
        guard s.allSatisfy({ $0.isNumber || $0 == "." }), s.filter({ $0 == "." }).count <= 1,
              let value = Decimal(string: s, locale: posix) else { return nil }
        return negative ? -value : value
    }
}

// MARK: - Datum

public enum DateFormatPattern: String, Codable, CaseIterable, Sendable {
    case dmyDot = "dd.MM.yyyy"
    case dmyDotShort = "dd.MM.yy"
    case ymdDash = "yyyy-MM-dd"
    case dmySlash = "dd/MM/yyyy"
    case mdySlash = "MM/dd/yyyy"
    case dmyDash = "dd-MM-yyyy"
    case ymdDot = "yyyy.MM.dd"
    case excelSerial = "Excel-Seriennummer"
}

public enum DateParser {

    public static func parse(_ raw: String, format: DateFormatPattern) -> LocalDate? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if format == .excelSerial {
            guard let serial = Double(s.replacingOccurrences(of: ",", with: ".")), serial > 20000, serial < 80000 else { return nil }
            // Excel-Basis 1899-12-30 (berücksichtigt den historischen Schaltjahrfehler 1900).
            return LocalDate(1899, 12, 30).adding(days: Int(serial))
        }
        // Uhrzeit abschneiden („2026-11-03T10:00“, „03.11.2026 14:22“)
        let datePart = String(s.split(whereSeparator: { $0 == " " || $0 == "T" }).first ?? Substring(s))
        let separators: Set<Character> = [".", "-", "/"]
        let parts = datePart.split(whereSeparator: { separators.contains($0) }).map(String.init)
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        switch format {
        case .dmyDot, .dmySlash, .dmyDash:
            return LocalDate(year: c < 100 ? 2000 + c : c, month: b, day: a)
        case .dmyDotShort:
            return LocalDate(year: c < 100 ? 2000 + c : c, month: b, day: a)
        case .ymdDash, .ymdDot:
            return LocalDate(year: a, month: b, day: c)
        case .mdySlash:
            return LocalDate(year: c < 100 ? 2000 + c : c, month: a, day: b)
        case .excelSerial:
            return nil
        }
    }

    /// Erkennt das Datumsformat einer Spalte. Mehrdeutigkeiten (01/02/2026) werden über Werte > 12 aufgelöst.
    public static func detect(_ samples: [String]) -> DateFormatPattern? {
        let values = samples.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !values.isEmpty else { return nil }
        var candidates: [DateFormatPattern] = []
        let first = values[0]
        if first.contains(".") {
            candidates = first.split(separator: ".").first?.count == 4 ? [.ymdDot] : [.dmyDot]
        } else if first.contains("/") {
            candidates = [.dmySlash, .mdySlash]
        } else if first.contains("-") {
            candidates = first.split(separator: "-").first?.count == 4 ? [.ymdDash] : [.dmyDash]
        } else if Double(first) != nil {
            candidates = [.excelSerial]
        }
        let scored = candidates.map { format -> (DateFormatPattern, Int) in
            (format, values.filter { parse($0, format: format) != nil }.count)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        if candidates.count == 2, scored[0].1 == scored[1].1 {
            // Beide Formate passen auf alle Werte → europäisches Format bevorzugen (Schweizer Banken).
            return .dmySlash
        }
        return best.0
    }
}
