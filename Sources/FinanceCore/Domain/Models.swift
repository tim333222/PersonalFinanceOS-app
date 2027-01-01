import Foundation

// MARK: - Rechtsträger

/// Wem gehört ein Konto / eine Forderung? Privatperson oder eine (eigene) Gesellschaft.
public enum EntityRef: Hashable, Codable, Sendable {
    case person
    case company(UUID)

    public var isPerson: Bool { if case .person = self { return true } else { return false } }
    public var companyID: UUID? { if case .company(let id) = self { return id } else { return nil } }
}

// MARK: - Institute und Konten

public enum InstitutionKind: String, Codable, CaseIterable, Sendable {
    case bank, creditCardIssuer, broker, pension, other

    public var label: String {
        switch self {
        case .bank: return "Bank"
        case .creditCardIssuer: return "Kreditkartenherausgeber"
        case .broker: return "Broker / Depotbank"
        case .pension: return "Vorsorge (3a / Freizügigkeit)"
        case .other: return "Andere"
        }
    }
}

public struct Institution: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: InstitutionKind
    /// Dokumentierter Stand der Anbindung (z. B. „Offizielle OpenAPI, OAuth2 – nicht eingerichtet“).
    public var integrationNote: String
    public var notes: String

    public init(id: UUID = UUID(), name: String, kind: InstitutionKind, integrationNote: String = "", notes: String = "") {
        self.id = id
        self.name = name
        self.kind = kind
        self.integrationNote = integrationNote
        self.notes = notes
    }
}

public enum AccountType: String, Codable, CaseIterable, Sendable {
    case checking, savings, cash, creditCard, brokerage, pillar3a, vestedBenefits, otherAsset, otherLiability, mortgage

    public var label: String {
        switch self {
        case .checking: return "Privat-/Lohnkonto"
        case .savings: return "Sparkonto"
        case .cash: return "Bargeld"
        case .creditCard: return "Kreditkarte"
        case .brokerage: return "Wertschriftendepot"
        case .pillar3a: return "Säule 3a"
        case .vestedBenefits: return "Freizügigkeit / weitere Vorsorge"
        case .otherAsset: return "Sonstiger Vermögenswert"
        case .otherLiability: return "Sonstige Verbindlichkeit"
        case .mortgage: return "Hypothek / Kredit"
        }
    }

    /// Frei verfügbare Liquidität (für Monatsende-Prognose).
    public var isLiquid: Bool { self == .checking || self == .savings || self == .cash }
    public var isRetirement: Bool { self == .pillar3a || self == .vestedBenefits }
    public var isInvestment: Bool { self == .brokerage || self == .pillar3a || self == .vestedBenefits }
}

public struct Account: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var institutionID: UUID?
    public var owner: EntityRef
    public var type: AccountType
    public var currency: String
    public var iban: String?
    public var openingBalance: Money?
    public var openingDate: LocalDate?
    public var isArchived: Bool
    public var notes: String
    /// Letzte vier Ziffern der Karte (Kreditkarte, Debitkarte) – aus der Einrichtung, für die Erkennung von Abrechnungen.
    /// Optional: ältere Daten ohne dieses Feld werden weiterhin gelesen.
    public var cardLast4: String?
    /// Eigene Stichwörter, an denen Auszüge und Umbuchungen dieses Kontos erkannt werden (z. B. „Sparkonto Ferien“, Kontonummer).
    public var keywords: [String]?
    /// Weitere Währungen im selben Konto (z. B. Saxo: Hauptwährung CHF, dazu USD und EUR). Optional, tolerant gelesen.
    public var extraCurrencies: [String]?
    /// Wie oft kommt ein Auszug? 1 = monatlich (Standard), 3 = quartalsweise, 12 = jährlich. Optional, tolerant gelesen.
    public var statementIntervalMonths: Int?

    public init(id: UUID = UUID(), name: String, institutionID: UUID? = nil, owner: EntityRef = .person,
                type: AccountType, currency: String = "CHF", iban: String? = nil,
                openingBalance: Money? = nil, openingDate: LocalDate? = nil, isArchived: Bool = false, notes: String = "",
                cardLast4: String? = nil, keywords: [String]? = nil, extraCurrencies: [String]? = nil) {
        self.id = id
        self.name = name
        self.institutionID = institutionID
        self.owner = owner
        self.type = type
        self.currency = currency
        self.iban = iban
        self.openingBalance = openingBalance
        self.openingDate = openingDate
        self.isArchived = isArchived
        self.notes = notes
        self.cardLast4 = cardLast4
        self.keywords = keywords
        self.extraCurrencies = extraCurrencies
    }

    /// Hauptwährung zuerst, danach weitere Währungen des Kontos.
    public var allCurrencies: [String] {
        [currency] + (extraCurrencies ?? []).filter { $0 != currency }
    }

    public var normalizedIBAN: String? {
        guard let iban, !iban.isEmpty else { return nil }
        return IBANUtil.normalize(iban)
    }
}

public enum IBANUtil {
    public static func normalize(_ s: String) -> String {
        s.uppercased().filter { $0.isLetter || $0.isNumber }
    }
}

// MARK: - Transaktionsarten

