import Foundation

/// Persönliche Angaben für die Steuerprognose (Einstellungen › Steuern). Standard: alleinstehend in Aarau.
public struct TaxProfile: Codable, Hashable, Sendable {
    public var municipality: String = "Aarau"
    public var canton: String = "AG"
    public var status: SwissTax.CivilStatus = .single
    public var children: Int = 0
    public var confession: SwissTax.Confession = .none
    public var hasPensionFund: Bool = true
    /// Fahrkosten Arbeitsweg pro Jahr (ÖV-Abo oder Kilometer × Ansatz).
    public var commutePerYear: Decimal = 0
    public var mealsAway: Bool = false
    /// Weitere Abzüge pro Jahr (z. B. Berufsverband, Liegenschaftsunterhalt).
    public var otherDeductions: Decimal = 0
    // Abzüge pro Jahr (ab 2.2)
    /// Weiterbildung und berufsorientierte Ausbildung (z. B. Studiengebühren nach der Matura).
    public var education: Decimal = 0
    public var donations: Decimal = 0
    /// Selbst bezahlte Krankheits- und Zahnarztkosten (die App zieht den Selbstbehalt von 5 % ab).
    public var medicalCosts: Decimal = 0
    public var childcare: Decimal = 0
    public var supportedPersons: Int = 0
    public var pensionBuyIn: Decimal = 0
    /// Private Schuldzinsen zusätzlich zu denen aus dem E-Steuerauszug.
    public var debtInterest: Decimal = 0
    /// Geplante Einnahmen (Einkommensplan), die steuerfrei sind – z. B. monatliche Unterstützung der Eltern.
    public var taxFreePlanLines: [UUID] = []
    /// Eigene Steuerfüsse je Jahr (z. B. „2027“), falls sie von den hinterlegten abweichen.
    public var rateOverrides: [String: SwissTax.Rates] = [:]
    /// Bereits bezahlte Steuern (Vorauszahlungen) je Jahr.
    public var prepaid: [String: Decimal] = [:]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case municipality, canton, status, children, confession, hasPensionFund, commutePerYear, mealsAway, otherDeductions, rateOverrides, prepaid
        case education, donations, medicalCosts, childcare, supportedPersons, pensionBuyIn, debtInterest, taxFreePlanLines
    }

    public init(from decoder: Decoder) throws {
        let d = TaxProfile()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        municipality = (try? c.decodeIfPresent(String.self, forKey: .municipality)) ?? nil ?? d.municipality
        canton = (try? c.decodeIfPresent(String.self, forKey: .canton)) ?? nil ?? d.canton
        status = (try? c.decodeIfPresent(SwissTax.CivilStatus.self, forKey: .status)) ?? nil ?? d.status
        children = (try? c.decodeIfPresent(Int.self, forKey: .children)) ?? nil ?? d.children
        confession = (try? c.decodeIfPresent(SwissTax.Confession.self, forKey: .confession)) ?? nil ?? d.confession
        hasPensionFund = (try? c.decodeIfPresent(Bool.self, forKey: .hasPensionFund)) ?? nil ?? d.hasPensionFund
        commutePerYear = (try? c.decodeIfPresent(Decimal.self, forKey: .commutePerYear)) ?? nil ?? d.commutePerYear
        mealsAway = (try? c.decodeIfPresent(Bool.self, forKey: .mealsAway)) ?? nil ?? d.mealsAway
        otherDeductions = (try? c.decodeIfPresent(Decimal.self, forKey: .otherDeductions)) ?? nil ?? d.otherDeductions
        rateOverrides = (try? c.decodeIfPresent([String: SwissTax.Rates].self, forKey: .rateOverrides)) ?? nil ?? [:]
        prepaid = (try? c.decodeIfPresent([String: Decimal].self, forKey: .prepaid)) ?? nil ?? [:]
        education = (try? c.decodeIfPresent(Decimal.self, forKey: .education)) ?? nil ?? 0
        donations = (try? c.decodeIfPresent(Decimal.self, forKey: .donations)) ?? nil ?? 0
        medicalCosts = (try? c.decodeIfPresent(Decimal.self, forKey: .medicalCosts)) ?? nil ?? 0
        childcare = (try? c.decodeIfPresent(Decimal.self, forKey: .childcare)) ?? nil ?? 0
        supportedPersons = (try? c.decodeIfPresent(Int.self, forKey: .supportedPersons)) ?? nil ?? 0
        pensionBuyIn = (try? c.decodeIfPresent(Decimal.self, forKey: .pensionBuyIn)) ?? nil ?? 0
        debtInterest = (try? c.decodeIfPresent(Decimal.self, forKey: .debtInterest)) ?? nil ?? 0
        taxFreePlanLines = (try? c.decodeIfPresent([UUID].self, forKey: .taxFreePlanLines)) ?? nil ?? []
    }

    /// Angaben und Abzüge in die Steuerschätzung übernehmen.
    public func apply(to input: inout SwissTax.Input, year: Int) {
        input.status = status
        input.children = children
        input.confession = confession
        input.hasPensionFund = hasPensionFund
        input.commute = commutePerYear
        input.mealsAway = mealsAway
        input.otherDeductions = otherDeductions
        input.education = education
        input.donations = donations
        input.medicalCosts = medicalCosts
        input.childcare = childcare
        input.supportedPersons = supportedPersons
        input.pensionBuyIn = pensionBuyIn
        input.debtInterest = debtInterest
        input.rates = rates(year: year)
    }

    /// Steuerfüsse für ein Jahr (eigene Angabe, sonst hinterlegt für Aarau).
    public func rates(year: Int) -> SwissTax.Rates {
        rateOverrides[String(year)] ?? SwissTax.defaultRates(year: year, confession: confession)
    }

    /// Die hinterlegten Steuerfüsse gelten für Aarau; für andere Gemeinden muss der Gemeindesteuerfuss angegeben werden.
    public var usesDefaultMunicipality: Bool { TextNormalizer.normalize(municipality) == "AARAU" }
}

