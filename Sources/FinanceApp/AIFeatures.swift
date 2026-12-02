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

/// KI-Karte (Startseite, Budget): erstellt sich selbst, lässt sich neu erzeugen und verlinkt den Assistenten.
struct AIBriefCard: View {
    @Environment(AppModel.self) private var model
    enum Kind { case month, budget(YearMonth) }
    let kind: Kind
    @State private var busy = false
    @State private var tried = false

    private var text: String? {
        switch kind {
        case .month: return model.aiMonthBrief?.text
        case .budget(let m): return model.aiBudgetAdvice[m]
        }
    }

    var body: some View {
        if model.aiReady {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(LinearGradient(colors: [.purple, Theme.brand], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline)
                        Text("lokale KI").font(.caption2.weight(.semibold)).foregroundStyle(.purple)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.purple.opacity(0.1), in: Capsule())
                    }
                    if let text {
                        Text(LocalizedStringKey(text)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    } else if busy || !tried {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Die KI liest deine Zahlen …").foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Im Moment nicht möglich – später mit ↻ erneut versuchen.").foregroundStyle(.secondary)
                    }
                    if model.aiBackgroundWorking {
                        Label("Ordnet unsichere Buchungen für die Durchsicht vor …", systemImage: "wand.and.stars")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Button { reload(force: true) } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).disabled(busy).help("Neu erstellen")
                    Button("Fragen …") { model.selection = .assistant }.buttonStyle(.link)
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.purple.opacity(0.25)))
            .task(id: taskKey) { reload(force: false) }
        }
    }

    private var title: String {
        switch kind {
        case .month: return "Dein Monat in Kürze"
        case .budget(let m): return "Einschätzung \(m.displayName)"
        }
    }

    private var taskKey: String {
        switch kind {
        case .month: return "month"
        case .budget(let m): return "budget-\(m.year)-\(m.month)"
        }
    }

    private func reload(force: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            switch kind {
            case .month: await model.loadMonthBriefIfNeeded(force: force)
            case .budget(let m): await model.loadBudgetAdvice(m, force: force)
            }
            busy = false
            tried = true
        }
    }
}