/// Wirtschaftliche Art einer Buchung. Entscheidet, ob sie Konsum, Einkommen oder nur
/// eine Vermögensumschichtung ist. Das ist der Kern gegen Doppelzählungen.
public enum TransactionKind: String, Codable, CaseIterable, Sendable {
    case unclassified
    case expense
    case income
    case refund
    case internalTransfer
    case creditCardSettlement
    case pillar3aContribution
    case investmentTransfer
    case loanGranted
    case loanRepaymentReceived
    case loanInterestReceived
    case loanTaken
    case loanRepaymentPaid
    case loanInterestPaid
    case capitalContribution
    case dividendReceived
    case tax
    /// Geld an eine Person, das zurückkommt (ausgelegt, vorgestreckt, geliehen) – keine Ausgabe, sondern eine Forderung.
    case personalAdvance
    /// Rückzahlung einer Person für zuvor ausgelegtes Geld – keine Einnahme.
    case personalAdvanceRepaid

    public var label: String {
        switch self {
        case .unclassified: return "Noch nicht eingeordnet"
        case .expense: return "Ausgabe"
        case .income: return "Einnahme"
        case .refund: return "Rückerstattung"
        case .internalTransfer: return "Interner Transfer"
        case .creditCardSettlement: return "Kreditkartenausgleich"
        case .pillar3aContribution: return "Einzahlung Säule 3a"
        case .investmentTransfer: return "Ein-/Auszahlung Depot"
        case .loanGranted: return "Darlehen gewährt"
        case .loanRepaymentReceived: return "Darlehensrückzahlung erhalten"
        case .loanInterestReceived: return "Darlehenszins erhalten"
        case .loanTaken: return "Darlehen erhalten"
        case .loanRepaymentPaid: return "Darlehen getilgt"
        case .loanInterestPaid: return "Darlehenszins bezahlt"
        case .capitalContribution: return "Kapitaleinlage GmbH"
        case .dividendReceived: return "Dividende erhalten"
        case .tax: return "Steuerzahlung"
        case .personalAdvance: return "Für jemanden ausgelegt"
        case .personalAdvanceRepaid: return "Rückzahlung einer Person"
        }
    }

    public var flowClass: FlowClass {
        switch self {
        case .unclassified: return .pending
        case .expense, .tax, .loanInterestPaid, .refund: return .consumption
        case .income, .loanInterestReceived, .dividendReceived: return .income
        case .internalTransfer, .creditCardSettlement: return .neutral
        case .pillar3aContribution, .investmentTransfer, .loanGranted, .loanRepaymentReceived,
             .loanTaken, .loanRepaymentPaid, .capitalContribution, .personalAdvance, .personalAdvanceRepaid: return .wealthShift
        }
    }
}

public enum FlowClass: String, Codable, Sendable {
    /// Konsum (Rückerstattungen reduzieren ihn).
    case consumption
    case income
    /// Reine Verschiebung zwischen eigenen Konten (inkl. Kreditkartenausgleich) – nie Ausgabe.
    case neutral
    /// Vermögensumschichtung (3a, Depot, Darlehen, Einlage) – kein Konsum, kein Einkommen.
    case wealthShift
    /// Noch nicht eingeordnet – wird separat als „offen“ ausgewiesen, nie stillschweigend gezählt.
    case pending
}

public enum Recurrence: String, Codable, CaseIterable, Sendable {
    case unknown, oneTime, monthly, quarterly, semiAnnual, annual, irregular

    public var label: String {
        switch self {
        case .unknown: return "Unbekannt"
        case .oneTime: return "Einmalig"
        case .monthly: return "Monatlich"
        case .quarterly: return "Quartalsweise"
        case .semiAnnual: return "Halbjährlich"
        case .annual: return "Jährlich"
        case .irregular: return "Unregelmässig wiederkehrend"
        }
    }

    public var isRecurring: Bool { self == .monthly || self == .quarterly || self == .semiAnnual || self == .annual || self == .irregular }
}

public enum Confidence: Int, Codable, Comparable, CaseIterable, Sendable {
    case low = 0, medium = 1, high = 2

    public var label: String {
        switch self {
        case .low: return "Niedrig"
        case .medium: return "Mittel"
        case .high: return "Hoch"
        }
    }

    public static func < (lhs: Confidence, rhs: Confidence) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum ReviewStatus: String, Codable, CaseIterable, Sendable {
    /// Niedrige Sicherheit – muss im Review-Center geprüft werden, zählt bis dahin nicht.
    case needsReview
    /// Hohe Sicherheit – automatisch zugeordnet.
    case autoHigh
    /// Mittlere Sicherheit – zugeordnet, aber mit sichtbarem Hinweis.
    case autoMedium
    /// Vom Benutzer bestätigt.
    case confirmed

    public var label: String {
        switch self {
        case .needsReview: return "Prüfung nötig"
        case .autoHigh: return "Automatisch (hoch)"
        case .autoMedium: return "Automatisch (mit Hinweis)"
        case .confirmed: return "Bestätigt"
        }
    }

    public var isFinal: Bool { self != .needsReview }
}

public enum ReviewQuestionType: String, Codable, CaseIterable, Sendable {
    case category, timing, servicePeriod, privateOrCompany, refund, internalTransfer, loan,
         investment, recurrence, companyFlow, amountAnomaly, signUncertain, possibleDuplicate,
         personTransfer, voucher
}

public struct ReviewQuestion: Hashable, Codable, Identifiable, Sendable {
    public var id: UUID
    public var type: ReviewQuestionType
    public var prompt: String

    public init(id: UUID = UUID(), type: ReviewQuestionType, prompt: String) {
        self.id = id
        self.type = type
        self.prompt = prompt
    }
}

// MARK: - Transaktion

public struct Transaction: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var accountID: UUID
    /// Transaktions-ID der Bank, falls vorhanden.
    public var externalID: String?

