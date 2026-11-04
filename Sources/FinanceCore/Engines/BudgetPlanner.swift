import Foundation

public enum CostInterval: String, Codable, CaseIterable, Sendable {
    case monthly, quarterly, yearly

    public var label: String {
        switch self {
        case .monthly: return "pro Monat"
        case .quarterly: return "pro Quartal"
        case .yearly: return "pro Jahr"
        }
    }

    var monthsPerPayment: Int {
        switch self {
        case .monthly: return 1
        case .quarterly: return 3
        case .yearly: return 12
        }
    }
}

/// Eine fixe Ausgabe aus dem Einrichtungsassistenten (z. B. Miete, Krankenkasse, Verkehrssteuer).
public struct FixedCost: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var categoryID: String
    public var amount: Money
    public var interval: CostInterval
    public var isActive: Bool

    public init(id: UUID = UUID(), name: String, categoryID: String, amount: Money = .zero(), interval: CostInterval = .monthly, isActive: Bool = false) {
        self.id = id
        self.name = name
        self.categoryID = categoryID
        self.amount = amount
        self.interval = interval
        self.isActive = isActive
    }

    /// Monatlicher Anteil (Jahresbetrag / 12) – exakt auf den Rappen gerundet.
    public var monthly: Money { amount.multiplied(by: 1 / Decimal(interval.monthsPerPayment)) }

    /// Typische Fixkosten in der Schweiz als Vorlage (Beträge trägt der Benutzer ein).
    public static let presets: [FixedCost] = [
        FixedCost(name: "Miete inkl. Nebenkosten", categoryID: "wohnen"),
        FixedCost(name: "Krankenkasse (Grund- und Zusatzversicherung)", categoryID: "krankenkasse"),
        FixedCost(name: "Handy und Internet", categoryID: "telekom"),
        FixedCost(name: "Strom, Serafe, Haushalt", categoryID: "haushalt"),
        FixedCost(name: "Parkplatz", categoryID: "parkplatz"),
        FixedCost(name: "Autoversicherung und Verkehrssteuer", categoryID: "autoversicherung", interval: .yearly),
        FixedCost(name: "Halbtax / GA / ÖV-Abo", categoryID: "halbtax", interval: .yearly),
        FixedCost(name: "Abonnemente (Streaming, Software, Fitness)", categoryID: "abos"),
        FixedCost(name: "Weitere Versicherungen (Hausrat, Haftpflicht)", categoryID: "versicherungen", interval: .yearly),
        FixedCost(name: "Steuern (Ratenzahlung)", categoryID: "steuern"),
        FixedCost(name: "Mitgliedschaften", categoryID: "mitgliedschaften", interval: .yearly)
    ]
}

public enum Priority: String, Codable, CaseIterable, Sendable {
    case less, normal, important

    public var label: String {
        switch self {
        case .less: return "Weniger"
        case .normal: return "Normal"
        case .important: return "Wichtig"
        }
    }

    var factor: Decimal {
        switch self {
        case .less: return Decimal(string: "0.5")!
        case .normal: return 1
        case .important: return Decimal(string: "1.6")!
        }
    }
}

/// Ein Sparwunsch mit Ziel (z. B. „Ferien Japan, CHF 3'000 bis Juli 2027“).
public struct Wish: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var amount: Money
    public var targetMonth: YearMonth
    public var categoryID: String

    public init(id: UUID = UUID(), name: String, amount: Money, targetMonth: YearMonth, categoryID: String = "ferien") {
        self.id = id
        self.name = name
        self.amount = amount
        self.targetMonth = targetMonth
        self.categoryID = categoryID
    }

    /// Monatlicher Sparbetrag bis zum Zielmonat (mindestens 1 Monat).
    public func monthlySaving(from month: YearMonth) -> Money {
        let months = max(month.months(until: targetMonth), 1)
        return amount.multiplied(by: 1 / Decimal(months))
    }
}

/// Antworten aus dem Einrichtungsassistenten.
public struct SetupProfile: Codable, Hashable, Sendable {
    // Einnahmen
    public var salaryPerPayment: Money
    public var salaryPayments: Int
    public var thirteenthMonth: Int
    public var sideIncomeGross: Money
    /// Reserve für Sozialabgaben/Steuern auf den Nebenverdienst in Prozent.
    public var sideIncomeReservePercent: Decimal
    public var otherIncome: Money
    // Fixkosten
    public var fixedCosts: [FixedCost]
    // Ziele
    public var savingsIsPercent: Bool
    public var savingsAmount: Money
    public var savingsPercent: Decimal
    public var pillar3aMonthly: Money
    public var bufferPercent: Decimal
    public var priorities: [String: Priority]
    public var wishes: [Wish]
    /// Fortschritt im Assistenten (zum Fortsetzen nach einem Neustart der App).
    public var step: Int

