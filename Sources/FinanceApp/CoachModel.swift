import Foundation
import FinanceCore

/// Ein Coach für die ganze App: Wünsche zum Budget werden gerechnet (Vorschlag zum Annehmen),
/// Fragen beantwortet die lokale KI aus den Zahlen der App – im selben Gespräch wie auf der Seite „Coach“.
extension AppModel {

    /// Eingabe aus der Coach-Leiste oder der Coach-Seite.
    func coachSend(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Offener Vorschlag sichtbar → Antwort darauf (anpassen oder nachfragen), nicht neu beginnen
        if coachProposal != nil && (!dockHidden || selection == .assistant) {
            await replyToCoach(trimmed)
            return
        }
        dockHidden = false
        let intent = BudgetIntentParser.parse(trimmed, categories: categories, today: today.yearMonth, currency: base)
        if !BudgetIntentParser.looksLikeQuestion(trimmed) && intent.isActionable {
            dockPanel = nil
            await askCoach(trimmed)
        } else {
            coachProposal = nil
            dockPanel = .answer
            await askAssistant(trimmed)
        }
    }

    /// Ist über der Coach-Leiste gerade etwas offen (Vorschlag, Antwort, Einschätzung)?
    var dockIsOpen: Bool { !dockHidden && (coachProposal != nil || dockPanel != nil) }

    /// Coach-Fenster schliessen (✕, esc, Klick daneben, Bereichswechsel). Ein offener Vorschlag geht nicht verloren.
    func dismissDock() {
        dockPanel = nil
        if coachProposal != nil { dockHidden = true }
    }

    /// Frage ans gemeinsame Gespräch anhängen und beantworten.
    func askAssistant(_ question: String) async {
        guard !aiBusy else { return }
        chat.append(ChatMessage(fromUser: true, text: question))
        aiBusy = true
        defer { aiBusy = false }
        guard LocalAI.shared.availability.isAvailable else {
            chat.append(ChatMessage(fromUser: false, text: "Für Fragen braucht es die lokale KI – Qwen aus der Mitschrift-App oder Apple Intelligence (Einstellungen › KI). Wünsche wie „bis Juni 3'000 sparen“ rechnet der Coach auch ohne."))
            return
        }
        do {
            let answer = try await LocalAI.shared.ask(question, data: aiSnapshot())
            chat.append(ChatMessage(fromUser: false, text: answer))
        } catch {
            chat.append(ChatMessage(fromUser: false, text: "Das hat nicht geklappt: \(error.localizedDescription)"))
        }
    }

    /// Kurze Einschätzung passend zum Bereich (Budget: Budget-Einschätzung, sonst Monatsbrief).
    var dockBriefText: String? {
        if selection == .budget { return aiBudgetAdvice[today.yearMonth] }
        return aiMonthBrief?.text
    }

    func loadDockBrief(force: Bool = false) async {
        if selection == .budget { await loadBudgetAdvice(today.yearMonth, force: force) }
        else { await loadMonthBriefIfNeeded(force: force) }
    }

    /// Beispiele, passend zum Bereich.
    var coachExamples: [String] {
        switch selection ?? .dashboard {
        case .budget: return ["Ab Mai verdiene ich 500 weniger", "Bis Juni 3'000 für Ferien sparen, Miete ist fix", "Höchstens 3'500 pro Monat ausgeben"]
        case .investments: return ["Wie hat sich mein Depot entwickelt?", "Wie ist mein Depot aufgeteilt?"]
        case .transactions, .incomeExpenses: return ["Wie viel habe ich diesen Monat für Restaurants ausgegeben?", "Wo gebe ich am meisten aus?"]
        case .netWorth: return ["Wie hat sich mein Vermögen entwickelt?", "Wie viel Liquidität habe ich?"]
        case .pillar3a: return ["Wie viel kann ich dieses Jahr noch in die 3a einzahlen?", "Jeden Monat 500 sparen"]
        default: return ["Wie war mein Monat?", "Wo liege ich über Budget?", "Bis Juni 3'000 sparen, Miete ist fix"]
        }
    }
}
