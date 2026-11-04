import Foundation

public struct PortfolioParseResult: Sendable {
    public var positions: [PositionRecord]
    /// Liquidität im Depot (ausgewiesen oder aus Differenz zum Gesamtwert).
    public var cash: Decimal?
    public var cashIsDerived: Bool
    /// Gesamtwert gemäss Auszug.
    public var total: Decimal?
    /// Summe Positionen + Liquidität minus Gesamtwert (0 = stimmt).
    public var difference: Decimal?
    public var notes: [String]
    public var confidence: Confidence

    public var isConsistent: Bool { (difference.map { abs($0.doubleValue) } ?? 0) <= max((total?.doubleValue ?? 0) * 0.01, 1) }
}

/// Liest Wertschriftenpositionen aus dem Text von Depot- und Vermögensauszügen (Saxo, Yuh, Swissquote, Banken …).
///
/// Vorgehen je Position:
/// 1. Anker: gültige ISIN (mit Prüfziffer), Saxo-Kürzel („VWRL:xswx“) oder Kryptowährung.
/// 2. Alle Zahlen der Zeile(n) einsammeln (Daten, ISIN und Prozentwerte ausgeschlossen).
/// 3. Stückzahl, Kurs und Marktwert bestimmen: das Zahlentripel mit Stückzahl × Kurs ≈ Marktwert.
///    Klappt das nicht (z. B. Kurs in USD, Wert in CHF), helfen die Spaltenüberschriften.
/// 4. Kontrolle: Summe aller Positionen (+ Liquidität) gegen den Gesamtwert des Auszugs.
public enum PortfolioTextParser {