    // Zeitinformationen – bewusst getrennt, nie miteinander verwechseln.
    /// Transaktionsdatum (z. B. Kaufdatum bei Kreditkarten).
    public var transactionDate: LocalDate?
    /// Buchungsdatum auf dem Konto.
    public var bookingDate: LocalDate
    /// Valutadatum.
    public var valueDate: LocalDate?
    /// Zahlungsdatum, falls abweichend erfasst.
    public var paymentDate: LocalDate?
    /// Wirtschaftlicher Leistungszeitraum (z. B. Versicherungsperiode, Miete Dezember).
    public var servicePeriod: ServicePeriod?
    /// Manuell gesetzter Budgetmonat (übersteuert die Ableitung, falls kein Leistungszeitraum gesetzt ist).
    public var budgetMonthOverride: YearMonth?
    /// Zeitpunkt der Verbuchung vom Benutzer festgelegt (verteilen oder im Zahlungsmonat) – hat immer Vorrang.
    public var servicePeriodManual: Bool?

    /// Betrag aus Sicht des Kontos: negativ = Abfluss, positiv = Zufluss.
    public var amount: Money
    /// Ursprünglicher Fremdwährungsbetrag (z. B. EUR-Einkauf auf CHF-Karte).
    public var originalAmount: Money?

    public var counterparty: String
    public var counterpartyIBAN: String?
    public var purpose: String

    public var kind: TransactionKind
    public var categoryID: String?
    public var scope: EntityRef
    public var recurrence: Recurrence

    public var linkedAccountID: UUID?
    public var linkedTransactionID: UUID?
    public var loanID: UUID?
    public var isThirteenthSalary: Bool

    // Prüfstatus und Begründung
    public var reviewStatus: ReviewStatus
    public var confidence: Confidence
    public var reasons: [String]
    public var openQuestions: [ReviewQuestion]
    public var suggestedCategoryID: String?
    public var suggestedKind: TransactionKind?
    /// Gegenpartei ist eine Privatperson (z. B. TWINT an/von Lisa Muster) – für Auslagen und Rückzahlungen.
    public var person: String?
    public var suggestedServicePeriod: ServicePeriod?

    // Herkunft
    public var sourceDocumentID: UUID?
    public var importBatchID: UUID?
    public var importedAt: Date?
    public var notes: String
    /// Aufteilung einer Sammelzahlung auf mehrere Kategorien (ab 0.34, optional → ältere Daten bleiben lesbar).
    /// Gültig nur, wenn die Teile zusammen genau den Betrag ergeben – sonst zählt die Buchung als Ganzes.
    public var splits: [TransactionSplit]?
    /// Steuerpflicht einer Einnahme, vom Benutzer festgelegt (ab 2.2; nil = automatisch, siehe `TaxableIncome`).
    public var taxTreatment: TaxTreatment?

    public init(id: UUID = UUID(), accountID: UUID, externalID: String? = nil,
                transactionDate: LocalDate? = nil, bookingDate: LocalDate, valueDate: LocalDate? = nil,
                paymentDate: LocalDate? = nil, servicePeriod: ServicePeriod? = nil, budgetMonthOverride: YearMonth? = nil,
                amount: Money, originalAmount: Money? = nil, counterparty: String = "", counterpartyIBAN: String? = nil,
                purpose: String = "", kind: TransactionKind = .unclassified, categoryID: String? = nil,
                scope: EntityRef = .person, recurrence: Recurrence = .unknown, linkedAccountID: UUID? = nil,
                linkedTransactionID: UUID? = nil, loanID: UUID? = nil, isThirteenthSalary: Bool = false,
                reviewStatus: ReviewStatus = .needsReview, confidence: Confidence = .low, reasons: [String] = [],
                openQuestions: [ReviewQuestion] = [], suggestedCategoryID: String? = nil,
                suggestedKind: TransactionKind? = nil, suggestedServicePeriod: ServicePeriod? = nil,
                sourceDocumentID: UUID? = nil, importBatchID: UUID? = nil, importedAt: Date? = nil, notes: String = "") {
        self.id = id
        self.accountID = accountID
        self.externalID = externalID
        self.transactionDate = transactionDate
        self.bookingDate = bookingDate
        self.valueDate = valueDate
        self.paymentDate = paymentDate
        self.servicePeriod = servicePeriod
        self.budgetMonthOverride = budgetMonthOverride
        self.amount = amount
        self.originalAmount = originalAmount
        self.counterparty = counterparty
        self.counterpartyIBAN = counterpartyIBAN
        self.purpose = purpose
        self.kind = kind
        self.categoryID = categoryID
        self.scope = scope
        self.recurrence = recurrence
        self.linkedAccountID = linkedAccountID
        self.linkedTransactionID = linkedTransactionID
        self.loanID = loanID
        self.isThirteenthSalary = isThirteenthSalary
        self.reviewStatus = reviewStatus
        self.confidence = confidence
        self.reasons = reasons
        self.openQuestions = openQuestions
        self.suggestedCategoryID = suggestedCategoryID
        self.suggestedKind = suggestedKind
        self.suggestedServicePeriod = suggestedServicePeriod
        self.sourceDocumentID = sourceDocumentID
        self.importBatchID = importBatchID
        self.importedAt = importedAt
        self.notes = notes
    }

