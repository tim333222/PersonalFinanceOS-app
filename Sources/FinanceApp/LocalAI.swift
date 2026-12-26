import Foundation
import FinanceCore
import FinanceLLM
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Lokale KI über Apple Intelligence (Foundation Models, macOS 26).
///
/// Das Sprachmodell läuft vollständig auf dem Mac – keine Internetverbindung, keine Übertragung.
/// Damit keine Beträge erfunden werden, rechnet die KI nicht selbst: Sie ruft Werkzeuge auf, die
/// die getesteten Berechnungen der App verwenden (Monatsübersicht, Kategorien, Händler, Vermögen,
/// Portfolio, Budget), und formuliert daraus die Antwort.
enum AIAvailability: Equatable {
    case available
    case unavailable(String)
    case unsupported(String)

    var isAvailable: Bool { self == .available }
    var message: String {
        switch self {
        case .available: return "Bereit – läuft lokal auf deinem Mac."
        case .unavailable(let m), .unsupported(let m): return m
        }
    }
}

struct ChatMessage: Identifiable, Hashable {
    let id = UUID()
    let fromUser: Bool
    let text: String
}

/// Unveränderlicher Datenstand für die KI-Werkzeuge (wird beim Fragen erstellt).
struct AIDataSnapshot: Sendable {
    let today: LocalDate
    let base: String
    let accounts: [Account]
    let categories: [FinanceCategory]
    let transactions: [Transaction]
    let budgetLines: [BudgetLine]
    let plan: IncomePlan
    let goals: SavingsGoals
    let converter: CurrencyConverter
    let netWorthText: String
    let portfolioText: String
    /// Budget-Töpfe des laufenden und des Vormonats (Übertrag, Zuteilung, verfügbar, Rest).
    let envelopeText: [YearMonth: String]
    /// Sonderbudgets (kommen zum Budget dazu, laufen aus) und Einnahmen für einzelne Monate.
    var specials: [BudgetSpecial] = []
    var incomePeriods: [IncomePeriod] = []

    func incomeFor(_ ym: YearMonth) -> Money {
        incomePeriods.last { $0.from <= ym && ym <= $0.to }?.monthlyAmount ?? plan.budgetableMonthlyIncome
    }
    func report(_ ym: YearMonth, _ s: MonthSummary) -> BudgetReport {
        BudgetEngine.report(month: ym, lines: budgetLines, categories: categories, summary: s, plan: plan, goals: goals,
                            incomeOverride: incomePeriods.last { $0.from <= ym && ym <= $0.to }?.monthlyAmount,
                            specials: BudgetSpecial.shares(specials, in: ym))
    }

    var context: CashflowContext { CashflowContext(accounts: accounts, categories: categories, converter: converter) }
    func name(_ id: String?) -> String { categories.first { $0.id == id }?.name ?? (id ?? "ohne Kategorie") }
    func chf(_ m: Money) -> String { m.formatted() }

    func monthText(_ year: Int, _ month: Int) -> String {
        guard (1...12).contains(month), (2000...2100).contains(year) else { return "Ungültiger Monat." }
        let ym = YearMonth(year, month)
        let s = CashflowAnalyzer.summary(for: ym, transactions: transactions, context: context)
        let r = report(ym, s)
        var out = ["Monat \(ym.displayName):",
                   "Einnahmen \(chf(s.incomeEconomic)) (davon ausserordentlich \(chf(s.extraordinaryIncomeEconomic)))",
                   "Ausgaben \(chf(s.expensesEconomic)) (Fix \(chf(s.fixedExpensesEconomic)), variabel \(chf(s.variableExpensesEconomic)))",
                   "Gespart \(chf(s.savingsAmount)), Sparquote \(s.savingsRate.map { $0.percentString() } ?? "–"), Säule 3a \(chf(s.pillar3aContributions))",
                   "Budget \(chf(r.totalBudget)), verbraucht \(chf(r.totalActual)), übrig \(chf(r.totalRemaining))"]
        let top = s.expensesByCategory.sorted { $0.value > $1.value }.prefix(6)
        if !top.isEmpty { out.append("Grösste Ausgaben: " + top.map { "\(name($0.key)) \(chf($0.value))" }.joined(separator: "; ")) }
        if !r.overspentLines.isEmpty {
            out.append("Über Budget: " + r.overspentLines.map { "\($0.categoryName) \(chf($0.actual)) statt \(chf($0.budget))" }.joined(separator: "; "))
        }
        if s.pendingReviewCount > 0 { out.append("\(s.pendingReviewCount) Buchungen noch ungeprüft (nicht eingerechnet).") }
        return out.joined(separator: "\n")
    }

