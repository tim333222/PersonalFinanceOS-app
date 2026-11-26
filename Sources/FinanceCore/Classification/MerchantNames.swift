import Foundation

/// Macht aus Rohtexten der Bank einen lesbaren Händlernamen und findet den Teil des Texts, der den Händler nennt:
/// - „PAYPAL *BESTSECRET 35314369001“ → „BestSecret“
/// - „COOP-4512 BASEL ST. JOHANN“ → „Coop“
/// - „RESTAURANT LINDE 8001 ZUERICH CHE“ → „Restaurant Linde“
/// - Gegenpartei „PayPal Europe S.à r.l.“, Text „BestSecret GmbH …“ → „BestSecret“
public enum MerchantNameCleaner {

    /// Zahlungsdienste, die vor dem eigentlichen Händler stehen.
    static let processors: Set<String> = ["TWINT", "PAYPAL", "SUMUP", "ZETTLE", "IZETTLE", "KLARNA", "STRIPE", "ADYEN", "WORLDLINE",
                                          "DATATRANS", "PAYREXX", "NEXI", "SQ", "SP", "IZ", "CRV", "GOOGLE", "PAYONE", "UNZER",
                                          "MOLLIE", "VIVA", "SAFERPAY", "WALLEE"]
    /// Diese stehen nur vor dem Händler, wenn ein Trennzeichen folgt („SQ *CAFE“), sonst gehören sie zum Namen.
    static let processorsNeedingSeparator: Set<String> = ["SQ", "SP", "IZ", "CRV", "GOOGLE", "NEXI", "VIVA"]

    /// Allgemeine Buchungstexte ohne Händlerangabe (Zahlungsart, Rechtsform, Füllwörter).
    static let genericWords: Set<String> = [
        "TWINT", "KARTENZAHLUNG", "KARTE", "EINKAUF", "KAUF", "DEBIT", "DEBITKARTE", "DEBITKARTENZAHLUNG", "MAESTRO", "VISA",
        "MASTERCARD", "ZAHLUNG", "LASTSCHRIFT", "EBILL", "E", "BILL", "BELASTUNG", "GUTSCHRIFT", "POS", "CARD", "PAYMENT", "APPLE",
        "PAY", "GOOGLE", "SAMSUNG", "DIENSTLEISTUNG", "BEZAHLUNG", "ONLINE", "PAYPAL", "EUROPE", "S", "A", "R", "L", "ET", "CIE",
        "C", "SARL", "SCA", "SA", "AG", "GMBH", "LTD", "SUMUP", "ZETTLE", "KLARNA", "STRIPE", "PAYMENTS", "BV", "NV", "UND", "MIT",
        "DER", "DIE", "DAS", "VIA", "VON", "AN", "AUF", "TRANSAKTION", "BUCHUNG", "ZAHLUNGSEINGANG", "ZAHLUNGSAUSGANG", "ESR",
        "QR", "REFERENZ", "REF", "NR", "MITTEILUNG", "EINKAUF/DIENSTLEISTUNG"
    ]

    /// Ortsnamen und Länderkürzel, die auf Kartenauszügen hinter dem Händler stehen.
    static let placeWords: Set<String> = [
        "ZUERICH", "ZURICH", "BERN", "BASEL", "LUZERN", "WINTERTHUR", "GENEVE", "GENF", "GENEVA", "LAUSANNE", "GALLEN", "LUGANO",
        "CHUR", "THUN", "ZUG", "AARAU", "BADEN", "OLTEN", "BIEL", "BIENNE", "FRIBOURG", "FREIBURG", "SION", "NEUCHATEL",
        "SCHAFFHAUSEN", "USTER", "DIETIKON", "KLOTEN", "WALLISELLEN", "OERLIKON", "ALTSTETTEN", "DUEBENDORF", "WETZIKON",
        "RAPPERSWIL", "FRAUENFELD", "KREUZLINGEN", "SOLOTHURN", "LIESTAL", "EMMEN", "KRIENS", "HORGEN", "THALWIL", "ADLISWIL",
        "BUELACH", "REGENSDORF", "SPREITENBACH", "VOLKETSWIL", "LOCARNO", "BELLINZONA", "MONTREUX", "VEVEY", "YVERDON",
        "SCHWEIZ", "SUISSE", "SVIZZERA", "SWITZERLAND", "CHE", "CH", "DEU", "FRA", "ITA", "AUT", "NLD", "IRL", "LUX", "GBR", "USA",
        "HB", "BAHNHOF"
    ]

