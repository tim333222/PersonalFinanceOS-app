import Foundation

/// Erkennt Gutscheine und aufladbares Guthaben (die Kategorie hängt vom späteren Gebrauch ab).
public enum VoucherDetector {
    static let phrases: [[String]] = [["POINZ"], ["GUTSCHEIN"], ["GUTSCHEINE"], ["GESCHENKKARTE"], ["GIFTCARD"], ["GIFT", "CARD"],
                                      ["GESCHENKGUTSCHEIN"], ["WERTKARTE"], ["VOUCHER"],
                                      ["APP", "STORE", "GUTHABEN"], ["SMARTBOX"], ["JAMESBOX"], ["DEINDEAL"]]

    public static func isVoucher(_ tokens: [String]) -> Bool {
        phrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
            || tokens.contains { $0.contains("GUTSCHEIN") || $0.hasSuffix("GIFTCARD") }
    }
}

/// Privatperson als Gegenpartei (TWINT an/von, Überweisung an/von, Name ohne Firmenzusatz).
public struct PersonTransfer: Hashable, Sendable {
    public let name: String
}

public enum PersonTransferDetector {
    static let companyWords: Set<String> = ["AG", "GMBH", "SA", "SARL", "LTD", "INC", "LLC", "KLG", "GENOSSENSCHAFT", "VEREIN", "STIFTUNG",
                                            "BANK", "SHOP", "STORE", "MARKT", "RESTAURANT", "HOTEL", "BAR", "CAFE", "TAXI", "APOTHEKE",
                                            "VERSICHERUNG", "KASSE", "STADT", "GEMEINDE", "KANTON", "SCHWEIZ", "SWITZERLAND", "ZUERICH",
                                            "BERN", "BASEL", "LUZERN", "COM", "CH", "ONLINE", "SERVICE", "SERVICES", "CENTER", "CLUB",
                                            "SE", "NV", "BV", "PLC", "AB", "AS", "OY", "SPA", "SRL", "SAS", "CO", "KG", "OHG", "LIMITED",
                                            "MERCHANT", "RAILWAY", "AIRLINES", "AIRWAYS", "BVBA"]
    static let fillWords: Set<String> = ["TWINT", "AN", "VON", "SENDEN", "SENDUNG", "EMPFANGEN", "GESENDET", "ERHALTEN", "ZAHLUNG",
                                         "UEBERWEISUNG", "GUTSCHRIFT", "BELASTUNG", "AUFTRAG", "DAUERAUFTRAG", "P2P", "GELD", "MOBILE",
                                         "NR", "REF", "MITTEILUNG", "FUER", "ZUGUNSTEN", "ZULASTEN", "E", "BANKING", "EBANKING", "AUS",
                                         "SEPA", "IBAN", "AUFTRAGGEBER", "BEGUENSTIGTER", "KONTO", "VIA", "DURCH"]