    /// Vollständige Aufschlüsselung des Budgets: jede Kategorie, Einkommensplan, Sparziele, Puffer.
    func budgetText(_ year: Int, _ month: Int) -> String {
        guard (1...12).contains(month), (2000...2100).contains(year) else { return "Ungültiger Monat." }
        let ym = YearMonth(year, month)
        let s = CashflowAnalyzer.summary(for: ym, transactions: transactions, context: context)
        let r = report(ym, s)
        let income = incomeFor(ym)
        var out = ["Budget \(ym.displayName) – so ist das Einkommen verplant:"]
        if let p = incomePeriods.last(where: { $0.from <= ym && ym <= $0.to }) {
            out.append("Einkommen in diesem Monat: \(chf(p.monthlyAmount)) (festgelegt für \(p.from.displayName) – \(p.to.displayName); normal \(chf(plan.budgetableMonthlyIncome)))")
        } else {
            out.append("Einkommen gemäss Plan: \(chf(plan.budgetableMonthlyIncome)) (" + plan.lines.map { "\($0.name) \(chf($0.monthlyAmount))" }.joined(separator: ", ") + ")")
        }
        let running = specials.filter { $0.covers(ym) }
        if !running.isEmpty {
            out.append("Sonderbudgets (im Budget der Kategorie enthalten, laufen am Ende aus): " + running.map {
                "\($0.name) \(chf($0.total)) \($0.from.displayName) – \($0.to.displayName), diesen Monat \(chf($0.share(in: ym))) in \(name($0.categoryID))"
            }.joined(separator: "; "))
        }
        func category(_ id: String) -> FinanceCategory? { categories.first { $0.id == id } }
        func isSavings(_ l: BudgetStatus) -> Bool { category(l.categoryID)?.isSavings ?? false }
        func isFixed(_ l: BudgetStatus) -> Bool { category(l.categoryID)?.nature == .fixed }
        func section(_ title: String, _ fixed: Bool) {
            let lines: [BudgetStatus] = r.lines.filter { line in isFixed(line) == fixed && !isSavings(line) }
            guard !lines.isEmpty else { return }
            let total = Money.sum(lines.map { $0.budget })
            out.append("\(title) (total \(chf(total))):")
            for l in lines.sorted(by: { $0.budget > $1.budget }) {
                let rest = l.isOver ? "überschritten um \(chf(l.remaining.magnitude))" : "übrig \(chf(l.remaining))"
                out.append("- \(l.categoryName): Budget \(chf(l.budget)), verbraucht \(chf(l.actual)), \(rest)")
            }
        }
        section("Fixkosten", true)
        section("Variable Ausgaben", false)
        for l in r.lines where isSavings(l) { out.append("Sparen über Budget: \(l.categoryName) \(chf(l.budget))") }
        out.append("Sparziele: freies Sparen \(chf(goals.freeSavingMonthly)), Säule 3a \(chf(goals.pillar3aMonthly)), Puffer \(chf(goals.bufferMonthly))")
        out.append("Total Budget \(chf(r.totalBudget)); Einkommen minus Budget = \(chf(income - r.totalBudget)) für Sparen und Puffer")
        out.append("Bisher erfasst im Monat: Einnahmen \(chf(s.incomeEconomic)), Ausgaben \(chf(s.expensesEconomic))" + (s.pendingReviewCount > 0 ? ", \(s.pendingReviewCount) Buchungen ungeprüft" : ""))
        if let env = envelopeText[ym] { out.append(env) }
        if r.unbudgeted.count > 0 {
            out.append("Ausgaben ohne Budgetposition: " + r.unbudgeted.map { "\($0.categoryName) \(chf($0.actual))" }.joined(separator: "; "))
        }
        return out.joined(separator: "\n")
    }

