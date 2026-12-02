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
    /// Liquidität in Fremdwährungen (nicht umgerechnet – das macht die App mit aktuellen Kursen), z. B. ["USD": 500].
    public var foreignCash: [String: Decimal] = [:]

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
    static let saxoSymbolRX = RX(#"\b([A-Z0-9][A-Z0-9.\-]{0,11}):([a-z]{3,5}|X[A-Z]{3})\b"#, caseInsensitive: false)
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
                               "GELDKONTO", "CASH BALANCE", "BARGUTHABEN", "VERRECHNUNGSKONTO", "BARMITTEL", "VERFUEGBARE MITTEL", "KONTOSTAND"]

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
        var hasExchangeSymbol = false
        var cryptoSymbol: String?
        var section: AssetClass?
    }

    public static func parse(lines rawLines: [String], defaultCurrency: String = "CHF") -> PortfolioParseResult {
        let lines = rawLines.map { $0.replacingOccurrences(of: "\t", with: "  ") }
        var anchors: [Anchor] = []
        var header: ColumnHeader?
        var headerLineIndex = -1
        var currentSection: AssetClass?
        for (i, line) in lines.enumerated() {
            if let sec = AssetClassifier.sectionHeading(line) { currentSection = sec; continue }
            if let h = ColumnHeader.detect(in: line), h.quantity != nil { header = h; headerLineIndex = i; continue }
            var anchor = Anchor(lineIndex: i)
            anchor.section = currentSection
            if let isin = isinRX.matches(line).compactMap({ $0.groups[1] }).first(where: isValidISIN) { anchor.isin = isin }
            if let g = saxoSymbolRX.first(line), let sym = g[1], let ex = g[2] {
                // Unbekannte Börse: Position trotzdem behalten, nur ohne Ticker für Kursabfragen
                anchor.symbol = yahooSymbol(fromSaxo: sym, exchange: ex)
                anchor.hasExchangeSymbol = true
            }
            if anchor.isin == nil && !anchor.hasExchangeSymbol {
                let tokens = TextNormalizer.tokens(line)
                if let c = crypto.first(where: { entry in entry.names.contains { tokens.contains($0) } }),
                   numbers(in: line).count >= 2 {
                    anchor.cryptoSymbol = c.symbol
                }
            }
            guard anchor.isin != nil || anchor.hasExchangeSymbol || anchor.cryptoSymbol != nil else { continue }
            // ISIN und Kürzel derselben Position auf zwei Zeilen → ein Anker
            if let last = anchors.last, last.lineIndex == i - 1, numbers(in: lines[last.lineIndex]).count < 2, numbers(in: line).count < 2,
               (last.isin == nil) != (anchor.isin == nil) {
                anchors[anchors.count - 1].isin = last.isin ?? anchor.isin
                anchors[anchors.count - 1].symbol = last.symbol ?? anchor.symbol
                anchors[anchors.count - 1].hasExchangeSymbol = last.hasExchangeSymbol || anchor.hasExchangeSymbol
                continue
            }
            anchors.append(anchor)
        }
        let anchorLines = Set(anchors.map(\.lineIndex))

        var positions: [PositionRecord] = []
        var lowConfidence = 0
        var claimed = Set<Int>()
        for (k, anchor) in anchors.enumerated() {
            let previousAnchor = k > 0 ? anchors[k - 1].lineIndex : -1
            let nextAnchor = k + 1 < anchors.count ? anchors[k + 1].lineIndex : lines.count
            let block = numberBlock(for: anchor.lineIndex, lines: lines, lowerBound: max(previousAnchor, headerLineIndex),
                                    upperBound: nextAnchor, anchorLines: anchorLines, claimed: &claimed)
            let text = block.map { lines[$0] }.joined(separator: "  ")
            let nums = numbers(in: text)
            let rowCurrency = currencyRX.matches(text).compactMap { $0.groups[1] }.first ?? defaultCurrency
            var quantity: Decimal?
            var price: Decimal?
            var value: Decimal?
            var valueCurrency: String?
            var confident = false

            if rowCurrency != defaultCurrency, let quad = bestConvertedTuple(nums, currency: rowCurrency, base: defaultCurrency) {
                // Saxo & Co.: Kurs in Instrumentwährung, Marktwert in Referenzwährung (Menge × Kurs × Umrechnungskurs)
                quantity = quad.q
                price = quad.p
                value = quad.v
                valueCurrency = defaultCurrency
                confident = true
            } else if let triple = bestTriple(nums) {
                quantity = triple.q
                price = triple.p
                value = triple.v
                confident = true
            } else if let h = header, anchor.lineIndex > headerLineIndex, let row = block.first {
                // Spaltenzuordnung über die Überschriften
                let line = lines[row]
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
                quantity = quantity ?? nums.first(where: { $0 > 0 })
                value = value ?? nums.max()
                confident = false
            }
            guard let q = quantity, q > 0, let v = value, v > 0 else { continue }
            if !confident { lowConfidence += 1 }
            var symbol = anchor.symbol
            var currency = rowCurrency
            if let c = anchor.cryptoSymbol {
                symbol = "\(c)-\(currency)"
                currency = rowCurrency
            }
            positions.append(PositionRecord(name: name(for: anchor, block: block, lines: lines, lowerBound: max(previousAnchor, headerLineIndex)),
                                            isin: anchor.isin, symbol: symbol, quantity: q, price: price, marketValue: v, costBasis: nil,
                                            currency: currency, valueCurrency: valueCurrency, assetClassHint: anchor.section))
        }

        // Liquidität und Gesamtwert
        // Liquidität je Währung: Referenzwährung direkt, Fremdwährung umgerechnet (falls der Auszug den Gegenwert zeigt)
        // oder separat – nie ungeprüft addieren.
        var cash: Decimal?
        var foreignCash: [String: Decimal] = [:]
        for line in lines {
            let n = TextNormalizer.normalize(line)
            guard cashKeywords.contains(where: { n.contains($0) }), !n.hasPrefix("TOTAL") else { continue }
            let nums = numbers(in: line)
            guard let last = nums.last else { continue }
            let cur = currencyRX.matches(line).compactMap { $0.groups[1] }.first ?? defaultCurrency
            if cur == defaultCurrency { cash = (cash ?? 0) + last; continue }
            if nums.count >= 3, defaultCurrency == "CHF", let range = chfRateRange[cur], let first = nums.first,
               nums.dropFirst().dropLast().contains(where: { fx in
                   range.contains(fx.doubleValue) && abs((first * fx).doubleValue - last.doubleValue) <= max(abs(last.doubleValue) * 0.006, 0.02)
               }) {
                cash = (cash ?? 0) + last
            } else {
                foreignCash[cur, default: 0] += last
            }
        }
        let total = DocumentIdentifier.totalValue(lines: lines)?.value
        let sum = positions.compactMap(\.marketValue).reduce(Decimal(0), +)
        var notes: [String] = []
        var cashDerived = false
        var difference: Decimal?
        if !foreignCash.isEmpty {
            let list = foreignCash.keys.sorted().map { "\($0) \(MoneyFormat.string(foreignCash[$0]!))" }.joined(separator: ", ")
            notes.append("Liquidität in Fremdwährung: \(list) – wird mit aktuellem Kurs in die Referenzwährung umgerechnet.")
        }
        if let total, foreignCash.isEmpty {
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
        var result = PortfolioParseResult(positions: positions, cash: cash, cashIsDerived: cashDerived, total: total,
                                          difference: difference, notes: notes, confidence: confidence)
        result.foreignCash = foreignCash
        return result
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

    /// Sucht Stückzahl q, Kurs p und Wert v mit q × p ≈ v (Toleranz 0.6 %).
    /// Bevorzugt den grössten Wert, dann die kleinste Abweichung (z. B. aktueller Kurs statt Eröffnungskurs),
    /// dann Stückzahl vor Kurs.
    static func bestTriple(_ nums: [Decimal]) -> (q: Decimal, p: Decimal, v: Decimal)? {
        guard nums.count >= 3 else { return nil }
        var best: (q: Decimal, p: Decimal, v: Decimal, err: Double, ordered: Bool)?
        for (i, q) in nums.enumerated() where q > 0 {
            for (j, p) in nums.enumerated() where j != i && p > 0 {
                for (k, v) in nums.enumerated() where k != i && k != j && v > 0 {
                    let diff = abs((q * p).doubleValue - v.doubleValue)
                    guard diff <= max(v.doubleValue * 0.006, 0.02) else { continue }
                    let candidate = (q: q, p: p, v: v, err: diff / v.doubleValue, ordered: i < j)
                    if isBetter(candidate, than: best) { best = candidate }
                }
            }
        }
        return best.map { ($0.q, $0.p, $0.v) }
    }

    /// Plausible Umrechnungskurse (CHF je Einheit), damit der Umrechnungskurs nicht mit einem Kurs verwechselt wird.
    static let chfRateRange: [String: ClosedRange<Double>] = [
        "EUR": 0.75...1.25, "USD": 0.6...1.2, "GBP": 0.85...1.5, "JPY": 0.003...0.012, "CAD": 0.45...0.9, "AUD": 0.4...0.85,
        "SEK": 0.05...0.13, "NOK": 0.05...0.13, "DKK": 0.09...0.17, "HKD": 0.07...0.16, "SGD": 0.5...0.85
    ]

    /// Sucht Menge q, Kurs p (Instrumentwährung), Umrechnungskurs fx und Marktwert v (Referenzwährung) mit q × p × fx ≈ v.
    static func bestConvertedTuple(_ nums: [Decimal], currency: String, base: String = "CHF") -> (q: Decimal, p: Decimal, fx: Decimal, v: Decimal)? {
        guard nums.count >= 4 else { return nil }
        let range: ClosedRange<Double> = base == "CHF" ? (chfRateRange[currency] ?? 0.0001...10_000) : 0.0001...10_000
        var best: (q: Decimal, p: Decimal, v: Decimal, err: Double, ordered: Bool)?
        var bestFX: Decimal = 1
        for (f, fx) in nums.enumerated() where range.contains(fx.doubleValue) && fx != 1 {
            for (i, q) in nums.enumerated() where i != f && q > 0 {
                for (j, p) in nums.enumerated() where j != f && j != i && p > 0 {
                    for (k, v) in nums.enumerated() where k != f && k != i && k != j && v > 0 {
                        let diff = abs((q * p * fx).doubleValue - v.doubleValue)
                        guard diff <= max(v.doubleValue * 0.006, 0.02) else { continue }
                        let candidate = (q: q, p: p, v: v, err: diff / v.doubleValue, ordered: i < j)
                        if isBetter(candidate, than: best) { best = candidate; bestFX = fx }
                    }
                }
            }
        }
        return best.map { ($0.q, $0.p, bestFX, $0.v) }
    }

    private static func isBetter(_ c: (q: Decimal, p: Decimal, v: Decimal, err: Double, ordered: Bool),
                                 than best: (q: Decimal, p: Decimal, v: Decimal, err: Double, ordered: Bool)?) -> Bool {
        guard let b = best else { return true }
        if c.v != b.v { return c.v > b.v }
        if abs(c.err - b.err) > 1e-9 { return c.err < b.err }
        return c.ordered && !b.ordered
    }

    /// Zeilen mit den Zahlen einer Position. Steht die ISIN auf einer umbrochenen Namenszeile ohne Zahlen
    /// (Saxo: „Alcon Inc. (ISIN:“ / „CH0432492467)“), wird die nächstgelegene freie Zahlenzeile davor oder danach genommen.
    static func numberBlock(for anchorLine: Int, lines: [String], lowerBound: Int, upperBound: Int,
                            anchorLines: Set<Int>, claimed: inout Set<Int>) -> [Int] {
        func isStop(_ line: String) -> Bool {
            let n = TextNormalizer.normalize(line)
            return n.hasPrefix("TOTAL") || cashKeywords.contains(where: { n.contains($0) })
        }
        func usable(_ i: Int) -> Bool { !claimed.contains(i) && !anchorLines.contains(i) && numbers(in: lines[i]).count >= 2 }
        var block: [Int] = [anchorLine]
        if numbers(in: lines[anchorLine]).count >= 2 {
            // Fortsetzungszeilen nur mit Zahlen (keine neue Position mit eigenem Namen)
            var j = anchorLine + 1
            while j < min(upperBound, anchorLine + 4) {
                let l = lines[j]
                if isStop(l) || claimed.contains(j) || anchorLines.contains(j) { break }
                guard !numbers(in: l).isEmpty, letterCount(textPart(l)) < 3 else { break }
                block.append(j)
                j += 1
            }
        } else {
            var found: Int?
            var i = anchorLine - 1
            while i > lowerBound && i >= anchorLine - 2 {
                if anchorLines.contains(i) || isStop(lines[i]) { break }
                if usable(i) { found = i; break }
                i -= 1
            }
            if found == nil {
                var j = anchorLine + 1
                while j < min(upperBound, anchorLine + 4) {
                    if isStop(lines[j]) { break }
                    if usable(j) { found = j; break }
                    j += 1
                }
            }
            if let found { block.append(found) }
        }
        claimed.formUnion(block)
        return block
    }

    static func letterCount(_ s: String) -> Int { s.filter(\.isLetter).count }

    /// Text einer Zeile ohne Zahlen, ISIN, Kürzel, Währungen und Prozentzeichen.
    static func textPart(_ line: String) -> String {
        var t = cleaned(line)
        t = numberRX.replacingMatches(in: t, with: " ")
        t = currencyRX.replacingMatches(in: t, with: " ")
        t = t.replacingOccurrences(of: "%", with: " ")
        return t.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–·|:"))
    }

    static let isinLabelRX = RX(#"\(?\s*ISIN\s*:?\s*\)?"#, caseInsensitive: false)

    /// Entfernt Reste wie „(ISIN:“ und leere Klammern aus einem Namen.
    static func cleanName(_ s: String) -> String {
        var t = isinLabelRX.replacingMatches(in: s, with: " ")
        t = t.replacingOccurrences(of: "()", with: " ")
        if !t.contains("(") { t = t.replacingOccurrences(of: ")", with: " ") }
        if !t.contains(")") { t = t.replacingOccurrences(of: "(", with: " ") }
        return t.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–·|:,"))
    }

    static func name(for anchor: Anchor, block: [Int], lines: [String], lowerBound: Int) -> String {
        let own = cleanName(textPart(lines[anchor.lineIndex]))
        if letterCount(own) >= 3 { return own }
        // Umbrochener Name: Zeilen davor (ohne eine andere Position zu überschreiten), dann die Zahlenzeile
        var i = anchor.lineIndex - 1
        while i > lowerBound && i >= anchor.lineIndex - 3 {
            let t = cleanName(textPart(lines[i]))
            if letterCount(t) >= 3 { return t }
            i -= 1
        }
        for b in block where b != anchor.lineIndex {
            let t = cleanName(textPart(lines[b]))
            if letterCount(t) >= 3 { return t }
        }
        return anchor.isin ?? anchor.symbol ?? anchor.cryptoSymbol ?? "Position"
    }
}
