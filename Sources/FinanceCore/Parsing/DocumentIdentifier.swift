import Foundation

/// Art eines Finanzdokuments.
public enum DocumentKind: String, Codable, CaseIterable, Sendable {
    case bankStatement, creditCardStatement, depotStatement, pillar3aStatement, vestedBenefitsStatement,
         companyStatement, loanAgreement, taxStatement, unknown

    public var label: String {
        switch self {
        case .bankStatement: return "Kontoauszug"
        case .creditCardStatement: return "Kreditkartenabrechnung"
        case .depotStatement: return "Depotauszug"
        case .pillar3aStatement: return "Säule-3a-Auszug"
        case .vestedBenefitsStatement: return "Freizügigkeitsauszug"
        case .companyStatement: return "GmbH-Abschluss"
        case .loanAgreement: return "Darlehen / Schuldschein"
        case .taxStatement: return "E-Steuerauszug"
        case .unknown: return "Unbekanntes Dokument"
        }
    }

    public var icon: String {
        switch self {
        case .bankStatement: return "building.columns"
        case .creditCardStatement: return "creditcard"
        case .depotStatement: return "chart.line.uptrend.xyaxis"
        case .pillar3aStatement, .vestedBenefitsStatement: return "shield.lefthalf.filled"
        case .companyStatement: return "briefcase"
        case .loanAgreement: return "doc.text"
        case .taxStatement: return "doc.text.magnifyingglass"
        case .unknown: return "questionmark.folder"
        }
    }

    /// Kontotyp, der zu diesem Dokument gehört.
    public var accountType: AccountType? {
        switch self {
        case .bankStatement: return .checking
        case .creditCardStatement: return .creditCard
        case .depotStatement: return .brokerage
        case .pillar3aStatement: return .pillar3a
        case .vestedBenefitsStatement: return .vestedBenefits
        case .companyStatement, .loanAgreement, .taxStatement, .unknown: return nil
        }
    }
}

/// Bekanntes Finanzinstitut mit Erkennungsmerkmalen.
public struct KnownInstitution: Hashable, Sendable {
    public let name: String
    public let kind: InstitutionKind
    /// Wortfolgen (normalisiert), an denen das Institut erkannt wird.
    public let phrases: [[String]]
    /// Typische Dokumentart, falls das Dokument selbst keine klare Angabe macht.
    public let defaultKind: DocumentKind

    public init(_ name: String, _ kind: InstitutionKind, _ phrases: [String], default defaultKind: DocumentKind) {
        self.name = name
        self.kind = kind
        self.phrases = phrases.map { TextNormalizer.tokens($0) }
        self.defaultKind = defaultKind
    }

