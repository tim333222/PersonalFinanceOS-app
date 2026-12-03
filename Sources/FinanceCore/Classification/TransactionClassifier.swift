import Foundation

// MARK: - Gelernte Regeln

/// Aus Benutzerbestätigungen gelernte Zuordnung eines Händlers.
/// Statt einer starren 1:1-Regel werden Häufigkeiten gezählt: Wird ein Händler für verschiedene
/// Kategorien verwendet, sinkt die Sicherheit automatisch und die Buchung wird zur Prüfung vorgelegt.
public struct CategorizationRule: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var merchantKey: String
    public var categoryCounts: [String: Int]
    public var kindCounts: [String: Int]
    public var recurrenceCounts: [String: Int]
    /// Benutzer hat „immer so zuordnen“ gewählt.
    public var pinnedCategoryID: String?
    public var pinnedKind: TransactionKind?
    /// Letzte absolute Beträge (Rappen), für Ausreissererkennung.
    public var recentAmounts: [Int64]
    /// Typische Länge des Leistungszeitraums in Monaten (z. B. 12 bei Jahresprämien).
    public var typicalServiceMonths: Int?
    public var isActive: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), merchantKey: String) {
        self.id = id
        self.merchantKey = merchantKey
        self.categoryCounts = [:]
        self.kindCounts = [:]
        self.recurrenceCounts = [:]
        self.pinnedCategoryID = nil
        self.pinnedKind = nil
        self.recentAmounts = []
        self.typicalServiceMonths = nil
        self.isActive = true
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var totalConfirmations: Int { categoryCounts.values.reduce(0, +) }

    public var dominantCategory: (id: String, share: Double)? {
        guard let top = categoryCounts.max(by: { $0.value < $1.value }), totalConfirmations > 0 else { return nil }
        return (top.key, Double(top.value) / Double(totalConfirmations))
    }

    public var dominantKind: TransactionKind? {
        guard let top = kindCounts.max(by: { $0.value < $1.value }) else { return nil }
        return TransactionKind(rawValue: top.key)
    }

    public var dominantRecurrence: Recurrence? {
        guard let top = recurrenceCounts.max(by: { $0.value < $1.value }) else { return nil }
        return Recurrence(rawValue: top.key)
    }

    public var averageAmount: Int64? {
        guard !recentAmounts.isEmpty else { return nil }
        return recentAmounts.reduce(0, +) / Int64(recentAmounts.count)
    }
}

public enum RuleLearner {
    /// Lernt aus einer vom Benutzer bestätigten Buchung.
    /// - Parameter alwaysUse: Benutzer möchte diese Zuordnung künftig fest verwenden.
    @discardableResult
    public static func learn(from t: Transaction, rules: inout [CategorizationRule], alwaysUse: Bool = false) -> CategorizationRule? {
        let key = TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose)
        guard !key.isEmpty, t.kind != .unclassified else { return nil }
        var rule: CategorizationRule
        let legacy = TextNormalizer.legacyMerchantKey(counterparty: t.counterparty, purpose: t.purpose)
        // Regel unter neuem Schlüssel, sonst eine ältere Regel (bis 0.25) übernehmen und auf den neuen Schlüssel heben
        let index = rules.firstIndex { $0.merchantKey == key }
            ?? (legacy.isEmpty ? nil : rules.firstIndex { $0.merchantKey == legacy })
        if let index { rule = rules[index]; rule.merchantKey = key } else { rule = CategorizationRule(merchantKey: key) }

        if let cat = t.categoryID { rule.categoryCounts[cat, default: 0] += 1 }
        rule.kindCounts[t.kind.rawValue, default: 0] += 1
        if t.recurrence != .unknown { rule.recurrenceCounts[t.recurrence.rawValue, default: 0] += 1 }
        rule.recentAmounts.append(abs(t.amount.minorUnits))
        if rule.recentAmounts.count > 12 { rule.recentAmounts.removeFirst(rule.recentAmounts.count - 12) }
        if let p = t.servicePeriod, p.spansMultipleMonths { rule.typicalServiceMonths = p.months.count }
        if alwaysUse {
            rule.pinnedCategoryID = t.categoryID
            rule.pinnedKind = t.kind
        }
        rule.updatedAt = Date()
        if let index { rules[index] = rule } else { rules.append(rule) }
        return rule
    }
}