    /// Wann hat das Geld das Konto verlassen bzw. erreicht? (Cashflow-Perspektive)
    public var cashDate: LocalDate { paymentDate ?? bookingDate }
    /// Wann ist der Vorgang wirtschaftlich passiert, falls kein Leistungszeitraum gesetzt ist?
    public var economicDate: LocalDate { transactionDate ?? bookingDate }
    public var isPrepayment: Bool {
        guard let p = servicePeriod else { return false }
        return p.spansMultipleMonths || p.start.yearMonth > cashDate.yearMonth
    }
    public var displayText: String {
        let c = counterparty.trimmingCharacters(in: .whitespaces), p = purpose.trimmingCharacters(in: .whitespaces)
        if c.isEmpty { return p }
        if p.isEmpty { return c }
        // Gleicher oder enthaltener Text nur einmal anzeigen
        let nc = TextNormalizer.normalize(c), np = TextNormalizer.normalize(p)
        if nc == np || np.hasPrefix(nc) { return p }
        if nc.hasPrefix(np) { return c }
        return "\(c) – \(p)"
    }
}

// MARK: - Kategorien und Budget

public enum CategoryGroup: String, Codable, CaseIterable, Sendable {
    case wohnen, gesundheit, mobilitaet, essen, freizeit, kommunikation, haushalt, persoenlich,
         ferien, vorsorge, steuern, einkommen, finanzen, geschaeft, sonstiges

    public var label: String {
        switch self {
        case .wohnen: return "Wohnen"
        case .gesundheit: return "Gesundheit"
        case .mobilitaet: return "Mobilität"
        case .essen: return "Essen"
        case .freizeit: return "Freizeit & Ausgang"
        case .kommunikation: return "Kommunikation"
        case .haushalt: return "Haushalt"
        case .persoenlich: return "Persönliches"
        case .ferien: return "Ferien & Geschenke"
        case .vorsorge: return "Vorsorge & Sparen"
        case .steuern: return "Steuern"
        case .einkommen: return "Einkommen"
        case .finanzen: return "Finanzen & Gebühren"
        case .geschaeft: return "GmbH"
        case .sonstiges: return "Sonstiges"
        }
    }
}

public enum CostNature: String, Codable, CaseIterable, Sendable {
    case fixed, variable

    public var label: String { self == .fixed ? "Fixkosten" : "Variabel" }
}

public struct FinanceCategory: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var group: CategoryGroup
    public var nature: CostNature
    public var isIncome: Bool
    /// Spar-Kategorie (z. B. Säule 3a): Ist-Wert kommt aus Einzahlungen, nicht aus Konsum.
    public var isSavings: Bool
    /// Rückstellung (z. B. Autoersatz): Budget wird angespart, Ausgaben sind selten.
    public var isProvision: Bool
    /// Kategorie, die typischerweise im Voraus und periodisch bezahlt wird (Miete, Versicherung, Abo).
    public var isTypicallyPeriodic: Bool
    /// Ausserordentliche Einnahme (Geschenk, Erbschaft, Verkauf, Gewinn): zählt als Einnahme,
    /// wird aber separat ausgewiesen und fliesst nicht in den normalisierten Monatslohn ein.
    public var isExtraordinary: Bool
    public var isArchived: Bool

    public init(id: String, name: String, group: CategoryGroup, nature: CostNature = .variable,
                isIncome: Bool = false, isSavings: Bool = false, isProvision: Bool = false,
                isTypicallyPeriodic: Bool = false, isExtraordinary: Bool = false, isArchived: Bool = false) {
        self.id = id
        self.name = name
        self.group = group
        self.nature = nature
        self.isIncome = isIncome
        self.isSavings = isSavings
        self.isProvision = isProvision
        self.isTypicallyPeriodic = isTypicallyPeriodic
        self.isExtraordinary = isExtraordinary
        self.isArchived = isArchived
    }

    // Tolerantes Dekodieren: ältere Datenbestände ohne neue Felder bleiben lesbar.
    enum CodingKeys: String, CodingKey {
        case id, name, group, nature, isIncome, isSavings, isProvision, isTypicallyPeriodic, isExtraordinary, isArchived
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        group = try c.decode(CategoryGroup.self, forKey: .group)
        nature = try c.decodeIfPresent(CostNature.self, forKey: .nature) ?? .variable
        isIncome = try c.decodeIfPresent(Bool.self, forKey: .isIncome) ?? false
        isSavings = try c.decodeIfPresent(Bool.self, forKey: .isSavings) ?? false
        isProvision = try c.decodeIfPresent(Bool.self, forKey: .isProvision) ?? false
        isTypicallyPeriodic = try c.decodeIfPresent(Bool.self, forKey: .isTypicallyPeriodic) ?? false
        isExtraordinary = try c.decodeIfPresent(Bool.self, forKey: .isExtraordinary) ?? false
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
    }
}

/// Art einer Budgetzeile: normal (gilt ab einem Monat) oder für einen Zeitraum („nur März“, „Januar bis April“).
public enum BudgetLineValidity: String, Codable, Sendable {
    case regular
    /// Hat im Zeitraum Vorrang vor normalen Zeilen; danach gilt wieder das normale Budget.
    case period
}

public struct BudgetLine: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var categoryID: String
    public var monthlyAmount: Money
    public var validFrom: YearMonth
    public var validTo: YearMonth?
    public var sortOrder: Int
    /// Seit 2.0; fehlt bei älteren Zeilen (= normal).
    public var kind: BudgetLineValidity?

    public init(id: UUID = UUID(), categoryID: String, monthlyAmount: Money, validFrom: YearMonth,
                validTo: YearMonth? = nil, sortOrder: Int = 0, kind: BudgetLineValidity? = nil) {
        self.id = id
        self.categoryID = categoryID
        self.monthlyAmount = monthlyAmount
        self.validFrom = validFrom
        self.validTo = validTo
        self.sortOrder = sortOrder
        self.kind = kind
    }

    public var isPeriod: Bool { kind == .period }

    public func isValid(in month: YearMonth) -> Bool {
        validFrom <= month && (validTo.map { month <= $0 } ?? true)
    }
}