    public static let all: [KnownInstitution] = [
        // Kreditkarten
        KnownInstitution("Swisscard", .creditCardIssuer, ["Swisscard", "Swisscard AECS", "Cashback Cards", "SWISSCARD AECS GMBH"], default: .creditCardStatement),
        KnownInstitution("Viseca", .creditCardIssuer, ["Viseca", "Viseca Card Services", "Viseca Payment Services"], default: .creditCardStatement),
        KnownInstitution("Cornèrcard", .creditCardIssuer, ["Cornercard", "Cornèr Banca", "Corner Bank"], default: .creditCardStatement),
        KnownInstitution("Cembra", .creditCardIssuer, ["Cembra", "Cembra Money Bank", "Certo"], default: .creditCardStatement),
        KnownInstitution("American Express", .creditCardIssuer, ["American Express"], default: .creditCardStatement),
        // Broker / Vorsorge
        KnownInstitution("Saxo", .broker, ["Saxo", "Saxo Bank", "SaxoTraderGO", "Saxo Bank Schweiz"], default: .depotStatement),
        KnownInstitution("Swissquote", .broker, ["Swissquote"], default: .depotStatement),
        KnownInstitution("Interactive Brokers", .broker, ["Interactive Brokers"], default: .depotStatement),
        KnownInstitution("frankly", .pension, ["frankly", "frankly Vorsorge"], default: .pillar3aStatement),
        KnownInstitution("Pilla", .pension, ["Pilla", "Credit Agricole next bank", "CA next bank"], default: .pillar3aStatement),
        KnownInstitution("VIAC", .pension, ["VIAC"], default: .pillar3aStatement),
        KnownInstitution("finpension", .pension, ["finpension"], default: .pillar3aStatement),
        // Banken
        KnownInstitution("UBS", .bank, ["UBS", "UBS Switzerland"], default: .bankStatement),
        KnownInstitution("Zürcher Kantonalbank", .bank, ["Zuercher Kantonalbank", "Zurcher Kantonalbank", "ZKB"], default: .bankStatement),
        KnownInstitution("PostFinance", .bank, ["PostFinance"], default: .bankStatement),
        KnownInstitution("Raiffeisen", .bank, ["Raiffeisen", "Raiffeisenbank"], default: .bankStatement),
        KnownInstitution("Migros Bank", .bank, ["Migros Bank"], default: .bankStatement),
        KnownInstitution("Bank Cler", .bank, ["Bank Cler", "Zak"], default: .bankStatement),
        KnownInstitution("Valiant", .bank, ["Valiant"], default: .bankStatement),
        KnownInstitution("Luzerner Kantonalbank", .bank, ["Luzerner Kantonalbank", "LUKB"], default: .bankStatement),
        KnownInstitution("Berner Kantonalbank", .bank, ["Berner Kantonalbank", "BEKB"], default: .bankStatement),
        KnownInstitution("Basler Kantonalbank", .bank, ["Basler Kantonalbank", "BKB"], default: .bankStatement),
        KnownInstitution("St.Galler Kantonalbank", .bank, ["St Galler Kantonalbank", "SGKB"], default: .bankStatement),
        KnownInstitution("neon", .bank, ["neon free", "neon Switzerland"], default: .bankStatement),
        KnownInstitution("Yuh", .bank, ["Yuh"], default: .bankStatement),
        KnownInstitution("Revolut", .bank, ["Revolut"], default: .bankStatement),
        KnownInstitution("Wise", .bank, ["Wise Payments", "Wise Europe"], default: .bankStatement),
        KnownInstitution("radicant", .bank, ["radicant"], default: .bankStatement),
        KnownInstitution("Credit Suisse", .bank, ["Credit Suisse"], default: .bankStatement)
    ]
}

/// Ergebnis der Dokumenterkennung.
public struct DocumentIdentity: Hashable, Sendable {
    public var kind: DocumentKind
    public var institution: KnownInstitution?
    public var iban: String?
    /// Letzte vier Ziffern einer Kartennummer.
    public var cardLast4: String?
    /// Konto-, Depot-, Portfolio- oder Vertragsnummer.
    public var accountNumber: String?
    public var currency: String?
    /// Stichtag (z. B. „per 31.10.2026“) bzw. Ende der Auszugsperiode.
    public var statementDate: LocalDate?
    /// Name einer Firma als Kontoinhaberin (z. B. „Muster Consulting GmbH“).
    public var companyHolder: String?
    public var confidence: Confidence
    public var reasons: [String]
    /// Jahresbescheinigung (Saldobestätigung, Zinsausweis, Steuerauszug …) für dieses Jahr – schliesst das Konto ab.
    public var yearEndYear: Int? = nil
    /// Alle Karten auf dem Dokument (z. B. Swisscard: Amex, Mastercard und Platinum auf einer Rechnung).
    public var cardLast4s: [String] = []