    public init() {
        salaryPerPayment = .zero()
        salaryPayments = 13
        thirteenthMonth = 11
        sideIncomeGross = .zero()
        sideIncomeReservePercent = 30
        otherIncome = .zero()
        fixedCosts = FixedCost.presets
        savingsIsPercent = false
        savingsAmount = .chf(500)
        savingsPercent = 15
        pillar3aMonthly = .zero()
        bufferPercent = 5
        priorities = [:]
        wishes = []
        step = 0
    }

    /// Normalisiertes Monatseinkommen aus dem Hauptjob (inkl. anteiligem 13. Monatslohn).
    public var normalizedSalary: Money { salaryPerPayment.multiplied(by: Decimal(salaryPayments) / 12) }
    public var sideIncomeReserve: Money { sideIncomeGross.multiplied(by: sideIncomeReservePercent / 100) }
    /// Budgetierbares Einkommen pro Monat.
    public var budgetableIncome: Money { normalizedSalary + sideIncomeGross - sideIncomeReserve + otherIncome }
    public var fixedMonthlyTotal: Money { Money.sum(fixedCosts.filter(\.isActive).map(\.monthly)) }
    public var freeSavingMonthly: Money {
        savingsIsPercent ? budgetableIncome.multiplied(by: savingsPercent / 100) : savingsAmount
    }

    /// In Einkommensplan übersetzen.
    public var incomePlan: IncomePlan {
        var lines = [IncomePlanLine(name: "Hauptjob (netto\(salaryPayments > 12 ? ", inkl. anteiligem 13. Monatslohn" : ""))",
                                    monthlyAmount: normalizedSalary, kind: .netSalary)]
        if sideIncomeGross.isPositive {
            lines.append(IncomePlanLine(name: "Nebenverdienst (brutto)", monthlyAmount: sideIncomeGross, kind: .sideIncomeGross))
            lines.append(IncomePlanLine(name: "Reserve für Abgaben auf Nebenverdienst", monthlyAmount: sideIncomeReserve, kind: .reserveDeduction))
        }
        if otherIncome.isPositive {
            lines.append(IncomePlanLine(name: "Weitere Einnahmen", monthlyAmount: otherIncome, kind: .other))
        }
        return IncomePlan(lines: lines, salaryPaymentsPerYear: salaryPayments, thirteenthSalaryMonth: thirteenthMonth)
    }
}

public enum BudgetLineKind: String, Sendable {
    case fixed, variable, savings, wish
}

public struct ProposedLine: Hashable, Sendable, Identifiable {
    public var id: String { categoryID }
    public let categoryID: String
    public var amount: Money
    public let kind: BudgetLineKind
    public let note: String
}

public struct BudgetProposal: Sendable {
    public let income: Money
    public let fixedTotal: Money
    public let freeSaving: Money
    public let pillar3a: Money
    public let wishesTotal: Money
    public let buffer: Money
    /// Für Lebensmittel, Ausgang usw. verfügbar.
    public let variableAvailable: Money
    public var lines: [ProposedLine]
    public let warnings: [String]

    public var totalBudget: Money { Money.sum(lines.map(\.amount)) }
    /// Sparquote gemäss Plan (freies Sparen + 3a) in Prozent des Einkommens.
    public var plannedSavingsRate: Decimal? {
        guard income.isPositive else { return nil }
        return Decimal((freeSaving + pillar3a).minorUnits) / Decimal(income.minorUnits)
    }
}

/// Berechnet aus Einnahmen, Fixkosten, Sparzielen, Wünschen und Prioritäten ein vollständiges Monatsbudget.
///
/// Reihenfolge: Einkommen − Fixkosten − Sparen (frei + 3a) − Wünsche − Puffer = verfügbar für variable Ausgaben.
/// Das Verfügbare wird nach typischen Anteilen (Schweizer Einpersonenhaushalt) und deinen Prioritäten verteilt,
/// gerundet auf CHF 10. Rundungsreste fliessen in den Puffer, nichts geht verloren.
public enum BudgetPlanner {