    func categoryText(_ query: String, months: Int) -> String {
        let q = TextNormalizer.normalize(query)
        guard let cat = categories.first(where: { $0.id == query.lowercased() })
                ?? categories.first(where: { TextNormalizer.normalize($0.name).contains(q) || q.contains(TextNormalizer.normalize($0.id)) }) else {
            return "Keine Kategorie zu „\(query)“. Vorhanden: " + categories.filter { !$0.isArchived }.map(\.name).joined(separator: ", ")
        }
        let n = min(max(months, 1), 24)
        let list = (0..<n).reversed().map { today.yearMonth.adding(-$0) }
        var total = Money.zero(base)
        var rows: [String] = []
        for m in list {
            let v = CashflowAnalyzer.summary(for: m, transactions: transactions, context: context).expensesByCategory[cat.id] ?? .zero(base)
            total += v
            rows.append("\(m.shortName): \(chf(v))")
        }
        let budget = BudgetEngine.activeLines(budgetLines, in: today.yearMonth).first { $0.categoryID == cat.id }?.monthlyAmount
        return "Kategorie \(cat.name), letzte \(n) Monate: " + rows.joined(separator: "; ")
            + "\nTotal \(chf(total)), Durchschnitt \(chf(Money(minorUnits: total.minorUnits / Int64(n), currency: base))) pro Monat"
            + (budget.map { ", Budget \(chf($0)) pro Monat" } ?? "")
    }

    func merchantText(_ query: String, months: Int) -> String {
        let q = TextNormalizer.normalize(query)
        guard q.count >= 2 else { return "Suchbegriff zu kurz." }
        let from = today.adding(months: -min(max(months, 1), 36))
        let hits = transactions.filter { t in
            t.bookingDate >= from && t.amount.isNegative && t.kind.flowClass == .consumption
                && TextNormalizer.normalize(t.counterparty + " " + t.purpose).contains(q)
        }.sorted { $0.bookingDate > $1.bookingDate }
        guard !hits.isEmpty else { return "Keine Ausgaben zu „\(query)“ seit \(from.swissFormatted)." }
        var acc = MoneyAccumulator(converter: converter)
        for t in hits { acc.add(t.amount.magnitude) }
        let last = hits.prefix(5).map { "\($0.bookingDate.swissFormatted) \(chf($0.amount.magnitude)) \(name($0.categoryID))" }
        return "„\(query)“ seit \(from.swissFormatted): \(hits.count) Zahlungen, total \(chf(acc.total)), Durchschnitt \(chf(Money(minorUnits: acc.total.minorUnits / Int64(hits.count), currency: base)))\nLetzte: " + last.joined(separator: "; ")
    }
}