/// Findet die gelernte Regel zu einer Buchung – auch Regeln, die vor Version 0.26 unter einem älteren Schlüssel
/// gelernt wurden.
public enum RuleLookup {
    public static func rule(for t: Transaction, in rules: [CategorizationRule]) -> CategorizationRule? {
        let key = TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose)
        if !key.isEmpty, let r = rules.first(where: { $0.isActive && $0.merchantKey == key }) { return r }
        let legacy = TextNormalizer.legacyMerchantKey(counterparty: t.counterparty, purpose: t.purpose)
        guard !legacy.isEmpty else { return nil }
        return rules.first { $0.isActive && $0.merchantKey == legacy }
    }

    /// Ähnlicher gelernter Händler (gleiches erstes, aussagekräftiges Wort). Nur für unbekannte Händler – bekannte
    /// Marken erkennt das Grundwissen sicherer.
    public static func similarRule(for t: Transaction, in rules: [CategorizationRule],
                                   knowledgeBase: MerchantKnowledgeBase = .swissDefault) -> CategorizationRule? {
        let key = TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose)
        let source = MerchantNameCleaner.merchantSource(counterparty: t.counterparty, purpose: t.purpose)
        guard knowledgeBase.brandKey(tokens: TextNormalizer.tokens(source)) == nil,
              let first = key.split(separator: " ").first.map(String.init), first.count >= 4 else { return nil }
        let candidates = rules.filter { r in
            r.isActive && r.merchantKey != key && r.merchantKey.split(separator: " ").first.map(String.init) == first
        }
        return candidates.max { $0.totalConfirmations < $1.totalConfirmations }
    }
}

// MARK: - Klassifikation

public struct ClassificationResult: Hashable, Sendable {
    public var kind: TransactionKind
    public var categoryID: String?
    public var scope: EntityRef
    public var recurrence: Recurrence
    public var servicePeriod: ServicePeriod?
    public var linkedAccountID: UUID?
    public var isThirteenthSalary: Bool
    public var confidence: Confidence
    public var reasons: [String]
    public var questions: [ReviewQuestion]
    public var person: String? = nil
}

public struct ClassifierContext: Sendable {
    public var accounts: [Account]
    /// Institute (für die Zuordnung von Wallet-Aufladungen, z. B. Konto bei Revolut).
    public var institutions: [Institution] = []
    public var categories: [FinanceCategory]
    public var rules: [CategorizationRule]
    public var companies: [CompanyProfile]
    public var knowledgeBase: MerchantKnowledgeBase
    /// Erwarteter regulärer Monatslohn (zur Erkennung des 13. Monatslohns).
    public var regularSalary: Money?
    /// Name des Benutzers (Überweisungen an sich selbst sind Umbuchungen).
    public var ownerName: String = ""

    public init(accounts: [Account], categories: [FinanceCategory], rules: [CategorizationRule], companies: [CompanyProfile] = [],
                knowledgeBase: MerchantKnowledgeBase = .swissDefault, regularSalary: Money? = nil) {
        self.accounts = accounts
        self.categories = categories
        self.rules = rules
        self.companies = companies
        self.knowledgeBase = knowledgeBase
        self.regularSalary = regularSalary
    }
}

public enum TransactionClassifier {