    /// Typische Anteile am variablen Budget (Summe beliebig, wird normiert).
    public static let variableShares: [(categoryID: String, share: Decimal)] = [
        ("lebensmittel", 30), ("ausgang", 12), ("restaurants", 10), ("kleidung", 8), ("ferien", 10),
        ("benzin", 7), ("oev", 5), ("arzt", 4), ("autowartung", 4), ("sonstiges", 10)
    ]

    public static func propose(_ profile: SetupProfile, month: YearMonth, hasCar: Bool = true) -> BudgetProposal {
        let income = profile.budgetableIncome
        let fixed = profile.fixedMonthlyTotal
        let saving = profile.freeSavingMonthly
        let pillar = profile.pillar3aMonthly
        let wishes = Money.sum(profile.wishes.map { $0.monthlySaving(from: month) })
        let buffer = roundTo10(income.multiplied(by: profile.bufferPercent / 100))
        var available = income - fixed - saving - pillar - wishes - buffer
        var warnings: [String] = []

        if available.isNegative {
            warnings.append("Fixkosten, Sparziel, Wünsche und Puffer übersteigen dein Einkommen um \((-available).formatted()). Reduziere das Sparziel oder die Wünsche.")
            available = .zero()
        } else if available < income.multiplied(by: Decimal(string: "0.15")!) {
            warnings.append("Für Lebensmittel, Freizeit usw. bleiben nur \(available.formatted()) pro Monat – das ist knapp.")
        }

        var lines: [ProposedLine] = []
        // Fixkosten je Kategorie zusammenfassen
        var fixedByCategory: [String: Money] = [:]
        for cost in profile.fixedCosts where cost.isActive && cost.amount.isPositive {
            fixedByCategory[cost.categoryID, default: .zero()] += cost.monthly
        }
        for (cat, amount) in fixedByCategory.sorted(by: { $0.value > $1.value }) {
            lines.append(ProposedLine(categoryID: cat, amount: amount, kind: .fixed, note: "Fixkosten"))
        }
        if pillar.isPositive { lines.append(ProposedLine(categoryID: "saeule3a", amount: pillar, kind: .savings, note: "Säule 3a")) }
        // Wünsche als Rückstellung in ihrer Kategorie
        var wishByCategory: [String: Money] = [:]
        for w in profile.wishes { wishByCategory[w.categoryID, default: .zero()] += w.monthlySaving(from: month) }

        // Variable Kategorien gewichten
        let shares = variableShares.filter { hasCar || !["benzin", "autowartung"].contains($0.categoryID) }
            .filter { fixedByCategory[$0.categoryID] == nil }
        let weighted = shares.map { (id: $0.categoryID, w: $0.share * (profile.priorities[$0.categoryID] ?? .normal).factor) }
        let totalWeight = weighted.reduce(Decimal(0)) { $0 + $1.w }
        var distributed = Money.zero()
        for item in weighted where totalWeight > 0 {
            let raw = available.multiplied(by: item.w / totalWeight)
            var amount = floorTo10(raw)
            if let wish = wishByCategory[item.id] { amount += wish }
            distributed += floorTo10(raw)
            lines.append(ProposedLine(categoryID: item.id, amount: amount, kind: wishByCategory[item.id] != nil ? .wish : .variable,
                                      note: wishByCategory[item.id] != nil ? "inkl. Sparwunsch" : "variabel"))
        }
        // Wünsche in Kategorien ohne variablen Anteil
        for (cat, amount) in wishByCategory where !lines.contains(where: { $0.categoryID == cat }) {
            lines.append(ProposedLine(categoryID: cat, amount: amount, kind: .wish, note: "Sparwunsch"))
        }
        let roundingRest = available - distributed
        return BudgetProposal(income: income, fixedTotal: fixed, freeSaving: saving, pillar3a: pillar, wishesTotal: wishes,
                              buffer: buffer + roundingRest, variableAvailable: available, lines: lines, warnings: warnings)
    }

    static func roundTo10(_ m: Money) -> Money {
        Money(minorUnits: ((m.minorUnits + 500) / 1000) * 1000, currency: m.currency)
    }

    static func floorTo10(_ m: Money) -> Money {
        Money(minorUnits: (m.minorUnits / 1000) * 1000, currency: m.currency)
    }
}