    /// Kennungen, mit denen spätere Dokumente demselben Konto zugeordnet werden.
    public var identifiers: [String] {
        var out: [String] = []
        if let iban { out.append("iban:\(iban)") }
        if let institution {
            for card in ([cardLast4].compactMap { $0 } + cardLast4s).reduce(into: [String](), { if !$0.contains($1) { $0.append($1) } }) {
                out.append("card:\(TextNormalizer.normalize(institution.name)):\(card)")
            }
        }
        if let institution, let number = accountNumber { out.append("number:\(TextNormalizer.normalize(institution.name)):\(number)") }
        if let institution, let type = kind.accountType { out.append("institution:\(TextNormalizer.normalize(institution.name)):\(type.rawValue)") }
        return out
    }

    /// Vorschlag für den Namen eines neu anzulegenden Kontos.
    public var suggestedAccountName: String {
        let inst = institution?.name
        switch kind {
        case .creditCardStatement:
            return [inst ?? "Kreditkarte", inst != nil ? "Kreditkarte" : nil, cardLast4.map { "··\($0)" }].compactMap { $0 }.joined(separator: " ")
        case .depotStatement: return "\(inst ?? "Wertschriften") Depot"
        case .pillar3aStatement: return "\(inst ?? "Vorsorge") Säule 3a"
        case .vestedBenefitsStatement: return "\(inst ?? "Vorsorge") Freizügigkeit"
        case .bankStatement:
            let suffix = iban.map { "··" + String($0.suffix(4)) } ?? accountNumber.map { "··" + String($0.suffix(4)) }
            return [inst ?? "Bankkonto", inst != nil ? "Konto" : nil, suffix].compactMap { $0 }.joined(separator: " ")
        default: return inst ?? "Konto"
        }
    }
}

/// Erkennt Institut, Dokumentart und Kontokennungen aus dem Text eines Dokuments (lokal, regelbasiert).
public enum DocumentIdentifier {