    public static func classify(_ t: Transaction, context: ClassifierContext) -> ClassificationResult {
        let account = context.accounts.first { $0.id == t.accountID }
        let text = "\(t.counterparty) \(t.purpose)"
        let tokens = TextNormalizer.tokens(text)
        var result = ClassificationResult(kind: .unclassified, categoryID: nil, scope: account?.owner ?? .person,
                                          recurrence: .unknown, servicePeriod: nil, linkedAccountID: nil,
                                          isThirteenthSalary: false, confidence: .low, reasons: [], questions: [])

        // 1. Gegenkonto ist ein eigenes Konto (IBAN-Abgleich) → Transfer-Art bestimmen.
        if let iban = t.counterpartyIBAN.map(IBANUtil.normalize), !iban.isEmpty,
           let target = context.accounts.first(where: { $0.normalizedIBAN == iban && $0.id != t.accountID }) {
            return classifyOwnAccountFlow(t, from: account, to: target, base: result)
        }

        // 1a. Eigenes Konto im Text erkannt (IBAN, Kartennummer, eigene Stichwörter, Kontoname, eigener Name).
        if let hint = OwnAccountRecognizer.transferHint(counterparty: t.counterparty, purpose: t.purpose, amount: t.amount,
                                                        sourceAccountID: t.accountID, accounts: context.accounts,
                                                        institutions: context.institutions, ownerName: context.ownerName) {
            if let target = hint.target {
                var r = classifyOwnAccountFlow(t, from: account, to: target, base: result)
                if !hint.strong && r.confidence == .high { r.confidence = .medium }
                r.reasons.insert(hint.reason, at: 0)
                return r
            }
            result.kind = .internalTransfer
            result.confidence = .medium
            result.reasons.append(hint.reason)
            result.questions.append(ReviewQuestion(type: .internalTransfer, prompt: "Geld an dich selbst – auf welches deiner Konten? Lege das Konto unter Konten an, dann ordnet die App es künftig selbst zu."))
            return result
        }

        // 1b. Cashback-Gutschrift (vor dem Kartenausgleich, denn auch sie heisst oft „Gutschrift“) → macht die Käufe derselben Abrechnung anteilig günstiger (keine Einnahme).
        if CashbackDetector.isCashbackCredit(tokens: tokens, amount: t.amount) {
            result.kind = .refund
            result.categoryID = resolveCategory(CashbackAllocator.categoryID, in: context)
            result.confidence = result.categoryID != nil ? .high : .medium
            result.reasons.append("Cashback-Gutschrift – wird anteilig auf alle Käufe dieser Abrechnung verteilt: jeder Kauf wird entsprechend günstiger, keine Einnahme.")
            return result
        }

        // 2. Kreditkartenkonto: Gutschrift mit Ausgleichstext ist ein Ausgleich, keine Einnahme.
        // Ausnahme: Gutschrift eines bekannten Händlers (Retoure bei Zalando, BestSecret …) ist eine Rückerstattung.
        if account?.type == .creditCard, t.amount.isPositive, isSettlementText(tokens), !isMerchantCredit(t, tokens: tokens, context: context) {
            result.kind = .creditCardSettlement
            result.confidence = .high
            result.reasons.append("Zahlungseingang auf der Kreditkarte mit Ausgleichstext – kein Einkommen.")
            return result
        }
        // Bankkonto: Belastung durch Kartenherausgeber/Abrechnungstext → Kreditkartenausgleich.
        if account?.type != .creditCard, t.amount.isNegative, isCardIssuerSettlement(tokens) {
            result.kind = .creditCardSettlement
            result.linkedAccountID = cardAccount(for: tokens, context: context)?.id
            result.confidence = context.accounts.contains { $0.type == .creditCard } ? .high : .medium
            result.reasons.append("Abbuchung einer Kreditkartenabrechnung – die Einzelkäufe werden auf der Karte gezählt, die Abbuchung nicht nochmals.")
            if result.confidence == .medium {
                result.questions.append(ReviewQuestion(type: .internalTransfer, prompt: "Kreditkartenabrechnung erkannt, aber kein Kreditkartenkonto erfasst. Bitte Kreditkartenkonto anlegen, damit die Einzelkäufe gezählt werden."))
            }
            return result
        }

        // 2b. Aufladung eines eigenen Wallets (Revolut, Wise, Yuh …) → Umbuchung, nie Ausgabe oder Einnahme.
        if let topUp = WalletTopUpDetector.detect(tokens: tokens, amount: t.amount, account: account, accounts: context.accounts,
                                                   institutions: context.institutions) {
            result.kind = .internalTransfer
            result.linkedAccountID = topUp.counterAccountID
            if t.amount.isNegative {
                if topUp.counterAccountID != nil {
                    result.confidence = .high
                    result.reasons.append("Aufladung deines \(topUp.provider)-Kontos – Umbuchung zwischen eigenen Konten, keine Ausgabe.")
                } else {
                    result.confidence = .low
                    result.reasons.append("Aufladung bei \(topUp.provider) erkannt – vermutlich Umbuchung auf dein eigenes \(topUp.provider)-Konto.")
                    result.questions.append(ReviewQuestion(type: .internalTransfer,
                        prompt: "Aufladung bei \(topUp.provider): Ist das dein eigenes Konto? Importiere den \(topUp.provider)-Auszug, damit das Guthaben im Vermögen zählt."))
                }
            } else {
                result.confidence = topUp.counterAccountID != nil ? .high : .medium
                result.reasons.append("Aufladung per Karte\(topUp.cardLast4.map { " ··\($0)" } ?? "") – Umbuchung zwischen eigenen Konten, keine Einnahme.")
                if topUp.counterAccountID == nil {
                    result.questions.append(ReviewQuestion(type: .internalTransfer,
                        prompt: "Aufladung per Karte\(topUp.cardLast4.map { " ··\($0)" } ?? ""): Importiere auch die Kreditkartenabrechnung, damit die Belastung erfasst ist."))
                }
            }
            return result
        }

        // 2d. Bargeldbezug → Umbuchung aufs eigene Bargeld.
        if account?.type != .cash, CashWithdrawalDetector.isWithdrawal(tokens, amount: t.amount) {
            let owner = account?.owner ?? .person
            if let cash = context.accounts.first(where: { $0.type == .cash && !$0.isArchived && $0.owner == owner }) {
                result.kind = .internalTransfer
                result.linkedAccountID = cash.id
                result.confidence = .high
                result.reasons.append("Bargeldbezug – Umbuchung auf dein Bargeld („\(cash.name)“), keine Ausgabe.")
            } else {
                result.kind = .expense
                result.categoryID = resolveCategory("sonstiges", in: context)
                result.confidence = .medium
                result.reasons.append("Bargeldbezug – ohne Bargeld-Konto als Ausgabe gezählt. Mit einem Bargeld-Konto wird Bargeld separat geführt.")
            }
            return result
        }

        // 3. Zahlung zwischen mir und meiner GmbH → Art muss bestätigt werden.
        if let company = matchedCompany(tokens, context.companies), account?.owner.isPerson ?? true {
            result.scope = .person
            result.confidence = .low
            result.kind = .unclassified
            result.reasons.append("Gegenpartei ist die eigene Gesellschaft „\(company.name)“.")
            result.questions.append(ReviewQuestion(type: .companyFlow,
                prompt: "Zahlung zwischen dir und \(company.name): Ist es Lohn, Darlehen, Rückzahlung, Zins, Dividende, Einlage oder etwas anderes?"))
            return result
        }

        // 4. Gelernte Regel (hat Vorrang vor Grundwissen).
        let person = PersonTransferDetector.detect(counterparty: t.counterparty, purpose: t.purpose, knowledgeBase: context.knowledgeBase)
        result.person = person?.name
        if let rule = RuleLookup.rule(for: t, in: context.rules) {
            applyRule(rule, to: &result, transaction: t)
        } else if let similar = RuleLookup.similarRule(for: t, in: context.rules, knowledgeBase: context.knowledgeBase), person == nil {
            // Ähnlicher, bereits gelernter Händler (z. B. „Café Linde Altstadt“ ↔ „Café Linde“): Vorschlag, aber prüfen
            applyRule(similar, to: &result, transaction: t)
            result.confidence = min(result.confidence, .medium)
            result.reasons.append("Ähnlich wie der gelernte Händler „\(similar.merchantKey.capitalized)“.")
        } else if VoucherDetector.isVoucher(tokens) {
            // Gutschein/Guthaben gekauft (z. B. Poinz): wofür er verwendet wird, weiss nur der Benutzer
            result.kind = t.amount.isNegative ? .expense : .refund
            result.confidence = .low
            result.reasons.append("Gutschein oder Guthaben gekauft – die Kategorie hängt davon ab, wofür er verwendet wird.")
            result.questions.append(ReviewQuestion(type: .voucher, prompt: "Gutschein/Guthaben gekauft – wofür wird er verwendet (z. B. Lebensmittel, Restaurant)?"))
            return result
        } else if let person {
            // Geld an/von einer Person: Auslage, Rückzahlung, Geschenk oder Anteil an einer gemeinsamen Ausgabe?
            result.kind = t.amount.isNegative ? .personalAdvance : .personalAdvanceRepaid
            result.confidence = .low
            result.reasons.append(t.amount.isNegative ? "Geld an \(person.name) geschickt." : "Geld von \(person.name) erhalten.")
            result.questions.append(ReviewQuestion(type: .personTransfer, prompt: t.amount.isNegative
                ? "Geld an \(person.name): ausgelegt (kommt zurück), Geschenk oder dein Anteil an einer Ausgabe?"
                : "Geld von \(person.name): Rückzahlung, Anteil an einer geteilten Ausgabe, Geschenk oder Einnahme?"))
            return result
        } else if let template = context.knowledgeBase.match(tokens: tokens) {
            applyTemplate(template, to: &result, transaction: t, context: context)
        } else {
            result.kind = t.amount.isNegative ? .expense : .income
            result.confidence = .low
            result.reasons.append("Neuer Händler „\(MerchantNameCleaner.displayName(counterparty: t.counterparty, purpose: t.purpose))“ – nach deiner Bestätigung erkennt die App ihn künftig selbst.")
            result.questions.append(ReviewQuestion(type: .category, prompt: "Zu welcher Kategorie gehört diese Zahlung?"))
            result.questions.append(ReviewQuestion(type: .recurrence, prompt: "Ist dies eine einmalige oder wiederkehrende Zahlung?"))
        }

        // 5. Vorzeichen-Plausibilität.
        if result.kind == .expense && t.amount.isPositive {
            result.kind = .refund
            result.confidence = min(result.confidence, .medium)
            result.reasons.append("Gutschrift bei einem Ausgaben-Händler – als Rückerstattung eingeordnet.")
            result.questions.append(ReviewQuestion(type: .refund, prompt: "Ist dies eine Rückerstattung?"))
        }
        if result.kind == .income && t.amount.isNegative {
            result.kind = .expense
            result.confidence = .low
            result.reasons.append("Einkommens-Stichwort, aber Belastung – Zuordnung unklar.")
        }

        // 6. Leistungszeitraum erkennen (Vorauszahlung, Miete für Folgemonat usw.).
        assignServicePeriod(&result, transaction: t, context: context, text: text)

        // 7. 13. Monatslohn erkennen.
        if result.kind == .income, result.categoryID == "lohn" {
            detectThirteenth(&result, transaction: t, context: context, tokens: tokens)
        }

        // 8. Unklare Konten (GmbH-Konto) → Geltungsbereich festhalten.
        if case .company = result.scope, result.categoryID != nil,
           let cat = context.categories.first(where: { $0.id == result.categoryID }), cat.group != .geschaeft {
            result.questions.append(ReviewQuestion(type: .privateOrCompany, prompt: "Buchung auf einem GmbH-Konto mit privater Kategorie – ist das eine private oder eine geschäftliche Ausgabe?"))
            result.confidence = .low
        }
        return result
    }