public enum IncomePlanKind: String, Codable, CaseIterable, Sendable {
    case netSalary, sideIncomeGross, reserveDeduction, other

    public var label: String {
        switch self {
        case .netSalary: return "Nettolohn (normalisiert)"
        case .sideIncomeGross: return "Nebenverdienst brutto"
        case .reserveDeduction: return "Reserve für Abgaben (Abzug)"
        case .other: return "Weiteres Einkommen"
        }
    }
}

public struct IncomePlanLine: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var monthlyAmount: Money
    public var kind: IncomePlanKind

    public init(id: UUID = UUID(), name: String, monthlyAmount: Money, kind: IncomePlanKind) {
        self.id = id
        self.name = name
        self.monthlyAmount = monthlyAmount
        self.kind = kind
    }
}

public struct IncomePlan: Hashable, Codable, Sendable {
    public var lines: [IncomePlanLine]
    /// Anzahl Lohnzahlungen pro Jahr (13 bei 13. Monatslohn).
    public var salaryPaymentsPerYear: Int
    /// Monat, in dem der 13. Monatslohn typischerweise ausbezahlt wird.
    public var thirteenthSalaryMonth: Int

    public init(lines: [IncomePlanLine], salaryPaymentsPerYear: Int = 13, thirteenthSalaryMonth: Int = 11) {
        self.lines = lines
        self.salaryPaymentsPerYear = salaryPaymentsPerYear
        self.thirteenthSalaryMonth = thirteenthSalaryMonth
    }

    /// Budgetierbares Monatseinkommen = Einkommen − Reserve.
    public var budgetableMonthlyIncome: Money {
        lines.reduce(Money.zero()) { sum, line in
            line.kind == .reserveDeduction ? sum - line.monthlyAmount.magnitude : sum + line.monthlyAmount
        }
    }

    /// Normalisierter Nettolohn pro Monat (inkl. anteiligem 13.).
    public var normalizedNetSalary: Money {
        Money.sum(lines.filter { $0.kind == .netSalary }.map(\.monthlyAmount))
    }

    /// Tatsächliche reguläre Monatszahlung, wenn 13 Löhne bezahlt werden: normalisiert × 12 / 13.
    public var regularMonthlySalaryPayment: Money {
        guard salaryPaymentsPerYear > 12 else { return normalizedNetSalary }
        return normalizedNetSalary.multiplied(by: Decimal(12) / Decimal(salaryPaymentsPerYear))
    }
}

public struct SavingsGoals: Hashable, Codable, Sendable {
    public var freeSavingMonthly: Money
    public var pillar3aMonthly: Money
    public var bufferMonthly: Money

    public init(freeSavingMonthly: Money, pillar3aMonthly: Money, bufferMonthly: Money) {
        self.freeSavingMonthly = freeSavingMonthly
        self.pillar3aMonthly = pillar3aMonthly
        self.bufferMonthly = bufferMonthly
    }
}

// MARK: - Saldi

public enum SnapshotSource: String, Codable, CaseIterable, Sendable {
    case statement, manual, valuation, positions

    public var label: String {
        switch self {
        case .statement: return "Kontoauszug"
        case .manual: return "Manuell"
        case .valuation: return "Vermögensauszug"
        case .positions: return "Positionsimport"
        }
    }
}

/// Bestätigter Kontostand bzw. Marktwert eines Kontos an einem Stichtag.
public struct BalanceSnapshot: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var date: LocalDate
    public var balance: Money
    public var source: SnapshotSource
    public var documentID: UUID?
    public var note: String

    public init(id: UUID = UUID(), accountID: UUID, date: LocalDate, balance: Money,
                source: SnapshotSource, documentID: UUID? = nil, note: String = "") {
        self.id = id
        self.accountID = accountID
        self.date = date
        self.balance = balance
        self.source = source
        self.documentID = documentID
        self.note = note
    }
}

// MARK: - Darlehen / Schuldscheine

public struct ScheduledRepayment: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var dueDate: LocalDate
    public var amount: Money
    public var isInterest: Bool

    public init(id: UUID = UUID(), dueDate: LocalDate, amount: Money, isInterest: Bool = false) {
        self.id = id
        self.dueDate = dueDate
        self.amount = amount
        self.isInterest = isInterest
    }
}

public struct Loan: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var creditor: EntityRef
    public var debtor: EntityRef
    /// Freitext, wenn Gegenpartei weder ich noch meine GmbH ist (z. B. „Max Muster“).
    public var externalPartyName: String
    public var principal: Money
    public var disbursementDate: LocalDate
    /// Zinssatz p.a. in Prozent (z. B. 1.5 = 1.5 %).
    public var interestRatePercent: Decimal
    public var maturityDate: LocalDate?
    public var schedule: [ScheduledRepayment]
    public var isPromissoryNote: Bool
    public var documentID: UUID?
    public var notes: String

    public init(id: UUID = UUID(), name: String, creditor: EntityRef, debtor: EntityRef, externalPartyName: String = "",
                principal: Money, disbursementDate: LocalDate, interestRatePercent: Decimal = 0,
                maturityDate: LocalDate? = nil, schedule: [ScheduledRepayment] = [], isPromissoryNote: Bool = true,
                documentID: UUID? = nil, notes: String = "") {
        self.id = id
        self.name = name
        self.creditor = creditor
        self.debtor = debtor
        self.externalPartyName = externalPartyName
        self.principal = principal
        self.disbursementDate = disbursementDate
        self.interestRatePercent = interestRatePercent
        self.maturityDate = maturityDate
        self.schedule = schedule
        self.isPromissoryNote = isPromissoryNote
        self.documentID = documentID
        self.notes = notes
    }
}

