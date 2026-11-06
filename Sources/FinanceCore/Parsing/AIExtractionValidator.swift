import Foundation

/// Rohbuchung, wie sie eine KI aus einem Textausschnitt liefert (alles als Text, genau wie im Dokument).
public struct RawBooking: Hashable, Sendable {
    public var date: String
    public var text: String
    public var amount: String
    public var isCredit: Bool
    public var balance: String?

    public init(date: String, text: String, amount: String, isCredit: Bool, balance: String? = nil) {
        self.date = date
        self.text = text
        self.amount = amount
        self.isCredit = isCredit
        self.balance = balance
    }
}

/// Rohposition aus einem Depotauszug.
public struct RawPosition: Hashable, Sendable {
    public var name: String
    public var isin: String?
    public var quantity: String
    public var price: String?
    public var value: String
    public var currency: String?

    public init(name: String, isin: String?, quantity: String, price: String?, value: String, currency: String?) {
        self.name = name
        self.isin = isin
        self.quantity = quantity
        self.price = price
        self.value = value
        self.currency = currency
    }
}

/// Teilt einen Auszug in Abschnitte, die in das Kontextfenster des lokalen Modells passen.
/// Schnitte erfolgen nur vor Zeilen, die mit einem Datum beginnen (keine Buchung wird zerrissen).
/// Die Spaltenüberschrift wird jedem Abschnitt vorangestellt, damit die Spaltenbedeutung erhalten bleibt.
public enum StatementChunker {
    public static func chunks(lines: [String], maxCharacters: Int = 1800) -> [String] {
        let cleaned = lines.map { $0.replacingOccurrences(of: #"\s{3,}"#, with: "   ", options: .regularExpression) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let header = cleaned.first { ColumnHeader.detect(in: $0)?.hasSignColumns == true || ColumnHeader.detect(in: $0)?.quantity != nil }
        var result: [String] = []
        var current: [String] = []
        var size = 0
        for line in cleaned {
            let startsRecord = StatementTextParser.leadingDate.first(line) != nil
            if startsRecord && size + line.count > maxCharacters && !current.isEmpty {
                result.append(compose(header, current))
                current = []
                size = 0
            }
            current.append(line)
            size += line.count + 1
        }
        if !current.isEmpty { result.append(compose(header, current)) }
        return result
    }

    static func compose(_ header: String?, _ lines: [String]) -> String {
        guard let header, lines.first != header else { return lines.joined(separator: "\n") }
        return (["[Spalten] " + header] + lines).joined(separator: "\n")
    }
}

/// Prüft KI-Ergebnisse streng gegen den Originaltext. Alles, was nicht belegbar ist, wird verworfen.
public enum AIExtractionValidator {

    /// Nur Ziffern (für den Vergleich „steht dieser Betrag so im Text?“).
    static func digits(_ s: String) -> String { s.filter(\.isNumber) }

    /// Steht die Zahl wörtlich im Text? Vergleich über Ziffernfolgen mit Wortgrenzen.
    static func appears(_ number: String, in text: String) -> Bool {
        let d = digits(number)
        guard d.count >= 2 else { return false }
        let tokens = text.components(separatedBy: CharacterSet.whitespaces.union(.newlines))
        return tokens.contains { digits($0) == d }
    }

    /// Steht dieses Datum in irgendeiner üblichen Schreibweise im Text?
    static func dateAppears(_ date: LocalDate, in source: String) -> Bool {
        let n = TextNormalizer.normalize(source)
        let months = ["JANUAR", "FEBRUAR", "MAERZ", "APRIL", "MAI", "JUNI", "JULI", "AUGUST", "SEPTEMBER", "OKTOBER", "NOVEMBER", "DEZEMBER"]
        let forms = [String(format: "%02d.%02d.", date.day, date.month), "\(date.day).\(date.month).", String(format: "%d.%02d.", date.day, date.month)]
        if forms.contains(where: { source.contains($0) }) { return true }
        let monthName = months[date.month - 1]
        return n.contains("\(date.day) \(monthName)") || n.contains("\(date.day) \(monthName.prefix(3))")
    }

    public static func bookings(_ raw: [RawBooking], source: String, currency: String = "CHF", lenientDates: Bool = false) -> (records: [ParsedRecord], rejected: Int) {
        var out: [ParsedRecord] = []
        var rejected = 0
        var seen = Set<String>()
        for (i, b) in raw.enumerated() {
            guard let date = DateParser.parse(b.date.trimmingCharacters(in: .whitespaces), format: .dmyDot),
                  source.contains(b.date.trimmingCharacters(in: .whitespaces)) || (lenientDates && dateAppears(date, in: source)),
                  let value = NumberParser.parse(b.amount), value != 0,
                  appears(b.amount, in: source) else {
                rejected += 1
                continue
            }
            let magnitude = value < 0 ? -value : value
            let text = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if BalanceLineDetector.isBalanceLine(text) { continue }   // Kontostand ist keine Buchung
            let key = "\(date.iso)|\(magnitude)|\(TextNormalizer.normalize(text).prefix(12))"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            var record = ParsedRecord(rowNumber: i + 1, bookingDate: date, amount: b.isCredit ? magnitude : -magnitude, currency: currency,
                                      counterparty: text, purpose: text, raw: ["KI": "\(b.date) \(text) \(b.amount)"])
            if let bal = b.balance, appears(bal, in: source), let v = NumberParser.parse(bal) { record.balance = v }
            out.append(record)
        }
        return (out, rejected)
    }

    public static func positions(_ raw: [RawPosition], source: String, defaultCurrency: String = "CHF") -> (positions: [PositionRecord], rejected: Int) {
        var out: [PositionRecord] = []
        var rejected = 0
        for p in raw {
            guard let q = NumberParser.parse(p.quantity), q > 0, appears(p.quantity, in: source) || q < 10 && source.contains(p.quantity),
                  let v = NumberParser.parse(p.value), v > 0, appears(p.value, in: source) else {
                rejected += 1
                continue
            }
            var isin = p.isin?.uppercased().trimmingCharacters(in: .whitespaces)
            if let i = isin, !(PortfolioTextParser.isValidISIN(i) && source.uppercased().contains(i)) { isin = nil }
            var price = p.price.flatMap { NumberParser.parse($0) }
            if let pr = price {
                // Stückzahl × Kurs muss den Wert ergeben (Toleranz 1 %, sonst Kurs in anderer Währung → verwerfen)
                if abs((q * pr - v).doubleValue) > max(v.doubleValue * 0.01, 0.05) { price = nil }
            }
            let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { rejected += 1; continue }
            let currency = p.currency.map { $0.uppercased() }.flatMap { $0.count == 3 ? $0 : nil } ?? defaultCurrency
            out.append(PositionRecord(name: name, isin: isin, symbol: nil, quantity: q, price: price, marketValue: v, costBasis: nil, currency: currency))
        }
        return (out, rejected)
    }

    /// Abstimmung für beliebige Buchungslisten (für den Vergleich Regeln vs. KI).
    public static func reconciliation(records: [ParsedRecord], meta: StatementMeta?, creditCard: Bool) -> Reconciliation? {
        guard let open = meta?.openingBalance, let close = meta?.closingBalance else { return nil }
        let parsed = records.compactMap(\.amount).reduce(Decimal(0), +)
        return Reconciliation(expectedDelta: creditCard ? open - close : close - open, parsedDelta: parsed)
    }
}
