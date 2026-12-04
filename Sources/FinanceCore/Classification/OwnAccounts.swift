import Foundation

/// Hinweis, dass eine Buchung Geld zwischen eigenen Konten bewegt.
public struct OwnTransferHint: Hashable, Sendable {
    /// Eigenes Gegenkonto, falls eindeutig erkannt.
    public var target: Account?
    public var reason: String
    /// Eindeutige Kennung (IBAN, Kartennummer, eigenes Stichwort) – sonst nur ein Hinweis, der bestätigt werden soll.
    public var strong: Bool
}

/// Erkennt eigene Konten anhand der Angaben, die der Benutzer in der Einrichtung macht: Name, Bank, IBAN,
/// letzte Kartenziffern und eigene Stichwörter. Damit werden Auszüge dem richtigen Konto zugeordnet und
/// Umbuchungen zwischen eigenen Konten nie als Ausgabe oder Einnahme gezählt.
public enum OwnAccountRecognizer {

    /// Wörter ohne Unterscheidungskraft in Kontonamen.
    static let genericNameWords: Set<String> = [
        "KONTO", "KARTE", "MEIN", "MEINE", "DAS", "DER", "DIE", "UND", "CHF", "EUR", "USD", "GBP", "BANK", "PRIVAT",
        "KREDITKARTE", "CREDIT", "CARD", "DEBIT", "DEBITKARTE", "VISA", "MASTERCARD", "AMEX", "GMBH", "AG", "CH", "NEU", "ALT"
    ]
    static let transferWords: Set<String> = [
        "UEBERTRAG", "UMBUCHUNG", "KONTOUEBERTRAG", "TRANSFER", "UEBERWEISUNG", "AUFTRAG", "DAUERAUFTRAG", "EINZAHLUNG",
        "SPAREN", "SPARAUFTRAG", "KONTOUEBERTRAEGE", "VERGUETUNG"
    ]
    static let salaryWords: Set<String> = ["LOHN", "SALAER", "SALAR", "GEHALT", "LOHNZAHLUNG", "SALARY", "PAYROLL"]
    static let ibanInTextRX = RX(#"\b([A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){3,7}(?:[ ]?[A-Z0-9]{1,4})?)\b"#, caseInsensitive: false)
    static let maskedCardRX = RX(#"(?:[Xx*•·]{2,}[ ]?)+(\d{4})(?!\d)|(?<![\w*])\*(\d{4})(?!\d)"#)

    /// Namen bekannter Institute: zählen nicht als unterscheidendes Wort eines Kontonamens.
    static let institutionWords: Set<String> = {
        var set = Set<String>()
        for inst in KnownInstitution.all { for phrase in inst.phrases { set.formUnion(phrase) } }
        return set
    }()

    /// Unterscheidende Wörter eines Kontonamens (z. B. „SPARKONTO“, „FERIEN“), ohne Bank- und Allerweltswörter.
    public static func distinctiveNameTokens(_ account: Account, institutions: [Institution] = []) -> [String] {
        let instTokens = Set(institutions.first { $0.id == account.institutionID }.map { TextNormalizer.tokens($0.name) } ?? [])
        return TextNormalizer.tokens(account.name).filter { t in
            t.count >= 4 && t.filter(\.isNumber).count == 0 && !genericNameWords.contains(t) && !institutionWords.contains(t) && !instTokens.contains(t)
        }
    }

    /// Eigene Stichwörter als normalisierte Wortfolgen.
    static func keywordPhrases(_ account: Account) -> [[String]] {
        (account.keywords ?? []).map { TextNormalizer.tokens($0) }.filter { !$0.isEmpty }
    }

    /// Passt der Kontotyp zur Dokumentart? Bankauszüge können Privat- oder Sparkonten sein.
    static func typeScore(_ account: Account, documentType: AccountType?) -> Int? {
        guard let documentType else { return 0 }
        if account.type == documentType { return 10 }
        let bankLike: Set<AccountType> = [.checking, .savings]
        if bankLike.contains(account.type) && bankLike.contains(documentType) { return 5 }
        let pensionLike: Set<AccountType> = [.pillar3a, .vestedBenefits, .brokerage]
        if pensionLike.contains(account.type) && pensionLike.contains(documentType) { return 2 }
        return nil
    }

    static func institutionMatches(_ account: Account, _ known: KnownInstitution?, institutions: [Institution]) -> Bool {
        guard let known, let inst = institutions.first(where: { $0.id == account.institutionID }) else { return false }
        let a = TextNormalizer.normalize(inst.name), b = TextNormalizer.normalize(known.name)
        if a.isEmpty || b.isEmpty { return false }
        return a.hasPrefix(b) || b.hasPrefix(a) || TextNormalizer.tokens(a).first == TextNormalizer.tokens(b).first
    }

    static let bookingLineRX = RX(#"^\s*\d{1,2}\.\d{1,2}\.(\d{2}|\d{4})\s+\S"#)

    /// Kopf eines Dokuments: Zeilen vor der ersten Buchungszeile (höchstens 12 Zeilen bzw. 800 Zeichen).
    static func documentHead(_ text: String) -> String {
        var head: [String] = []
        var length = 0
        for line in text.components(separatedBy: .newlines) {
            if bookingLineRX.first(line) != nil || head.count >= 12 || length > 800 { break }
            head.append(line)
            length += line.count
        }
        return head.joined(separator: "\n")
    }

    /// Konto zu einem Dokument anhand der eigenen Angaben. Liefert nur ein eindeutiges Ergebnis.
    public static func matchDocument(_ identity: DocumentIdentity, text: String, accounts: [Account],
                                     institutions: [Institution]) -> (account: Account, reason: String)? {
        let candidates = accounts.filter { !$0.isArchived }
        if let iban = identity.iban.map(IBANUtil.normalize), let a = candidates.first(where: { $0.normalizedIBAN == iban }) {
            return (a, "IBAN stimmt mit deinem Konto „\(a.name)“ überein.")
        }
        let docTokens = TextNormalizer.tokens(text)
        let docTokenSet = Set(docTokens)
        // Kopf des Dokuments (Kontobezeichnung) zählt mehr als Buchungszeilen („Übertrag vom Privatkonto“ im Sparkonto-Auszug)
        let headTokenSet = Set(TextNormalizer.tokens(documentHead(text)))
        var scored: [(Account, Int, String)] = []
        for a in candidates {
            guard let typeScore = typeScore(a, documentType: identity.kind.accountType) else { continue }
            // Widersprüchliche eindeutige Kennungen schliessen das Konto aus
            if let own = a.normalizedIBAN, let doc = identity.iban.map(IBANUtil.normalize), own != doc { continue }
            // Mehrere Karten auf einer Rechnung (Swisscard: Amex + Mastercard): passt eine davon, ist es dasselbe Konto
            let docCards = Set([identity.cardLast4].compactMap { $0 } + identity.cardLast4s)
            if let own = a.cardLast4, !own.isEmpty, !docCards.isEmpty, !docCards.contains(own) { continue }
            var score = typeScore
            var reason = ""
            if let own = a.cardLast4, !own.isEmpty, docCards.contains(own) {
                score += 80
                reason = "Karte ··\(own) gehört zu deinem Konto „\(a.name)“."
            }
            let keywordHits = keywordPhrases(a).filter { TextNormalizer.contains(phrase: $0, in: docTokens) }
            if !keywordHits.isEmpty {
                score += 40
                if reason.isEmpty { reason = "Stichwort „\(keywordHits[0].joined(separator: " ").capitalized)“ deines Kontos „\(a.name)“ im Dokument." }
            }
            let words = distinctiveNameTokens(a, institutions: institutions)
            let headHits = words.filter { headTokenSet.contains($0) }
            let nameHits = headHits.isEmpty ? words.filter { docTokenSet.contains($0) } : headHits
            if !nameHits.isEmpty {
                score += headHits.isEmpty ? 5 : min(40, 25 * headHits.count)
                if reason.isEmpty { reason = "„\(nameHits[0].capitalized)“ aus dem Namen deines Kontos „\(a.name)“ steht im Dokument." }
            }
            if let ownIBAN = a.normalizedIBAN, docTokenSet.contains(String(ownIBAN.suffix(4))), identity.iban == nil {
                score += 10
            }
            if institutionMatches(a, identity.institution, institutions: institutions) {
                score += 20
                if reason.isEmpty { reason = "Bank und Kontoart passen zu deinem Konto „\(a.name)“." }
            } else if identity.institution != nil && a.institutionID != nil && score < 50 {
                continue
            }
            scored.append((a, score, reason))
        }
        let sorted = scored.sorted { $0.1 > $1.1 }
        guard let best = sorted.first, best.1 >= 30 else { return nil }
        if sorted.count > 1 && sorted[1].1 >= best.1 { return nil }
        return (best.0, best.2)
    }

    /// Erkennt Geld zwischen eigenen Konten anhand von IBAN, Kartennummer, eigenen Stichwörtern, Kontonamen oder dem eigenen Namen.
    public static func transferHint(counterparty: String, purpose: String, amount: Money, sourceAccountID: UUID,
                                    accounts: [Account], institutions: [Institution] = [], ownerName: String = "") -> OwnTransferHint? {
        let others = accounts.filter { !$0.isArchived && $0.id != sourceAccountID }
        let text = "\(counterparty) \(purpose)"
        let upper = text.uppercased()
        let tokens = TextNormalizer.tokens(text)
        let tokenSet = Set(tokens)

        // 1. IBAN eines eigenen Kontos im Text
        for m in ibanInTextRX.matches(upper) {
            guard let raw = m.groups[1] else { continue }
            let iban = IBANUtil.normalize(raw)
            if let target = others.first(where: { $0.normalizedIBAN == iban }) {
                return OwnTransferHint(target: target, reason: "IBAN deines Kontos „\(target.name)“ in der Buchung.", strong: true)
            }
        }
        // 2. Maskierte Kartennummer einer eigenen Karte („XXXX 1234“)
        for m in maskedCardRX.matches(text) {
            guard let last4 = m.groups[1] ?? m.groups[2] else { continue }
            if let target = others.first(where: { $0.cardLast4 == last4 }) {
                return OwnTransferHint(target: target, reason: "Karte ··\(last4) gehört zu deinem Konto „\(target.name)“.", strong: true)
            }
        }
        // 3. Eigene Stichwörter
        for a in others {
            if let hit = keywordPhrases(a).first(where: { TextNormalizer.contains(phrase: $0, in: tokens) }) {
                return OwnTransferHint(target: a, reason: "Stichwort „\(hit.joined(separator: " ").capitalized)“ deines Kontos „\(a.name)“.", strong: true)
            }
        }
        // 4. Unterscheidendes Wort aus dem Kontonamen + Umbuchungswort („Übertrag auf Sparkonto“)
        if !tokenSet.isDisjoint(with: transferWords) {
            let matches = others.filter { a in
                let words = distinctiveNameTokens(a, institutions: institutions)
                return !words.isEmpty && words.allSatisfy { tokenSet.contains($0) }
            }
            if matches.count == 1, let target = matches.first {
                return OwnTransferHint(target: target, reason: "Umbuchung auf dein Konto „\(target.name)“ (Kontoname im Text).", strong: false)
            }
        }
        // 5. Eigener Name als Gegenpartei (Überweisung an dich selbst bei einer anderen Bank)
        let owner = TextNormalizer.tokens(ownerName).filter { $0.count >= 2 }
        if owner.count >= 2, tokenSet.isDisjoint(with: salaryWords) {
            if owner.allSatisfy({ tokenSet.contains($0) }) {
                return OwnTransferHint(target: nil, reason: "Gegenpartei bist du selbst („\(ownerName)“) – Umbuchung auf ein eigenes Konto.", strong: false)
            }
        }
        return nil
    }
}