public enum LoanEventType: String, Codable, CaseIterable, Sendable {
    case disbursement, increase, repayment, interestPayment, writeOff

    public var label: String {
        switch self {
        case .disbursement: return "Auszahlung"
        case .increase: return "Erhöhung"
        case .repayment: return "Tilgung"
        case .interestPayment: return "Zinszahlung"
        case .writeOff: return "Abschreibung / Verzicht"
        }
    }
}

public struct LoanEvent: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var loanID: UUID
    public var date: LocalDate
    public var type: LoanEventType
    /// Immer positiv; die Richtung ergibt sich aus `type`.
    public var amount: Money
    public var transactionID: UUID?
    /// Erfüllt diesen Eintrag des Rückzahlungsplans.
    public var scheduledRepaymentID: UUID?
    public var note: String

    public init(id: UUID = UUID(), loanID: UUID, date: LocalDate, type: LoanEventType, amount: Money,
                transactionID: UUID? = nil, scheduledRepaymentID: UUID? = nil, note: String = "") {
        self.id = id
        self.loanID = loanID
        self.date = date
        self.type = type
        self.amount = amount.magnitude
        self.transactionID = transactionID
        self.scheduledRepaymentID = scheduledRepaymentID
        self.note = note
    }
}

// MARK: - Wertschriften

public enum AssetClass: String, Codable, CaseIterable, Sendable {
    case equity, etf, bond, fund, cash, commodity, realEstate, crypto, other

    public var label: String {
        switch self {
        case .equity: return "Aktien"
        case .etf: return "ETF"
        case .bond: return "Obligationen"
        case .fund: return "Fonds"
        case .cash: return "Liquidität"
        case .commodity: return "Rohstoffe"
        case .realEstate: return "Immobilien"
        case .crypto: return "Krypto"
        case .other: return "Andere"
        }
    }
}

public struct Security: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var isin: String?
    /// Tickersymbol für öffentliche Kursabfragen (z. B. „VT“, „CHSPI.SW“).
    public var symbol: String?
    public var currency: String
    public var assetClass: AssetClass

    public init(id: UUID = UUID(), name: String, isin: String? = nil, symbol: String? = nil,
                currency: String = "CHF", assetClass: AssetClass = .etf) {
        self.id = id
        self.name = name
        self.isin = isin
        self.symbol = symbol
        self.currency = currency
        self.assetClass = assetClass
    }
}

public enum InvestmentTxType: String, Codable, CaseIterable, Sendable {
    case buy, sell, dividend, distribution, fee, deposit, withdrawal, interest, withholdingTax

    public var label: String {
        switch self {
        case .buy: return "Kauf"
        case .sell: return "Verkauf"
        case .dividend: return "Dividende"
        case .distribution: return "Ausschüttung"
        case .fee: return "Gebühr"
        case .deposit: return "Einzahlung"
        case .withdrawal: return "Auszahlung"
        case .interest: return "Zins"
        case .withholdingTax: return "Quellensteuer"
        }
    }

    /// Externe Geldflüsse ins/aus dem Depot (für Performance-Bereinigung).
    public var isExternalFlow: Bool { self == .deposit || self == .withdrawal }
}

public struct InvestmentTransaction: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var securityID: UUID?
    public var date: LocalDate
    public var type: InvestmentTxType
    public var quantity: Decimal
    public var pricePerUnit: Decimal?
    /// Bruttobetrag in Wertschriftenwährung (positiv).
    public var grossAmount: Money
    public var fee: Money
    public var note: String
    public var sourceDocumentID: UUID?

    public init(id: UUID = UUID(), accountID: UUID, securityID: UUID? = nil, date: LocalDate, type: InvestmentTxType,
                quantity: Decimal = 0, pricePerUnit: Decimal? = nil, grossAmount: Money, fee: Money? = nil,
                note: String = "", sourceDocumentID: UUID? = nil) {
        self.id = id
        self.accountID = accountID
        self.securityID = securityID
        self.date = date
        self.type = type
        self.quantity = quantity
        self.pricePerUnit = pricePerUnit
        self.grossAmount = grossAmount.magnitude
        self.fee = (fee ?? .zero(grossAmount.currency)).magnitude
        self.note = note
        self.sourceDocumentID = sourceDocumentID
    }
}

public struct PriceQuote: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var securityID: UUID
    public var date: LocalDate
    public var price: Decimal
    public var currency: String
    public var source: String
    public var recordedAt: Date
    public var isDelayed: Bool

    public init(id: UUID = UUID(), securityID: UUID, date: LocalDate, price: Decimal, currency: String,
                source: String, recordedAt: Date = Date(), isDelayed: Bool = true) {
        self.id = id
        self.securityID = securityID
        self.date = date
        self.price = price
        self.currency = currency
        self.source = source
        self.recordedAt = recordedAt
        self.isDelayed = isDelayed
    }
}

/// Stichtagsbestand aus einem Positionsauszug (z. B. Depotauszug von Saxo oder frankly).
public struct PositionSnapshot: Identifiable, Hashable, Codable, Sendable {
    public struct Position: Hashable, Codable, Sendable {
        public var securityID: UUID?
        public var name: String
        public var isin: String?
        public var quantity: Decimal
        public var price: Decimal?
        public var marketValue: Money
        public var costBasis: Money?