/// Gespeicherter E-Steuerauszug: das Original-XML wird aufbewahrt und bei Bedarf neu gelesen –
/// so profitieren ältere Importe von späteren Verbesserungen des Lesers.
public struct TaxStatementRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var statementID: String
    public var taxYear: Int
    public var institution: String
    public var canton: String?
    public var importedAt: Date
    public var documentID: UUID?
    public var accountID: UUID?
    public var xml: String
    /// Wie gelesen: „PDF-Anhang“ oder „Barcodes (n Segmente)“.
    public var source: String
    /// Ergebnis des Depotabgleichs beim Import.
    public var comparison: [String]

    public init(id: UUID = UUID(), statementID: String, taxYear: Int, institution: String, canton: String?, importedAt: Date = Date(),
                documentID: UUID?, accountID: UUID?, xml: String, source: String, comparison: [String] = []) {
        self.id = id; self.statementID = statementID; self.taxYear = taxYear; self.institution = institution; self.canton = canton
        self.importedAt = importedAt; self.documentID = documentID; self.accountID = accountID; self.xml = xml
        self.source = source; self.comparison = comparison
    }

    enum CodingKeys: String, CodingKey { case id, statementID, taxYear, institution, canton, importedAt, documentID, accountID, xml, source, comparison }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        statementID = (try? c.decodeIfPresent(String.self, forKey: .statementID)) ?? nil ?? ""
        taxYear = (try? c.decodeIfPresent(Int.self, forKey: .taxYear)) ?? nil ?? 0
        institution = (try? c.decodeIfPresent(String.self, forKey: .institution)) ?? nil ?? ""
        canton = (try? c.decodeIfPresent(String.self, forKey: .canton)) ?? nil
        importedAt = (try? c.decodeIfPresent(Date.self, forKey: .importedAt)) ?? nil ?? Date()
        documentID = (try? c.decodeIfPresent(UUID.self, forKey: .documentID)) ?? nil
        accountID = (try? c.decodeIfPresent(UUID.self, forKey: .accountID)) ?? nil
        xml = (try? c.decodeIfPresent(String.self, forKey: .xml)) ?? nil ?? ""
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil ?? ""
        comparison = (try? c.decodeIfPresent([String].self, forKey: .comparison)) ?? nil ?? []
    }

    public var statement: TaxStatement? { try? TaxStatementParser.parse(Data(xml.utf8)) }
}