    /// - Returns: Name der Person, falls die Buchung ziemlich sicher eine Zahlung an/von einer Privatperson ist.
    public static func detect(counterparty: String, purpose: String, knowledgeBase: MerchantKnowledgeBase = .swissDefault) -> PersonTransfer? {
        let text = "\(counterparty) \(purpose)"
        let tokens = TextNormalizer.tokens(text)
        guard !tokens.isEmpty else { return nil }
        // „Senden an …“ / „Empfangen von …“ nennt eindeutig eine Person – auch wenn der Name wie ein Händler klingt
        // (z. B. Nachname „Landi“). Sonst schliesst ein bekannter Händler eine Person aus.
        let explicitPhrases: [[String]] = [["SENDEN", "AN"], ["GESENDET", "AN"], ["EMPFANGEN", "VON"], ["ERHALTEN", "VON"],
                                           ["GELD", "AN"], ["GELD", "VON"]]
        let explicitP2P = explicitPhrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
        if !explicitP2P && knowledgeBase.match(tokens: tokens) != nil { return nil }
        let isP2P = explicitP2P || tokens.contains("TWINT") || TextNormalizer.contains(phrase: ["UEBERWEISUNG", "AN"], in: tokens)
            || TextNormalizer.contains(phrase: ["UEBERWEISUNG", "VON"], in: tokens) || TextNormalizer.contains(phrase: ["GUTSCHRIFT", "VON"], in: tokens)
        // Namen aus der Originalschreibweise holen (Wörter mit Buchstaben, ohne Füll- und Firmenwörter)
        let candidates = (counterparty.isEmpty ? purpose : counterparty) + (isP2P ? " " + purpose : "")
        var words: [String] = []
        for raw in candidates.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" || $0 == ":" }) {
            let w = String(raw).trimmingCharacters(in: .punctuationCharacters)
            let n = TextNormalizer.normalize(w)
            guard w.count >= 2, w.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }), !fillWords.contains(n) else {
                if !words.isEmpty && words.count >= 2 { break }
                continue
            }
            if companyWords.contains(n) { return nil }
            words.append(w.prefix(1).uppercased() + w.dropFirst().lowercased())
            if words.count == 3 { break }
        }
        guard words.count >= 2 || (isP2P && words.count == 1) else { return nil }
        // Ohne TWINT/Überweisung nur bei klarer Namensform „Vorname Nachname“ (Originaltext beginnt gross)
        if !isP2P {
            let original = counterparty.trimmingCharacters(in: .whitespaces)
            let parts = original.split(separator: " ")
            guard parts.count >= 2, parts.count <= 3,
                  parts.allSatisfy({ p in p.first?.isUppercase == true && p.allSatisfy { $0.isLetter || $0 == "-" } }) else { return nil }
        }
        return PersonTransfer(name: words.joined(separator: " "))
    }

    /// Vergleichsschlüssel für Personen (Gross/Klein, Umlaute, Reihenfolge egal).
    public static func key(_ name: String) -> String {
        TextNormalizer.tokens(name).sorted().joined(separator: " ")
    }
}

/// Offene Auslagen je Person: ausgelegt minus zurückbezahlt.
public struct OpenAdvance: Hashable, Sendable, Identifiable {
    public var id: String { key }
    public let key: String
    public let person: String
    public let open: Money
    public let since: LocalDate
}

public enum PersonalAdvanceLedger {
    public static func open(_ transactions: [Transaction], asOf: LocalDate, currency: String = "CHF") -> [OpenAdvance] {
        var byKey: [String: (name: String, balance: Money, since: LocalDate)] = [:]
        for t in transactions.sorted(by: { $0.bookingDate < $1.bookingDate }) where t.bookingDate <= asOf && t.amount.currency == currency {
            guard t.kind == .personalAdvance || t.kind == .personalAdvanceRepaid, let name = t.person ?? (t.counterparty.isEmpty ? nil : t.counterparty) else { continue }
            let k = PersonTransferDetector.key(name)
            var entry = byKey[k] ?? (name, .zero(currency), t.bookingDate)
            if entry.balance.isZero || entry.balance.isNegative { entry.since = t.bookingDate }
            entry.balance += t.kind == .personalAdvance ? t.amount.magnitude : -t.amount.magnitude
            byKey[k] = entry
        }
        return byKey.compactMap { k, v in v.balance.isPositive ? OpenAdvance(key: k, person: v.name, open: v.balance, since: v.since) : nil }
            .sorted { $0.open > $1.open }
    }

    public static func total(_ transactions: [Transaction], asOf: LocalDate, currency: String = "CHF") -> Money {
        Money.sum(open(transactions, asOf: asOf, currency: currency).map(\.open), currency: currency)
    }
}