        public init(securityID: UUID?, name: String, isin: String?, quantity: Decimal, price: Decimal?,
                    marketValue: Money, costBasis: Money?) {
            self.securityID = securityID
            self.name = name
            self.isin = isin
            self.quantity = quantity
            self.price = price
            self.marketValue = marketValue
            self.costBasis = costBasis
        }
    }

    public var id: UUID
    public var accountID: UUID
    public var date: LocalDate
    public var positions: [Position]
    public var documentID: UUID?
    /// Bei manuell bearbeiteten Ständen: bereits eingerechnete Depottransaktionen (werden nicht nochmals angewendet).
    /// Optional, damit ältere Datenstände lesbar bleiben.
    public var appliedTransactionIDs: [UUID]?
    /// Herkunft: nil = Auszug/Import, sonst Beschreibung der manuellen Änderung.
    public var editNote: String?
    /// Zeitpunkt der manuellen Änderung (nur Anzeige).
    public var editedAt: Date?
    /// Fortlaufende Nummer der Änderung je Depot – bestimmt eindeutig, welcher Stand der neueste ist
    /// (Zeitstempel sind beim Speichern nur sekundengenau).
    public var editSequence: Int?

    public init(id: UUID = UUID(), accountID: UUID, date: LocalDate, positions: [Position], documentID: UUID? = nil) {
        self.id = id
        self.accountID = accountID
        self.date = date
        self.positions = positions
        self.documentID = documentID
    }
}

// MARK: - GmbH

public struct CompanyProfile: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var legalForm: String
    public var ownershipPercent: Decimal
    /// Suchbegriffe, an denen Zahlungen zwischen mir und der GmbH erkannt werden.
    public var matchKeywords: [String]
    public var fiscalYearEndMonth: Int

    public init(id: UUID = UUID(), name: String, legalForm: String = "GmbH", ownershipPercent: Decimal = 100,
                matchKeywords: [String] = [], fiscalYearEndMonth: Int = 12) {
        self.id = id
        self.name = name
        self.legalForm = legalForm
        self.ownershipPercent = ownershipPercent
        self.matchKeywords = matchKeywords
        self.fiscalYearEndMonth = fiscalYearEndMonth
    }
}

/// Bilanz- und Erfolgszahlen eines Abschlusses (Jahres- oder Zwischenabschluss).
public struct CompanyStatement: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var companyID: UUID
    public var periodStart: LocalDate
    public var periodEnd: LocalDate
    public var isInterim: Bool
    public var currency: String
    // Aktiven
    public var cash: Money
    public var receivables: Money
    public var inventory: Money
    public var fixedAssets: Money
    public var otherAssets: Money
    // Passiven
    public var liabilitiesThirdParty: Money
    /// Verbindlichkeiten gegenüber Gesellschafter (Darlehen, Kontokorrent) gemäss Abschluss.
    public var shareholderLoans: Money
    /// Ausgewiesenes Eigenkapital gemäss Abschluss (zur Plausibilisierung).
    public var reportedEquity: Money?
    // Erfolgsrechnung
    public var revenue: Money
    public var operatingResult: Money
    public var netIncome: Money
    public var documentID: UUID?
    public var notes: String

    public init(id: UUID = UUID(), companyID: UUID, periodStart: LocalDate, periodEnd: LocalDate, isInterim: Bool = false,
                currency: String = "CHF", cash: Money = .zero(), receivables: Money = .zero(), inventory: Money = .zero(),
                fixedAssets: Money = .zero(), otherAssets: Money = .zero(), liabilitiesThirdParty: Money = .zero(),
                shareholderLoans: Money = .zero(), reportedEquity: Money? = nil, revenue: Money = .zero(),
                operatingResult: Money = .zero(), netIncome: Money = .zero(), documentID: UUID? = nil, notes: String = "") {
        self.id = id
        self.companyID = companyID
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.isInterim = isInterim
        self.currency = currency
        self.cash = cash
        self.receivables = receivables
        self.inventory = inventory
        self.fixedAssets = fixedAssets
        self.otherAssets = otherAssets
        self.liabilitiesThirdParty = liabilitiesThirdParty
        self.shareholderLoans = shareholderLoans
        self.reportedEquity = reportedEquity
        self.revenue = revenue
        self.operatingResult = operatingResult
        self.netIncome = netIncome
        self.documentID = documentID
        self.notes = notes
    }

    public var totalAssets: Money { cash + receivables + inventory + fixedAssets + otherAssets }
    public var totalLiabilities: Money { liabilitiesThirdParty + shareholderLoans }
    /// Rechnerisches Eigenkapital = Aktiven − Fremdkapital.
    public var computedEquity: Money { totalAssets - totalLiabilities }
    /// Abweichung zum ausgewiesenen Eigenkapital (Hinweis auf Extraktions- oder Erfassungsfehler).
    public var equityDifference: Money? { reportedEquity.map { $0 - computedEquity } }
}

public enum ValuationMethod: String, Codable, CaseIterable, Sendable {
    case bookValue, manualEstimate, earningsMultiple

    public var label: String {
        switch self {
        case .bookValue: return "Buchwert (Eigenkapital gemäss Bilanz)"
        case .manualEstimate: return "Manuelle Schätzung"
        case .earningsMultiple: return "Gewinn-Multiplikator (Schätzung)"
        }
    }
}

