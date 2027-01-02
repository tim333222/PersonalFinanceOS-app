import SwiftUI
import Observation
import CryptoKit
import FinanceCore
import FinanceStore
import FinanceImport
import FinanceMarket

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, assistant, incomeExpenses, transactions, importDocs, review, budget, accounts, investments,
         pillar3a, company, loans, netWorth, taxes, planner, forecast, reports, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Start"
        case .assistant: return "Coach"
        case .incomeExpenses: return "Einnahmen & Ausgaben"
        case .transactions: return "Buchungen"
        case .importDocs: return "Belege einlesen"
        case .review: return "Durchsicht"
        case .budget: return "Budget"
        case .accounts: return "Konten"
        case .investments: return "Anlagen"
        case .pillar3a: return "Säule 3a"
        case .company: return "GmbH"
        case .loans: return "Darlehen & Schuldscheine"
        case .netWorth: return "Vermögen"
        case .taxes: return "Steuern"
        case .planner: return "Jahr & Planung"
        case .forecast: return "Prognosen"
        case .reports: return "Berichte"
        case .settings: return "Einstellungen"
        }
    }

    var subtitle: String {
        switch self {
        case .dashboard: return "Dein Monat Schritt für Schritt – und deine Lage auf einen Blick"
        case .assistant: return "Frag deine Finanzen – lokale KI, nichts verlässt den Mac"
        case .incomeExpenses: return "Cashflow und wirtschaftliche Sicht, Monat für Monat"
        case .transactions: return "Alle Buchungen durchsuchen, filtern und korrigieren"
        case .importDocs: return "Auszüge hineinziehen – die App ordnet sie deinen Konten zu"
        case .review: return "Offene Buchungen bestätigen – die App lernt mit"
        case .budget: return "Plan gegen Ist, Sparziele und Abweichungen"
        case .accounts: return "Konten, Kreditkarten, Bargeld und Saldenstände"
        case .investments: return "Depots, Positionen und Performance"
        case .pillar3a: return "Vorsorgeguthaben und steuerlich relevante Einzahlungen"
        case .company: return "Abschlüsse, Kennzahlen und Beteiligungswert"
        case .loans: return "Schuldscheine, Forderungen und Rückzahlungen"
        case .netWorth: return "Privat, GmbH und konsolidiert – ohne Doppelzählung"
        case .taxes: return "Steuerprognose für deinen Wohnort und E-Steuerauszüge"
        case .planner: return "Jahresabschluss, Startguthaben und Überschuss planen (Säule 3a, Depot, Sparkonto)"
        case .forecast: return "Liquidität und Vermögen mit deinen Annahmen"
        case .reports: return "Jahresberichte und Exporte"
        case .settings: return "Planung, Säule 3a, Kategorien, Backup"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "house"
        case .assistant: return "sparkles"
        case .incomeExpenses: return "arrow.left.arrow.right"
        case .transactions: return "list.bullet.rectangle"
        case .importDocs: return "tray.and.arrow.down"
        case .review: return "checkmark.seal"
        case .budget: return "chart.bar.doc.horizontal"
        case .accounts: return "building.columns"
        case .investments: return "chart.line.uptrend.xyaxis"
        case .pillar3a: return "shield.lefthalf.filled"
        case .company: return "briefcase"
        case .loans: return "doc.text"
        case .netWorth: return "scalemass"
        case .taxes: return "percent"
        case .planner: return "calendar.badge.clock"
        case .forecast: return "calendar.badge.clock"
        case .reports: return "doc.richtext"
        case .settings: return "gearshape"
        }
    }
}

/// Zentraler Zustand der App. Hält die geladenen Daten, berechnet alle Kennzahlen über `FinanceCore`
/// und schreibt Änderungen über `FinanceRepository` (mit Audit-Trail) zurück.
@MainActor
@Observable
final class AppModel {
    var repo: FinanceRepository?
    var loadError: String?
    var errorMessage: String?
    var infoMessage: String?
    var selection: AppSection? = .dashboard
    /// Einrichtungsassistent erzwingen (z. B. nach „Neu starten“ oder „Einrichtung erneut durchlaufen“).
    var forceSetup = false
    /// Vorauswahl für „Kontostand erfassen“ aus der Kontoansicht.
    var quickEntryAccountID: UUID?
    var dataWarning: String?
    var chat: [ChatMessage] = []
    var aiBusy = false
    // Automatischer Import
    var importInProgress: [String] = []
    /// Was beim laufenden Import gerade passiert (z. B. „Lokale KI liest gegen: Abschnitt 3 von 7“).
    var importStage: String?
    var importQueue: [URL] = []
    var forceAIURLs: Set<URL> = []
    var isImporting = false
    var importRecords: [ImportRecord] = []
    var yearClosings: [YearClosing] = []
    /// E-Steuerauszüge (neueste zuerst).
    var taxStatements: [TaxStatementRecord] = []
    var budgetAllocations: [BudgetAllocation] = []
    var showCheckIn = false
    /// Laufende Import-Durchsicht.
    var walkthrough: WalkthroughSession?
    /// Buchung, deren Verbuchungszeitpunkt festgelegt werden soll („Im Zahlungsmonat“ / „Verteilen“).
    var timingRequest: Transaction?
    /// Buchung, die aufgeteilt werden soll (Sammelzahlung).
    var splitRequest: Transaction?
    /// Budgetänderung, die das Ausgabenlimit sprengt – wartet auf Bestätigung.
    var budgetProposal: BudgetCapProposal?
    /// Vorschlag des Budget-Coachs (Sparziel, fixe Posten, Limit) – wartet auf Annahme.
    var coachProposal: CoachProposal?
    var coachBusy = false
    /// Im Budget ausgewählte Kategorie (Seitenleiste rechts).
    var budgetFocus: String?
    /// Was über der Coach-Leiste angezeigt wird.
    var dockPanel: DockPanel?
    /// Vorschlag/Antwort weggeklickt (Vorschlag bleibt erhalten und lässt sich in der Leiste wieder öffnen).
    var dockHidden = false
    /// Befehlspalette (⌘K): suchen, springen, handeln, den Coach fragen.
    var showPalette = false
    /// Budget-Seite soll diesen Monat zeigen (z. B. nach Übernahme eines Plans ab Januar).
    var budgetMonthRequest: YearMonth?
    /// Bestätigung des Coachs auf der Budget-Seite („Übernommen: …“).
    var coachNotice: String?
    /// Letzte Budgetänderung (für „Rückgängig“).
    var lastBudgetEdit: (edit: BudgetLineEditor.Edit, reason: String)?
    /// Budget-Seite soll ein Fenster öffnen („special“ = Sonderbudget, „year“ = Jahresplan, „all“ = alle Beträge).
    var budgetSheetRequest: String?
    /// Zwischenspeicher für Monatsauswertungen und Budget-Töpfe (werden bei jedem Neuladen der Daten verworfen).
    /// Eine Budget-Seite fragt dieselben Monate dutzendfach ab – ohne Zwischenspeicher rechnet sie alles jedes Mal neu.
    @ObservationIgnored var summaryCache: [YearMonth: MonthSummary] = [:]
    @ObservationIgnored var envelopeCache: [YearMonth: EnvelopeMonth] = [:]
    @ObservationIgnored var taxBasisCache: [Int: TaxBasis] = [:]
    func invalidateCaches() { summaryCache = [:]; envelopeCache = [:]; taxBasisCache = [:] }
    var checkInMonth: YearMonth?