    // MARK: Teilschritte

    static func classifyOwnAccountFlow(_ t: Transaction, from source: Account?, to target: Account, base: ClassificationResult) -> ClassificationResult {
        var r = base
        r.linkedAccountID = target.id
        r.confidence = .high
        let sourceOwner = source?.owner ?? .person
        if sourceOwner != target.owner {
            r.kind = .unclassified
            r.confidence = .low
            r.reasons.append("Überweisung zwischen Privatperson und GmbH (Konto „\(target.name)“).")
            r.questions.append(ReviewQuestion(type: .companyFlow, prompt: "Ist dies ein Darlehen, eine Rückzahlung, ein Zins, Lohn, eine Dividende oder eine Kapitaleinlage?"))
            return r
        }
        switch target.type {
        case .creditCard where t.amount.isPositive && source?.type != .creditCard:
            // Geld kommt VON der eigenen Karte (z. B. Revolut-Aufladung per Kreditkarte) – Umbuchung, kein Kartenausgleich
            r.kind = .internalTransfer
            r.reasons.append("Aufladung von deiner Kreditkarte „\(target.name)“ – Umbuchung zwischen eigenen Konten, keine Einnahme.")
        case .creditCard:
            r.kind = .creditCardSettlement
            r.reasons.append("Gegenkonto ist die eigene Kreditkarte „\(target.name)“ – Ausgleich, keine Ausgabe.")
        case .pillar3a:
            r.kind = .pillar3aContribution
            r.categoryID = "saeule3a"
            r.reasons.append("Gegenkonto ist das eigene Säule-3a-Konto „\(target.name)“ – Vermögensaufbau.")
        case .brokerage:
            r.kind = .investmentTransfer
            r.reasons.append("Gegenkonto ist das eigene Depot „\(target.name)“ – Vermögensumschichtung.")
        default:
            r.kind = .internalTransfer
            r.reasons.append("Gegenkonto ist das eigene Konto „\(target.name)“ – interner Transfer, keine Ausgabe.")
        }
        return r
    }

