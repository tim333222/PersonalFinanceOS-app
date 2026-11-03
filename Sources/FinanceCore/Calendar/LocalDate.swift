import Foundation

/// Kalendertag ohne Uhrzeit und Zeitzone.
///
/// Buchungen sind tagesgenau. Ein `Date` (Zeitpunkt) würde Zeitzonenfehler erzeugen
/// (z. B. 31.12. 23:30 UTC = 01.01. in Zürich) und damit Monats- und Jahreszuordnungen verfälschen.
/// Deshalb rechnet die gesamte Fachlogik ausschliesslich mit `LocalDate`.
public struct LocalDate: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init?(year: Int, month: Int, day: Int) {
        guard (1...12).contains(month), (1900...2200).contains(year) else { return nil }
        guard day >= 1, day <= LocalDate.daysIn(year: year, month: month) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Nur für garantiert gültige Werte.
    init(_ y: Int, _ m: Int, _ d: Int) {
        year = y
        month = m
        day = d
    }

    public static func isLeapYear(_ y: Int) -> Bool {
        (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
    }

    public static func daysIn(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        default: return isLeapYear(year) ? 29 : 28
        }
    }

    /// Julianische Tageszahl (Fliegel/Van Flandern) – exakte Tagesarithmetik ohne Kalender-API.
    public var julianDay: Int {
        let a = (14 - month) / 12
        let y = year + 4800 - a
        let m = month + 12 * a - 3
        return day + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
    }

    public init(julianDay jd: Int) {
        let a = jd + 32044
        let b = (4 * a + 3) / 146097
        let c = a - (146097 * b) / 4
        let d = (4 * c + 3) / 1461
        let e = c - (1461 * d) / 4
        let m = (5 * e + 2) / 153
        let dd = e - (153 * m + 2) / 5 + 1
        let mm = m + 3 - 12 * (m / 10)
        let yy = 100 * b + d - 4800 + m / 10
        self.init(yy, mm, dd)
    }

    public func adding(days: Int) -> LocalDate { LocalDate(julianDay: julianDay + days) }

    /// Anzahl Tage von `self` bis `other` (positiv, wenn `other` später liegt).
    public func days(until other: LocalDate) -> Int { other.julianDay - julianDay }

    public func adding(months: Int) -> LocalDate {
        let ym = yearMonth.adding(months)
        return LocalDate(ym.year, ym.month, min(day, ym.numberOfDays))
    }

    public var yearMonth: YearMonth { YearMonth(year, month) }

    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public var description: String { iso }
    public var swissFormatted: String { String(format: "%02d.%02d.%04d", day, month, year) }

    public init?(iso: String) {
        let parts = iso.prefix(10).split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    public static let zurich: TimeZone = TimeZone(identifier: "Europe/Zurich") ?? .current

    public init(date: Date, timeZone: TimeZone = LocalDate.zurich) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        self.init(c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    /// Mittag des Tages – robust gegenüber Sommerzeitwechseln, nur für UI (DatePicker, Charts).
    public func date(timeZone: TimeZone = LocalDate.zurich) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    public static func today() -> LocalDate { LocalDate(date: Date()) }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

extension LocalDate: Codable {
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = LocalDate(iso: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Ungültiges Datum \(s)"))
        }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }
}

/// Kalendermonat, z. B. 2026-11.
public struct YearMonth: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int

    public init(_ year: Int, _ month: Int) {
        let index = year * 12 + (month - 1)
        self.year = index / 12
        self.month = index % 12 + 1
    }

    public init(index: Int) { self.init(index / 12, index % 12 + 1) }

    public var index: Int { year * 12 + month - 1 }
    public var next: YearMonth { adding(1) }
    public var previous: YearMonth { adding(-1) }
    public func adding(_ months: Int) -> YearMonth { YearMonth(index: index + months) }
    public func months(until other: YearMonth) -> Int { other.index - index }

    public var numberOfDays: Int { LocalDate.daysIn(year: year, month: month) }
    public var firstDay: LocalDate { LocalDate(year, month, 1) }
    public var lastDay: LocalDate { LocalDate(year, month, numberOfDays) }

    public var description: String { String(format: "%04d-%02d", year, month) }

    public static let germanMonthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni",
                                          "Juli", "August", "September", "Oktober", "November", "Dezember"]
    public var displayName: String { "\(YearMonth.germanMonthNames[month - 1]) \(year)" }
    public var shortName: String { "\(YearMonth.germanMonthNames[month - 1].prefix(3)) \(year % 100)" }

    public init?(string: String) {
        let p = string.split(separator: "-")
        guard p.count == 2, let y = Int(p[0]), let m = Int(p[1]), (1...12).contains(m) else { return nil }
        self.init(y, m)
    }

    public static func current() -> YearMonth { LocalDate.today().yearMonth }

    public static func < (lhs: YearMonth, rhs: YearMonth) -> Bool { lhs.index < rhs.index }

    /// Alle Monate von `from` bis `to` (inklusive).
    public static func range(_ from: YearMonth, _ to: YearMonth) -> [YearMonth] {
        guard from <= to else { return [] }
        return (from.index...to.index).map { YearMonth(index: $0) }
    }
}

extension YearMonth: Codable {
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let ym = YearMonth(string: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Ungültiger Monat \(s)"))
        }
        self = ym
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// Leistungszeitraum (inklusive Start- und Endtag), z. B. Versicherungsperiode 01.01.–31.12.
public struct ServicePeriod: Hashable, Codable, Sendable {
    public var start: LocalDate
    public var end: LocalDate

    public init?(start: LocalDate, end: LocalDate) {
        guard start <= end else { return nil }
        self.start = start
        self.end = end
    }

    public static func month(_ ym: YearMonth) -> ServicePeriod {
        ServicePeriod(start: ym.firstDay, end: ym.lastDay)!
    }

    public static func year(_ y: Int) -> ServicePeriod {
        ServicePeriod(start: LocalDate(y, 1, 1), end: LocalDate(y, 12, 31))!
    }

    public var dayCount: Int { start.days(until: end) + 1 }
    public var months: [YearMonth] { YearMonth.range(start.yearMonth, end.yearMonth) }
    public var spansMultipleMonths: Bool { start.yearMonth != end.yearMonth }
    public var displayText: String { "\(start.swissFormatted)–\(end.swissFormatted)" }

    /// Gewicht je Monat = abgedeckte Tage / Tage des Monats.
    ///
    /// Ganze Kalendermonate erhalten exakt Gewicht 1. Eine Jahresprämie 01.01.–31.12. wird daher
    /// gleichmässig auf 12 Monate verteilt (CHF 1'200 → CHF 100 pro Monat), nicht tagesgenau
    /// (was Januar mit 31 Tagen höher gewichten würde). Angebrochene Monate werden anteilig gewichtet.
    public func monthWeights() -> [(month: YearMonth, weight: Decimal)] {
        months.map { ym in
            let first = max(start, ym.firstDay)
            let last = min(end, ym.lastDay)
            let covered = first.days(until: last) + 1
            return (ym, Decimal(covered) / Decimal(ym.numberOfDays))
        }
    }
}