    // Lokale KI: vorberechnete Ergebnisse (nur im Speicher, nichts verlässt den Mac)
    var aiSuggestionCache: [UUID: WalkSuggestion] = [:]
    var aiMonthBrief: (day: LocalDate, text: String)?
    var aiBudgetAdvice: [YearMonth: String] = [:]
    var aiBackgroundWorking = false

    /// Startschritt des Monatsabschlusses (0 Belege, 1 Prüfen, 2 Bilanz …).
    var checkInStartStep = 0

    func openCheckIn(_ month: YearMonth, step: Int = 0) {
        checkInMonth = month
        checkInStartStep = step
        walkthrough = nil
        showCheckIn = true
    }
    // Marktdaten
    var isRefreshingMarket = false
    var marketStatus: String?
    var marketProblems: [String] = []
    var showQuickEntry = false
    var quickEntryKind: QuickEntryKind = .gift

    func openQuickEntry(_ kind: QuickEntryKind) {
        quickEntryKind = kind
        showQuickEntry = true
    }
    var transactionSearch: String = ""
    /// Filter, mit dem die Buchungsliste beim nächsten Öffnen startet (z. B. aus der Abstimmung).
    var transactionFilterRequest: TransactionFilter?

    var settings = AppSettings()
    var institutions: [Institution] = []
    var accounts: [Account] = []
    var categories: [FinanceCategory] = []
    var budgetLines: [BudgetLine] = []
    var rules: [CategorizationRule] = []
    var profiles: [ImportProfile] = []
    var transactions: [Transaction] = []
    /// Alle gespeicherten Buchungen inkl. vor dem Startmonat (für Kontostände, Abstimmung, Duplikate, Zusammenführen).
    var allTransactions: [Transaction] = []
    var snapshots: [BalanceSnapshot] = []
    var loans: [Loan] = []
    var loanEvents: [LoanEvent] = []
    var securities: [Security] = []
    var investmentTransactions: [InvestmentTransaction] = []
    var quotes: [PriceQuote] = []
    var positionSnapshots: [PositionSnapshot] = []
    var companies: [CompanyProfile] = []
    var statements: [CompanyStatement] = []
    var valuations: [CompanyValuation] = []
    var reminders: [Reminder] = []
    var fxRates: [FXRate] = []
    var documents: [StoredDocument] = []

    /// - Parameter repository: nur für den Screenshot-Modus (Wegwerf-Datenbank); sonst `nil`.
    init(repository: FinanceRepository? = nil) {
        if let repository {
            repo = repository
            reload()
        } else {
            open()
        }
    }

