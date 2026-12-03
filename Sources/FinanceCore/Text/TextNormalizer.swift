import Foundation

/// Einheitliche Textnormalisierung für Händlererkennung, Regeln und Duplikatprüfung.
/// Umlaute werden wie in Bankexporten üblich ausgeschrieben (Ü → UE), damit „RÜCKERSTATTUNG“
/// und „RUECKERSTATTUNG“ identisch behandelt werden.
public enum TextNormalizer {
    public static func normalize(_ input: String) -> String {
        var text = input.uppercased()
        for (umlaut, replacement) in [("Ä", "AE"), ("Ö", "OE"), ("Ü", "UE"), ("ß", "SS")] {
            text = text.replacingOccurrences(of: umlaut, with: replacement)
        }
        text = text.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "de_CH")).uppercased()
        let mapped = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// Grossschreibung und Umlaute/Akzente entfernen, OHNE die Länge zu ändern (Ä → A).
    /// Wichtig für Spaltenpositionen: Zeichen-Offsets bleiben mit dem Originaltext vergleichbar.
    public static func foldUmlauts(_ input: String) -> String {
        String(input.map { ch -> Character in
            // Nur 1:1-Ersetzungen (z. B. „ß“ → „SS“ würde die Länge ändern und bleibt unverändert)
            let up = String(ch).folding(options: [.diacriticInsensitive], locale: nil).uppercased()
            return up.count == 1 ? Character(up) : ch
        })
    }

    public static func tokens(_ input: String) -> [String] {
        normalize(input).split(separator: " ").map(String.init)
    }

    /// Wörter ohne Aussagekraft für die Händleridentität (Stand bis Version 0.25 – für ältere gelernte Regeln).
    static let legacyStopwords: Set<String> = [
        "AG", "GMBH", "SA", "SARL", "LTD", "INC", "CH", "DE", "THE", "UND", "AND",
        "ZAHLUNG", "EINKAUF", "KAUF", "KARTE", "KARTENZAHLUNG", "DEBIT", "MAESTRO", "VISA", "MASTERCARD",
        "TWINT", "LSV", "EBILL", "E", "BILL", "DAUERAUFTRAG", "AUFTRAG", "GUTSCHRIFT", "BELASTUNG",
        "ZUERICH", "ZURICH", "BERN", "BASEL", "LUZERN", "WINTERTHUR", "GENEVE", "LAUSANNE", "ST", "GALLEN",
        "NR", "REF", "REFERENZ", "MITTEILUNG", "VOM", "PER", "FUER"
    ]

    /// Wörter ohne Aussagekraft für die Händleridentität.
    static let stopwords: Set<String> = legacyStopwords.union(MerchantNameCleaner.placeWords).union([
        "SENDEN", "GESENDET", "EMPFANGEN", "ERHALTEN", "AN", "VON", "UEBERWEISUNG", "EINKAUF", "DIENSTLEISTUNG", "PAYPAL",
        "SUMUP", "ZETTLE", "KLARNA", "EUROPE", "SARL", "SCA", "CIE", "ET", "POS", "ONLINE", "APPLE", "PAY", "DEBITKARTE",
        "MERCHANT", "CARD", "PAYMENT"
    ])

    /// Stabiler Schlüssel für die Händleridentität. Bekannte Marken haben einen gemeinsamen Schlüssel für alle Filialen
    /// und Schreibweisen („COOP-4512 BASEL“, „Coop Zürich HB“ → „COOP“), damit jede Bestätigung für alle zählt.
    /// Zahlungsdienste davor (TWINT, PayPal, SumUp …) werden ignoriert.
    public static func merchantKey(counterparty: String, purpose: String) -> String {
        let source = MerchantNameCleaner.merchantSource(counterparty: counterparty, purpose: purpose)
        let sourceTokens = MerchantKnowledgeBase.matchable(tokens(source))
        if let brand = MerchantKnowledgeBase.swissDefault.brandKey(tokens: sourceTokens) { return brand }
        let useful = sourceTokens.filter { token in
            let digits = token.filter(\.isNumber).count
            return digits < 3 && token.count > 1 && !stopwords.contains(token)
        }
        if !useful.isEmpty { return useful.prefix(3).joined(separator: " ") }
        return legacyMerchantKey(counterparty: counterparty, purpose: purpose)
    }

    /// Schlüssel nach dem Verfahren bis Version 0.25 – ältere gelernte Regeln werden darüber weiterhin gefunden.
    public static func legacyMerchantKey(counterparty: String, purpose: String) -> String {
        let source = counterparty.trimmingCharacters(in: .whitespaces).isEmpty ? purpose : counterparty
        let useful = tokens(source).filter { token in
            let digits = token.filter(\.isNumber).count
            return digits < 3 && token.count > 1 && !legacyStopwords.contains(token)
        }
        return useful.prefix(3).joined(separator: " ")
    }

    /// Jaccard-Ähnlichkeit zweier Texte auf Wortebene (0…1).
    public static func similarity(_ a: String, _ b: String) -> Double {
        let ta = Set(tokens(a))
        let tb = Set(tokens(b))
        if ta.isEmpty && tb.isEmpty { return 1 }
        let union = ta.union(tb).count
        guard union > 0 else { return 0 }
        return Double(ta.intersection(tb).count) / Double(union)
    }

    /// Prüft, ob die Wortfolge `phrase` zusammenhängend in `tokens` vorkommt.
    public static func contains(phrase: [String], in tokens: [String]) -> Bool {
        guard !phrase.isEmpty, phrase.count <= tokens.count else { return false }
        for start in 0...(tokens.count - phrase.count) where tokens[start] == phrase[0] {
            if Array(tokens[start..<(start + phrase.count)]) == phrase { return true }
        }
        return false
    }
}

/// Kleiner Wrapper um `NSRegularExpression` für statische, geprüfte Muster.
struct RX {
    let regex: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = true) {
        // Muster sind Konstanten im Code; ein Fehler ist ein Programmierfehler.
        regex = try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    func matches(_ text: String) -> [(range: NSRange, groups: [String?])] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            let groups = (0..<match.numberOfRanges).map { i -> String? in
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            return (match.range, groups)
        }
    }

    func first(_ text: String) -> [String?]? { matches(text).first?.groups }

    /// Ersetzt jede Fundstelle durch gleich viele Leerzeichen (Spaltenpositionen bleiben erhalten).
    func blankingMatches(in text: String) -> String {
        let ns = NSMutableString(string: text)
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            ns.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        return ns as String
    }

    func replacingMatches(in text: String, with template: String) -> String {
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }
}
