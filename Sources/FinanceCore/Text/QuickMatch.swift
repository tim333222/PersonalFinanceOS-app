import Foundation

/// Unscharfe Suche für die Befehlspalette (⌘K): „budg“ findet „Budget“, „kk“ findet „Krankenkasse“,
/// „säule“ findet „Säule 3a“ – unabhängig von Gross-/Kleinschreibung und Umlauten.
/// Höherer Wert = besserer Treffer; `nil` = kein Treffer.
public enum QuickMatch {
    public static func score(_ query: String, in text: String) -> Int? {
        let q = TextNormalizer.normalize(query)
        guard !q.isEmpty else { return 0 }
        let t = TextNormalizer.normalize(text)
        guard !t.isEmpty else { return nil }
        if t == q { return 1000 }
        if t.hasPrefix(q) { return 800 }
        let words = t.split(separator: " ")
        if words.contains(where: { $0.hasPrefix(q) }) { return 600 }
        if t.contains(q) { return 400 }
        let queryWords = q.split(separator: " ")
        if queryWords.count > 1, queryWords.allSatisfy({ qw in words.contains { $0.hasPrefix(qw) } }) { return 300 }
        // Anfangsbuchstaben: „kk“ → „Kranken-Kasse“ nur über Wortanfänge, „nv“ → „Netto Vermögen“
        let initials = String(words.compactMap(\.first))
        let compactQuery = q.replacingOccurrences(of: " ", with: "")
        if compactQuery.count >= 2, initials.hasPrefix(compactQuery) { return 250 }
        // Buchstaben in der richtigen Reihenfolge (mindestens 3), je kompakter desto besser
        guard compactQuery.count >= 3 else { return nil }
        let chars = Array(t)
        var index = 0
        var first: Int?
        for c in compactQuery {
            while index < chars.count && chars[index] != c { index += 1 }
            guard index < chars.count else { return nil }
            if first == nil { first = index }
            index += 1
        }
        let span = index - (first ?? 0)
        return max(1, 200 - (span - compactQuery.count) * 10)
    }

    /// Bester Wert über mehrere Texte (z. B. Titel und Stichwörter).
    public static func score(_ query: String, in texts: [String]) -> Int? {
        texts.compactMap { score(query, in: $0) }.max()
    }
}
