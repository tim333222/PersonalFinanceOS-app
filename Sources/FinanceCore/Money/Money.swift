import Foundation

/// Geldbetrag in kleinster Einheit (Rappen/Cents) als Ganzzahl.
///
/// Gleitkommazahlen sind für Geld ungeeignet (0.1 + 0.2 ≠ 0.3). Alle Summen, Verteilungen und
/// Vergleiche erfolgen exakt in Ganzzahlen; `Decimal` wird nur für Gewichte und Kurse verwendet.
public struct Money: Hashable, Codable, Comparable, Sendable, CustomStringConvertible {
    public var minorUnits: Int64
    public var currency: String

    public init(minorUnits: Int64, currency: String = "CHF") {
        self.minorUnits = minorUnits
        self.currency = currency.uppercased()
    }

    /// Rundet kaufmännisch (halbe Rappen von null weg) auf zwei Nachkommastellen.
    public init(_ value: Decimal, currency: String = "CHF") {
        self.init(minorUnits: Money.roundToMinor(value * 100), currency: currency)
    }

    public static func chf(_ value: Decimal) -> Money { Money(value, currency: "CHF") }
    public static func zero(_ currency: String = "CHF") -> Money { Money(minorUnits: 0, currency: currency) }

    static func roundToMinor(_ value: Decimal) -> Int64 {
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, 0, .plain)
        return NSDecimalNumber(decimal: result).int64Value
    }

    public var decimalValue: Decimal { Decimal(minorUnits) / 100 }
    public var doubleValue: Double { Double(minorUnits) / 100.0 }
    public var isZero: Bool { minorUnits == 0 }
    public var isNegative: Bool { minorUnits < 0 }
    public var isPositive: Bool { minorUnits > 0 }
    public var magnitude: Money { Money(minorUnits: abs(minorUnits), currency: currency) }

    public static prefix func - (m: Money) -> Money { Money(minorUnits: -m.minorUnits, currency: m.currency) }

    public static func + (lhs: Money, rhs: Money) -> Money {
        precondition(lhs.currency == rhs.currency, "Währungen dürfen nicht ohne Umrechnung addiert werden: \(lhs.currency) + \(rhs.currency)")
        return Money(minorUnits: lhs.minorUnits + rhs.minorUnits, currency: lhs.currency)
    }

    public static func - (lhs: Money, rhs: Money) -> Money { lhs + (-rhs) }
    public static func += (lhs: inout Money, rhs: Money) { lhs = lhs + rhs }
    public static func -= (lhs: inout Money, rhs: Money) { lhs = lhs - rhs }

    public func multiplied(by factor: Decimal) -> Money {
        Money(minorUnits: Money.roundToMinor(Decimal(minorUnits) * factor), currency: currency)
    }

    public static func < (lhs: Money, rhs: Money) -> Bool {
        precondition(lhs.currency == rhs.currency, "Vergleich verschiedener Währungen")
        return lhs.minorUnits < rhs.minorUnits
    }

    public static func sum<S: Sequence>(_ values: S, currency: String = "CHF") -> Money where S.Element == Money {
        values.reduce(Money.zero(currency)) { $0 + $1 }
    }

    /// Verteilt den Betrag exakt nach Gewichten (Methode der grössten Reste).
    /// Die Summe der Teile entspricht immer exakt dem Ausgangsbetrag – kein Rappen geht verloren.
    public func allocate(weights: [Decimal]) -> [Money] {
        guard !weights.isEmpty else { return [] }
        let total = weights.reduce(Decimal(0), +)
        guard total > 0 else {
            return [self] + Array(repeating: Money.zero(currency), count: weights.count - 1)
        }
        let sign: Int64 = minorUnits < 0 ? -1 : 1
        let absolute = abs(minorUnits)
        var parts: [Int64] = []
        var remainders: [(index: Int, rest: Decimal)] = []
        for (i, w) in weights.enumerated() {
            var exact = Decimal(absolute) * w / total
            var floor = Decimal()
            NSDecimalRound(&floor, &exact, 0, .down)
            parts.append(NSDecimalNumber(decimal: floor).int64Value)
            remainders.append((i, exact - floor))
        }
        var left = absolute - parts.reduce(0, +)
        let order = remainders.sorted { $0.rest != $1.rest ? $0.rest > $1.rest : $0.index < $1.index }
        var cursor = 0
        while left > 0 {
            parts[order[cursor % order.count].index] += 1
            left -= 1
            cursor += 1
        }
        return parts.map { Money(minorUnits: $0 * sign, currency: currency) }
    }

    public var description: String { formatted() }
}