    /// Gutschrift von einem Händler (bekannte Marke oder gelernter Händler), nicht vom Kartenherausgeber.
    static func isMerchantCredit(_ t: Transaction, tokens: [String], context: ClassifierContext) -> Bool {
        if isCardIssuerSettlement(tokens) { return false }
        if let m = context.knowledgeBase.identify(tokens: tokens), !m.brand.isGeneric, m.template.kind == .expense { return true }
        if let rule = RuleLookup.rule(for: t, in: context.rules), let kind = rule.dominantKind, kind == .expense || kind == .refund { return true }
        return false
    }

    static func isSettlementText(_ tokens: [String]) -> Bool {
        let keys: [[String]] = [["ZAHLUNG"], ["EINZAHLUNG"], ["IHRE", "ZAHLUNG"], ["LSV"], ["AUSGLEICH"], ["PAYMENT"], ["DANKE"], ["BEZAHLT"], ["EBILL"], ["GUTSCHRIFT"]]
        return keys.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
    }

    /// Passende Kreditkarte zur Abbuchung: Kartenherausgeber im Kontonamen, im Institut oder in eigenen Stichwörtern,
    /// sonst die letzten vier Kartenziffern im Text. Bei mehreren Karten ohne eindeutigen Hinweis: keine (nicht raten).
    static func cardAccount(for tokens: [String], context: ClassifierContext) -> Account? {
        let cards = context.accounts.filter { $0.type == .creditCard && !$0.isArchived }
        let issuers = ["SWISSCARD", "VISECA", "CORNERCARD", "CORNER", "CEMBRA", "AMERICAN", "UBS", "POSTFINANCE"]
        func words(_ a: Account) -> Set<String> {
            var w = Set(TextNormalizer.tokens(a.name))
            if let inst = context.institutions.first(where: { $0.id == a.institutionID }) { w.formUnion(TextNormalizer.tokens(inst.name)) }
            for k in a.keywords ?? [] { w.formUnion(TextNormalizer.tokens(k)) }
            return w
        }
        if let issuer = issuers.first(where: { tokens.contains($0) }) {
            let matching = cards.filter { words($0).contains(issuer) }
            if matching.count == 1 { return matching[0] }
            if matching.count > 1, let byDigits = matching.first(where: { a in a.cardLast4.map { tokens.contains($0) } ?? false }) { return byDigits }
        }
        if let byDigits = cards.first(where: { a in a.cardLast4.map { !$0.isEmpty && tokens.contains($0) } ?? false }) { return byDigits }
        return cards.count == 1 ? cards.first : nil
    }