    static let isinRX = RX(#"\b([A-Z]{2}[A-Z0-9]{9}[0-9])\b"#, caseInsensitive: false)
    static let saxoSymbolRX = RX(#"\b([A-Z0-9][A-Z0-9.\-]{0,11}):([a-z]{3,5})\b"#, caseInsensitive: false)
    static let numberRX = RX(#"(?<![\w.,'’])-?\d{1,3}(?:['’]\d{3})+(?:[.,]\d+)?(?![\w%'’]|[.,]\d)|(?<![\w.,'’])-?\d+(?:[.,]\d+)?(?![\w%'’]|[.,]\d)"#)
    static let currencyRX = RX(#"\b(CHF|USD|EUR|GBP|JPY|CAD|AUD|SEK|NOK|DKK|HKD|SGD)\b"#, caseInsensitive: false)

    /// Saxo-Börsenkürzel → Yahoo-Suffix.
    static let exchangeSuffix: [String: String] = [
        "xswx": ".SW", "xvtx": ".SW", "xbrn": ".SW", "xnas": "", "xnys": "", "arcx": "", "bats": "", "xase": "", "xngs": "",
        "xetr": ".DE", "xfra": ".F", "xlon": ".L", "xams": ".AS", "xpar": ".PA", "xmil": ".MI", "xmad": ".MC", "xbru": ".BR",
        "xsto": ".ST", "xhel": ".HE", "xcse": ".CO", "xosl": ".OL", "xwbo": ".VI", "xtse": ".TO", "xasx": ".AX", "xhkg": ".HK", "xtks": ".T"
    ]

    static let crypto: [(names: [String], symbol: String)] = [
        (["BITCOIN", "BTC"], "BTC"), (["ETHEREUM", "ETH"], "ETH"), (["SOLANA", "SOL"], "SOL"), (["CARDANO", "ADA"], "ADA"),
        (["RIPPLE", "XRP"], "XRP"), (["POLKADOT", "DOT"], "DOT"), (["LITECOIN", "LTC"], "LTC"), (["CHAINLINK", "LINK"], "LINK"),
        (["AVALANCHE", "AVAX"], "AVAX"), (["DOGECOIN", "DOGE"], "DOGE"), (["POLYGON", "MATIC"], "MATIC")
    ]

    static let cashKeywords = ["CASH", "LIQUIDITAET", "LIQUIDITAT", "KONTOSALDO", "KASSENBESTAND", "VERFUEGBARES GUTHABEN",
                               "GELDKONTO", "CASH BALANCE", "BARGUTHABEN", "VERRECHNUNGSKONTO"]

    /// ISIN-Prüfziffer (Luhn über die in Ziffern umgewandelten Zeichen).
    public static func isValidISIN(_ isin: String) -> Bool {
        guard isin.count == 12, isin.prefix(2).allSatisfy({ $0.isLetter }) else { return false }
        var digits = ""
        for ch in isin.uppercased() {
            if let d = ch.wholeNumberValue { digits += String(d) }
            else if let a = ch.asciiValue, a >= 65, a <= 90 { digits += String(Int(a) - 55) }
            else { return false }
        }
        var sum = 0
        for (i, ch) in digits.reversed().enumerated() {
            var d = ch.wholeNumberValue ?? 0
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }

    public static func yahooSymbol(fromSaxo symbol: String, exchange: String) -> String? {
        guard let suffix = exchangeSuffix[exchange.lowercased()] else { return nil }
        return symbol.uppercased() + suffix
    }

    struct Anchor {
        let lineIndex: Int
        var isin: String?
        var symbol: String?
        var cryptoSymbol: String?
    }

    public static func parse(lines rawLines: [String], defaultCurrency: String = "CHF") -> PortfolioParseResult {
        let lines = rawLines.map { $0.replacingOccurrences(of: "\t", with: "  ") }
        var anchors: [Anchor] = []
        var header: ColumnHeader?
        var headerLineIndex = -1
        for (i, line) in lines.enumerated() {
            if let h = ColumnHeader.detect(in: line), h.quantity != nil { header = h; headerLineIndex = i; continue }
            var anchor = Anchor(lineIndex: i)
            if let isin = isinRX.matches(line).compactMap({ $0.groups[1] }).first(where: isValidISIN) { anchor.isin = isin }
            if let g = saxoSymbolRX.first(line), let sym = g[1], let ex = g[2], let y = yahooSymbol(fromSaxo: sym, exchange: ex) {
                anchor.symbol = y
            }
            if anchor.isin == nil && anchor.symbol == nil {
                let tokens = TextNormalizer.tokens(line)
                if let c = crypto.first(where: { entry in entry.names.contains { tokens.contains($0) } }),
                   numbers(in: line).count >= 2 {
                    anchor.cryptoSymbol = c.symbol
                }
            }
            if anchor.isin != nil || anchor.symbol != nil || anchor.cryptoSymbol != nil { anchors.append(anchor) }
        }

        var positions: [PositionRecord] = []
        var lowConfidence = 0
        for (k, anchor) in anchors.enumerated() {
            // Block: Ankerzeile + folgende Zeilen bis zum nächsten Anker (max. 3), sofern sie Zahlen enthalten
            let nextAnchor = k + 1 < anchors.count ? anchors[k + 1].lineIndex : lines.count
            var block = [lines[anchor.lineIndex]]
            var j = anchor.lineIndex + 1
            while j < min(nextAnchor, anchor.lineIndex + 4) {
                let l = lines[j]
                let n = TextNormalizer.normalize(l)
                if n.hasPrefix("TOTAL") || cashKeywords.contains(where: { n.contains($0) }) { break }
                if !numbers(in: l).isEmpty { block.append(l) } else { break }
                j += 1
            }
            let text = block.joined(separator: "  ")
            let nums = numbers(in: text)
            var quantity: Decimal?
            var price: Decimal?
            var value: Decimal?
            var confident = false

            if let triple = bestTriple(nums) {
                quantity = triple.q
                price = triple.p
                value = triple.v
                confident = true
            } else if let h = header, anchor.lineIndex > headerLineIndex {
                // Spaltenzuordnung über die Überschriften (Anker-Zeile)
                let line = lines[anchor.lineIndex]
                for m in numberRX.matches(cleaned(line)) {
                    guard let v = parseNumber(m.groups[0] ?? "") else { continue }
                    let c = m.range.location + m.range.length / 2
                    let cols: [(Int, Int?)] = [(0, h.quantity), (1, h.price), (2, h.value)]
                    guard let role = cols.compactMap({ r -> (Int, Int)? in r.1.map { (r.0, abs($0 - c)) } }).min(by: { $0.1 < $1.1 })?.0 else { continue }
                    switch role { case 0: quantity = quantity ?? v; case 1: price = price ?? v; default: value = v }
                }
            }
            if quantity == nil || value == nil {
                // Rückfall: erste Zahl = Stückzahl, grösste Zahl = Marktwert
                quantity = quantity ?? nums.first
                value = value ?? nums.max()
                confident = false
            }
            guard let q = quantity, q > 0, let v = value, v > 0 else { continue }
            if !confident { lowConfidence += 1 }
            let currencies = currencyRX.matches(text).compactMap { $0.groups[1] }
            var symbol = anchor.symbol
            var currency = currencies.last ?? defaultCurrency
            if let c = anchor.cryptoSymbol {
                symbol = "\(c)-\(currency)"
                currency = currencies.last ?? defaultCurrency
            }
            positions.append(PositionRecord(name: name(for: anchor, lines: lines), isin: anchor.isin, symbol: symbol, quantity: q,
                                            price: price, marketValue: v, costBasis: nil, currency: currency))
        }

        // Liquidität und Gesamtwert
        var cash: Decimal?
        for line in lines {
            let n = TextNormalizer.normalize(line)
            guard cashKeywords.contains(where: { n.contains($0) }), !n.hasPrefix("TOTAL") else { continue }
            if let last = StatementTextParser.amount.matches(line).compactMap({ NumberParser.parse($0.groups[0] ?? "") }).last {
                cash = (cash ?? 0) + last
            }
        }
        let total = DocumentIdentifier.totalValue(lines: lines)?.value
        let sum = positions.compactMap(\.marketValue).reduce(Decimal(0), +)
        var notes: [String] = []
        var cashDerived = false
        var difference: Decimal?
        if let total {
            if cash == nil, total > sum, sum > 0, (total - sum) / total < Decimal(string: "0.5")! {
                cash = total - sum
                cashDerived = true
                notes.append("Liquidität \(MoneyFormat.string(total - sum)) aus Differenz zum Gesamtwert abgeleitet.")
            }
            difference = sum + (cash ?? 0) - total
        }
        if positions.isEmpty {
            notes.append("Keine Wertschriftenpositionen gefunden.")
        } else if let d = difference {
            notes.append(abs(d.doubleValue) <= max((total?.doubleValue ?? 0) * 0.01, 1)
                         ? "Kontrolle bestanden: \(positions.count) Positionen ergeben den Gesamtwert des Auszugs."
                         : "Summe der Positionen weicht um \(MoneyFormat.string(d)) vom Gesamtwert ab – bitte prüfen.")
        }
        let confidence: Confidence = positions.isEmpty ? .low
            : (lowConfidence == 0 && (difference.map { abs($0.doubleValue) <= max((total?.doubleValue ?? 0) * 0.01, 1) } ?? false) ? .high
               : (lowConfidence <= positions.count / 3 ? .medium : .low))
        return PortfolioParseResult(positions: positions, cash: cash, cashIsDerived: cashDerived, total: total,
                                    difference: difference, notes: notes, confidence: confidence)
    }

    // MARK: Hilfen

    /// Entfernt ISINs, Saxo-Kürzel und Datumsangaben, damit deren Ziffern nicht als Zahlen gelten.
    static func cleaned(_ text: String) -> String {
        var t = isinRX.blankingMatches(in: text)
        t = saxoSymbolRX.blankingMatches(in: t)
        t = StatementTextParser.anyDate.blankingMatches(in: t)
        return t
    }

    static func parseNumber(_ s: String) -> Decimal? {
        let t = s.replacingOccurrences(of: "’", with: "'")
        if t.contains(",") && !t.contains(".") && t.split(separator: ",").last?.count != 3 {
            return NumberParser.parse(t, style: .commaDecimal)
        }
        return NumberParser.parse(t, style: .dotDecimal)
    }

    static func numbers(in text: String) -> [Decimal] {
        numberRX.matches(cleaned(text)).compactMap { parseNumber($0.groups[0] ?? "") }
    }

    /// Sucht Stückzahl q, Kurs p und Wert v mit q × p ≈ v (Toleranz 0.6 %). Bevorzugt den grössten Wert.
    static func bestTriple(_ nums: [Decimal]) -> (q: Decimal, p: Decimal, v: Decimal)? {
        guard nums.count >= 3 else { return nil }
        var best: (q: Decimal, p: Decimal, v: Decimal)?
        for (i, q) in nums.enumerated() where q > 0 {
            for (j, p) in nums.enumerated() where j != i && p > 0 {
                for (k, v) in nums.enumerated() where k != i && k != j && v > 0 {
                    let product = (q * p).doubleValue
                    let tolerance = max(v.doubleValue * 0.006, 0.02)
                    guard abs(product - v.doubleValue) <= tolerance else { continue }
                    // Stückzahl steht in der Regel vor dem Kurs
                    let better = best == nil || v > best!.v || (v == best!.v && i < j)
                    if better { best = (q, p, v) }
                }
            }
        }
        return best
    }

    static func name(for anchor: Anchor, lines: [String]) -> String {
        func textPart(_ line: String) -> String {
            var t = cleaned(line)
            t = numberRX.replacingMatches(in: t, with: " ")
            t = currencyRX.replacingMatches(in: t, with: " ")
            t = t.replacingOccurrences(of: "%", with: " ")
            return t.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–·|:"))
        }
        let own = textPart(lines[anchor.lineIndex])
        if own.count >= 4 { return own }
        if anchor.lineIndex > 0 {
            let previous = textPart(lines[anchor.lineIndex - 1])
            if previous.count >= 4 && numbers(in: lines[anchor.lineIndex - 1]).isEmpty { return previous }
        }
        return anchor.isin ?? anchor.symbol ?? anchor.cryptoSymbol ?? "Position"
    }
}