// MARK: - Formatierung (Schweizer Schreibweise: CHF 1'234.50)

public enum MoneyFormat {
    public static func string(_ value: Decimal, fractionDigits: Int = 2) -> String {
        let negative = value < 0
        var absValue = negative ? -value : value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &absValue, fractionDigits, .plain)
        let raw = NSDecimalNumber(decimal: rounded).stringValue // POSIX-Darstellung "1234.5"
        let pieces = raw.split(separator: ".", omittingEmptySubsequences: false)
        let intPart = String(pieces[0])
        var frac = pieces.count > 1 ? String(pieces[1]) : ""
        while frac.count < fractionDigits { frac += "0" }
        var grouped = ""
        for (i, ch) in intPart.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { grouped.append("'") }
            grouped.append(ch)
        }
        let integer = String(grouped.reversed())
        let body = fractionDigits > 0 ? "\(integer).\(frac)" : integer
        return negative ? "−\(body)" : body
    }
}

public extension Money {
    func formatted(currencyCode: Bool = true, signed: Bool = false, fractionDigits: Int = 2) -> String {
        var body = MoneyFormat.string(decimalValue, fractionDigits: fractionDigits)
        if signed && minorUnits > 0 { body = "+" + body }
        return currencyCode ? "\(currency) \(body)" : body
    }

    /// Kompakte Darstellung ohne Rappen für grosse Kennzahlen.
    var compact: String { formatted(fractionDigits: 0) }
}

public extension Decimal {
    var doubleValue: Double { NSDecimalNumber(decimal: self).doubleValue }

    func rounded(_ digits: Int) -> Decimal {
        var input = self
        var result = Decimal()
        NSDecimalRound(&result, &input, digits, .plain)
        return result
    }

    func percentString(digits: Int = 1) -> String {
        MoneyFormat.string(self * 100, fractionDigits: digits) + " %"
    }
}

// MARK: - Währungsumrechnung

/// Umrechnung in die Basiswährung. Fehlt ein Kurs, wird *nicht* geraten:
/// `convert` liefert `nil` und der Aufrufer meldet den Betrag als „nicht umrechenbar“.
public struct CurrencyConverter: Sendable {
    public let baseCurrency: String
    /// 1 Einheit Fremdwährung = `rate` Einheiten Basiswährung.
    public private(set) var rates: [String: Decimal]
    public private(set) var rateDates: [String: LocalDate]

    public init(baseCurrency: String = "CHF", rates: [String: Decimal] = [:], rateDates: [String: LocalDate] = [:]) {
        self.baseCurrency = baseCurrency
        self.rates = rates
        self.rateDates = rateDates
    }

    public mutating func setRate(_ currency: String, _ rate: Decimal, date: LocalDate?) {
        rates[currency.uppercased()] = rate
        if let date { rateDates[currency.uppercased()] = date }
    }

    public func convert(_ money: Money) -> Money? {
        if money.currency == baseCurrency { return money }
        guard let rate = rates[money.currency] else { return nil }
        return Money(money.decimalValue * rate, currency: baseCurrency)
    }
}

/// Summiert Beträge in die Basiswährung und merkt sich, was nicht umgerechnet werden konnte.
public struct MoneyAccumulator: Sendable {
    public let converter: CurrencyConverter
    public private(set) var total: Money
    public private(set) var unconvertible: [Money] = []

    public init(converter: CurrencyConverter) {
        self.converter = converter
        self.total = .zero(converter.baseCurrency)
    }

    public mutating func add(_ money: Money) {
        if let converted = converter.convert(money) {
            total += converted
        } else {
            unconvertible.append(money)
        }
    }
}
