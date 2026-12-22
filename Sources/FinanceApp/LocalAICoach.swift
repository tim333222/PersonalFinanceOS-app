import Foundation
import FinanceCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Budget-Coach mit lokaler KI: Die KI versteht frei formulierte Wünsche und formuliert die Erklärung.
/// Alle Zahlen rechnet die App selbst (`BudgetGoalPlanner`) – die KI erfindet keine Beträge.
extension LocalAI {

    /// Wunsch → strukturierte Angaben. Kategorien nur aus der erlaubten Liste.
    func budgetIntent(text: String, categories: [FinanceCategory], today: YearMonth) async -> BudgetIntent? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), availability.isAvailable {
            let list = categories.filter { !$0.isIncome && !$0.isArchived }.map { "\($0.id) = \($0.name)" }.joined(separator: "\n")
            let session = LanguageModelSession(instructions: """
            Du liest Budgetwünsche einer Person in der Schweiz und gibst sie strukturiert zurück. Heute ist \(today.displayName).
            Beträge in ganzen Franken. Ein Monat ohne Jahr ist der nächste kommende. Erfinde nichts: Was nicht gesagt wird, bleibt leer.
            Kategorien nur mit diesen IDs:
            \(list)
            """)
            guard let r = try? await session.respond(to: text, generating: AIBudgetIntent.self).content else { return nil }
            let ids = Set(categories.map(\.id))
            var intent = BudgetIntent()
            intent.targetAmount = r.sparziel.flatMap { $0 > 0 ? Money.chf(Decimal($0)) : nil }
            intent.monthlyAmount = r.proMonat.flatMap { $0 > 0 ? Money.chf(Decimal($0)) : nil }
            intent.spendingCap = r.ausgabenLimit.flatMap { $0 > 0 ? Money.chf(Decimal($0)) : nil }
            intent.alreadySaved = r.bereitsGespart.flatMap { $0 > 0 ? Money.chf(Decimal($0)) : nil }
            if let m = r.zielMonat, (1...12).contains(m) {
                let y = r.zielJahr.flatMap { (2000...2100).contains($0) ? $0 : nil } ?? (m > today.month ? today.year : today.year + 1)
                let ym = YearMonth(y, m)
                if ym >= today { intent.deadline = ym }
            }
            intent.goalName = r.zweck.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : String($0.prefix(40)) }
            intent.lockCategories = r.nichtVerhandelbar.filter { ids.contains($0) }
            intent.flexibleCategories = r.flexibel.filter { ids.contains($0) && !intent.lockCategories.contains($0) }
            return intent
        }
        #endif
        return nil
    }

    /// Zwei bis drei Sätze, die den berechneten Vorschlag in Alltagssprache erklären.
    func explainBudgetProposal(facts: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), availability.isAvailable {
            let session = LanguageModelSession(instructions: """
            Du bist ein freundlicher Budget-Coach in der Schweiz. Schreibe auf Deutsch mit „ss“ statt „ß“, per Du, höchstens drei kurze Sätze.
            Verwende ausschliesslich die gegebenen Zahlen, erfinde keine. Beträge als CHF 1'250. Ermutigend, ehrlich, konkret.
            """)
            return try? await session.respond(to: "Erkläre diesen Vorschlag:\n\(facts)").content
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct AIBudgetIntent {
    @Guide(description: "Gesamtbetrag, der gespart werden soll, in Franken – nur wenn genannt")
    var sparziel: Int?
    @Guide(description: "Betrag, der jeden Monat gespart werden soll, in Franken – nur wenn genannt")
    var proMonat: Int?
    @Guide(description: "Bis zu welchem Monat (1–12) das Ziel erreicht sein soll – nur wenn genannt")
    var zielMonat: Int?
    @Guide(description: "Jahr des Zielmonats, z. B. 2027 – nur wenn genannt")
    var zielJahr: Int?
    @Guide(description: "Wofür gespart wird, kurz, z. B. Ferien in Japan")
    var zweck: String?
    @Guide(description: "Schon vorhandener Betrag für dieses Ziel in Franken – nur wenn genannt")
    var bereitsGespart: Int?
    @Guide(description: "Höchstens so viel will die Person pro Monat ausgeben, in Franken – nur wenn genannt")
    var ausgabenLimit: Int?
    @Guide(description: "IDs der Kategorien, die nicht gekürzt werden dürfen (fix, nicht verhandelbar)")
    var nichtVerhandelbar: [String]
    @Guide(description: "IDs der Kategorien, bei denen gespart oder gekürzt werden darf")
    var flexibel: [String]
}
#endif
