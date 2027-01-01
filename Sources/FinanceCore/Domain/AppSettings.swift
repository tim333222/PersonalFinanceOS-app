import Foundation

public enum QuoteProvider: String, Codable, CaseIterable, Sendable {
    case yahoo, alphaVantage

    public var label: String {
        switch self {
        case .yahoo: return "Yahoo Finance (ohne Anmeldung)"
        case .alphaVantage: return "Alpha Vantage (eigener API-Schlüssel)"
        }
    }
}

/// Einstellungen. Einzige Internetverbindung: Abruf öffentlicher Kurse und Wechselkurse (abschaltbar).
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
    // Marktdaten (einzige Internetfunktion)
    public var marketDataEnabled: Bool
    public var quoteProvider: QuoteProvider
    public var marketRefreshIntervalHours: Int
    public var lastMarketRefresh: Date?
    /// Antworten aus dem Einrichtungsassistenten (zum Fortsetzen und erneuten Berechnen).
    public var setupProfile: SetupProfile?
    /// Lokale KI (Apple Intelligence) beim Einlesen von Auszügen zu Hilfe nehmen.
    public var aiImportEnabled: Bool = true
    /// Wert der GmbH-Anteile zum Privatvermögen zählen (Eigenkapital gemäss letztem Abschluss × Beteiligung).
    public var includeCompanyInNetWorth: Bool = true
    /// Budget-Töpfe: Kategorien, deren Rest angespart (in den Folgemonat übertragen) wird.
    public var envelopeAccumulate: [String] = ["ferien", "kleidung", "arzt", "autowartung", "geschenke_gemacht"]
    /// Ab diesem Monat werden Überträge gerechnet (nil = ab dem ersten Monat mit Buchungen).
    public var envelopeStart: YearMonth?
    /// „Ansparen“ später eingeschaltet (gilt ab Monat) bzw. ausgeschaltet (gilt ab Monat) – nie rückwirkend.
    public var envelopeAccumulateFrom: [String: YearMonth] = [:]
    public var envelopeAccumulateOff: [String: YearMonth] = [:]
    /// Zuletzt abgeschlossener Monat (Monatsabschluss).
    public var lastCheckInMonth: YearMonth?
    /// Ab diesem Monat gilt alles: Budget, Auswertungen, Durchsicht und Abschlüsse beginnen hier. Ältere Buchungen bleiben
    /// gespeichert (für Kontostände und Abstimmung), werden aber nirgends gezählt oder angezeigt. nil = keine Grenze.
    public var trackingStart: YearMonth?
    /// Einmalige Datenkorrekturen, die bereits gelaufen sind (z. B. „assetClass-0.31“).
    public var completedMigrations: [String] = []
    /// Budget nach tatsächlichem Datum (Monat, in dem die Buchung stattfand). Standard: ja.
    public var budgetByActualDate: Bool = true
    /// Reste und Defizite aller Kategorien in den Folgemonat übertragen (einzelne Kategorien abschaltbar). Standard: ja.
    public var envelopeCarryAll: Bool = true
    /// Vom Benutzer als vollständig bestätigte Konten je Monat („Konto-UUID|JJJJ-MM“), z. B. „keine Bewegungen“.
    public var coverageConfirmed: [String] = []
    /// Ausgabenlimit pro Monat („höchstens so viel ausgeben“). nil = kein Limit.
    public var spendingCap: Money?
    /// Neue oder erhöhte Budgetposten kürzen die übrigen variablen Posten anteilig (Fixkosten bleiben). Standard: ja.
    public var budgetAutoAdjust: Bool = true
    /// Sparziele mit Termin (ab 0.40).
    public var savingsTargets: [SavingsTarget] = []
    /// Vom Benutzer gesetzt: Kategorie gesperrt (true = nicht verhandelbar) oder freigegeben (false). Sonst: Fixkosten gesperrt.
    public var budgetLockOverrides: [String: Bool] = [:]
    /// Vom Benutzer verworfene Budgetvorschläge („Kategorie|JJJJ-MM“) – werden im selben Monat nicht wieder angezeigt.
    public var dismissedBudgetSuggestions: [String] = []
    /// Qwen3-8B (aus der Mitschrift-App) verwenden, falls vorhanden – sonst Apple Intelligence. Standard: ja.
    public var qwenEnabled: Bool = true
    /// Vom Benutzer gewählter Modellordner (sonst automatische Suche).
    public var qwenModelPath: String?
    /// Einzeln abgeschlossene Monate (seit 0.52; vorher nur `lastCheckInMonth`).
    public var closedMonths: [YearMonth] = []
    /// Als erklärt markierte Differenzen Auszug ↔ Buchungen (`BalanceContinuity.key`).
    public var acceptedBalanceGaps: [String] = []
    /// Einkommen für einen Zeitraum (z. B. Januar bis Mai 3'300 pro Monat) – ersetzt dort das normale Einkommen im Budget.
    public var incomePeriods: [IncomePeriod] = []
    /// Sonderbudgets für Zeiträume (Monatsabschluss fragt am Ende, was mit dem Rest passiert).
    public var specialPlans: [SpecialBudgetPlan] = []
    /// Sonderbudgets (seit 2.0 eigene Schicht über dem normalen Budget).
    public var budgetSpecials: [BudgetSpecial] = []
    /// Seit 2.1: Wohnort und persönliche Angaben für die Steuerprognose.
    public var taxProfile: TaxProfile = TaxProfile()
    /// Seit 2.1: App beim Öffnen mit Touch ID (oder Mac-Passwort) entsperren.
    public var appLockEnabled: Bool = true
    /// Seit 2.1: Jede Buchung beim Import zusätzlich von der lokalen KI lesen lassen und vergleichen.
    public var thoroughImportCheck: Bool = true
    /// Plan für den Überschuss (Säule 3a, Depot, Sparkonto, Startguthaben) – ab 2.3.
    public var surplusPlan: SurplusPlanner.Plan? = nil
    /// Abgeschlossene Jahre (Jahresabschluss) – ab 2.3.
    public var closedYears: [Int] = []

    /// Einkommen eines Monats aus einem Zeitraum (der zuletzt erfasste gilt), sonst nil.
    public func incomeOverride(for month: YearMonth) -> Money? {
        incomePeriods.last { $0.from <= month && month <= $0.to }?.monthlyAmount
    }
    /// Nach jedem Import alle Buchungen kurz durchgehen (Import-Durchsicht).
    public var walkthroughAfterImport: Bool = true
    /// Nur unsichere Buchungen durchgehen (sichere werden direkt übernommen).
    public var walkthroughOnlyUncertain: Bool = false

    public func accumulates(_ categoryID: String, in month: YearMonth) -> Bool {
        if let off = envelopeAccumulateOff[categoryID], month >= off { return false }
        if envelopeCarryAll { return true }
        if envelopeAccumulate.contains(categoryID) { return true }
        return envelopeAccumulateFrom[categoryID].map { month >= $0 } ?? false
    }

    public init(baseCurrency: String = "CHF", ownerName: String = "",
                incomePlan: IncomePlan = DefaultConfiguration.incomePlan, savingsGoals: SavingsGoals = DefaultConfiguration.savingsGoals,
                statedBudgetTotal: Money? = DefaultConfiguration.statedBudgetTotal,
                pillar3aLimits: [Int: Money] = DefaultConfiguration.pillar3aMaxContribution,
                forecast: ForecastAssumptions = .defaults, duplicateDateToleranceDays: Int = 3, reminderLeadDays: Int = 30,
                preferredValuationMethod: ValuationMethod = .bookValue, onboardingCompleted: Bool = false,
                marketDataEnabled: Bool = true, quoteProvider: QuoteProvider = .yahoo, marketRefreshIntervalHours: Int = 4,
                lastMarketRefresh: Date? = nil) {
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
        self.marketDataEnabled = marketDataEnabled
        self.quoteProvider = quoteProvider
        self.marketRefreshIntervalHours = marketRefreshIntervalHours
        self.lastMarketRefresh = lastMarketRefresh
    }

    enum CodingKeys: String, CodingKey {
        case baseCurrency, ownerName, incomePlan, savingsGoals, statedBudgetTotal, pillar3aLimits, forecast,
             duplicateDateToleranceDays, reminderLeadDays, preferredValuationMethod, onboardingCompleted,
             marketDataEnabled, quoteProvider, marketRefreshIntervalHours, lastMarketRefresh, setupProfile, aiImportEnabled, includeCompanyInNetWorth, envelopeAccumulate, envelopeStart, envelopeAccumulateFrom, envelopeAccumulateOff, lastCheckInMonth, walkthroughAfterImport, walkthroughOnlyUncertain, trackingStart, completedMigrations, budgetByActualDate, envelopeCarryAll, coverageConfirmed, spendingCap, budgetAutoAdjust, savingsTargets, budgetLockOverrides, dismissedBudgetSuggestions, qwenEnabled, qwenModelPath, closedMonths, acceptedBalanceGaps, incomePeriods, specialPlans, budgetSpecials, taxProfile, appLockEnabled, thoroughImportCheck, surplusPlan, closedYears
    }

    /// Tolerant gegenüber älteren und neueren Versionen: Fehlende Felder erhalten Standardwerte.
    /// So gehen bei Updates nie Einstellungen verloren.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseCurrency = (try? c.decodeIfPresent(String.self, forKey: .baseCurrency)) ?? nil ?? d.baseCurrency
        ownerName = (try? c.decodeIfPresent(String.self, forKey: .ownerName)) ?? nil ?? d.ownerName
        incomePlan = (try? c.decodeIfPresent(IncomePlan.self, forKey: .incomePlan)) ?? nil ?? d.incomePlan
        savingsGoals = (try? c.decodeIfPresent(SavingsGoals.self, forKey: .savingsGoals)) ?? nil ?? d.savingsGoals
        statedBudgetTotal = (try? c.decodeIfPresent(Money.self, forKey: .statedBudgetTotal)) ?? nil
        pillar3aLimits = (try? c.decodeIfPresent([Int: Money].self, forKey: .pillar3aLimits)) ?? nil ?? d.pillar3aLimits
        forecast = (try? c.decodeIfPresent(ForecastAssumptions.self, forKey: .forecast)) ?? nil ?? d.forecast
        duplicateDateToleranceDays = (try? c.decodeIfPresent(Int.self, forKey: .duplicateDateToleranceDays)) ?? nil ?? d.duplicateDateToleranceDays
        reminderLeadDays = (try? c.decodeIfPresent(Int.self, forKey: .reminderLeadDays)) ?? nil ?? d.reminderLeadDays
        preferredValuationMethod = (try? c.decodeIfPresent(ValuationMethod.self, forKey: .preferredValuationMethod)) ?? nil ?? d.preferredValuationMethod
        onboardingCompleted = (try? c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted)) ?? nil ?? d.onboardingCompleted
        marketDataEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .marketDataEnabled)) ?? nil ?? d.marketDataEnabled
        quoteProvider = (try? c.decodeIfPresent(QuoteProvider.self, forKey: .quoteProvider)) ?? nil ?? d.quoteProvider
        marketRefreshIntervalHours = (try? c.decodeIfPresent(Int.self, forKey: .marketRefreshIntervalHours)) ?? nil ?? d.marketRefreshIntervalHours
        lastMarketRefresh = (try? c.decodeIfPresent(Date.self, forKey: .lastMarketRefresh)) ?? nil
        setupProfile = (try? c.decodeIfPresent(SetupProfile.self, forKey: .setupProfile)) ?? nil
        aiImportEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .aiImportEnabled)) ?? nil ?? true
        includeCompanyInNetWorth = (try? c.decodeIfPresent(Bool.self, forKey: .includeCompanyInNetWorth)) ?? nil ?? true
        envelopeAccumulate = (try? c.decodeIfPresent([String].self, forKey: .envelopeAccumulate)) ?? nil ?? d.envelopeAccumulate
        envelopeStart = (try? c.decodeIfPresent(YearMonth.self, forKey: .envelopeStart)) ?? nil
        envelopeAccumulateFrom = (try? c.decodeIfPresent([String: YearMonth].self, forKey: .envelopeAccumulateFrom)) ?? nil ?? [:]
        envelopeAccumulateOff = (try? c.decodeIfPresent([String: YearMonth].self, forKey: .envelopeAccumulateOff)) ?? nil ?? [:]
        lastCheckInMonth = (try? c.decodeIfPresent(YearMonth.self, forKey: .lastCheckInMonth)) ?? nil
        trackingStart = (try? c.decodeIfPresent(YearMonth.self, forKey: .trackingStart)) ?? nil
        completedMigrations = (try? c.decodeIfPresent([String].self, forKey: .completedMigrations)) ?? nil ?? []
        budgetByActualDate = (try? c.decodeIfPresent(Bool.self, forKey: .budgetByActualDate)) ?? nil ?? true
        envelopeCarryAll = (try? c.decodeIfPresent(Bool.self, forKey: .envelopeCarryAll)) ?? nil ?? true
        coverageConfirmed = (try? c.decodeIfPresent([String].self, forKey: .coverageConfirmed)) ?? nil ?? []
        spendingCap = (try? c.decodeIfPresent(Money.self, forKey: .spendingCap)) ?? nil
        budgetAutoAdjust = (try? c.decodeIfPresent(Bool.self, forKey: .budgetAutoAdjust)) ?? nil ?? true
        savingsTargets = (try? c.decodeIfPresent([SavingsTarget].self, forKey: .savingsTargets)) ?? nil ?? []
        budgetLockOverrides = (try? c.decodeIfPresent([String: Bool].self, forKey: .budgetLockOverrides)) ?? nil ?? [:]
        dismissedBudgetSuggestions = (try? c.decodeIfPresent([String].self, forKey: .dismissedBudgetSuggestions)) ?? nil ?? []
        qwenEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .qwenEnabled)) ?? nil ?? true
        qwenModelPath = (try? c.decodeIfPresent(String.self, forKey: .qwenModelPath)) ?? nil
        closedMonths = (try? c.decodeIfPresent([YearMonth].self, forKey: .closedMonths)) ?? nil ?? []
        acceptedBalanceGaps = (try? c.decodeIfPresent([String].self, forKey: .acceptedBalanceGaps)) ?? nil ?? []
        incomePeriods = (try? c.decodeIfPresent([IncomePeriod].self, forKey: .incomePeriods)) ?? nil ?? []
        specialPlans = (try? c.decodeIfPresent([SpecialBudgetPlan].self, forKey: .specialPlans)) ?? nil ?? []
        budgetSpecials = (try? c.decodeIfPresent([BudgetSpecial].self, forKey: .budgetSpecials)) ?? nil ?? []
        taxProfile = (try? c.decodeIfPresent(TaxProfile.self, forKey: .taxProfile)) ?? nil ?? TaxProfile()
        appLockEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .appLockEnabled)) ?? nil ?? true
        thoroughImportCheck = (try? c.decodeIfPresent(Bool.self, forKey: .thoroughImportCheck)) ?? nil ?? true
        surplusPlan = (try? c.decodeIfPresent(SurplusPlanner.Plan.self, forKey: .surplusPlan)) ?? nil
        closedYears = (try? c.decodeIfPresent([Int].self, forKey: .closedYears)) ?? nil ?? []
        walkthroughAfterImport = (try? c.decodeIfPresent(Bool.self, forKey: .walkthroughAfterImport)) ?? nil ?? true
        walkthroughOnlyUncertain = (try? c.decodeIfPresent(Bool.self, forKey: .walkthroughOnlyUncertain)) ?? nil ?? false
    }
}

/// Einkommen in einem Zeitraum.
public struct IncomePeriod: Hashable, Codable, Sendable {
    public var from: YearMonth
    public var to: YearMonth
    public var monthlyAmount: Money
    public var note: String
    public init(from: YearMonth, to: YearMonth, monthlyAmount: Money, note: String = "") {
        self.from = from; self.to = to; self.monthlyAmount = monthlyAmount; self.note = note
    }
}

/// Wechselkurs: aus dem Internet (EZB-Referenzkurse), aus einem Dokument oder manuell erfasst.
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