    static func isCardIssuerSettlement(_ tokens: [String]) -> Bool {
        let issuers: [[String]] = [["VISECA"], ["SWISSCARD"], ["CORNERCARD"], ["CEMBRA"], ["UBS", "CARD", "CENTER"],
                                   ["POSTFINANCE", "CARD"], ["KREDITKARTE"], ["KREDITKARTENABRECHNUNG"], ["CREDIT", "CARD"], ["AMERICAN", "EXPRESS"]]
        return issuers.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
    }

    static func matchedCompany(_ tokens: [String], _ companies: [CompanyProfile]) -> CompanyProfile? {
        companies.first { company in
            let phrases = ([company.name] + company.matchKeywords).map { TextNormalizer.tokens($0) }.filter { !$0.isEmpty }
            return phrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
        }
    }

    /// Kategorie des Grundwissens auf die Kategorien des Benutzers abbilden: existiert sie nicht (mehr), wird eine
    /// gleichwertige aus derselben Gruppe verwendet – sonst keine (dann fragt die App).
    static func resolveCategory(_ id: String?, in context: ClassifierContext) -> String? {
        guard let id else { return nil }
        guard !context.categories.isEmpty else { return id }
        let active = context.categories.filter { !$0.isArchived }
        if active.contains(where: { $0.id == id }) { return id }
        guard let template = DefaultConfiguration.categories.first(where: { $0.id == id }) else { return nil }
        return active.first { $0.group == template.group && $0.isIncome == template.isIncome && !$0.isSavings }?.id
    }

    static func applyRule(_ rule: CategorizationRule, to r: inout ClassificationResult, transaction t: Transaction) {
        if let pinned = rule.pinnedCategoryID {
            r.categoryID = pinned
            r.kind = rule.pinnedKind ?? rule.dominantKind ?? (t.amount.isNegative ? .expense : .income)
            r.confidence = .high
            r.reasons.append("Feste Regel: „\(rule.merchantKey)“ wird immer so zugeordnet.")
        } else if let dominant = rule.dominantCategory {
            r.categoryID = dominant.id
            r.kind = rule.dominantKind ?? (t.amount.isNegative ? .expense : .income)
            let n = rule.totalConfirmations
            if dominant.share >= 0.999 && n >= 2 {
                r.confidence = .high
                r.reasons.append("„\(rule.merchantKey)“ wurde \(n)× gleich bestätigt.")
            } else if dominant.share >= 0.75 {
                r.confidence = .medium
                r.reasons.append("„\(rule.merchantKey)“ wurde bisher meist so bestätigt (\(Int(dominant.share * 100)) % von \(n)).")
            } else {
                r.confidence = .low
                r.reasons.append("„\(rule.merchantKey)“ wurde für verschiedene Kategorien verwendet – bitte prüfen.")
                r.questions.append(ReviewQuestion(type: .category, prompt: "Dieser Händler wird für unterschiedliche Zwecke genutzt. Welche Kategorie passt diesmal?"))
            }
        } else {
            r.kind = rule.dominantKind ?? (t.amount.isNegative ? .expense : .income)
            r.confidence = .medium
            r.reasons.append("Art gelernt aus früheren Bestätigungen von „\(rule.merchantKey)“.")
        }
        if let rec = rule.dominantRecurrence { r.recurrence = rec }

        // Ausreisser: Betrag weicht stark vom gewohnten Betrag ab (z. B. Swisscom CHF 890 statt CHF 70).
        if let avg = rule.averageAmount, avg > 0 {
            let ratio = Double(abs(t.amount.minorUnits)) / Double(avg)
            if ratio > 3 || ratio < 1.0 / 3.0 {
                r.confidence = .low
                r.reasons.append("Betrag \(t.amount.magnitude.formatted()) weicht stark vom üblichen Betrag (\(Money(minorUnits: avg, currency: t.amount.currency).formatted())) ab.")
                r.questions.append(ReviewQuestion(type: .amountAnomaly, prompt: "Ungewöhnlicher Betrag: einmalige Ausgabe, monatliche Ausgabe oder Vorauszahlung für einen längeren Zeitraum?"))
            }
        }
    }

