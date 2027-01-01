import Foundation

/// Steuerschätzung für eine Privatperson mit Wohnsitz im Kanton Aargau (Standard: Aarau):
/// Kantons-, Gemeinde- und Kirchensteuer (einfache Steuer × Steuerfüsse), Vermögenssteuer und direkte Bundessteuer.
///
/// Quellen (Stand 01/2027): StG AG § 43/54/55 und Progressionsverordnungen SAR 651.135 (2025/2026) und 651.136 (2027);
/// DBG Art. 36 mit Verordnung über die kalte Progression 2026 und 2027; Steuerfüsse ag.ch 2026, Aarau 2027.
/// Alles rechnet lokal; Tarife und Steuerfüsse sind in der App hinterlegt und in den Einstellungen änderbar.
public enum SwissTax {

    public enum CivilStatus: String, Codable, CaseIterable, Sendable {
        case single, married
        public var label: String { self == .single ? "alleinstehend" : "verheiratet / eingetragene Partnerschaft" }
    }

    public enum Confession: String, Codable, CaseIterable, Sendable {
        case none, reformed, catholic, christCatholic
        public var label: String {
            switch self {
            case .none: return "keine Kirchensteuer"
            case .reformed: return "reformiert"
            case .catholic: return "römisch-katholisch"
            case .christCatholic: return "christkatholisch"
            }
        }
    }

    // MARK: Tarife

    /// Stufe: ab Betrag, Satz in Prozent.
    public struct Bracket: Hashable, Sendable {
        public let from: Decimal
        public let rate: Decimal
        public init(_ from: Decimal, _ rate: Decimal) { self.from = from; self.rate = rate }
    }

    /// Einkommenssteuertarif Aargau (einfache Steuer, Tarif A) je Steuerjahr.
    public static func cantonIncomeBrackets(year: Int) -> [Bracket] {
        if year >= 2027 {
            return [.init(0, 0), .init(14_500, 1), .init(15_600, 2), .init(16_800, 3), .init(17_300, 4), .init(17_800, 5),
                    .init(19_700, 6), .init(25_900, 7), .init(34_700, 8), .init(62_700, 9), .init(90_600, Decimal(string: "9.5")!),
                    .init(121_600, Decimal(string: "9.75")!)]
        }
        return [.init(0, 0), .init(4_300, 1), .init(8_100, 2), .init(12_000, 3), .init(16_200, 4), .init(20_500, 5),
                .init(25_700, 6), .init(33_100, 7), .init(41_700, 8), .init(51_300, Decimal(string: "8.5")!), .init(63_100, 9),
                .init(74_800, Decimal(string: "9.5")!), .init(110_100, 10), .init(176_400, Decimal(string: "10.5")!), .init(352_700, 11)]
    }

    /// Vermögenssteuer Aargau (einfache Steuer): Sätze in Prozent (0.07 % = 0.7 ‰).
    public static func cantonWealthBrackets(year: Int) -> [Bracket] {
        if year >= 2027 {
            return [.init(0, Decimal(string: "0.07")!), .init(107_000, Decimal(string: "0.10")!), .init(215_000, Decimal(string: "0.12")!),
                    .init(322_000, Decimal(string: "0.14")!), .init(430_000, Decimal(string: "0.16")!)]
        }
        return [.init(0, Decimal(string: "0.07")!), .init(107_000, Decimal(string: "0.10")!), .init(214_000, Decimal(string: "0.12")!),
                .init(321_000, Decimal(string: "0.14")!), .init(428_000, Decimal(string: "0.16")!)]
    }

    /// Progressive Summe über Stufen (ohne Runden).
    static func progressive(_ amount: Decimal, _ brackets: [Bracket]) -> Decimal {
        var tax: Decimal = 0
        for (i, b) in brackets.enumerated() {
            guard amount > b.from else { break }
            let top = i + 1 < brackets.count ? min(amount, brackets[i + 1].from) : amount
            tax += (top - b.from) * b.rate / 100
        }
        return tax
    }