public struct CompanyValuation: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var companyID: UUID
    public var date: LocalDate
    public var method: ValuationMethod
    public var value: Money
    /// Für Multiplikator-Methode: verwendeter Faktor.
    public var multiple: Decimal?
    public var rationale: String

    public init(id: UUID = UUID(), companyID: UUID, date: LocalDate, method: ValuationMethod, value: Money,
                multiple: Decimal? = nil, rationale: String = "") {
        self.id = id
        self.companyID = companyID
        self.date = date
        self.method = method
        self.value = value
        self.multiple = multiple
        self.rationale = rationale
    }

    /// Alles ausser dem reinen Buchwert ist eine Schätzung.
    public var isEstimate: Bool { method != .bookValue }
}

// MARK: - Erinnerungen

public struct Reminder: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var dueDate: LocalDate
    public var relatedTransactionID: UUID?
    public var relatedLoanID: UUID?
    public var isDone: Bool

    public init(id: UUID = UUID(), title: String, dueDate: LocalDate, relatedTransactionID: UUID? = nil,
                relatedLoanID: UUID? = nil, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.relatedTransactionID = relatedTransactionID
        self.relatedLoanID = relatedLoanID
        self.isDone = isDone
    }
}

// MARK: - Automatischer Import

/// Verknüpft eine Dokumentkennung (IBAN, Kartenendziffern, Depotnummer, Institut+Kontotyp) mit einem Konto,
/// damit spätere Dokumente automatisch demselben Konto zugeordnet werden.
public struct AccountLink: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var key: String

    public init(id: UUID = UUID(), accountID: UUID, key: String) {
        self.id = id
        self.accountID = accountID
        self.key = key
    }

    /// Stärke der Kennung: IBAN und Kartennummer sind eindeutig, „Institut + Kontotyp“ nur ein Hinweis.
    public var strength: Int {
        if key.hasPrefix("iban:") { return 3 }
        if key.hasPrefix("card:") || key.hasPrefix("number:") { return 2 }
        return 1
    }
}

/// Protokoll eines automatisch verarbeiteten Dokuments (Grundlage für Anzeige, Korrektur und Rückgängig).
public struct ImportRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var date: Date
    public var fileName: String
    public var documentID: UUID?
    public var kind: DocumentKind
    public var institutionName: String?
    public var accountID: UUID?
    public var accountCreated: Bool
    public var batchID: UUID?
    public var imported: Int
    public var skippedDuplicates: Int
    public var toReview: Int
    public var snapshotIDs: [UUID]
    public var positionSnapshotID: UUID?
    public var statementID: UUID?
    public var loanID: UUID?
    public var createdSecurityIDs: [UUID]
    public var notices: [String]
    public var reasons: [String]
    public var confidence: Confidence
    public var undone: Bool
    // Ab 0.13 (optional → ältere Einträge bleiben lesbar)
    public var period: StatementPeriod?
    public var continuity: ContinuityStatus?
    /// Wurde der Inhalt mit Hilfe der lokalen KI gelesen?
    public var aiAssisted: Bool?
    /// Seit 2.1: gespeicherter E-Steuerauszug dieses Imports.
    public var taxStatementRecordID: UUID?
    /// Seit 2.1: Ergebnis der Kreuzprüfung Regeln ↔ lokale KI (je Position).
    public var crossCheck: String?

    public init(id: UUID = UUID(), date: Date = Date(), fileName: String, documentID: UUID? = nil, kind: DocumentKind,
                institutionName: String? = nil, accountID: UUID? = nil, accountCreated: Bool = false, batchID: UUID? = nil,
                imported: Int = 0, skippedDuplicates: Int = 0, toReview: Int = 0, snapshotIDs: [UUID] = [],
                positionSnapshotID: UUID? = nil, statementID: UUID? = nil, loanID: UUID? = nil, createdSecurityIDs: [UUID] = [],
                notices: [String] = [], reasons: [String] = [], confidence: Confidence = .medium, undone: Bool = false) {
        self.id = id
        self.date = date
        self.fileName = fileName
        self.documentID = documentID
        self.kind = kind
        self.institutionName = institutionName
        self.accountID = accountID
        self.accountCreated = accountCreated
        self.batchID = batchID
        self.imported = imported
        self.skippedDuplicates = skippedDuplicates
        self.toReview = toReview
        self.snapshotIDs = snapshotIDs
        self.positionSnapshotID = positionSnapshotID
        self.statementID = statementID
        self.loanID = loanID
        self.createdSecurityIDs = createdSecurityIDs
        self.notices = notices
        self.reasons = reasons
        self.confidence = confidence
        self.undone = undone
    }
}


/// Jahresabschluss eines Kontos: Stand gemäss Jahresbescheinigung per 31.12. und Abgleich mit dem berechneten Stand.
public struct YearClosing: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var year: Int
    public var statementBalance: Money
    /// Von der App berechneter Stand per 31.12. vor dem Abschluss (nil = kein Vergleich möglich).
    public var computedBalance: Money?
    public var documentID: UUID?
    public var closedAt: Date

    public init(id: UUID = UUID(), accountID: UUID, year: Int, statementBalance: Money, computedBalance: Money?, documentID: UUID?, closedAt: Date = Date()) {
        self.id = id
        self.accountID = accountID
        self.year = year
        self.statementBalance = statementBalance
        self.computedBalance = computedBalance
        self.documentID = documentID
        self.closedAt = closedAt
    }

    public var difference: Money? { computedBalance.map { statementBalance - $0 } }
    public var isReconciled: Bool { difference.map { abs($0.doubleValue) < 0.01 } ?? false }
}