    static func applyTemplate(_ template: MerchantTemplate, to r: inout ClassificationResult, transaction t: Transaction, context: ClassifierContext) {
        r.kind = template.kind
        r.categoryID = resolveCategory(template.categoryID, in: context)
        r.confidence = template.confidence
        if template.categoryID != nil && r.categoryID == nil { r.confidence = .low }
        if let rec = template.recurrence { r.recurrence = rec }
        let name = context.knowledgeBase.identify(tokens: TextNormalizer.tokens("\(t.counterparty) \(t.purpose)"))
            .flatMap { $0.brand.isGeneric ? nil : $0.brand.display }
        r.reasons.append(name.map { "Erkannt: \($0) – \(template.note)." } ?? "Grundwissen: \(template.note).")
        // Gutschrift eines Händlers = Rückerstattung (Retoure, Krankenkasse erstattet Arztkosten) – reduziert die Ausgaben
        if template.kind == .expense && t.amount.isPositive {
            r.kind = .refund
            r.categoryID = resolveCategory(template.refundCategoryID ?? template.categoryID, in: context)
            r.confidence = min(r.confidence, .medium)
            r.recurrence = .oneTime
            r.reasons.append("Gutschrift\(name.map { " von \($0)" } ?? "") – Rückerstattung, reduziert die Ausgaben in dieser Kategorie.")
        }
        if template.kind == .pillar3aContribution || template.kind == .investmentTransfer {
            // Nur sicher, wenn ein passendes eigenes Zielkonto existiert.
            let targetType: AccountType = template.kind == .pillar3aContribution ? .pillar3a : .brokerage
            let targets = context.accounts.filter { $0.type == targetType && $0.owner == (r.scope) }
            if targets.count == 1 {
                r.linkedAccountID = targets[0].id
            } else {
                r.confidence = .low
                r.questions.append(ReviewQuestion(type: template.kind == .pillar3aContribution ? .investment : .investment,
                    prompt: "Auf welches eigene Konto wurde eingezahlt (Säule 3a oder freies Depot)?"))
            }
        }
        if template.confidence == .low {
            r.questions.append(ReviewQuestion(type: .category, prompt: "\(template.note). Welche Kategorie ist korrekt?"))
        }
    }