    static func floorTo(_ value: Decimal, _ step: Decimal) -> Decimal {
        var q = value / step
        var r = Decimal()
        NSDecimalRound(&r, &q, 0, .down)
        return r * step
    }

    static func floorFranc(_ value: Decimal) -> Decimal { floorTo(value, 1) }

    /// Einfache Kantonssteuer auf dem Einkommen (100 %). Tarif B (Verheiratete, Alleinerziehende):
    /// Satz des halben Einkommens – gleich dem Doppelten der exakten Steuer auf dem halben Einkommen.
    public static func cantonSimpleIncomeTax(_ taxable: Decimal, year: Int, tariffB: Bool) -> Decimal {
        let x = floorTo(max(taxable, 0), 100)
        let brackets = cantonIncomeBrackets(year: year)
        return floorFranc(tariffB ? 2 * progressive(x / 2, brackets) : progressive(x, brackets))
    }

    /// Einfache Vermögenssteuer (100 %) auf dem steuerbaren Vermögen (Restbeträge unter CHF 1'000 fallen weg).
    public static func cantonSimpleWealthTax(_ taxableWealth: Decimal, year: Int) -> Decimal {
        let w = floorTo(max(taxableWealth, 0), 1000)
        return progressive(w, cantonWealthBrackets(year: year))   // Sätze in Prozent (0.07 % = 0.7 ‰)
    }

    /// Steuerfreier Vermögensbetrag im Aargau.
    public static func wealthAllowance(status: CivilStatus, children: Int) -> Decimal {
        (status == .married ? 260_000 : 130_000) + Decimal(children) * 16_000
    }

    /// Bundessteuertarif: Schwelle, Sockelbetrag, Franken je CHF 100 darüber.
    public struct FederalRow: Hashable, Sendable {
        public let from: Decimal
        public let base: Decimal
        public let per100: Decimal
        public init(_ from: Decimal, _ base: Decimal, _ per100: Decimal) { self.from = from; self.base = base; self.per100 = per100 }
    }

    public static func federalTable(year: Int, married: Bool) -> (rows: [FederalRow], flatFrom: Decimal) {
        let d = { (s: String) in Decimal(string: s)! }
        if year >= 2027 {
            return married
                ? ([.init(29_900, 0, 1), .init(53_700, 238, 2), .init(61_600, 396, 3), .init(79_500, 933, 4), .init(95_400, 1_569, 5),
                    .init(109_200, 2_259, 6), .init(121_200, 2_979, 7), .init(131_100, 3_672, 8), .init(139_100, 4_312, 9),
                    .init(145_000, 4_843, 10), .init(149_000, 5_243, 11), .init(151_100, 5_474, 12), .init(153_100, 5_714, 13)], 946_000)
                : ([.init(15_300, 0, d("0.77")), .init(33_400, d("139.35"), d("0.88")), .init(43_700, d("229.95"), d("2.64")),
                    .init(58_300, d("615.35"), d("2.97")), .init(76_500, d("1155.85"), d("5.94")), .init(82_400, d("1506.30"), d("6.60")),
                    .init(109_400, d("3288.30"), d("8.80")), .init(142_200, d("6174.70"), d("11.00")), .init(185_900, d("10981.70"), d("13.20"))], 797_500)
        }
        return married
            ? ([.init(29_700, 0, 1), .init(53_400, 237, 2), .init(61_300, 395, 3), .init(79_100, 929, 4), .init(94_900, 1_561, 5),
                .init(108_700, 2_251, 6), .init(120_600, 2_965, 7), .init(130_500, 3_658, 8), .init(138_400, 4_290, 9),
                .init(144_300, 4_821, 10), .init(148_300, 5_221, 11), .init(150_400, 5_452, 12), .init(152_400, 5_692, 13)], 941_400)
            : ([.init(15_200, 0, d("0.77")), .init(33_200, d("138.60"), d("0.88")), .init(43_500, d("229.20"), d("2.64")),
                .init(58_000, d("612.00"), d("2.97")), .init(76_200, d("1152.50"), d("5.94")), .init(82_100, d("1502.95"), d("6.60")),
                .init(108_900, d("3271.75"), d("8.80")), .init(141_500, d("6140.55"), d("11.00")), .init(185_100, d("10936.55"), d("13.20"))], 794_000)
    }

