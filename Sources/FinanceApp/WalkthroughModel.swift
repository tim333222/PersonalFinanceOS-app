import Foundation
import FinanceCore
import FinanceStore

/// Eine Durchsicht: eine feste Liste von Buchungen, die nacheinander bestätigt werden.
struct WalkthroughSession: Identifiable {
    let id = UUID()
    let transactionIDs: [UUID]
    let title: String
}

/// Vorschlag für eine Buchung in der Durchsicht – mit Herkunft und Begründung.
struct WalkSuggestion: Hashable {
    enum Source: String { case rule = "Regel", knowledge = "Erkannt", ai = "KI", note = "Deine Notiz", pairing = "Abgleich" }
    var kind: TransactionKind
    var categoryID: String?
    var person: String?
    var reason: String
    var source: Source
    var confidence: Confidence
}

extension AppModel {

    func openWalkthrough(batches: [UUID], title: String) {
        let set = Set(batches)
        var items = transactions.filter { t in t.importBatchID.map(set.contains) ?? false }
        if settings.walkthroughOnlyUncertain {
            // Sichere direkt übernehmen, nur Unsicheres zeigen
            for t in items where isConfident(t) { confirm(t, learn: false, alwaysUse: false, reason: "Import: sicher erkannt") }
            items = items.filter { !isConfident($0) }
        }
        guard !items.isEmpty else { return }
        walkthrough = WalkthroughSession(transactionIDs: items.sorted { $0.bookingDate < $1.bookingDate }.map(\.id), title: title)
    }

    func openWalkthroughForReview() {
        let items = reviewQueue.sorted { $0.bookingDate < $1.bookingDate }
        guard !items.isEmpty else { return }
        walkthrough = WalkthroughSession(transactionIDs: items.map(\.id), title: "Offene Buchungen")
    }

    func isConfident(_ t: Transaction) -> Bool {
        t.reviewStatus != .needsReview && t.confidence == .high && t.kind != .unclassified && t.openQuestions.isEmpty
    }

    /// Bester Vorschlag ohne KI: Klassifizierung (Regel/Grundwissen) + Abgleich offener Auslagen.
    func baseSuggestion(for t: Transaction) -> WalkSuggestion {
        let kind = t.kind != .unclassified ? t.kind : (t.suggestedKind ?? (t.amount.isNegative ? .expense : .income))
        let category = t.categoryID ?? t.suggestedCategoryID
        let fromRule = rules.contains { $0.isActive && $0.merchantKey == TextNormalizer.merchantKey(counterparty: t.counterparty, purpose: t.purpose) }
        var s = WalkSuggestion(kind: kind, categoryID: category, person: t.person,
                               reason: t.reasons.first ?? "", source: fromRule ? .rule : .knowledge, confidence: t.confidence)
        // Geld von einer Person, die dir noch etwas schuldet → Rückzahlung vorschlagen
        if t.amount.isPositive, let name = t.person {
            let key = PersonTransferDetector.key(name)
            if let open = PersonalAdvanceLedger.open(transactions.filter { $0.id != t.id }, asOf: t.bookingDate, currency: t.amount.currency)
                .first(where: { $0.key == key }) {
                s = WalkSuggestion(kind: .personalAdvanceRepaid, categoryID: nil, person: name,
                                   reason: "\(open.person) schuldet dir \(open.open.formatted()) seit \(open.since.swissFormatted) – das ist vermutlich die Rückzahlung.",
                                   source: .pairing, confidence: t.amount.magnitude <= open.open ? .high : .medium)
            }
        }
        if t.openQuestions.contains(where: { $0.type == .voucher }) {
            s.reason = "Gutschein/Guthaben gekauft – wähle die Kategorie, für die du ihn verwendest (z. B. Lebensmittel)."
        }
        return s
    }

    /// Notiz deuten: zuerst nachvollziehbare Regeln, sonst die lokale KI.
    func interpretNote(_ note: String, for t: Transaction) async -> WalkSuggestion? {
        if let n = NoteInterpreter.interpret(note, amount: t.amount, categories: categories), let kind = n.kind {
            return WalkSuggestion(kind: kind, categoryID: n.categoryID, person: t.person, reason: n.explanation, source: .note, confidence: .high)
        }
        if let ai = await LocalAI.shared.suggestTransaction(text: t.displayText, amount: t.amount, note: note, person: t.person, categories: categories) {
            return WalkSuggestion(kind: ai.kind, categoryID: ai.categoryID, person: t.person, reason: ai.reason, source: .ai, confidence: .medium)
        }
        return nil
    }

    func aiSuggestion(for t: Transaction) async -> WalkSuggestion? {
        guard settings.aiImportEnabled, let ai = await LocalAI.shared.suggestTransaction(text: t.displayText, amount: t.amount, note: nil,
                                                                                          person: t.person, categories: categories) else { return nil }
        return WalkSuggestion(kind: ai.kind, categoryID: ai.categoryID, person: t.person, reason: ai.reason, source: .ai, confidence: .medium)
    }

    /// Entscheidung übernehmen (bestätigt die Buchung; lernt auf Wunsch für ähnliche Buchungen).
    func applyWalkDecision(_ id: UUID, kind: TransactionKind, categoryID: String?, person: String?, note: String, learn: Bool) {
        guard var t = transactions.first(where: { $0.id == id }) else { return }
        t.kind = kind
        t.categoryID = [.expense, .income, .refund].contains(kind) ? categoryID : nil
        t.person = [.personalAdvance, .personalAdvanceRepaid].contains(kind) ? (person?.isEmpty == false ? person : t.person) : t.person
        if kind == .creditCardSettlement, t.linkedAccountID == nil {
            t.linkedAccountID = accounts.first { $0.type == .creditCard && !$0.isArchived }?.id
        }
        if !note.trimmingCharacters(in: .whitespaces).isEmpty { t.notes = note }
        confirm(t, learn: learn, alwaysUse: false, reason: "Import-Durchsicht")
    }

    /// Kategorien in sinnvoller Reihenfolge: Vorschlag, dann die meistgenutzten.
    func rankedCategories(income: Bool, first: String?) -> [FinanceCategory] {
        var usage: [String: Int] = [:]
        for t in transactions.suffix(800) { if let c = t.categoryID { usage[c, default: 0] += 1 } }
        let list = categories.filter { !$0.isArchived && !$0.isSavings && $0.isIncome == income && $0.group != .geschaeft }
            .sorted { (usage[$0.id] ?? 0, $1.name) > (usage[$1.id] ?? 0, $0.name) }
        guard let first, let f = list.first(where: { $0.id == first }) else { return list }
        return [f] + list.filter { $0.id != first }
    }
}