/// Deutet die eigene Notiz („Was war das?“), z. B. „Lebensmittelgutscheine“ → Ausgabe · Lebensmittel,
/// „für Lisa ausgelegt“ → Auslage. Regelbasiert und nachvollziehbar (die lokale KI kann zusätzlich helfen).
public struct NoteSuggestion: Hashable, Sendable {
    public var kind: TransactionKind?
    public var categoryID: String?
    public var explanation: String
    /// Für die eigene GmbH ausgelegt bzw. von ihr zurückerstattet (neutral, solange die Rückerstattung offen ist).
    public var forCompany: Bool = false
}

public enum NoteInterpreter {
    struct KindRule { let words: [String]; let outgoing: TransactionKind?; let incoming: TransactionKind? }
    /// Hinweise auf eine Auslage für die eigene Firma (Spesen, die die GmbH zurückerstattet).
    static let companyWords = ["GMBH", "FIRMA", "GESCHAEFTLICH", "GESCHAEFT", "SPESEN", "SPESENABRECHNUNG", "FUER DIE GMBH",
                               "FUER DIE FIRMA", "VORAUSBEZAHLT FUER", "RUECKERSTATTUNG GMBH", "RUECKVERGUETUNG GMBH"]

    static let kindRules: [KindRule] = [
        KindRule(words: ["AUSGELEGT", "VORGESTRECKT", "GELIEHEN", "LEIHE", "KOMMT ZURUECK", "SCHULDET", "VORGESCHOSSEN", "AUSLAGE"], outgoing: .personalAdvance, incoming: .personalAdvanceRepaid),
        KindRule(words: ["ZURUECKBEZAHLT", "ZURUECKGEZAHLT", "ZURUECKERHALTEN", "RUECKZAHLUNG", "SCHULDETE", "BEGLICHEN", "ZURUECK"], outgoing: .personalAdvanceRepaid, incoming: .personalAdvanceRepaid),
        KindRule(words: ["GETEILT", "ANTEIL", "SPLIT", "HAELFTE", "AUFGETEILT"], outgoing: .expense, incoming: .refund),
        KindRule(words: ["RUECKERSTATTUNG", "RETOURE", "ZURUECKGESCHICKT", "STORNO", "ERSTATTET"], outgoing: nil, incoming: .refund),
        KindRule(words: ["UMBUCHUNG", "EIGENES KONTO", "SPARKONTO", "UEBERTRAG", "AUF MEIN", "VON MEINEM"], outgoing: .internalTransfer, incoming: .internalTransfer),
        KindRule(words: ["KREDITKARTE BEZAHLT", "KREDITKARTENRECHNUNG", "KARTENRECHNUNG"], outgoing: .creditCardSettlement, incoming: .creditCardSettlement),
        KindRule(words: ["3A", "SAEULE"], outgoing: .pillar3aContribution, incoming: .pillar3aContribution),
        KindRule(words: ["DEPOT", "AKTIEN", "ETF", "INVESTIERT"], outgoing: .investmentTransfer, incoming: .investmentTransfer)
    ]
    static let categoryWords: [(String, [String])] = [
        ("lebensmittel", ["LEBENSMITTEL", "EINKAUF", "EINKAEUFE", "MIGROS", "COOP", "DENNER", "ALDI", "LIDL", "SUPERMARKT", "ESSEN EINKAUFEN"]),
        ("restaurants", ["RESTAURANT", "ZNACHT", "ZMITTAG", "ABENDESSEN", "MITTAGESSEN", "PIZZA", "ESSEN", "KINO", "FREIZEIT", "KONZERT"]),
        ("ausgang", ["AUSGANG", "BAR", "CLUB", "PARTY", "DRINKS", "ALKOHOL", "BIER", "APERO"]),
        ("kleidung", ["KLEIDER", "KLEIDUNG", "SCHUHE", "COIFFEUR", "KOSMETIK"]),
        ("ferien", ["FERIEN", "REISE", "HOTEL", "FLUG", "URLAUB"]),
        ("geschenke_gemacht", ["GESCHENK FUER", "GESCHENKT", "GEBURTSTAGSGESCHENK"]),
        ("benzin", ["BENZIN", "TANKEN", "DIESEL"]),
        ("oev", ["ZUG", "SBB", "TRAM", "BUS", "OEV", "BILLETT"]),
        ("arzt", ["ARZT", "APOTHEKE", "MEDIKAMENT", "ZAHNARZT"]),
        ("haushalt", ["HAUSHALT", "STROM", "PUTZ", "MOEBEL"]),
        ("telekom", ["HANDY", "INTERNET", "ABO SWISSCOM"]),
        ("abos", ["ABO", "STREAMING", "NETFLIX", "SPOTIFY", "SOFTWARE"]),
        ("autowartung", ["WERKSTATT", "REPARATUR", "SERVICE AUTO", "REIFEN"]),
        ("geschenk_erhalten", ["GESCHENK ERHALTEN", "GESCHENK VON", "GEBURTSTAGSGELD"])
    ]