@MainActor
extension AppModel {
    func aiSnapshot() -> AIDataSnapshot {
        let nw = personalNetWorth(at: today)
        var netText = ["Nettovermögen privat \(nw.netWorth.formatted()), Liquidität \(nw.liquidity.formatted())"]
        netText += nw.assets.map { "\($0.label): \($0.amount.formatted())" }
        netText += nw.liabilities.map { "Schuld \($0.label): \($0.amount.formatted())" }
        if let p = nw.participationValue { netText.append("Beteiligung GmbH separat: \(p.formatted())") }
        var portfolio: [String] = []
        for a in portfolioAccounts {
            let s = self.portfolio(a)
            portfolio.append("\(a.name): Wert \(s.total.formatted()), investiert \(s.invested.formatted()), Gewinn/Verlust \(s.unrealizedGain.formatted(signed: true))")
            for p in s.positions.prefix(12) where !p.isCash {
                portfolio.append("  \(p.name): \(p.quantity.quantityString) Stk., Wert \(p.marketValue.formatted())"
                                 + (p.unrealizedPercent.map { ", \($0.percentString())" } ?? ""))
            }
        }
        var envelopes: [YearMonth: String] = [:]
        for m in [today.yearMonth, today.yearMonth.previous] {
            let env = envelope(m)
            var lines = ["Budget-Töpfe \(m.displayName) (Überzogenes zieht in den Folgemonat mit):"]
            for l in env.lines {
                var parts = ["Budget \(l.budget.formatted())"]
                if l.special.isPositive { parts.append("Sonderbudget \(l.special.formatted())") }
                if !l.carryIn.isZero { parts.append("Übertrag \(l.carryIn.formatted(signed: true))") }
                if !l.allocated.isZero { parts.append("Zuteilung \(l.allocated.formatted(signed: true))") }
                parts.append("verfügbar \(l.available.formatted()), ausgegeben \(l.spent.formatted()), Rest \(l.rest.formatted())")
                lines.append("- \(categoryName(l.categoryID)): " + parts.joined(separator: ", ") + (l.accumulates ? " (wird angespart)" : ""))
            }
            envelopes[m] = lines.joined(separator: "\n")
        }
        return AIDataSnapshot(today: today, base: base, accounts: accounts, categories: categories, transactions: transactions,
                              budgetLines: budgetLines, plan: settings.incomePlan, goals: settings.savingsGoals, converter: converter,
                              netWorthText: netText.joined(separator: "\n"),
                              portfolioText: portfolio.isEmpty ? "Keine Depots erfasst." : portfolio.joined(separator: "\n"),
                              envelopeText: envelopes, specials: settings.budgetSpecials, incomePeriods: settings.incomePeriods)
    }
}

// MARK: - Apple Foundation Models

@MainActor
@Observable
final class LocalAI {
    static let shared = LocalAI()
    private var session: AnyObject?

    // MARK: Qwen (aus der Mitschrift-App) zuerst, Apple Intelligence als Rückfall

    /// Vom Benutzer ein- oder ausgeschaltet (Einstellungen › KI).
    var qwenEnabled = true
    /// Vom Benutzer gewählter Modellordner (sonst automatische Suche).
    var qwenOverride: String?
    /// Zuletzt ermittelter Zustand (Suche läuft beim Start und nach Änderungen).
    private(set) var qwenState: QwenEngine.State = .notFound
    /// Verlauf für Qwen-Gespräche im Assistenten (Frage, Antwort).
    private var qwenHistory: [(String, String)] = []

    var qwenUsable: Bool {
        guard qwenEnabled else { return false }
        switch qwenState {
        case .found, .ready, .loading: return true
        default: return false
        }
    }

    var qwenFolder: URL? {
        switch qwenState {
        case .found(let u), .ready(let u), .loading(let u): return u
        default: return nil
        }
    }

    private var configured = false

    /// Einstellungen übernehmen; sucht das Modell neu, wenn sich etwas geändert hat.
    func configure(enabled: Bool, override: String?) {
        guard !configured || enabled != qwenEnabled || override != qwenOverride else { return }
        configured = true
        if !enabled && qwenEnabled { Task { await QwenEngine.shared.unload() } }
        qwenEnabled = enabled
        qwenOverride = override
        Task { await refreshQwen() }
    }

    /// Modell suchen (schnell, ohne zu laden).
    func refreshQwen() async {
        qwenState = await QwenEngine.shared.state(override: qwenOverride)
    }

    /// Modell in den Speicher laden (dauert beim ersten Mal einige Sekunden).
    func warmUpQwen() async -> String? {
        guard qwenEnabled else { return nil }
        let error = await QwenEngine.shared.prepare(override: qwenOverride)
        await refreshQwen()
        return error
    }