    static let ibanRX = RX(#"\b((?:CH|LI)\d{2}(?:[ \t]{0,8}[0-9A-Z]{4}){4}[ \t]{0,8}[0-9A-Z])\b"#)
    static let maskRX = RX(#"[Xx*•·]{2,}"#)
    static let fourDigitsRX = RX(#"(?<!\d)(\d{4})(?!\d)"#)

    /// Alle maskierten Kartennummern eines Dokuments (Reihenfolge des Auftretens, ohne Doppelte).
    static func allCardLast4(in text: String) -> [String] {
        var out: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let n = TextNormalizer.normalize(line)
            let mentionsCard = ["KARTE", "KARTENNUMMER", "KARTEN NR", "CARD", "KARTENNR", "EXPRESS", "MASTERCARD", "VISA"].contains { n.contains($0) }
            let masks = line.filter { "Xx*•·".contains($0) }.count
            guard maskRX.first(line) != nil, mentionsCard || masks >= 6 || (masks >= 4 && cardNumberStartRX.first(line) != nil) else { continue }
            if let last = fourDigitsRX.matches(line).last?.groups[1], !out.contains(last) { out.append(last) }
        }
        return out
    }
    /// Beginn einer maskierten Kartennummer: „3776 60XXXX“, „5100 21XX“.
    static let cardNumberStartRX = RX(#"\b\d{4}[ ]?\d{2}[Xx*•·]{2,}"#)

    /// Letzte vier Ziffern einer maskierten Kartennummer („3742 XXXXXX X1004“, „**** **** **** 1234“, „5234 56XX XXXX 1234“).
    static func cardLast4(in text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let n = TextNormalizer.normalize(line)
            let mentionsCard = ["KARTE", "KARTENNUMMER", "KARTEN NR", "CARD", "KARTENNR"].contains { n.contains($0) }
            guard maskRX.first(line) != nil, mentionsCard || line.filter({ "Xx*•·".contains($0) }).count >= 6 else { continue }
            if let last = fourDigitsRX.matches(line).last?.groups[1] { return last }
        }
        return nil
    }
    static let numberRX = RX(#"(?:(?:Konto|Depot|Vertrags?|Vorsorgekonto|Portfolio|Kunden)\s?-?\s?(?:Nr\.?|nummer|number|No\.?|ID)|Kontonr\.?|Account(?:\s+(?:No\.?|number|ID))?)\s*[:#]?\s*([A-Z0-9][A-Z0-9\-./]{3,24})"#)
    static let perDateRX = RX(#"(?:per|Stichtag|Stand|Bewertungsdatum|Valuation date|as of|Datum)\s*:?\s*(\d{1,2}\.\d{1,2}\.\d{4})"#)
    static let yearEndPhrases = ["JAHRESAUSZUG", "SALDOBESTAETIGUNG", "SALDOBESTAETIGUNGEN", "ZINSAUSWEIS", "ZINSABSCHLUSS", "STEUERAUSZUG",
                                 "STEUERVERZEICHNIS", "JAHRESBESCHEINIGUNG", "JAHRESBESTAETIGUNG", "KAPITALAUSWEIS", "JAHRESENDSALDO",
                                 "STEUERBESCHEINIGUNG", "FISKALAUSWEIS", "VERMOEGENSAUSWEIS", "JAHRESABSCHLUSS", "JAHRESKONTOAUSZUG",
                                 "STEUERREPORT", "TAX STATEMENT", "STEUERWERT"]
    static let yearEndDateRX = RX(#"31\.12\.(\d{4})"#)
    static let companyRX = RX(#"([A-ZÄÖÜ][A-Za-zÄÖÜäöüéèà&.\- ]{1,48}\s(?:GmbH|AG|Sàrl|SA))\b"#, caseInsensitive: false)

    struct KindSignal { let kind: DocumentKind; let phrases: [String]; let weight: Int }

    static let baseCurrencyRX = RX(#"(?:Basisw(?:ä|ae)hrung|Kontow(?:ä|ae)hrung|Referenzw(?:ä|ae)hrung|Bewertungsw(?:ä|ae)hrung|Base currency|Account currency|Reporting currency)\s*:?\s*(CHF|EUR|USD|GBP)"#)

    /// Kontowährung: ausdrücklich genannte Basis-/Referenzwährung, sonst die häufigste Währung, bei Gleichstand die erste.
    /// (Mehrwährungsauszüge wie Saxo nennen USD, EUR und CHF – entscheidend ist die Bewertungswährung.)
    static func accountCurrency(in text: String) -> String? {
        if let explicit = baseCurrencyRX.first(text)?[1] { return explicit.uppercased() }
        let found = StatementTextParser.currencyCode.matches(text).compactMap { $0.groups[1] }
        guard let first = found.first else { return nil }
        var counts: [String: Int] = [:]
        for c in found { counts[c, default: 0] += 1 }
        let top = counts.values.max() ?? 0
        return counts[first] == top ? first : found.first { counts[$0] == top }
    }

    static let kindSignals: [KindSignal] = [
        KindSignal(kind: .creditCardStatement, phrases: ["KREDITKARTENABRECHNUNG", "MONATSRECHNUNG", "KARTENABRECHNUNG", "KARTENNUMMER", "KARTENINHABER",
                                                         "ZAHLBAR BIS", "MINDESTZAHLUNG", "KREDITLIMITE", "CREDIT CARD STATEMENT", "EINKAUFSDATUM"], weight: 3),
        KindSignal(kind: .bankStatement, phrases: ["KONTOAUSZUG", "KONTOAUSZUEGE", "SALDOVORTRAG", "PRIVATKONTO", "SPARKONTO", "LOHNKONTO",
                                                   "VALUTA", "BELASTUNG", "GUTSCHRIFT", "ACCOUNT STATEMENT"], weight: 2),
        KindSignal(kind: .depotStatement, phrases: ["DEPOTAUSZUG", "VERMOEGENSAUSWEIS", "VERMOEGENSAUSZUG", "PORTFOLIO", "POSITIONEN", "WERTSCHRIFTEN",
                                                    "OPEN POSITIONS", "POSITIONS", "MARKTWERT", "EINSTANDSWERT", "HOLDINGS"], weight: 2),
        KindSignal(kind: .pillar3aStatement, phrases: ["SAEULE 3A", "3A", "GEBUNDENE VORSORGE", "VORSORGEKONTO", "VORSORGEGUTHABEN", "PILLAR 3A", "VORSORGESTIFTUNG"], weight: 3),
        KindSignal(kind: .vestedBenefitsStatement, phrases: ["FREIZUEGIGKEIT", "FREIZUEGIGKEITSKONTO", "FREIZUEGIGKEITSSTIFTUNG"], weight: 4),
        KindSignal(kind: .companyStatement, phrases: ["BILANZ", "ERFOLGSRECHNUNG", "JAHRESRECHNUNG", "AKTIVEN", "PASSIVEN", "EIGENKAPITAL", "ANLAGEVERMOEGEN",
                                                      "ZWISCHENABSCHLUSS", "QUARTALSABSCHLUSS", "QUARTALSBERICHT", "ZWISCHENBILANZ", "QUARTALSBILANZ"], weight: 2),
        KindSignal(kind: .loanAgreement, phrases: ["SCHULDSCHEIN", "DARLEHENSVERTRAG", "DARLEHENSGEBER", "DARLEHENSNEHMER", "RUECKZAHLUNG DES DARLEHENS"], weight: 4)
    ]

    /// - Parameters:
    ///   - text: Gesamter Dokumenttext (PDF/OCR oder Tabelleninhalt).
    ///   - fileName: Dateiname (oft aussagekräftig, z. B. „Saxo_Positions_2026-10.xlsx“).
    ///   - hasTransactions: Wurden Buchungszeilen gefunden?
    ///   - hasPositions: Wurden Wertschriftenpositionen gefunden?
    /// Stichtag im Dateinamen, z. B. „SaxoTraderGO_Positions_2026-10-31.csv“, „Depot_31.10.2026.pdf“ oder „Export_20261031.xlsx“.
    /// Für Exporte ohne Datum im Inhalt (Positionslisten).
    public static func date(inFileName name: String) -> LocalDate? {
        let patterns: [(String, (Int, Int, Int))] = [
            (#"(?<!\d)(20\d{2})[-_.](\d{2})[-_.](\d{2})(?!\d)"#, (1, 2, 3)),
            (#"(?<!\d)(\d{2})[-_.](\d{2})[-_.](20\d{2})(?!\d)"#, (3, 2, 1)),
            (#"(?<!\d)(20\d{2})(\d{2})(\d{2})(?!\d)"#, (1, 2, 3))
        ]
        for (pattern, order) in patterns {
            guard let g = RX(pattern).first(name),
                  let y = g[order.0].flatMap({ Int($0) }), let m = g[order.1].flatMap({ Int($0) }), let d = g[order.2].flatMap({ Int($0) }),
                  let date = LocalDate(year: y, month: m, day: d) else { continue }
            return date
        }
        return nil
    }

    public static func identify(text: String, fileName: String, hasTransactions: Bool, hasPositions: Bool,
                                companyNames: [String] = []) -> DocumentIdentity {
        let tokens = TextNormalizer.tokens(text + " " + fileName.replacingOccurrences(of: "_", with: " "))
        var reasons: [String] = []

        // Institut: häufigste/erste Fundstelle (Absender steht meist oben)
        var institution: KnownInstitution?
        var bestPosition = Int.max
        for inst in KnownInstitution.all {
            for phrase in inst.phrases {
                if let pos = position(of: phrase, in: tokens), pos < bestPosition || (pos == bestPosition && phrase.count > 1) {
                    institution = inst
                    bestPosition = pos
                }
            }
        }
        if let institution { reasons.append("Institut „\(institution.name)“ im Dokument erkannt.") }

        // Dokumentart: gewichtete Stichworte + Struktur
        var scores: [DocumentKind: Int] = [:]
        for signal in kindSignals {
            for phrase in signal.phrases where TextNormalizer.contains(phrase: phrase.split(separator: " ").map(String.init), in: tokens) {
                scores[signal.kind, default: 0] += signal.weight
            }
        }
        if hasPositions { scores[.depotStatement, default: 0] += 4 }
        if hasTransactions {
            scores[.bankStatement, default: 0] += 2
            scores[.creditCardStatement, default: 0] += 1
        }
        if let inst = institution { scores[inst.defaultKind, default: 0] += 3 }
        // 3a beim Broker (z. B. Saxo 3a) hat Vorrang vor Depot
        if (scores[.pillar3aStatement] ?? 0) >= 3 && (scores[.depotStatement] ?? 0) > 0 { scores[.pillar3aStatement, default: 0] += 2 }
        // Ein Abschluss mit Bilanz wiegt schwerer als einzelne Bankwörter
        if (scores[.companyStatement] ?? 0) >= 6 { scores[.companyStatement, default: 0] += 4 }

        let ranked = scores.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
        var kind = ranked.first.map { $0.value >= 3 ? $0.key : .unknown } ?? .unknown
        // Jahresbescheinigung: Stichtag 31.12. und entsprechender Titel
        let isYearEndDoc = yearEndPhrases.contains { TextNormalizer.contains(phrase: $0.split(separator: " ").map(String.init), in: tokens) }
        let yearEndYear = isYearEndDoc ? yearEndDateRX.first(text)?[1].flatMap { Int($0) } : nil
        if kind == .unknown && (hasTransactions || yearEndYear != nil) { kind = .bankStatement }
        if yearEndYear != nil && kind == .companyStatement && institution != nil { kind = institution!.defaultKind }
        let margin = ranked.count > 1 ? ranked[0].value - ranked[1].value : ranked.first?.value ?? 0
        reasons.append("Dokumentart: \(kind.label) (Punkte \(ranked.first?.value ?? 0), Abstand \(margin)).")

        // Kennungen
        let upper = text.uppercased()
        let iban = ibanRX.first(upper)?[1].map(IBANUtil.normalize)
        let card = cardLast4(in: text)
        // Erste Fundstelle, die wirklich eine Nummer ist (mind. 3 Ziffern)
        let number = numberRX.matches(text).compactMap { m -> String? in
            guard let raw = m.groups[1] else { return nil }
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".-/ "))
            return cleaned.filter(\.isNumber).count >= 3 ? cleaned.uppercased() : nil
        }.first
        let currency = accountCurrency(in: text)
        let date = perDateRX.first(text)?[1].flatMap { DateParser.parse($0, format: .dmyDot) }
            ?? StatementTextParser.periodRange.first(text)?[2].flatMap { DateParser.parse($0, format: .dmyDot) }

        // Firma als Inhaberin (für GmbH-Konten und -Abschlüsse)
        var holder: String?
        for name in companyNames where !name.isEmpty {
            if TextNormalizer.contains(phrase: TextNormalizer.tokens(name), in: tokens) { holder = name; break }
        }
        if holder == nil, kind == .companyStatement || kind == .loanAgreement {
            holder = companyRX.first(text)?[1]?.trimmingCharacters(in: .whitespaces)
        }

        var confidence: Confidence = .low
        if kind != .unknown {
            let hasKey = iban != nil || card != nil || number != nil || institution != nil
            confidence = (margin >= 3 && hasKey) ? .high : (hasKey || margin >= 3 ? .medium : .low)
        }
        if let iban { reasons.append("IBAN …\(iban.suffix(4)).") }
        if let card { reasons.append("Karte endet auf \(card).") }
        if let number { reasons.append("Konto-/Depotnummer \(number).") }

        var identity = DocumentIdentity(kind: kind, institution: institution, iban: iban, cardLast4: card, accountNumber: number,
                                        currency: currency, statementDate: date, companyHolder: holder, confidence: confidence, reasons: reasons)
        identity.cardLast4s = allCardLast4(in: text)
        if let y = yearEndYear {
            identity.yearEndYear = y
            identity.statementDate = LocalDate(year: y, month: 12, day: 31)
            identity.reasons.append("Jahresbescheinigung \(y) erkannt – das Konto wird für \(y) abgeschlossen.")
        }
        return identity
    }

    static func position(of phrase: [String], in tokens: [String]) -> Int? {
        guard !phrase.isEmpty, phrase.count <= tokens.count else { return nil }
        for start in 0...(tokens.count - phrase.count) where tokens[start] == phrase[0] {
            if Array(tokens[start..<(start + phrase.count)]) == phrase { return start }
        }
        return nil
    }

    /// Wählt den Gesamtwert eines Vermögens-/Vorsorgeauszugs nach Aussagekraft des Stichworts (nicht einfach den grössten Betrag).
    public static func totalValue(lines: [String]) -> ValuationProposal? {
        let ranking: [(String, Int)] = [
            ("TOTAL VERMOEGEN", 10), ("GESAMTVERMOEGEN", 10), ("TOTAL PORTFOLIO", 10), ("PORTFOLIOWERT", 9), ("DEPOTWERT", 9),
            ("VORSORGEGUTHABEN", 9), ("TOTAL GUTHABEN", 8), ("GESAMTWERT", 8), ("TOTAL ACCOUNT VALUE", 9), ("ACCOUNT VALUE", 7),
            ("TOTAL VALUE", 7), ("GESAMTKONTOWERT", 9), ("KONTOWERT", 8), ("KONTOSTAND", 6), ("GUTHABEN", 5), ("MARKTWERT TOTAL", 8), ("TOTAL", 2)
        ]
        var best: (score: Int, proposal: ValuationProposal)?
        for line in lines {
            let n = TextNormalizer.normalize(line)
            guard let score = ranking.first(where: { n.contains($0.0) })?.1 else { continue }
            let amounts = StatementTextParser.amount.matches(line).compactMap { NumberParser.parse($0.groups[0] ?? "") }
            guard let value = amounts.last, value > 0 else { continue }
            let date = StatementTextParser.anyDate.first(line)?[1].flatMap { DateParser.parse($0, format: .dmyDot) }
            if best == nil || score > best!.score || (score == best!.score && value > best!.proposal.value) {
                best = (score, ValuationProposal(value: value, date: date, sourceLine: line))
            }
        }
        return best?.proposal
    }

    /// Liest Eckdaten eines Darlehensvertrags/Schuldscheins: Betrag, Zinssatz, Datum.
    public static func loanTerms(text: String) -> (principal: Decimal?, ratePercent: Decimal?, date: LocalDate?) {
        let principalRX = RX(#"(?:Darlehen(?:sbetrag)?|Betrag|Summe|Schuldsumme)[^0-9]{0,40}?(?:CHF|Fr\.)?\s*([0-9'’.,]{4,})"#)
        let rateRX = RX(#"(\d{1,2}(?:[.,]\d{1,3})?)\s*%\s*(?:p\.?\s?a\.?|pro Jahr|jährlich|Zins)|Zins(?:satz)?[^0-9]{0,20}(\d{1,2}(?:[.,]\d{1,3})?)\s*%"#)
        let principal = principalRX.first(text)?[1].flatMap { NumberParser.parse($0.trimmingCharacters(in: CharacterSet(charactersIn: ".,’'"))) }
        let rateGroups = rateRX.first(text)
        let rate = (rateGroups?[1] ?? rateGroups?[2]).flatMap { NumberParser.parse($0.replacingOccurrences(of: ",", with: ".")) }
        let date = StatementTextParser.anyDate.first(text)?[1].flatMap { DateParser.parse($0, format: .dmyDot) }
        return (principal, rate, date)
    }
}