    public static func interpret(_ note: String, amount: Money, categories: [FinanceCategory]) -> NoteSuggestion? {
        let n = TextNormalizer.normalize(note)
        guard n.count >= 3 else { return nil }
        let tokens = TextNormalizer.tokens(note)
        func has(_ w: String) -> Bool {
            w.contains(" ") ? n.contains(w) : tokens.contains { $0 == w || ($0.count > w.count + 2 && $0.contains(w)) }
        }
        var kind: TransactionKind?
        var reasons: [String] = []
        if let w = companyWords.first(where: has) {
            let k: TransactionKind = amount.isNegative ? .personalAdvance : .personalAdvanceRepaid
            return NoteSuggestion(kind: k, categoryID: nil,
                                  explanation: "Aus deiner Notiz („\(w.lowercased())“): \(amount.isNegative ? "für die GmbH ausgelegt – neutral, die GmbH erstattet es zurück" : "Rückerstattung der GmbH – neutral, keine Einnahme")",
                                  forCompany: true)
        }
        for rule in kindRules where rule.words.contains(where: has) {
            kind = amount.isNegative ? rule.outgoing : rule.incoming
            if kind != nil { reasons.append("„\(rule.words.first { has($0) }!.lowercased())“"); break }
        }
        let valid = Set(categories.filter { !$0.isArchived }.map(\.id))
        var category: String?
        // Geschenk: Richtung entscheidet
        if has("GESCHENK") && kind == nil {
            category = amount.isNegative ? "geschenke_gemacht" : "geschenk_erhalten"
            kind = amount.isNegative ? .expense : .income
        }
        if category == nil {
            for (id, words) in categoryWords where valid.contains(id) {
                if let w = words.first(where: has) { category = id; reasons.append("„\(w.lowercased())“"); break }
            }
        }
        if category == nil {
            // Kategorienamen direkt („Kleidung / Persönliches“ → „kleidung“)
            category = categories.first { c in
                !c.isArchived && TextNormalizer.tokens(c.name).contains { word in word.count >= 4 && tokens.contains { $0.contains(word) } }
            }?.id
        }
        if kind == nil, let c = category, let cat = categories.first(where: { $0.id == c }) {
            kind = cat.isIncome ? .income : (amount.isNegative ? .expense : .refund)
        }
        // Kategorie nur für Arten, die eine brauchen
        if let k = kind, ![.expense, .income, .refund].contains(k) { category = nil }
        guard kind != nil || category != nil else { return nil }
        let label = [kind?.label, category.flatMap { id in categories.first { $0.id == id }?.name }].compactMap { $0 }.joined(separator: " · ")
        return NoteSuggestion(kind: kind, categoryID: category, explanation: "Aus deiner Notiz (\(reasons.joined(separator: ", "))): \(label)")
    }
}