    /// Text erzeugen: Qwen, falls vorhanden – sonst Apple Intelligence. nil, wenn keine KI verfügbar ist.
    func complete(system: String, prompt: String, maxTokens: Int = 700, interactive: Bool = true) async -> String? {
        if qwenUsable, let answer = await QwenEngine.shared.respond(system: system, prompt: prompt, maxTokens: maxTokens, override: qwenOverride, interactive: interactive),
           !answer.isEmpty {
            await refreshQwen()
            return answer
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            return try? await LanguageModelSession(instructions: system).respond(to: prompt).content
        }
        #endif
        return nil
    }

    /// Welche KI gerade antwortet.
    var backendName: String { qwenUsable ? "Qwen3-8B (lokal, aus der Mitschrift-App)" : "Apple Intelligence" }

    var availability: AIAvailability {
        if qwenUsable { return .available }
        return appleAvailability
    }

    var appleAvailability: AIAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .unavailable("Dieser Mac unterstützt Apple Intelligence nicht.")
                case .appleIntelligenceNotEnabled:
                    return .unavailable("Apple Intelligence ist ausgeschaltet. Einschalten unter Systemeinstellungen › Apple Intelligence & Siri.")
                case .modelNotReady: return .unavailable("Das lokale Sprachmodell wird noch vorbereitet (Download durch macOS). Bitte später erneut versuchen.")
                @unknown default: return .unavailable("Das lokale Sprachmodell ist im Moment nicht verfügbar.")
                }
            }
        }
        return .unsupported("Die lokale KI benötigt macOS 26 (Tahoe) mit Apple Intelligence.")
        #else
        return .unsupported("Diese Version wurde ohne lokale KI gebaut.")
        #endif
    }

    static let instructions = """
    Du bist der persönliche Finanzassistent der App „Finance OS“ des Benutzers in der Schweiz.
    Antworte auf Deutsch (Schweizer Schreibweise, „ss“ statt „ß“), freundlich, konkret und vollständig: nenne die relevanten Zahlen einzeln,
    gliedere mit kurzen Aufzählungen und schliesse mit einer kurzen Einordnung oder einem Hinweis (höchstens 15 Zeilen).
    Für Fragen zum Budget („was fliesst wohin“, Kategorien, wie viel übrig) IMMER das Werkzeug budget_details verwenden und alle Kategorien mit Beträgen nennen.
    Für Fragen zu einem Monat die Werkzeuge monatsuebersicht und budget_details kombinieren. Wenn im laufenden Monat noch keine Buchungen da sind, sag das und erkläre trotzdem den Plan.
    Verwende für alle Zahlen ausschliesslich die Werkzeuge; erfinde nie Beträge. Beträge in CHF mit Apostroph (z. B. CHF 1'250).
    Wenn Daten fehlen, sag das ehrlich und schlage vor, die passenden Belege zu importieren.
    Gib keine Anlageempfehlungen für einzelne Wertschriften; allgemeine Spar- und Budgettipps sind willkommen.
    """

    func resetConversation() { session = nil; qwenHistory = [] }

    /// Frage im laufenden Gespräch beantworten.
    func ask(_ question: String, data: AIDataSnapshot) async throws -> String {
        if qwenUsable {
            let ym = data.today.yearMonth
            let facts = [data.monthText(ym.year, ym.month), data.budgetText(ym.year, ym.month),
                         data.monthText(ym.previous.year, ym.previous.month), data.budgetText(ym.previous.year, ym.previous.month),
                         data.envelopeText[ym] ?? "", "Vermögen:\n" + data.netWorthText, "Depots:\n" + data.portfolioText]
                .filter { !$0.isEmpty }.joined(separator: "\n\n")
            let history = qwenHistory.suffix(4).map { "Frage: \($0.0)\nAntwort: \($0.1)" }.joined(separator: "\n\n")
            let prompt = """
            Heute ist \(data.today.swissFormatted). Berechnete Zahlen der App (verwende nur diese):
            \(facts)
            \(history.isEmpty ? "" : "\nBisheriges Gespräch:\n" + history)

            Frage: \(question)
            """
            if let answer = await QwenEngine.shared.respond(system: Self.instructions, prompt: prompt, maxTokens: 900, override: qwenOverride, interactive: true) {
                qwenHistory.append((question, answer))
                return answer
            }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let s: LanguageModelSession
            if let existing = session as? LanguageModelSession {
                s = existing
            } else {
                s = makeSession(data)
                session = s
            }
            do {
                return try await s.respond(to: "Heute ist \(data.today.swissFormatted). \(question)").content
            } catch let error as LanguageModelSession.GenerationError {
                guard case .exceededContextWindowSize = error else { throw error }
                // Gespräch zu lang: neu beginnen und einmal wiederholen
                let fresh = makeSession(data)
                session = fresh
                return try await fresh.respond(to: "Heute ist \(data.today.swissFormatted). \(question)").content
            }
        }
        #endif
        throw NSError(domain: "LocalAI", code: 1, userInfo: [NSLocalizedDescriptionKey: qwenUsable ? "Qwen hat nicht geantwortet, und Apple Intelligence ist nicht verfügbar: \(appleAvailability.message)" : appleAvailability.message])
    }

    /// Kurze Monatsanalyse für das Dashboard (eigene Sitzung, Fakten werden mitgegeben).
    func monthInsight(data: AIDataSnapshot) async throws -> String {
        if qwenUsable {
            let facts = data.monthText(data.today.year, data.today.month) + "\n" + data.budgetText(data.today.year, data.today.month)
                + "\n" + data.monthText(data.today.yearMonth.previous.year, data.today.yearMonth.previous.month)
            if let r = await QwenEngine.shared.respond(system: Self.instructions, prompt: """
                Hier sind die berechneten Zahlen (verwende nur diese):
                \(facts)
                Nenne drei wichtigste Beobachtungen zum laufenden Monat im Vergleich zum Vormonat und einen konkreten Spartipp. Je ein kurzer Satz, als Aufzählung.
                """, maxTokens: 500, override: qwenOverride) { return r }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let s = LanguageModelSession(instructions: Self.instructions)
            let facts = data.monthText(data.today.year, data.today.month) + "\n" + data.budgetText(data.today.year, data.today.month)
                + "\n" + data.monthText(data.today.yearMonth.previous.year, data.today.yearMonth.previous.month)
            let prompt = """
            Hier sind die berechneten Zahlen (verwende nur diese):
            \(facts)
            Nenne drei wichtigste Beobachtungen zum laufenden Monat im Vergleich zum Vormonat und einen konkreten Spartipp. Je ein kurzer Satz, als Aufzählung.
            """
            return try await s.respond(to: prompt).content
        }
        #endif
        throw NSError(domain: "LocalAI", code: 1, userInfo: [NSLocalizedDescriptionKey: qwenUsable ? "Qwen hat nicht geantwortet, und Apple Intelligence ist nicht verfügbar: \(appleAvailability.message)" : appleAvailability.message])
    }

    /// Budget-Einschätzung für einen Monat: was gut läuft, wo es knapp wird, ein bis zwei konkrete Schritte.
    func budgetAdvice(data: AIDataSnapshot, year: Int, month: Int) async throws -> String {
        if qwenUsable {
            let facts = data.budgetText(year, month) + "\n" + data.monthText(year, month)
            if let r = await QwenEngine.shared.respond(system: Self.instructions, prompt: """
                Hier sind die berechneten Budgetzahlen (verwende nur diese):
                \(facts)
                Schätze das Budget ein: 1) was gut läuft, 2) welche Kategorien knapp oder überzogen sind (mit Betrag),
                3) ein bis zwei konkrete Schritte für den Rest des Monats. Höchstens 6 kurze Aufzählungspunkte.
                """, maxTokens: 500, override: qwenOverride) { return r }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let s = LanguageModelSession(instructions: Self.instructions)
            let facts = data.budgetText(year, month) + "\n" + data.monthText(year, month)
            let prompt = """
            Hier sind die berechneten Budgetzahlen (verwende nur diese):
            \(facts)
            Schätze das Budget ein: 1) was gut läuft, 2) welche Kategorien knapp oder überzogen sind (mit Betrag),
            3) ein bis zwei konkrete Schritte für den Rest des Monats (z. B. Betrag aus einer Kategorie mit Rest umschichten).
            Höchstens 6 kurze Aufzählungspunkte.
            """
            return try await s.respond(to: prompt).content
        }
        #endif
        throw NSError(domain: "LocalAI", code: 1, userInfo: [NSLocalizedDescriptionKey: qwenUsable ? "Qwen hat nicht geantwortet, und Apple Intelligence ist nicht verfügbar: \(appleAvailability.message)" : appleAvailability.message])
    }

    /// Anlageklasse einer Wertschrift mit unklarem Namen.
    func classifySecurity(name: String, isin: String?) async -> AssetClass? {
        let map: [(String, AssetClass)] = [("aktie", .equity), ("etf", .etf), ("fonds", .fund), ("obligation", .bond),
                                           ("krypto", .crypto), ("rohstoff", .commodity), ("immobilien", .realEstate)]
        if qwenUsable, let answer = await QwenEngine.shared.respond(
            system: "Du bestimmst die Anlageklasse von Wertschriften. Antworte nur mit einem Wort: aktie, etf, fonds, obligation, krypto, rohstoff, immobilien oder unbekannt.",
            prompt: "Wertschrift: \(name)\(isin.map { " (ISIN \($0))" } ?? "")", maxTokens: 10, override: qwenOverride)?.lowercased() {
            return map.first { answer.contains($0.0) }?.1
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            let s = LanguageModelSession(instructions: "Du bestimmst die Anlageklasse von Wertschriften. Antworte nur mit einem Wort: aktie, etf, fonds, obligation, krypto, rohstoff, immobilien oder unbekannt.")
            guard let answer = try? await s.respond(to: "Wertschrift: \(name)\(isin.map { " (ISIN \($0))" } ?? "")").content.lowercased() else { return nil }
            let map: [(String, AssetClass)] = [("aktie", .equity), ("etf", .etf), ("fonds", .fund), ("obligation", .bond),
                                               ("krypto", .crypto), ("rohstoff", .commodity), ("immobilien", .realEstate)]
            return map.first { answer.contains($0.0) }?.1
        }
        #endif
        return nil
    }

    /// Kategorie für eine unklare Buchung vorschlagen (nur IDs aus der erlaubten Liste werden akzeptiert).
    func suggestCategory(text: String, amount: Money, categories: [FinanceCategory]) async -> String? {
        if qwenUsable {
            let allowed = categories.filter { !$0.isArchived && !$0.isSavings && $0.isIncome == amount.isPositive }
            let list = allowed.map { "\($0.id) = \($0.name)" }.joined(separator: "\n")
            if let answer = await QwenEngine.shared.respond(
                system: "Du ordnest Zahlungen einer Schweizer Privatperson Kategorien zu. Antworte nur mit genau einer Kategorie-ID aus der Liste, ohne weiteren Text.",
                prompt: "Zahlung: „\(text)“, Betrag \(amount.formatted()).\nKategorien:\n\(list)\nKategorie-ID:", maxTokens: 16, override: qwenOverride)?.lowercased() {
                return allowed.map(\.id).sorted { $0.count > $1.count }.first { answer.contains($0) }
            }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            let allowed = categories.filter { !$0.isArchived && !$0.isSavings && $0.isIncome == amount.isPositive }
            let list = allowed.map { "\($0.id) = \($0.name)" }.joined(separator: "\n")
            let s = LanguageModelSession(instructions: "Du ordnest Zahlungen einer Schweizer Privatperson Kategorien zu. Antworte nur mit genau einer Kategorie-ID aus der Liste, ohne weiteren Text.")
            let prompt = "Zahlung: „\(text)“, Betrag \(amount.formatted()).\nKategorien:\n\(list)\nKategorie-ID:"
            guard let answer = try? await s.respond(to: prompt).content.lowercased() else { return nil }
            return allowed.map(\.id).sorted { $0.count > $1.count }.first { answer.contains($0) }
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private func makeSession(_ data: AIDataSnapshot) -> LanguageModelSession {
        LanguageModelSession(tools: [MonthTool(data: data), BudgetTool(data: data), CategoryTool(data: data), MerchantTool(data: data),
                                     WealthTool(data: data), PortfolioTool(data: data)],
                             instructions: Self.instructions)
    }
    #endif
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
struct MonthTool: Tool {
    let data: AIDataSnapshot
    let name = "monatsuebersicht"
    let description = "Einnahmen, Ausgaben, Sparquote, grösste Ausgabenkategorien und Budgetüberschreitungen eines Monats."
    @Generable
    struct Arguments {
        @Guide(description: "Jahr, z. B. 2026")
        var jahr: Int
        @Guide(description: "Monat als Zahl von 1 bis 12")
        var monat: Int
    }
    func call(arguments: Arguments) async throws -> String { data.monthText(arguments.jahr, arguments.monat) }
}

@available(macOS 26.0, *)
struct BudgetTool: Tool {
    let data: AIDataSnapshot
    let name = "budget_details"
    let description = "Vollständiges Monatsbudget: jede Kategorie mit Budget, Verbrauch und Rest, getrennt nach Fixkosten und variablen Ausgaben, dazu Einkommensplan, Sparziele und Puffer."
    @Generable
    struct Arguments {
        @Guide(description: "Jahr, z. B. 2026")
        var jahr: Int
        @Guide(description: "Monat als Zahl von 1 bis 12")
        var monat: Int
    }
    func call(arguments: Arguments) async throws -> String { data.budgetText(arguments.jahr, arguments.monat) }
}

@available(macOS 26.0, *)
struct CategoryTool: Tool {
    let data: AIDataSnapshot
    let name = "ausgaben_kategorie"
    let description = "Ausgaben einer Kategorie (z. B. Lebensmittel, Ausgang, Restaurants, Benzin, Kleidung) Monat für Monat."
    @Generable
    struct Arguments {
        @Guide(description: "Name der Kategorie, z. B. Ausgang")
        var kategorie: String
        @Guide(description: "Anzahl Monate rückwärts ab heute, 1 bis 24")
        var monate: Int
    }
    func call(arguments: Arguments) async throws -> String { data.categoryText(arguments.kategorie, months: arguments.monate) }
}

@available(macOS 26.0, *)
struct MerchantTool: Tool {
    let data: AIDataSnapshot
    let name = "ausgaben_haendler"
    let description = "Zahlungen an einen Händler oder Empfänger (z. B. Migros, SBB, Swisscom) mit Summe und letzten Zahlungen."
    @Generable
    struct Arguments {
        @Guide(description: "Name des Händlers, z. B. Migros")
        var haendler: String
        @Guide(description: "Anzahl Monate rückwärts ab heute, 1 bis 36")
        var monate: Int
    }
    func call(arguments: Arguments) async throws -> String { data.merchantText(arguments.haendler, months: arguments.monate) }
}

@available(macOS 26.0, *)
struct WealthTool: Tool {
    let data: AIDataSnapshot
    let name = "vermoegen"
    let description = "Aktuelles Nettovermögen mit Bankguthaben, Depots, Säule 3a, Forderungen und Schulden."
    @Generable
    struct Arguments {
        @Guide(description: "Gewünschter Detailgrad: kurz oder ausführlich")
        var detail: String
    }
    func call(arguments: Arguments) async throws -> String { data.netWorthText }
}

@available(macOS 26.0, *)
struct PortfolioTool: Tool {
    let data: AIDataSnapshot
    let name = "portfolio"
    let description = "Depots mit Positionen, Stückzahlen, Werten und Gewinn/Verlust."
    @Generable
    struct Arguments {
        @Guide(description: "Gewünschter Detailgrad: kurz oder ausführlich")
        var detail: String
    }
    func call(arguments: Arguments) async throws -> String { data.portfolioText }
}
#endif
