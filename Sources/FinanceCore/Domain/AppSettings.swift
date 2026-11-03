import Foundation

/// Einstellungen. Die App hat keine Netzwerkfunktionen; alle Werte sind lokal und bearbeitbar.
public struct AppSettings: Codable, Hashable, Sendable {
    public var baseCurrency: String
    public var ownerName: String
    // Planung
    public var incomePlan: IncomePlan
    public var savingsGoals: SavingsGoals
    public var statedBudgetTotal: Money?
    /// Maximalbetrag Säule 3a je Kalenderjahr – in den Einstellungen jährlich nachzutragen.
    public var pillar3aLimits: [Int: Money]
    public var forecast: ForecastAssumptions
    // Import / Prüfung
    public var duplicateDateToleranceDays: Int
    public var reminderLeadDays: Int
    public var preferredValuationMethod: ValuationMethod
    public var onboardingCompleted: Bool

    public init(baseCurrency: String = "CHF", ownerName: String = "",
                incomePlan: IncomePlan = DefaultConfiguration.incomePlan, savingsGoals: SavingsGoals = DefaultConfiguration.savingsGoals,
                statedBudgetTotal: Money? = DefaultConfiguration.statedBudgetTotal,
                pillar3aLimits: [Int: Money] = DefaultConfiguration.pillar3aMaxContribution,
                forecast: ForecastAssumptions = .defaults, duplicateDateToleranceDays: Int = 3, reminderLeadDays: Int = 30,
                preferredValuationMethod: ValuationMethod = .bookValue, onboardingCompleted: Bool = false) {
        self.baseCurrency = baseCurrency
        self.ownerName = ownerName
        self.incomePlan = incomePlan
        self.savingsGoals = savingsGoals
        self.statedBudgetTotal = statedBudgetTotal
        self.pillar3aLimits = pillar3aLimits
        self.forecast = forecast
        self.duplicateDateToleranceDays = duplicateDateToleranceDays
        self.reminderLeadDays = reminderLeadDays
        self.preferredValuationMethod = preferredValuationMethod
        self.onboardingCompleted = onboardingCompleted
    }
}

/// Manuell erfasster oder aus einem Dokument übernommener Wechselkurs.
public struct FXRate: Identifiable, Hashable, Codable, Sendable {
    public var id: String { currency }
    public var currency: String
    /// 1 Einheit `currency` = `rate` Einheiten Basiswährung.
    public var rate: Decimal
    public var date: LocalDate
    public var source: String
    public var recordedAt: Date

    public init(currency: String, rate: Decimal, date: LocalDate, source: String = "Manuell", recordedAt: Date = Date()) {
        self.currency = currency
        self.rate = rate
        self.date = date
        self.source = source
        self.recordedAt = recordedAt
    }
}

public extension AppSettings {
    /// Maximalbetrag für ein Jahr. Fehlt er, wird kein Wert erfunden: die UI fordert zur Erfassung auf.
    func pillar3aLimit(for year: Int) -> Money? { pillar3aLimits[year] }

    mutating func setPillar3aLimit(_ amount: Money?, for year: Int) {
        pillar3aLimits[year] = amount
    }

    func converter(rates: [FXRate]) -> CurrencyConverter {
        var c = CurrencyConverter(baseCurrency: baseCurrency)
        for r in rates { c.setRate(r.currency, r.rate, date: r.date) }
        return c
    }
}