/// Aufladung eines eigenen Wallets/Neobank-Kontos (Revolut, Wise, Yuh, neon …) per Kreditkarte oder Bankkonto.
/// Beide Seiten sind eine Umbuchung zwischen eigenen Konten – weder Ausgabe noch Einnahme.
public enum WalletTopUpDetector {
    public static let providers: [(name: String, phrases: [[String]])] = [
        ("Revolut", [["REVOLUT"]]), ("Wise", [["WISE"], ["TRANSFERWISE"]]), ("Yuh", [["YUH"]]), ("neon", [["NEON", "SWITZERLAND"], ["NEON", "FREE"]]),
        ("Zak", [["ZAK"]]), ("radicant", [["RADICANT"]]), ("N26", [["N26"]])
    ]
    static let topUpWords: [[String]] = [["TOP", "UP"], ["TOPUP"], ["AUFLADUNG"], ["AUFGELADEN"], ["AUFLADEN"], ["ADDED", "MONEY"],
                                         ["ADD", "MONEY"], ["GELD", "HINZUGEFUEGT"], ["EINZAHLUNG", "PER", "KARTE"], ["CARD", "TOP"],
                                         ["MONEY", "ADDED"], ["DEPOSIT"]]

    public struct Match: Hashable, Sendable {
        public let provider: String
        /// Konto auf der anderen Seite (Wallet bzw. Kreditkarte), falls in der App vorhanden.
        public let counterAccountID: UUID?
        /// Endziffern der belasteten Karte, falls im Text („Top-Up by *1004“).
        public let cardLast4: String?
    }

    static func provider(in tokens: [String]) -> String? {
        providers.first { p in p.phrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) } }?.name
    }

    static func isWalletAccount(_ a: Account, provider: String, institutions: [Institution]) -> Bool {
        let n = TextNormalizer.normalize(provider)
        if TextNormalizer.normalize(a.name).contains(n) { return true }
        return institutions.first { $0.id == a.institutionID }.map { TextNormalizer.normalize($0.name).contains(n) } ?? false
    }

    static func walletProvider(of account: Account?, institutions: [Institution]) -> String? {
        guard let account, [.checking, .savings, .cash].contains(account.type) else { return nil }
        return providers.first { isWalletAccount(account, provider: $0.name, institutions: institutions) }?.name
    }

    /// - Returns: Treffer, wenn die Buchung eine Aufladung ist (Ausgang auf Karte/Konto oder Eingang auf dem Wallet).
    public static func detect(tokens: [String], amount: Money, account: Account?, accounts: [Account], institutions: [Institution]) -> Match? {
        let last4 = tokens.first { $0.count == 4 && $0.allSatisfy(\.isNumber) }
        // Eingang auf dem Wallet selbst: „Top-Up by *1004“, „Aufladung“, „Geld hinzugefügt“
        if amount.isPositive, let own = walletProvider(of: account, institutions: institutions),
           topUpWords.contains(where: { TextNormalizer.contains(phrase: $0, in: tokens) }) {
            let cards = accounts.filter { $0.type == .creditCard && !$0.isArchived }
            let card = last4.flatMap { l in cards.first { $0.cardLast4 == l || $0.name.hasSuffix(l) } } ?? (cards.count == 1 ? cards.first : nil)
            return Match(provider: own, counterAccountID: card?.id, cardLast4: last4)
        }
        // Ausgang auf Kreditkarte oder Bankkonto mit Wallet-Anbieter als Empfänger
        if amount.isNegative, let provider = provider(in: tokens), walletProvider(of: account, institutions: institutions) != provider {
            let isCard = account?.type == .creditCard
            let explicit = topUpWords.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
            guard isCard || explicit else { return nil }
            let wallet = accounts.first { $0.id != account?.id && !$0.isArchived && $0.type != .creditCard
                && isWalletAccount($0, provider: provider, institutions: institutions) }
            return Match(provider: provider, counterAccountID: wallet?.id, cardLast4: nil)
        }
        return nil
    }
}