    /// Text ohne vorangestellten Zahlungsdienst („TWINT *Café Linde“ → „Café Linde“).
    public static func stripProcessor(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            let separators: Set<Character> = [" ", "*", "_", ":", ",", "-", "."]
            guard let first = s.split(whereSeparator: { separators.contains($0) }).first else { break }
            let word = TextNormalizer.normalize(String(first))
            guard processors.contains(word), s.hasPrefix(first) else { break }
            let after = s.dropFirst(first.count)
            let separated = after.first.map { "*_:,".contains($0) } ?? false
            if processorsNeedingSeparator.contains(word) && !separated { break }
            s = String(after).trimmingCharacters(in: CharacterSet(charactersIn: " *_:,.-"))
        }
        return s
    }

    /// Enthält der Text nichts ausser Zahlungsart, Rechtsform und Nummern?
    public static func isGeneric(_ text: String) -> Bool {
        let tokens = TextNormalizer.tokens(text)
        return tokens.isEmpty || tokens.allSatisfy { genericWords.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    /// Der Teil des Buchungstexts, der den Händler nennt: die Gegenpartei, ausser sie ist nur ein Zahlungsdienst
    /// oder ein allgemeiner Text – dann der Verwendungszweck.
    public static func merchantSource(counterparty: String, purpose: String) -> String {
        let cp = stripProcessor(counterparty)
        if !isGeneric(cp) { return cp }
        let pu = stripProcessor(purpose)
        if !isGeneric(pu) { return pu }
        return cp.isEmpty ? purpose.trimmingCharacters(in: .whitespaces) : cp
    }

    /// Lesbarer Händlername für die Anzeige.
    public static func displayName(counterparty: String, purpose: String,
                                   knowledgeBase: MerchantKnowledgeBase = .swissDefault) -> String {
        let source = merchantSource(counterparty: counterparty, purpose: purpose)
        if let m = knowledgeBase.identify(tokens: TextNormalizer.tokens(source)), !m.brand.isGeneric {
            return m.brand.display
        }
        let tidied = tidy(source)
        if !tidied.isEmpty { return tidied }
        let fallback = counterparty.trimmingCharacters(in: .whitespaces)
        return fallback.isEmpty ? purpose.trimmingCharacters(in: .whitespaces) : fallback
    }

    /// Entfernt Filial- und Referenznummern, Ort, Land und Kartenmasken; GROSSSCHRIFT wird zu „Restaurant Linde“.
    static func tidy(_ text: String) -> String {
        var words: [String] = []
        let separators: Set<Character> = [" ", "*", "_", "/", "\t"]
        for raw in text.split(whereSeparator: { separators.contains($0) }) {
            let w = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: ",;:.-#()"))
            guard !w.isEmpty else { continue }
            let digits = w.filter(\.isNumber).count
            // Postleitzahl oder lange Nummer: danach folgen Ort, Land oder Referenzen
            if digits >= 4 && digits == w.count {
                if words.isEmpty { continue } else { break }
            }
            if digits >= 3 { continue }
            if w.count >= 4 && w.uppercased().allSatisfy({ $0 == "X" }) { continue }   // Kartenmaske „XXXX“
            let n = TextNormalizer.normalize(w)
            if !words.isEmpty && placeWords.contains(n) { break }
            if genericWords.contains(n) && words.isEmpty { continue }
            words.append(w)
            if words.count == 5 { break }
        }
        guard !words.isEmpty else { return "" }
        let joined = words.joined(separator: " ")
        let letters = joined.filter(\.isLetter)
        guard !letters.isEmpty, letters == letters.uppercased() else { return joined }
        // GROSSSCHRIFT → Wortanfang gross; kurze Kürzel (AG, SBB, BAR) bleiben, wie sie sind
        return words.map { w in
            w.filter(\.isLetter).count <= 3 ? w : w.prefix(1).uppercased() + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}

public extension Transaction {
    /// Lesbarer Händler- oder Personenname für Listen und die Durchsicht.
    var displayMerchant: String {
        if let p = person, !p.isEmpty { return p }
        return MerchantNameCleaner.displayName(counterparty: counterparty, purpose: purpose)
    }

    /// Originaltext der Bank (für die Anzeige unter dem lesbaren Namen).
    var rawText: String {
        let c = counterparty.trimmingCharacters(in: .whitespaces)
        let p = purpose.trimmingCharacters(in: .whitespaces)
        if c.isEmpty { return p }
        if p.isEmpty || p == c { return c }
        return "\(c) · \(p)"
    }
}