    /// Versionsbezeichnung aus dem App-Paket (z. B. „0.11 (Build 57)“); beim Entwickeln „dev“.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "dev" }
        return "\(short) (Build \((info?["CFBundleVersion"] as? String) ?? "?"))"
    }

    func open() {
        do {
            // 1. Daten früherer Versionen (Sandbox-Speicherort) einmalig übernehmen
            if try DataSafety.migrateLegacyDataIfNeeded() {
                infoMessage = "Deine bisherigen Daten wurden an den neuen, update-sicheren Speicherort übernommen."
            }
            let r = try FinanceRepository()
            try r.seedDefaultsIfNeeded()
            // 2. Vor dem ersten Start einer neuen Version automatisch sichern
            if let note = try? DataSafety.autoBackupIfNeeded(repository: r, appVersion: AppModel.appVersion) {
                infoMessage = [infoMessage, note].compactMap { $0 }.joined(separator: "\n\n")
            }
            repo = r
            loadError = nil
            reload()
            repairAssetClassesOnce()
            migrateClosedMonthsOnce()
            migrateBudgetTwoOnce()
            // Einmalig: Startmonat festlegen (letzter abgeschlossener Monat) – ab dann gilt alles
            if settings.trackingStart == nil {
                var s = settings
                s.trackingStart = today.yearMonth.previous
                try? r.save(s, reason: "Startmonat festgelegt: \(s.trackingStart!.displayName)", actor: "Update")
                reload()
            }
            repairBalanceLinesImportedAsTransactions()
            repairCardSnapshotSigns()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func reload() {
        guard let repo else { return }
        invalidateCaches()
        defer { invalidateCaches() }
        do {
            settings = repo.settings()
            LocalAI.shared.configure(enabled: settings.qwenEnabled, override: settings.qwenModelPath)
            institutions = try repo.all(Institution.self).sorted { $0.name < $1.name }
            accounts = try repo.all(Account.self).sorted { ($0.owner.isPerson ? 0 : 1, $0.name) < ($1.owner.isPerson ? 0 : 1, $1.name) }
            categories = try repo.all(FinanceCategory.self).sorted { ($0.group.rawValue, $0.name) < ($1.group.rawValue, $1.name) }
            budgetLines = try repo.all(BudgetLine.self).sorted { $0.sortOrder < $1.sortOrder }
            rules = try repo.all(CategorizationRule.self).sorted { $0.merchantKey < $1.merchantKey }
            profiles = try repo.all(ImportProfile.self)
            allTransactions = try repo.allTransactions()
            // Ab dem Startmonat gilt alles – Ältere bleiben gespeichert, zählen aber nirgends
            if let start = settings.trackingStart {
                let first = start.firstDay
                // Massgebend ist, wann die Buchung stattfand (Kaufdatum, sonst Buchungsdatum) – wie im Budget
                transactions = allTransactions.filter { $0.economicDate >= first }
            } else {
                transactions = allTransactions
            }
            snapshots = try repo.all(BalanceSnapshot.self).sorted { $0.date < $1.date }
            loans = try repo.all(Loan.self).sorted { $0.disbursementDate < $1.disbursementDate }
            loanEvents = try repo.all(LoanEvent.self).sorted { $0.date < $1.date }
            securities = try repo.all(Security.self).sorted { $0.name < $1.name }
            investmentTransactions = try repo.all(InvestmentTransaction.self).sorted { $0.date < $1.date }
            quotes = try repo.all(PriceQuote.self)
            positionSnapshots = try repo.all(PositionSnapshot.self).sorted { $0.date < $1.date }
            companies = try repo.all(CompanyProfile.self)
            statements = try repo.all(CompanyStatement.self).sorted { $0.periodEnd < $1.periodEnd }
            valuations = try repo.all(CompanyValuation.self).sorted { $0.date < $1.date }
            reminders = try repo.all(Reminder.self).sorted { $0.dueDate < $1.dueDate }
            fxRates = try repo.all(FXRate.self)
            documents = try repo.documents()
            importRecords = try repo.all(ImportRecord.self).sorted { $0.date > $1.date }
            yearClosings = try repo.all(YearClosing.self).sorted { $0.year > $1.year }
            taxStatements = try repo.all(TaxStatementRecord.self).sorted { ($0.taxYear, $0.importedAt) > ($1.taxYear, $1.importedAt) }
            budgetAllocations = try repo.all(BudgetAllocation.self).sorted { $0.createdAt < $1.createdAt }
            addSuggestedReminders()
            if !repo.unreadableEntries.isEmpty {
                dataWarning = "\(repo.unreadableEntries.count) Einträge konnten nicht gelesen werden. Sie bleiben unverändert gespeichert."
            }
        } catch {
            errorMessage = "Daten konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    // MARK: - Hilfen

    var base: String { settings.baseCurrency }
    var today: LocalDate { LocalDate.today() }
    var converter: CurrencyConverter { settings.converter(rates: fxRates) }
    var reviewQueue: [Transaction] { transactions.filter { $0.reviewStatus == .needsReview }.sorted { $0.bookingDate > $1.bookingDate } }
    var hintQueue: [Transaction] { transactions.filter { $0.reviewStatus == .autoMedium } }
    var primaryCompany: CompanyProfile? { companies.first }

    func account(_ id: UUID?) -> Account? { id.flatMap { id in accounts.first { $0.id == id } } }
    func category(_ id: String?) -> FinanceCategory? { id.flatMap { id in categories.first { $0.id == id } } }
    func categoryName(_ id: String?) -> String { category(id)?.name ?? (id == nil ? "–" : id!) }
    func document(_ id: UUID?) -> StoredDocument? { id.flatMap { id in documents.first { $0.id == id } } }
    var activeCategories: [FinanceCategory] { categories.filter { !$0.isArchived } }

    func context(scope: EntityRef = .person) -> CashflowContext {
        var c = CashflowContext(accounts: accounts, categories: categories, converter: converter, scope: scope)
        c.budgetByActualDate = settings.budgetByActualDate
        return c
    }

    func classifierContext() -> ClassifierContext {
        var c = ClassifierContext(accounts: accounts, categories: categories, rules: rules, companies: companies,
                                  regularSalary: settings.incomePlan.regularMonthlySalaryPayment)
        c.institutions = institutions
        c.ownerName = settings.ownerName
        return c
    }

    /// Nach dem Anlegen eines neuen Kontos: offene Buchungen neu einordnen (z. B. Revolut-Aufladung auf der Kreditkarte,
    /// die erst jetzt einem eigenen Konto zugeordnet werden kann). Nur sichere Ergebnisse werden übernommen.
    func reclassifyOpenAfterNewAccount() {
        guard let repo else { return }
        let ctx = classifierContext()
        var changed: [Transaction] = []
        for t in transactions where t.reviewStatus == .needsReview {
            let r = TransactionClassifier.classify(t, context: ctx)
            guard r.confidence == .high, r.kind != .unclassified else { continue }
            var u = t
            TransactionClassifier.apply(r, to: &u)
            changed.append(u)
        }
        guard !changed.isEmpty else { return }
        try? repo.updateTransactions(changed, reason: "Neu eingeordnet nach neuem Konto")
        reload()
    }

    // MARK: - Auswertungen

    func monthSummary(_ month: YearMonth, scope: EntityRef = .person) -> MonthSummary {
        guard scope == .person else { return CashflowAnalyzer.summary(for: month, transactions: transactions, context: context(scope: scope)) }
        if let cached = summaryCache[month] { return cached }
        let summary = CashflowAnalyzer.summary(for: month, transactions: transactions, context: context(scope: scope))
        summaryCache[month] = summary
        return summary
    }

    func budgetReport(_ month: YearMonth) -> BudgetReport {
        BudgetEngine.report(month: month, lines: budgetLines, categories: categories, summary: monthSummary(month),
                            plan: settings.incomePlan, goals: settings.savingsGoals, statedTotal: settings.statedBudgetTotal,
                            incomeOverride: settings.incomeOverride(for: month),
                            specials: BudgetSpecial.shares(settings.budgetSpecials, in: month))
    }

    func balances(at date: LocalDate) -> [AccountBalance] {
        accounts.filter { !$0.isArchived }.map {
            BalanceEngine.balance(of: $0, at: date, snapshots: snapshots, transactions: balanceTransactions)
        }
    }

    func loanPositions(at date: LocalDate) -> [LoanPosition] {
        loans.map { LoanLedger.position(of: $0, events: loanEvents, asOf: date) }
    }

    func latestStatement(asOf date: LocalDate? = nil) -> CompanyStatement? {
        guard let company = primaryCompany else { return nil }
        return statements.filter { st in
            st.companyID == company.id && (date.map { d in st.periodEnd <= d } ?? true)
        }.max { $0.periodEnd < $1.periodEnd }
    }

    func preferredValuation(asOf date: LocalDate? = nil) -> CompanyValuation? {
        guard let company = primaryCompany, settings.preferredValuationMethod != .bookValue else { return nil }
        let method = settings.preferredValuationMethod
        return valuations.filter { v in
            v.companyID == company.id && v.method == method && (date.map { d in v.date <= d } ?? true)
        }.max { $0.date < $1.date }
    }

    func personalNetWorth(at date: LocalDate) -> PersonalNetWorth {
        NetWorthCalculator.personal(NetWorthInput(asOf: date, balances: balances(at: date), loanPositions: loanPositions(at: date),
                                                  company: primaryCompany, companyStatement: latestStatement(asOf: date),
                                                  companyValuation: preferredValuation(asOf: date), converter: converter,
                                                  includeParticipation: settings.includeCompanyInNetWorth,
                                                  openAdvances: PersonalAdvanceLedger.total(transactions, asOf: date, currency: base)))
    }

    func companyNetWorth(asOf date: LocalDate? = nil) -> CompanyNetWorth? {
        guard let st = latestStatement(asOf: date) else { return nil }
        return NetWorthCalculator.company(st, loanPositionsAtStatementDate: loanPositions(at: st.periodEnd))
    }

    func consolidated(at date: LocalDate) -> ConsolidatedNetWorth {
        NetWorthCalculator.consolidated(personal: personalNetWorth(at: date), company: companyNetWorth(asOf: date),
                                        ownershipPercent: primaryCompany?.ownershipPercent ?? 100, converter: converter)
    }

    /// Nettovermögen jeweils per Monatsende (ohne Beteiligung).
    /// Frühestes Datum mit Daten (Buchung, Stand oder Anfangssaldo).
    var firstDataMonth: YearMonth? {
        var dates: [LocalDate] = transactions.map { $0.bookingDate }
        dates += snapshots.map { $0.date }
        dates += accounts.compactMap { $0.openingDate }
        guard let first = dates.min()?.yearMonth else { return nil }
        return settings.trackingStart.map { max($0, first) } ?? first
    }

    /// Frühester Monat, der angezeigt und ausgewertet wird.
    var trackingStartMonth: YearMonth? { settings.trackingStart }

    /// Monat auf den Startmonat begrenzen.
    func clampToStart(_ m: YearMonth) -> YearMonth { settings.trackingStart.map { max($0, m) } ?? m }

    func netWorthHistory(months: Int) -> [(month: YearMonth, value: Money)] {
        let current = today.yearMonth
        let first = firstDataMonth ?? current
        return (0..<months).reversed().filter { current.adding(-$0) >= first }.map { offset in
            let m = current.adding(-offset)
            let date = offset == 0 ? today : m.lastDay
            return (m, personalNetWorth(at: date).netWorth)
        }
    }

    func historicalMonthlySavings(months: Int) -> Money {
        let current = today.yearMonth
        let past = (1...max(months, 1)).map { current.adding(-$0) }
        let total = past.map { monthSummary($0).savingsAmount }.reduce(Money.zero(base), +)
        return Money(minorUnits: total.minorUnits / Int64(past.count), currency: base)
    }

    func incomeAnalysis(year: Int) -> IncomeAnalysis {
        let months = YearMonth.range(YearMonth(year, 1), min(YearMonth(year, 12), today.yearMonth))
        return IncomeNormalizer.analyze(months: months, transactions: transactions, plan: settings.incomePlan, converter: converter,
                                        extraordinaryCategoryIDs: Set(categories.filter(\.isExtraordinary).map(\.id)))
    }

    func liquidityForecast() -> LiquidityForecast {
        let liquidity = personalNetWorth(at: today).liquidity
        let month = today.yearMonth
        return ForecastEngine.liquidity(currentLiquidity: liquidity, today: today, currentMonth: monthSummary(month),
                                        budget: budgetReport(month), plan: settings.incomePlan, goals: settings.savingsGoals,
                                        thirteenthOutstanding: incomeAnalysis(year: today.year).expectedThirteenthOutstanding)
    }

    func scenarioForecasts() -> [ScenarioForecast] {
        let nw = personalNetWorth(at: today)
        let invested = Money.sum(nw.assets.filter { ["Wertschriftendepots", "Säule 3a", "Weitere Vorsorgewerte"].contains($0.label) }.map(\.amount), currency: base)
        let savings = historicalMonthlySavings(months: settings.forecast.historyMonths)
        return settings.forecast.scenarios.map {
            ForecastEngine.netWorth(start: nw.netWorth, invested: invested, monthlySavings: savings, from: today.yearMonth, scenario: $0)
        }
    }

    func holdings(accountID: UUID? = nil) -> [Holding] {
        let txs = investmentTransactions.filter { accountID == nil || $0.accountID == accountID }
        return PortfolioEngine.holdings(transactions: txs, securities: securities, quotes: quotes, asOf: today)
    }

    func latestPositions(accountID: UUID) -> PositionSnapshot? {
        positionSnapshots.filter { $0.accountID == accountID }
            .max { $0.date != $1.date ? $0.date < $1.date : ($0.editSequence ?? 0) < ($1.editSequence ?? 0) }
    }

    // MARK: - Speichern

    func save<T: StoredEntity>(_ entity: T, reason: String? = nil) {
        guard let repo else { return }
        do { try repo.save(entity, reason: reason); reload() } catch { errorMessage = error.localizedDescription }
    }

    func saveAll<T: StoredEntity>(_ entities: [T], reason: String? = nil) {
        guard let repo, !entities.isEmpty else { return }
        do { try repo.saveAll(entities, reason: reason); reload() } catch { errorMessage = error.localizedDescription }
    }

    func delete<T: StoredEntity>(_ entity: T, reason: String? = nil) {
        guard let repo else { return }
        do { try repo.delete(entity, reason: reason); reload() } catch { errorMessage = error.localizedDescription }
    }

    func saveSettings(_ s: AppSettings) { save(s, reason: "Einstellungen geändert") }

    func update(_ t: Transaction, reason: String?) {
        guard let repo else { return }
        let old = transactions.first { $0.id == t.id }
        let t = markTimingDecision(t)
        do {
            try repo.updateTransaction(t, reason: reason)
            // Korrektur von Art oder Kategorie: auch daraus lernt die App
            if let old, old.kind != t.kind || old.categoryID != t.categoryID, t.kind != .unclassified,
               t.kind != .personalAdvance, t.kind != .personalAdvanceRepaid {
                var all = rules
                if let rule = RuleLearner.learn(from: t, rules: &all) {
                    try repo.save(rule, reason: "Gelernt aus Korrektur", actor: "Lernfunktion")
                }
            }
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Hat der Benutzer Zeitraum oder Budgetmonat geändert, gilt das als seine Entscheidung (Vorrang vor der Regel).
    func markTimingDecision(_ t: Transaction) -> Transaction {
        guard let old = transactions.first(where: { $0.id == t.id }) else { return t }
        guard old.servicePeriod != t.servicePeriod || old.budgetMonthOverride != t.budgetMonthOverride else { return t }
        var c = t
        c.servicePeriodManual = true
        return c
    }

    func addManualTransaction(_ t: Transaction) {
        var t = t
        t.reviewStatus = .confirmed
        t.confidence = .high
        t.reasons = ["Manuell erfasst."]
        update(t, reason: "Manuell erfasst")
    }

    /// Legt bei Bedarf ein Bargeldkonto an und gibt es zurück.
    @discardableResult
    func ensureCashAccount() -> Account? {
        if let cash = accounts.first(where: { $0.type == .cash && $0.owner.isPerson && !$0.isArchived }) { return cash }
        let cash = Account(name: "Bargeld", owner: .person, type: .cash, currency: base, openingBalance: .zero(base), openingDate: today)
        save(cash, reason: "Bargeldkonto angelegt")
        return accounts.first { $0.id == cash.id }
    }

    /// Bargeld abheben oder einzahlen: zwei verknüpfte Buchungen, kein Konsum.
    func cashTransfer(bankID: UUID, cashID: UUID, amount: Money, date: LocalDate, withdrawal: Bool, note: String) {
        guard let repo, let bank = account(bankID), let cash = account(cashID) else { return }
        let value = amount.magnitude
        var bankTx = Transaction(accountID: bank.id, bookingDate: date, amount: Money(minorUnits: withdrawal ? -value.minorUnits : value.minorUnits, currency: bank.currency),
                                 counterparty: withdrawal ? "Bargeldbezug" : "Bargeldeinzahlung", purpose: note, kind: .internalTransfer,
                                 linkedAccountID: cash.id, reviewStatus: .confirmed, confidence: .high, reasons: ["Manuell erfasst."])
        var cashTx = Transaction(accountID: cash.id, bookingDate: date, amount: Money(minorUnits: withdrawal ? value.minorUnits : -value.minorUnits, currency: cash.currency),
                                 counterparty: withdrawal ? "Bargeldbezug" : "Bargeldeinzahlung", purpose: note, kind: .internalTransfer,
                                 linkedAccountID: bank.id, reviewStatus: .confirmed, confidence: .high, reasons: ["Manuell erfasst."])
        bankTx.linkedTransactionID = cashTx.id
        cashTx.linkedTransactionID = bankTx.id
        do { try repo.updateTransactions([bankTx, cashTx], reason: "Bargeld manuell erfasst"); reload(); infoMessage = "Bargeldbewegung erfasst." }
        catch { errorMessage = error.localizedDescription }
    }

    /// Sachwert (z. B. geschenkte Uhr) als Vermögenswert mit Schätzwert erfassen.
    func addValuable(name: String, value: Money, date: LocalDate, note: String) {
        guard let repo else { return }
        let account = Account(name: name, owner: .person, type: .otherAsset, currency: value.currency, notes: note)
        do {
            try repo.save(account, reason: "Sachwert erfasst")
            try repo.save(BalanceSnapshot(accountID: account.id, date: date, balance: value, source: .manual, note: "Geschätzter Wert. \(note)"),
                          reason: "Sachwert erfasst")
            reload()
            infoMessage = "„\(name)“ mit \(value.formatted()) als Vermögenswert erfasst."
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteTransaction(_ t: Transaction, reason: String?) {
        guard let repo else { return }
        do { try repo.deleteTransaction(t.id, reason: reason); reload() } catch { errorMessage = error.localizedDescription }
    }

    func auditTrail(for id: String) -> [AuditEntry] { (try? repo?.auditTrail(entityID: id)) ?? [] }
    func recentAudit() -> [AuditEntry] { (try? repo?.recentAudit()) ?? [] }

    func undo(_ entry: AuditEntry) {
        guard let repo else { return }
        do { try repo.undo(entry); reload(); infoMessage = "Änderung rückgängig gemacht." } catch { errorMessage = error.localizedDescription }
    }

    func originalData(_ id: UUID) -> (raw: [String: String], initial: Transaction?, importedAt: String)? {
        try? repo?.originalData(of: id)
    }

    func documentURL(_ doc: StoredDocument) -> URL? { repo?.url(of: doc) }

    /// Bestätigt eine Buchung aus dem Review-Center und lernt daraus.
    func confirm(_ t: Transaction, learn: Bool, alwaysUse: Bool, reason: String?, loanEventType: LoanEventType? = nil) {
        guard let repo else { return }
        var t = markTimingDecision(t)
        t.reviewStatus = .confirmed
        t.confidence = .high
        t.openQuestions = []
        t.reasons.append("Vom Benutzer bestätigt.")
        do {
            try repo.updateTransaction(t, reason: reason ?? "In der Durchsicht bestätigt")
            if learn {
                var all = rules
                if let rule = RuleLearner.learn(from: t, rules: &all, alwaysUse: alwaysUse) {
                    try repo.save(rule, reason: "Gelernt aus Bestätigung", actor: "Lernfunktion")
                }
            }
            if let loanID = t.loanID, let type = loanEventType,
               !loanEvents.contains(where: { $0.transactionID == t.id }) {
                try repo.save(LoanEvent(loanID: loanID, date: t.cashDate, type: type, amount: t.amount.magnitude, transactionID: t.id),
                              reason: "Aus Buchung erzeugt")
            }
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Import

    /// Liest und analysiert ein Dokument im Hintergrund (OCR kann einige Sekunden dauern).
    func analyze(_ url: URL, forceOCR: Bool = false) async throws -> DocumentAnalysis {
        let accounts = self.accounts
        let profiles = self.profiles
        return try await Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try DocumentAnalyzer.analyze(url, accounts: accounts, profiles: profiles, forceOCR: forceOCR)
        }.value
    }

    func plan(for analysis: DocumentAnalysis, accountID: UUID) -> ImportPlan? {
        guard let account = account(accountID) else { return nil }
        return ImportPlanner.plan(records: analysis.records, account: account, existing: allTransactions, context: classifierContext(),
                                  documentID: nil, batchID: UUID(), meta: analysis.statement?.meta,
                                  reconciliation: analysis.statement?.reconciliation, warnings: analysis.warnings,
                                  dateToleranceDays: settings.duplicateDateToleranceDays)
    }

    func storeDocument(_ analysis: DocumentAnalysis, kind: String) throws -> StoredDocument {
        guard let repo else { throw DatabaseError.notFound }
        let access = analysis.url.startAccessingSecurityScopedResource()
        defer { if access { analysis.url.stopAccessingSecurityScopedResource() } }
        return try repo.storeDocument(from: analysis.url, kind: kind, pageCount: analysis.pageCount, usedOCR: analysis.usedOCR).0
    }

    func isAlreadyImported(_ analysis: DocumentAnalysis) -> Bool {
        let access = analysis.url.startAccessingSecurityScopedResource()
        defer { if access { analysis.url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: analysis.url) else { return false }
        let hash = data.sha256Hex
        return documents.contains { $0.sha256 == hash }
    }

    /// Übernimmt die ausgewählten Buchungen atomar (inkl. Originaldaten, Saldo und Gegenbuchungen).
    func commitTransactions(_ analysis: DocumentAnalysis, plan: ImportPlan, profileName: String?) {
        guard let repo else { return }
        do {
            let doc = try storeDocument(analysis, kind: "Kontoauszug")
            let batch = UUID()
            let chosen = plan.candidates.filter(\.include).map { c -> (Transaction, [String: String]) in
                var t = c.transaction
                t.sourceDocumentID = doc.id
                t.importBatchID = batch
                return (t, c.record.raw)
            }
            var snapshot = plan.balanceSnapshot
            snapshot?.documentID = doc.id
            let summary = "\(chosen.count) Buchungen übernommen, \(plan.candidates.count - chosen.count) ausgelassen"
            try repo.commitImport(.init(document: doc, accountID: plan.accountID, batchID: batch, transactions: chosen,
                                        snapshot: snapshot, existingUpdates: plan.existingUpdates,
                                        extractedText: analysis.extractedText, summary: summary))
            if let name = profileName, !name.isEmpty, let layout = analysis.layout, let table = analysis.table,
               let profile = DocumentAnalyzer.profile(from: layout, name: name, accountID: plan.accountID, delimiter: table.delimiter) {
                try repo.save(profile, reason: "Importprofil gespeichert")
            }
            reload()
            infoMessage = summary + ". \(plan.needsReviewCount) davon in der Durchsicht."
        } catch { errorMessage = "Import abgebrochen, es wurde nichts übernommen: \(error.localizedDescription)" }
    }

    func commitPositions(_ analysis: DocumentAnalysis, accountID: UUID, date: LocalDate) {
        guard let repo, let account = account(accountID) else { return }
        do {
            let doc = try storeDocument(analysis, kind: "Positionsauszug")
            try repo.registerDocument(doc, extractedText: analysis.extractedText)
            var known = securities
            var positions: [PositionSnapshot.Position] = []
            var newQuotes: [PriceQuote] = []
            for p in analysis.positions {
                var security = known.first { s in (p.isin != nil && s.isin == p.isin) || s.name == p.name }
                if security == nil {
                    let s = Security(name: p.name, isin: p.isin, symbol: p.symbol, currency: p.currency,
                                     assetClass: AssetClassifier.classify(name: p.name, isin: p.isin, symbol: p.symbol, section: p.assetClassHint))
                    try repo.save(s, reason: "Aus Positionsimport angelegt")
                    known.append(s)
                    security = s
                }
                let value = p.marketValue ?? (p.price.map { $0 * p.quantity } ?? 0)
                positions.append(.init(securityID: security?.id, name: p.name, isin: p.isin, quantity: p.quantity, price: p.price,
                                       marketValue: Money(value, currency: p.marketValueCurrency), costBasis: p.costBasis.map { Money($0, currency: p.marketValueCurrency) }))
                if let price = p.price, let sid = security?.id {
                    newQuotes.append(PriceQuote(securityID: sid, date: date, price: price, currency: p.currency,
                                                source: "Positionsauszug \(analysis.fileName)", isDelayed: true))
                }
            }
            try repo.save(PositionSnapshot(accountID: accountID, date: date, positions: positions, documentID: doc.id), reason: "Positionsimport")
            try repo.saveAll(newQuotes, reason: "Kurse aus Positionsauszug")
            let total = positions.filter { $0.marketValue.currency == account.currency }.reduce(Money.zero(account.currency)) { $0 + $1.marketValue }
            try repo.save(BalanceSnapshot(accountID: accountID, date: date, balance: total, source: .positions, documentID: doc.id,
                                          note: "Summe der Positionen"), reason: "Positionsimport")
            reload()
            infoMessage = "\(positions.count) Positionen übernommen, Gesamtwert \(total.formatted())."
        } catch { errorMessage = error.localizedDescription }
    }

    func commitValuation(_ analysis: DocumentAnalysis, accountID: UUID, value: Money, date: LocalDate) {
        guard let repo else { return }
        do {
            let doc = try storeDocument(analysis, kind: "Vermögensauszug")
            try repo.registerDocument(doc, extractedText: analysis.extractedText)
            try repo.save(BalanceSnapshot(accountID: accountID, date: date, balance: value, source: .valuation, documentID: doc.id,
                                          note: "Aus \(analysis.fileName)"), reason: "Vermögensauszug")
            reload()
            infoMessage = "Stand \(value.formatted()) per \(date.swissFormatted) übernommen."
        } catch { errorMessage = error.localizedDescription }
    }

    func commitCompanyStatement(_ analysis: DocumentAnalysis?, statement: CompanyStatement) {
        guard let repo else { return }
        do {
            var st = statement
            if let analysis {
                let doc = try storeDocument(analysis, kind: "GmbH-Abschluss")
                try repo.registerDocument(doc, extractedText: analysis.extractedText)
                st.documentID = doc.id
            }
            try repo.save(st, reason: "GmbH-Abschluss erfasst")
            reload()
            infoMessage = "Abschluss per \(st.periodEnd.swissFormatted) gespeichert."
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func archive(_ analysis: DocumentAnalysis, kind: String = "Archiv") -> StoredDocument? {
        guard let repo else { return nil }
        do {
            let doc = try storeDocument(analysis, kind: kind)
            try repo.registerDocument(doc, extractedText: analysis.extractedText)
            reload()
            return doc
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    // MARK: - Erinnerungen

    private func addSuggestedReminders() {
        guard let repo else { return }
        let suggestions = ReminderEngine.suggestedReminders(transactions: transactions.filter { $0.reviewStatus.isFinal },
                                                            loans: loans, existing: reminders, leadDays: settings.reminderLeadDays)
        guard !suggestions.isEmpty else { return }
        try? repo.saveAll(suggestions, reason: "Automatisch vorgeschlagen", actor: "System")
        reminders = ((try? repo.all(Reminder.self)) ?? reminders).sorted { $0.dueDate < $1.dueDate }
    }

    var dueReminders: [Reminder] { reminders.filter { !$0.isDone && $0.dueDate <= today.adding(days: 14) } }

    // MARK: - Marktdaten (einzige Internetfunktion)

    var lastMarketRefreshText: String {
        guard let d = settings.lastMarketRefresh else { return "noch nie" }
        return d.swissDateTime
    }

    var marketRefreshDue: Bool {
        guard settings.marketDataEnabled else { return false }
        guard let last = settings.lastMarketRefresh else { return true }
        return Date().timeIntervalSince(last) > Double(max(settings.marketRefreshIntervalHours, 1)) * 3600
    }

    private func makeMarketClient() -> MarketDataClient {
        let repo = self.repo
        return MarketDataClient(log: { host, path, purpose, status in
            repo?.logExternalRequest(host: host, path: path, purpose: purpose, status: status)
        })
    }

    /// Währungen, für die ein Kurs gebraucht wird.
    var foreignCurrencies: [String] {
        var set = Set(accounts.map(\.currency))
        set.formUnion(securities.map(\.currency))
        set.formUnion(transactions.map(\.amount.currency))
        set.formUnion(quotes.map(\.currency))
        set.remove(base)
        return set.filter { $0.count == 3 }.sorted()
    }

    /// Aktualisiert Kurse aller Wertschriften mit Tickersymbol und die benötigten Wechselkurse.
    /// Gesendet werden ausschliesslich Tickersymbole und Währungscodes.
    func refreshMarketData(manual: Bool = false) async {
        guard settings.marketDataEnabled else {
            if manual { errorMessage = MarketError.disabled.localizedDescription }
            return
        }
        guard !isRefreshingMarket, let repo else { return }
        isRefreshingMarket = true
        defer { isRefreshingMarket = false }
        let client = makeMarketClient()
        var newQuotes: [PriceQuote] = []
        var newRates: [FXRate] = []
        var problems: [String] = []
        let provider = settings.quoteProvider
        let apiKey = KeychainStore.read("alphaVantageKey") ?? ""

        for security in securities {
            guard let symbol = security.symbol?.trimmingCharacters(in: .whitespaces), !symbol.isEmpty else { continue }
            do {
                let q = provider == .alphaVantage && !apiKey.isEmpty
                    ? try await client.alphaVantageQuote(symbol: symbol, apiKey: apiKey)
                    : try await client.yahooQuote(symbol: symbol)
                let currency = q.currency.isEmpty ? security.currency : q.currency
                newQuotes.append(PriceQuote(securityID: security.id, date: q.marketTime.map { LocalDate(date: $0) } ?? today,
                                            price: q.price, currency: currency, source: q.source, isDelayed: true))
            } catch {
                problems.append("\(security.name) (\(symbol)): \(error.localizedDescription)")
            }
        }
        var currencies = Set(foreignCurrencies)
        currencies.formUnion(newQuotes.map(\.currency))
        currencies.remove(base)
        for c in currencies.sorted() {
            do {
                let fx = try await client.fxRate(from: c, to: base)
                newRates.append(FXRate(currency: c, rate: fx.rate, date: LocalDate(iso: fx.date) ?? today, source: fx.source))
            } catch {
                problems.append("Wechselkurs \(c)/\(base): \(error.localizedDescription)")
            }
        }
        do {
            try repo.saveAll(newQuotes, reason: "Kurse aktualisiert", actor: "Kursaktualisierung")
            try repo.saveAll(newRates, reason: "Wechselkurse aktualisiert", actor: "Kursaktualisierung")
            var s = settings
            s.lastMarketRefresh = Date()
            try repo.save(s, reason: "Kursaktualisierung", actor: "Kursaktualisierung")
            reload()
            try updateLiveValuations()
            reload()
        } catch {
            problems.append(error.localizedDescription)
        }
        marketProblems = problems
        marketStatus = "\(newQuotes.count) Kurse und \(newRates.count) Wechselkurse aktualisiert" + (problems.isEmpty ? "." : " · \(problems.count) Hinweise")
        if manual && newQuotes.isEmpty && newRates.isEmpty && problems.isEmpty {
            infoMessage = "Nichts zu aktualisieren: Hinterlege bei deinen Wertschriften ein Tickersymbol (Investments › Ticker finden)."
        }
    }

    /// Wert eines Depots in Basiswährung mit aktuellsten Kursen (über den Depot-Rechenkern).
    func liveValuation(of account: Account) -> (value: Money, priced: Int, total: Int, date: LocalDate?)? {
        let summary = portfolio(account)
        guard summary.unconvertible.isEmpty, !summary.positions.isEmpty else { return nil }
        let base = summary.baseSnapshot?.date
        let securitiesOnly = summary.positions.filter { !$0.isCash }
        let priced = securitiesOnly.filter { p in p.priceDate.map { d in base.map { d > $0 } ?? true } ?? false }.count
        return (summary.total, priced, securitiesOnly.count, securitiesOnly.compactMap(\.priceDate).max())
    }

    /// Nach einer Kursaktualisierung den Tageswert aller Depots nachführen.
    private func updateLiveValuations() throws {
        for account in valuedAccounts { try updateDepotValue(account) }
    }

    /// Handelsplätze (Börse, Währung, Kurs) zu Name, ISIN oder Ticker – Yahoo und OpenFIGI.
    func searchListings(_ term: String) async -> [Listing] {
        guard settings.marketDataEnabled else { errorMessage = MarketError.disabled.localizedDescription; return [] }
        let repository = repo
        let client = MarketDataClient(log: { host, path, purpose, status in
            repository?.logExternalRequest(host: host, path: path, purpose: purpose, status: status)
        })
        do { return try await client.listings(for: term) }
        catch { errorMessage = error.localizedDescription; return [] }
    }

    func searchSymbols(_ term: String) async -> [SymbolMatch] {
        guard settings.marketDataEnabled else { errorMessage = MarketError.disabled.localizedDescription; return [] }
        do { return try await makeMarketClient().searchSymbol(term) }
        catch { errorMessage = error.localizedDescription; return [] }
    }

    func externalRequests() -> [ExternalRequestRecord] { (try? repo?.externalRequests()) ?? [] }

    // MARK: - Budget direkt bearbeiten

    /// Setzt das Monatsbudget einer Kategorie ab `month`. Frühere Monate behalten ihre Werte.
    func setBudget(categoryID: String, amount: Money, from month: YearMonth) {
        setBudgets([categoryID: amount], from: month, reason: "Budget \(categoryName(categoryID)) ab \(month.displayName): \(amount.formatted())")
    }

    /// Mehrere Monatsbudgets ab `month` in einem Schritt (versioniert: frühere Monate bleiben unverändert).
    func setBudgets(_ amounts: [String: Money], from month: YearMonth, reason: String) {
        let current = budgetAmounts(month)
        let changed = amounts.filter { current[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        editBudgets(changed.mapValues { Optional($0) }, scope: .from(month), reason: reason)
    }

    /// Aktive Monatsbudgets je Kategorie.
    func budgetAmounts(_ month: YearMonth) -> [String: Money] {
        Dictionary(BudgetEngine.activeLines(budgetLines, in: month).map { ($0.categoryID, $0.monthlyAmount) }, uniquingKeysWith: { a, _ in a })
    }

    /// Nicht verhandelbare Kategorien (Standard: Fixkosten; vom Benutzer änderbar) – werden nie automatisch gekürzt.
    var fixedCategoryIDs: Set<String> { lockedCategoryIDs }

    /// Budget ändern unter Beachtung des Ausgabenlimits: passt es nicht, wird ein Vorschlag zur Anpassung der anderen
    /// variablen Posten angezeigt (`budgetProposal`) statt still zu speichern.
    func requestBudget(categoryID: String, amount: Money, from month: YearMonth) {
        guard let cap = settings.spendingCap, settings.budgetAutoAdjust else {
            setBudget(categoryID: categoryID, amount: amount, from: month); return
        }
        let current = budgetAmounts(month)
        var floors: [String: Money] = [:], tiers: [String: Int] = [:]
        for (id, v) in current {
            floors[id] = BudgetFlexibility.floor(for: category(id), id: id, budget: v)
            tiers[id] = SwissLivingCosts.tier(for: category(id), id: id)
        }
        switch BudgetRebalancer.propose(current: current, fixed: fixedCategoryIDs, cap: cap, categoryID: categoryID, newAmount: amount,
                                        floors: floors, tiers: tiers) {
        case .fits:
            setBudget(categoryID: categoryID, amount: amount, from: month)
        case .adjust(let changes, let free):
            budgetProposal = BudgetCapProposal(categoryID: categoryID, amount: amount, month: month, isNew: current[categoryID] == nil,
                                            changes: changes, free: free, exceedsBy: nil)
        case .exceeds(let by):
            budgetProposal = BudgetCapProposal(categoryID: categoryID, amount: amount, month: month, isNew: current[categoryID] == nil,
                                            changes: [], free: .zero(base), exceedsBy: by)
        }
    }

    /// Vorschlag übernehmen (mit Anpassung der anderen Posten) oder nur den einen Posten setzen.
    func applyBudgetProposal(_ p: BudgetCapProposal, adjustOthers: Bool) {
        var amounts = [p.categoryID: p.amount]
        if adjustOthers { for c in p.changes { amounts[c.categoryID] = c.to } }
        let detail = adjustOthers && !p.changes.isEmpty
            ? " – angepasst: " + p.changes.map { "\(categoryName($0.categoryID)) \($0.delta.formatted(signed: true, fractionDigits: 0))" }.joined(separator: ", ")
            : ""
        setBudgets(amounts, from: p.month, reason: "Budget \(categoryName(p.categoryID)) ab \(p.month.displayName): \(p.amount.formatted())\(detail)")
        budgetProposal = nil
    }

    /// Ausgabenlimit setzen (nil = kein Limit).
    func setSpendingCap(_ cap: Money?) {
        var s = settings
        s.spendingCap = cap.flatMap { $0.isPositive ? $0 : nil }
        saveSettings(s)
    }

    /// Noch nicht verplantes Geld anteilig auf die variablen Posten verteilen.
    func fillUpBudget(_ month: YearMonth) {
        guard let cap = settings.spendingCap else { return }
        let changes = BudgetRebalancer.fillUp(current: budgetAmounts(month), fixed: fixedCategoryIDs, cap: cap)
        guard !changes.isEmpty else { return }
        setBudgets(Dictionary(uniqueKeysWithValues: changes.map { ($0.categoryID, $0.to) }), from: month,
                   reason: "Freies Budget ab \(month.displayName) auf Alltag verteilt")
    }

    /// Entfernt eine Kategorie ab `month` aus dem Budget.
    func removeBudget(categoryID: String, from month: YearMonth) {
        editBudget(categoryID: categoryID, amount: nil, scope: .from(month), reason: "\(categoryName(categoryID)) ab \(month.displayName) aus dem Budget entfernt")
    }

    /// Durchschnittliche Ist-Ausgaben der letzten drei Monate (Vorschlag für das Budget).
    func averageSpending(categoryID: String, before month: YearMonth) -> Money {
        let months = (1...3).map { month.adding(-$0) }
        let total = months.map { monthSummary($0).expensesByCategory[categoryID] ?? .zero(base) }.reduce(Money.zero(base), +)
        return Money(minorUnits: total.minorUnits / 3, currency: base)
    }

    // MARK: - Backup & Export

    func backup(to folder: URL) {
        guard let repo else { return }
        do {
            let result = try BackupService.createBackup(repository: repo, into: folder)
            infoMessage = "Backup erstellt und geprüft: \(result.lastPathComponent)"
        } catch { errorMessage = "Backup fehlgeschlagen: \(error.localizedDescription)" }
    }

    func restore(from folder: URL) {
        guard let repo else { return }
        let root = repo.rootDirectory
        do {
            try BackupService.verify(folder)
            repo.db.close()
            self.repo = nil
            let safety = try BackupService.restore(backupFolder: folder, rootDirectory: root)
            open()
            infoMessage = "Backup wiederhergestellt. Die vorherigen Daten liegen unter \(safety.lastPathComponent)."
        } catch {
            open()
            errorMessage = "Wiederherstellung fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func exportFullJSON(to url: URL) {
        guard let repo else { return }
        do { try ExportService.fullJSONExport(repository: repo, to: url); infoMessage = "Vollständiger Export gespeichert." }
        catch { errorMessage = error.localizedDescription }
    }

    func exportTransactions(_ txs: [Transaction], to url: URL, asXLSX: Bool) {
        let rows = ExportService.transactionRows(txs, accounts: accounts, categories: categories)
        do {
            if asXLSX {
                try ExportService.xlsx(sheetName: "Transaktionen", header: ExportService.transactionHeader, rows: rows, to: url)
            } else {
                try ExportService.csv(header: ExportService.transactionHeader, rows: rows).write(to: url, options: .atomic)
            }
            infoMessage = "\(txs.count) Buchungen exportiert."
        } catch { errorMessage = error.localizedDescription }
    }

    func exportTable(name: String, header: [String], rows: [[String]], to url: URL, asXLSX: Bool) {
        do {
            if asXLSX { try ExportService.xlsx(sheetName: name, header: header, rows: rows, to: url) }
            else { try ExportService.csv(header: header, rows: rows).write(to: url, options: .atomic) }
            infoMessage = "Export gespeichert."
        } catch { errorMessage = error.localizedDescription }
    }
}

extension Data {
    var sha256Hex: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

/// Vorschlag bei Budgetänderung unter einem Ausgabenlimit.
struct BudgetCapProposal: Identifiable {
    let id = UUID()
    let categoryID: String
    let amount: Money
    let month: YearMonth
    let isNew: Bool
    let changes: [BudgetRebalancer.Change]
    let free: Money
    /// Gesetzt, wenn das Limit selbst mit null für alle anderen variablen Posten nicht reicht.
    let exceedsBy: Money?
}

enum DockPanel: Equatable {
    /// Einschätzung des Monats und Beispiele.
    case brief
    /// Antwort auf die letzte Frage (aus dem gemeinsamen Gespräch).
    case answer
}
