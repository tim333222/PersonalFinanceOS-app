import Foundation
import FinanceCore
import FinanceLLM
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Budget-Coach mit lokaler KI: Die KI versteht frei formulierte Wünsche und formuliert die Erklärung.
/// Alle Zahlen rechnet die App selbst (`BudgetGoalPlanner`) – die KI erfindet keine Beträge.
extension LocalAI {

    /// Wunsch → strukturierte Angaben. Kategorien nur aus der erlaubten Liste.
    func budgetIntent(text: String, categories: [FinanceCategory], today: YearMonth) async -> BudgetIntent? {
        if qwenUsable, let intent = await qwenBudgetIntent(text: text, categories: categories, today: today) { return intent }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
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

    /// Rückfrage zu einem Budget-Vorschlag beantworten – nur aus den Zahlen des Vorschlags.
    func answerAboutProposal(_ question: String, facts: String) async -> String? {
        await complete(system: """
            Du bist ein freundlicher Budget-Coach in der Schweiz und sprichst mit dem Benutzer über einen Budget-Vorschlag.
            Schreibe auf Deutsch mit „ss“ statt „ß“, per Du, höchstens vier kurze Sätze. Verwende ausschliesslich die gegebenen Zahlen,
            rechne nichts Neues und erfinde nichts. Beträge als CHF 1'250. Bleib realistisch für die Schweiz: Lebensmittel brauchen auch sparsam rund CHF 250 pro Monat, Ferien, Ausgang und Geschenke lassen sich dagegen stark kürzen. Wenn der Benutzer etwas ändern möchte, sag ihm, wie er es
            formulieren kann (z. B. „Ausgang 200“, „nur 800 sparen“, „bis August“).
            """, prompt: "Vorschlag:\n\(facts)\n\nFrage des Benutzers: \(question)", maxTokens: 300)
    }

    /// Zwei bis drei Sätze, die den berechneten Vorschlag in Alltagssprache erklären.
    func explainBudgetProposal(facts: String) async -> String? {
        await complete(system: """
            Du bist ein freundlicher Budget-Coach in der Schweiz. Schreibe auf Deutsch mit „ss“ statt „ß“, per Du, höchstens drei kurze Sätze.
            Verwende ausschliesslich die gegebenen Zahlen, erfinde keine. Beträge als CHF 1'250. Bleib realistisch für die Schweiz: Lebensmittel brauchen auch sparsam rund CHF 250 pro Monat, Ferien, Ausgang und Geschenke lassen sich dagegen stark kürzen. Ermutigend, ehrlich, konkret.
            """, prompt: "Erkläre diesen Vorschlag:\n\(facts)", maxTokens: 250)
    }

    /// Qwen liefert die Angaben als JSON (MLX kennt keine geführte Ausgabe wie Apple) – streng geprüft.
    func qwenBudgetIntent(text: String, categories: [FinanceCategory], today: YearMonth) async -> BudgetIntent? {
        let list = categories.filter { !$0.isIncome && !$0.isArchived }.map { "\($0.id) = \($0.name)" }.joined(separator: "\n")
        let system = """
        Du liest Budgetwünsche einer Person in der Schweiz und antwortest NUR mit einem JSON-Objekt, ohne weiteren Text.
        Heute ist \(today.displayName). Felder (weglassen oder null, wenn nicht genannt; nichts erfinden):
        "sparziel": Gesamtbetrag in Franken (Zahl), "proMonat": monatlicher Sparbetrag (Zahl), "zielMonat": 1–12, "zielJahr": z. B. 2027,
        "zweck": wofür (kurz), "bereitsGespart": Zahl, "ausgabenLimit": höchstens so viel pro Monat ausgeben (Zahl),
        "nichtVerhandelbar": Liste von Kategorie-IDs, "flexibel": Liste von Kategorie-IDs.
        Kategorien (nur diese IDs):
        \(list)
        """
        guard let answer = await QwenEngine.shared.respond(system: system, prompt: text, maxTokens: 300, temperature: 0.1, override: qwenOverride, interactive: true),
              let json = QwenEngine.jsonObject(in: answer) else { return nil }
        func number(_ key: String) -> Decimal? {
            if let n = json[key] as? NSNumber { return n.decimalValue > 0 ? n.decimalValue : nil }
            if let s = json[key] as? String, let d = Decimal(string: s.filter { $0.isNumber || $0 == "." }), d > 0 { return d }
            return nil
        }
        let ids = Set(categories.map(\.id))
        var intent = BudgetIntent()
        intent.targetAmount = number("sparziel").map { Money.chf($0) }
        intent.monthlyAmount = number("proMonat").map { Money.chf($0) }
        intent.alreadySaved = number("bereitsGespart").map { Money.chf($0) }
        intent.spendingCap = number("ausgabenLimit").map { Money.chf($0) }
        if let m = number("zielMonat").map({ NSDecimalNumber(decimal: $0).intValue }), (1...12).contains(m) {
            let y = number("zielJahr").map { NSDecimalNumber(decimal: $0).intValue }.flatMap { (2000...2100).contains($0) ? $0 : nil }
                ?? (m > today.month ? today.year : today.year + 1)
            let ym = YearMonth(y, m)
            if ym >= today { intent.deadline = ym }
        }
        if let z = json["zweck"] as? String, !z.trimmingCharacters(in: .whitespaces).isEmpty { intent.goalName = String(z.prefix(40)) }
        intent.lockCategories = (json["nichtVerhandelbar"] as? [String] ?? []).filter { ids.contains($0) }
        intent.flexibleCategories = (json["flexibel"] as? [String] ?? []).filter { ids.contains($0) && !intent.lockCategories.contains($0) }
        return intent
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