    /// Direkte Bundessteuer auf dem steuerbaren Einkommen (Beträge unter CHF 25 werden nicht erhoben).
    public static func federalIncomeTax(_ taxable: Decimal, year: Int, married: Bool, children: Int = 0) -> Decimal {
        let x = floorTo(max(taxable, 0), 100)
        let table = federalTable(year: year, married: married)
        var tax: Decimal
        if x >= table.flatFrom {
            tax = x * Decimal(string: "0.115")!
        } else if let row = table.rows.last(where: { x >= $0.from }) {
            tax = row.base + row.per100 * ((x - row.from) / 100)
            tax = floorTo(tax, Decimal(string: "0.05")!)
        } else {
            tax = 0
        }
        if married || children > 0 {
            tax -= Decimal(children) * (year >= 2027 ? 264 : 263)
        }
        if tax < 25 { tax = 0 }
        return tax
    }

    // MARK: Steuerfüsse

    public struct Rates: Codable, Hashable, Sendable {
        /// Kanton inkl. Zuschlag § 57a StG (in % der einfachen Steuer).
        public var canton: Decimal
        public var municipality: Decimal
        public var church: Decimal
        public init(canton: Decimal, municipality: Decimal, church: Decimal) {
            self.canton = canton; self.municipality = municipality; self.church = church
        }
        public var total: Decimal { canton + municipality + church }
    }

    /// Steuerfüsse für Aarau (Kirche je Konfession). 2027: Kanton 94 % + 3 % Zuschlag (ein allfälliger Finanzausgleichs-
    /// Zuschlag war bei Redaktionsschluss noch nicht bekannt – in den Einstellungen anpassbar).
    public static func defaultRates(year: Int, confession: Confession) -> Rates {
        let canton: Decimal = year >= 2027 ? 97 : (year == 2026 ? 103 : 111)
        let church: Decimal
        switch confession {
        case .none: church = 0
        case .reformed: church = 15
        case .catholic: church = 19
        case .christCatholic: church = 25
        }
        return Rates(canton: canton, municipality: 96, church: church)
    }

    // MARK: Abzüge

    public struct Limits: Hashable, Sendable {
        public let pillar3aWithPensionFund: Decimal
        public let pillar3aWithoutPensionFundMax: Decimal
        public let insuranceCantonSingle: Decimal
        public let insuranceCantonMarried: Decimal
        public let insuranceFederalSingle: Decimal
        public let insuranceFederalMarried: Decimal
        public let commuteCantonMax: Decimal
        public let commuteFederalMax: Decimal
        public let childCanton: Decimal
        public let childFederal: Decimal
    }

    public static func limits(year: Int) -> Limits {
        year >= 2027
            ? Limits(pillar3aWithPensionFund: 7_373, pillar3aWithoutPensionFundMax: 36_864, insuranceCantonSingle: 4_000, insuranceCantonMarried: 8_000,
                     insuranceFederalSingle: 1_800, insuranceFederalMarried: 3_700, commuteCantonMax: 7_000, commuteFederalMax: 3_300,
                     childCanton: 9_300, childFederal: 6_800)
            : Limits(pillar3aWithPensionFund: 7_258, pillar3aWithoutPensionFundMax: 36_288, insuranceCantonSingle: 3_800, insuranceCantonMarried: 7_600,
                     insuranceFederalSingle: 1_800, insuranceFederalMarried: 3_700, commuteCantonMax: 7_000, commuteFederalMax: 3_300,
                     childCanton: 9_300, childFederal: 6_800)
    }

