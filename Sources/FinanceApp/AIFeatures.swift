import SwiftUI
import FinanceCore
import FinanceStore

/// KI-Funktionen, die im Hintergrund mitdenken – alles lokal (Apple Intelligence), nichts verlässt den Mac.
extension AppModel {

    var aiReady: Bool { settings.aiImportEnabled && LocalAI.shared.availability.isAvailable }

    /// Unsichere Buchungen schon vor der Durchsicht von der KI einordnen lassen (Vorschlag, keine Bestätigung).
    func precomputeAISuggestions(limit: Int = 60) {
        guard aiReady, !aiBackgroundWorking else { return }
        let open = transactions.filter { $0.reviewStatus == .needsReview || $0.reviewStatus == .autoMedium }
            .filter { aiSuggestionCache[$0.id] == nil }
            .filter { t in let b = baseSuggestion(for: t); return b.confidence != .high || b.source == .fresh }
            .sorted { $0.bookingDate < $1.bookingDate }
            .prefix(limit)
        guard !open.isEmpty else { return }
        aiBackgroundWorking = true
        Task { @MainActor in
            for t in open {
                if let s = await aiSuggestion(for: t) { aiSuggestionCache[t.id] = s }
            }
            aiBackgroundWorking = false
        }
    }

    /// Wertschriften, deren Klasse die Regeln nicht bestimmen konnten, von der KI einordnen lassen.
    func classifyUnknownSecuritiesWithAI() {
        guard aiReady, let repo else { return }
        let unknown = securities.filter { $0.assetClass == .other }
        guard !unknown.isEmpty else { return }
        Task { @MainActor in
            var changed = false
            for var s in unknown {
                guard let c = await LocalAI.shared.classifySecurity(name: s.name, isin: s.isin), c != .other else { continue }
                s.assetClass = c
                try? repo.save(s, reason: "Anlageklasse durch lokale KI: \(c.label)", actor: "KI")
                changed = true
            }
            if changed { reload() }
        }
    }

    /// Monatsbrief einmal pro Tag automatisch erstellen.
    func loadMonthBriefIfNeeded(force: Bool = false) async {
        guard aiReady else { return }
        if !force, let b = aiMonthBrief, b.day == today { return }
        let data = aiSnapshot()
        if let text = try? await LocalAI.shared.monthInsight(data: data) { aiMonthBrief = (today, text) }
    }

    func loadBudgetAdvice(_ month: YearMonth, force: Bool = false) async {
        guard aiReady, force || aiBudgetAdvice[month] == nil else { return }
        let data = aiSnapshot()
        if let text = try? await LocalAI.shared.budgetAdvice(data: data, year: month.year, month: month.month) { aiBudgetAdvice[month] = text }
    }
}

