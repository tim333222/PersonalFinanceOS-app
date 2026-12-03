import Foundation

/// Ein Zeichen (oder ein OCR-Wort) mit seiner Position auf der Seite.
/// Koordinaten in Punkt, y wächst nach oben (PDF-Konvention).
public struct Glyph: Hashable, Sendable {
    public let text: String
    public let minX: Double
    public let maxX: Double
    public let midY: Double
    public let height: Double

    public init(text: String, minX: Double, maxX: Double, midY: Double, height: Double) {
        self.text = text
        self.minX = minX
        self.maxX = maxX
        self.midY = midY
        self.height = height
    }
}

/// Baut aus Zeichenpositionen wieder echte Tabellenzeilen auf.
///
/// PDF-Text wird von macOS oft spaltenweise geliefert (Datum, Text, Betrag in getrennten Zeilen).
/// Hier werden alle Zeichen nach ihrer Höhe zu Zeilen gruppiert, von links nach rechts sortiert und
/// spaltengetreu in ein Zeichenraster gesetzt. Dadurch bleibt erhalten, unter welcher Spaltenüberschrift
/// („Belastung“, „Gutschrift“, „Saldo“) ein Betrag steht – die Grundlage für zuverlässige Vorzeichen.
public enum LayoutRenderer {

    /// - Parameters:
    ///   - pointsPerColumn: Rasterbreite (2.5 pt ≈ halbe Zeichenbreite bei 10 pt Schrift).
    ///   - glyphsAreWords: Eingabe sind bereits ganze Wörter (PDF-Wörter, OCR-Textstücke) – zwischen ihnen
    ///     steht immer mindestens ein Leerzeichen.
    public static func lines(from glyphs: [Glyph], pointsPerColumn: Double = 2.5, glyphsAreWords: Bool = false) -> [String] {
        let visible = glyphs.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.height > 0 }
        guard !visible.isEmpty else { return [] }
        let heights = visible.map(\.height).sorted()
        let typical = max(heights[heights.count / 2], 1)

        // 1. Zeilen: von oben nach unten, Toleranz = halbe typische Zeichenhöhe
        let sorted = visible.sorted { $0.midY > $1.midY }
        var rows: [[Glyph]] = []
        var rowY: [Double] = []
        for g in sorted {
            if let last = rowY.last, abs(last - g.midY) <= typical * 0.5 {
                rows[rows.count - 1].append(g)
                // laufender Mittelwert, damit leicht versetzte Zeichen derselben Zeile zugeordnet bleiben
                let n = Double(rows[rows.count - 1].count)
                rowY[rowY.count - 1] = last + (g.midY - last) / n
            } else {
                rows.append([g])
                rowY.append(g.midY)
            }
        }

        // 2. Je Zeile: Wörter bilden und spaltengetreu platzieren
        return rows.map { row in
            let glyphs = row.sorted { $0.minX < $1.minX }
            var words: [(text: String, minX: Double)] = []
            var current = ""
            var currentMinX = 0.0
            var lastMaxX = -Double.infinity
            for g in glyphs {
                let gap = g.minX - lastMaxX
                if current.isEmpty {
                    current = g.text
                    currentMinX = g.minX
                } else if !glyphsAreWords && gap < typical * 0.25 {
                    current += g.text
                } else {
                    words.append((current, currentMinX))
                    current = g.text
                    currentMinX = g.minX
                }
                lastMaxX = max(lastMaxX, g.maxX)
            }
            if !current.isEmpty { words.append((current, currentMinX)) }

            var line = ""
            for word in words {
                let column = Int((word.minX / pointsPerColumn).rounded(.down))
                if column > line.count {
                    line += String(repeating: " ", count: column - line.count)
                } else if !line.isEmpty {
                    line += " "
                }
                line += word.text
            }
            return line.trimmingCharacters(in: .whitespaces).isEmpty ? "" : line.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        }
        .filter { !$0.isEmpty }
    }
}

/// Spaltenpositionen einer Kopfzeile (Zeichen-Offsets im gerenderten Text).
public struct ColumnHeader: Hashable, Sendable {
    public var debit: Int?
    public var credit: Int?
    public var amount: Int?
    public var balance: Int?
    public var quantity: Int?
    public var price: Int?
    public var value: Int?

    public var hasSignColumns: Bool { debit != nil && credit != nil }

    static let debitWords = ["BELASTUNG", "BELASTUNGEN", "LASTSCHRIFT", "SOLL", "DEBIT", "AUSGANG", "AUSGANGE", "ZAHLUNGSAUSGANG", "MONEY OUT", "PAID OUT"]
    static let creditWords = ["GUTSCHRIFT", "GUTSCHRIFTEN", "HABEN", "CREDIT", "EINGANG", "EINGANGE", "ZAHLUNGSEINGANG", "MONEY IN", "PAID IN"]
    static let amountWords = ["BETRAG", "AMOUNT", "MONTANT"]
    static let balanceWords = ["SALDO", "BALANCE", "KONTOSTAND", "SOLDE"]
    static let quantityWords = ["ANZAHL", "MENGE", "STUCK", "STUECK", "STK", "QUANTITY", "BESTAND", "NOMINAL", "ANTEILE"]
    static let priceWords = ["KURS", "PREIS", "PRICE", "MARKTPREIS", "AKTUELLER"]
    static let valueWords = ["MARKTWERT", "WERT", "VALUE", "BEWERTUNG", "POSITIONSWERT", "GESAMTWERT"]

    /// Erkennt eine Kopfzeile und liefert die Mitte jeder erkannten Spaltenüberschrift.
    public static func detect(in line: String) -> ColumnHeader? {
        let upper = TextNormalizer.foldUmlauts(line.uppercased())
        func center(_ words: [String]) -> Int? {
            for w in words {
                if let r = upper.range(of: "\\b\(w)\\b", options: .regularExpression) {
                    let start = upper.distance(from: upper.startIndex, to: r.lowerBound)
                    return start + w.count / 2
                }
            }
            return nil
        }
        var h = ColumnHeader()
        h.debit = center(debitWords)
        h.credit = center(creditWords)
        h.amount = center(amountWords)
        h.balance = center(balanceWords)
        h.quantity = center(quantityWords)
        h.price = center(priceWords)
        h.value = center(valueWords)
        let signHeader = h.debit != nil && h.credit != nil
        let positionHeader = h.quantity != nil && (h.value != nil || h.price != nil)
        return signHeader || positionHeader ? h : nil
    }
}