    /// Kleinverdienerabzug Aargau (nur bis Steuerjahr 2026; ab 2027 im Tarif enthalten).
    public static func lowIncomeDeduction(_ netIncome: Decimal, year: Int) -> Decimal {
        guard year <= 2026 else { return 0 }
        switch netIncome {
        case ..<15_000: return 12_000
        case ..<20_000: return 7_500
        case ..<25_000: return 3_000
        case ..<30_000: return 2_000
        case ..<35_000: return 1_000
        default: return 0
        }
    }

    /// Pauschale übrige Berufskosten: 3 % des Nettolohns, mindestens 2'000, höchstens 4'000.
    public static func professionalExpenses(_ netSalary: Decimal) -> Decimal {
        guard netSalary > 0 else { return 0 }
        return min(max(netSalary * 3 / 100, 2_000), 4_000)
    }

    // MARK: Schätzung

    public struct Input: Hashable, Sendable {
        public var year: Int
        public var status: CivilStatus = .single
        public var children: Int = 0
        public var confession: Confession = .none
        /// Nettolohn (Lohnausweis Ziffer 11), ganzes Jahr.
        public var netSalary: Decimal = 0
        /// Übrige Einkünfte (Nebenerwerb netto, Renten, Alimente …).
        public var otherIncome: Decimal = 0
        /// Vermögenserträge brutto (Zinsen, Dividenden ohne qualifizierte Beteiligungen).
        public var capitalIncome: Decimal = 0
        /// Dividenden aus qualifizierten Beteiligungen ≥ 10 % (z. B. eigene GmbH): Kanton 50 %, Bund 70 % steuerbar.
        public var qualifyingDividends: Decimal = 0
        public var hasPensionFund: Bool = true
        /// Einzahlungen Säule 3a (werden auf das Maximum begrenzt).
        public var pillar3a: Decimal = 0
        /// Fahrkosten Arbeitsweg pro Jahr (werden je Ebene begrenzt).
        public var commute: Decimal = 0
        /// Auswärtige Verpflegung (Pauschale 3'200).
        public var mealsAway: Bool = false
        /// Weitere Abzüge (z. B. Weiterbildung, Schuldzinsen, Spenden) – für Kanton und Bund gleich.
        public var otherDeductions: Decimal = 0
        /// Steuerbares Vermögen vor Freibetrag (ohne Säule 3a und Freizügigkeit).
        public var wealth: Decimal = 0
        public var rates: Rates? = nil
        public init(year: Int) { self.year = year }
    }

    public struct Result: Hashable, Sendable {
        public let year: Int
        public let taxableIncomeCanton: Decimal
        public let taxableIncomeFederal: Decimal
        public let taxableWealth: Decimal
        public let simpleIncomeTax: Decimal
        public let simpleWealthTax: Decimal
        public let rates: Rates
        public let cantonTax: Decimal
        public let municipalTax: Decimal
        public let churchTax: Decimal
        public let wealthTax: Decimal
        public let federalTax: Decimal
        public let deductions: [(String, Decimal)]

        public var total: Decimal { cantonTax + municipalTax + churchTax + wealthTax + federalTax }
        public var incomeTaxTotal: Decimal { cantonTax + municipalTax + churchTax + federalTax }

        public static func == (a: Result, b: Result) -> Bool { a.year == b.year && a.total == b.total && a.taxableIncomeCanton == b.taxableIncomeCanton }
        public func hash(into h: inout Hasher) { h.combine(year); h.combine(total) }
    }