    static func assignServicePeriod(_ r: inout ClassificationResult, transaction t: Transaction, context: ClassifierContext, text: String) {
        guard r.kind == .expense || r.kind == .tax else { return }
        let category = context.categories.first { $0.id == r.categoryID }
        let periodic = category?.isTypicallyPeriodic ?? false
        // Nur periodische Rechnungen (Fixkosten) werden verteilt – alles andere zählt im Zahlungsmonat
        if let c = category, c.nature != .fixed, !periodic { return }
        if let found = PeriodExtractor.extract(from: text, paymentDate: t.cashDate, allowMonthNames: periodic) {
            let period = found.period
            // Nur relevant, wenn der Zeitraum vom Zahlungsmonat abweicht.
            if period.spansMultipleMonths || period.start.yearMonth != t.economicDate.yearMonth {
                r.servicePeriod = period
                let monthly = t.amount.magnitude.allocate(weights: period.monthWeights().map(\.weight)).first ?? t.amount.magnitude
                if period.spansMultipleMonths {
                    r.reasons.append("Leistungszeitraum \(period.displayText) erkannt – wirtschaftlich verteilt (ca. \(monthly.formatted()) pro Monat).")
                    if r.recurrence == .unknown || r.recurrence == .monthly { r.recurrence = period.months.count >= 12 ? .annual : .irregular }
                } else {
                    r.reasons.append("Zahlung betrifft \(period.start.yearMonth.displayName) – Cashflow im Zahlungsmonat, Ausgabe im Leistungsmonat.")
                }
                if found.explicitness == .inferredMonth {
                    r.confidence = min(r.confidence, .medium)
                    r.reasons.append("Jahr des Leistungsmonats aus dem Zahlungsdatum abgeleitet.")
                }
                return
            }
        }
        // Jahresstichwort oder typischerweise vorausbezahlt, aber ohne eindeutigen Zeitraum → fragen.
        let template = context.knowledgeBase.match(tokens: TextNormalizer.tokens(text))
        let typicallyPrepaid = template?.typicallyPrepaid ?? false
        let ruleMonths = RuleLookup.rule(for: t, in: context.rules)?.typicalServiceMonths
        if PeriodExtractor.mentionsAnnualPayment(text) || typicallyPrepaid || (ruleMonths ?? 0) > 1 {
            r.confidence = .low
            r.reasons.append("Wahrscheinlich eine Vorauszahlung, aber der Leistungszeitraum ist nicht eindeutig.")
            r.questions.append(ReviewQuestion(type: .servicePeriod, prompt: "Für welchen Zeitraum gilt diese Zahlung? Bitte Anfang und Ende des Leistungszeitraums angeben."))
            if let months = ruleMonths, months > 1,
               let end = ServicePeriod(start: t.cashDate, end: t.cashDate.adding(months: months).adding(days: -1)) {
                r.servicePeriod = end
                r.reasons.append("Vorschlag aus früheren Zahlungen: \(months) Monate ab Zahlungsdatum.")
            }
            return
        }
        // Miete wird in der Regel im Voraus bezahlt: Zahlung ab dem 20. → Folgemonat vorschlagen.
        if r.categoryID == "wohnen", t.cashDate.day >= 20 {
            let next = t.cashDate.yearMonth.next
            r.servicePeriod = .month(next)
            r.confidence = min(r.confidence, .medium)
            r.reasons.append("Mietzahlung am \(t.cashDate.day). des Monats – wird dem Folgemonat \(next.displayName) zugeordnet (bitte bestätigen).")
            r.questions.append(ReviewQuestion(type: .timing, prompt: "Gehört diese Mietzahlung zu \(t.cashDate.yearMonth.displayName) oder zu \(next.displayName)?"))
        }
    }

    static func detectThirteenth(_ r: inout ClassificationResult, transaction t: Transaction, context: ClassifierContext, tokens: [String]) {
        let mentions13 = tokens.contains("13") && (tokens.contains("MONATSLOHN") || tokens.contains("LOHN") || tokens.contains("GRATIFIKATION"))
            || tokens.contains("GRATIFIKATION") || TextNormalizer.contains(phrase: ["13", "MONATSLOHN"], in: tokens)
        var doubled = false
        if let regular = context.regularSalary, regular.minorUnits > 0, regular.currency == t.amount.currency {
            let ratio = Double(t.amount.minorUnits) / Double(regular.minorUnits)
            doubled = ratio > 1.7 && ratio < 2.3
        }
        if mentions13 {
            r.isThirteenthSalary = true
            r.reasons.append("13. Monatslohn erkannt (Text).")
        } else if doubled {
            r.isThirteenthSalary = true
            r.confidence = min(r.confidence, .medium)
            r.reasons.append("Lohnzahlung rund doppelt so hoch wie üblich – vermutlich inkl. 13. Monatslohn.")
        }
    }

    /// Überträgt ein Klassifikationsergebnis auf eine Transaktion.
    /// Bei niedriger Sicherheit wird *nichts* endgültig zugeordnet: Art und Kategorie bleiben offen,
    /// der Vorschlag wird nur als Vorschlag gespeichert.
    public static func apply(_ r: ClassificationResult, to t: inout Transaction) {
        t.suggestedCategoryID = r.categoryID
        t.suggestedKind = r.kind
        t.suggestedServicePeriod = r.servicePeriod
        t.confidence = r.confidence
        t.reasons = r.reasons
        t.openQuestions = r.questions
        t.scope = r.scope
        t.isThirteenthSalary = r.isThirteenthSalary
        if r.linkedAccountID != nil { t.linkedAccountID = r.linkedAccountID }
        if r.person != nil { t.person = r.person }
        switch r.confidence {
        case .high, .medium:
            t.kind = r.kind
            t.categoryID = r.categoryID
            t.servicePeriod = r.servicePeriod
            t.recurrence = r.recurrence
            t.reviewStatus = r.confidence == .high ? .autoHigh : .autoMedium
            // Offene Fragen erzwingen immer eine Prüfung.
            if !r.questions.isEmpty && r.confidence == .medium { t.reviewStatus = .autoMedium }
        case .low:
            t.kind = .unclassified
            t.categoryID = nil
            t.servicePeriod = nil
            t.recurrence = r.recurrence
            t.reviewStatus = .needsReview
        }
    }
}