    public static func estimate(_ i: Input) -> Result {
        let lim = limits(year: i.year)
        let married = i.status == .married
        let rates = i.rates ?? defaultRates(year: i.year, confession: i.confession)
        let tariffB = married || i.children > 0

        var deductionsCanton: [(String, Decimal)] = []
        var deductionsFederal: [(String, Decimal)] = []
        let berufskosten = professionalExpenses(i.netSalary)
        if berufskosten > 0 { deductionsCanton.append(("Berufskosten (Pauschale)", berufskosten)); deductionsFederal.append(("Berufskosten (Pauschale)", berufskosten)) }
        if i.commute > 0 {
            deductionsCanton.append(("Fahrkosten", min(i.commute, lim.commuteCantonMax)))
            deductionsFederal.append(("Fahrkosten", min(i.commute, lim.commuteFederalMax)))
        }
        if i.mealsAway && i.netSalary > 0 { deductionsCanton.append(("Verpflegung", 3_200)); deductionsFederal.append(("Verpflegung", 3_200)) }
        let earned = i.netSalary + i.otherIncome
        let max3a = i.hasPensionFund ? lim.pillar3aWithPensionFund : min(earned * 20 / 100, lim.pillar3aWithoutPensionFundMax)
        let p3a = min(max(i.pillar3a, 0), max3a)
        if p3a > 0 { deductionsCanton.append(("Säule 3a", p3a)); deductionsFederal.append(("Säule 3a", p3a)) }
        deductionsCanton.append(("Versicherungen und Sparzinsen", married ? lim.insuranceCantonMarried : lim.insuranceCantonSingle))
        let fedInsurance = (married ? lim.insuranceFederalMarried : lim.insuranceFederalSingle) * (i.hasPensionFund || p3a > 0 ? 1 : Decimal(string: "1.5")!)
            + Decimal(i.children) * 700
        deductionsFederal.append(("Versicherungen und Sparzinsen", fedInsurance))
        if i.otherDeductions > 0 { deductionsCanton.append(("Weitere Abzüge", i.otherDeductions)); deductionsFederal.append(("Weitere Abzüge", i.otherDeductions)) }
        if i.children > 0 {
            deductionsCanton.append(("Kinderabzug", Decimal(i.children) * lim.childCanton))
            deductionsFederal.append(("Kinderabzug", Decimal(i.children) * lim.childFederal))
        }
        if married { deductionsFederal.append(("Verheiratetenabzug", 2_800)) }

        let incomeCanton = earned + i.capitalIncome + i.qualifyingDividends / 2
        let incomeFederal = earned + i.capitalIncome + i.qualifyingDividends * 7 / 10
        var taxableCanton = max(0, incomeCanton - deductionsCanton.reduce(0) { $0 + $1.1 })
        let low = lowIncomeDeduction(taxableCanton, year: i.year)
        if low > 0 {
            deductionsCanton.append(("Kleinverdienerabzug", min(low, taxableCanton)))
            taxableCanton = max(0, taxableCanton - low)
        }
        let taxableFederal = max(0, incomeFederal - deductionsFederal.reduce(0) { $0 + $1.1 })
        let simple = cantonSimpleIncomeTax(taxableCanton, year: i.year, tariffB: tariffB)
        let taxableWealth = max(0, i.wealth - wealthAllowance(status: i.status, children: i.children))
        let simpleWealth = cantonSimpleWealthTax(taxableWealth, year: i.year)
        func apply(_ base: Decimal, _ rate: Decimal) -> Decimal { floorTo(base * rate / 100, Decimal(string: "0.05")!) }
        let allRates = rates.total
        return Result(year: i.year, taxableIncomeCanton: floorTo(taxableCanton, 100), taxableIncomeFederal: floorTo(taxableFederal, 100),
                      taxableWealth: floorTo(taxableWealth, 1000), simpleIncomeTax: simple, simpleWealthTax: simpleWealth, rates: rates,
                      cantonTax: apply(simple, rates.canton), municipalTax: apply(simple, rates.municipality), churchTax: apply(simple, rates.church),
                      wealthTax: apply(simpleWealth, allRates),
                      federalTax: federalIncomeTax(taxableFederal, year: i.year, married: tariffB, children: i.children),
                      deductions: deductionsCanton)
    }

    /// Grenzsteuersatz: wie viel von zusätzlichen CHF 1'000 Einkommen an Steuern geht (Kanton, Gemeinde, Kirche, Bund).
    public static func marginalRate(_ i: Input, extra: Decimal = 1_000) -> Decimal {
        var more = i
        more.otherIncome += extra
        let diff = estimate(more).incomeTaxTotal - estimate(i).incomeTaxTotal
        return extra > 0 ? diff / extra : 0
    }
}
