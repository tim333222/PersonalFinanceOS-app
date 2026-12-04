import Foundation
import FinanceCore
import FinanceStore

/// Eine Durchsicht: eine feste Liste von Buchungen, die nacheinander bestätigt werden.
struct WalkthroughSession: Identifiable {
    let id = UUID()
    let transactionIDs: [UUID]
    let title: String
    /// Mit dieser Buchung beginnen (z. B. Klick in der Liste der offenen Buchungen).
    var startAt: UUID? = nil
}

/// Vorschlag für eine Buchung in der Durchsicht – mit Herkunft und Begründung.
struct WalkSuggestion: Hashable {
    enum Source: String { case rule = "Gelernt", knowledge = "Erkannt", ai = "KI", note = "Deine Notiz", pairing = "Abgleich", confirmed = "Bestätigt", fresh = "Neu" }
    var kind: TransactionKind
    var categoryID: String?
    var person: String?
    var reason: String
    var source: Source
    var confidence: Confidence
}

extension AppModel {

    /// Nach jedem Import: jede neue Buchung kurz durchgehen. Nichts wird ungefragt bestätigt –
    /// sicher Erkanntes ist aber mit einem Tastendruck (⏎) erledigt.
    func openWalkthrough(batches: [UUID], title: String) {
        let set = Set(batches)
        let items = transactions.filter { t in t.importBatchID.map(set.contains) ?? false }
        guard !items.isEmpty else { return }
        walkthrough = WalkthroughSession(transactionIDs: items.sorted { $0.bookingDate < $1.bookingDate }.map(\.id), title: title)
    }

    func openWalkthroughForReview(startAt: UUID? = nil) {
        let items = transactions.filter { $0.reviewStatus == .needsReview || $0.reviewStatus == .autoMedium }
            .sorted { $0.bookingDate < $1.bookingDate }
        guard !items.isEmpty else { return }
        walkthrough = WalkthroughSession(transactionIDs: items.map(\.id), title: "Offene Buchungen", startAt: startAt)
    }

    func isConfident(_ t: Transaction) -> Bool {
        t.reviewStatus != .needsReview && t.confidence == .high && t.kind != .unclassified && t.openQuestions.isEmpty
    }

    /// Name, unter dem Auslagen für die eigene GmbH geführt werden.
    var companyAdvanceName: String { primaryCompany?.name ?? "GmbH" }

    func isCompanyPerson(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let key = PersonTransferDetector.key(name)
        if key == PersonTransferDetector.key(companyAdvanceName) { return true }
        return companies.contains { PersonTransferDetector.key($0.name) == key }
    }

    /// Bester Vorschlag ohne KI. Für noch nicht bestätigte Buchungen wird live neu eingeordnet – so fliesst jede
    /// Bestätigung sofort in die nächsten Vorschläge ein (auch innerhalb derselben Durchsicht).
    func baseSuggestion(for t: Transaction) -> WalkSuggestion {
        if t.reviewStatus == .confirmed {
            return WalkSuggestion(kind: t.kind, categoryID: t.categoryID, person: t.person,
                                  reason: "Von dir bestätigt.", source: .confirmed, confidence: .high)
        }
        let r = TransactionClassifier.classify(t, context: classifierContext())
        var kind = r.kind
        if kind == .unclassified { kind = t.amount.isNegative ? .expense : .income }
        let fromRule = RuleLookup.rule(for: t, in: rules) != nil
        let source: WalkSuggestion.Source = fromRule ? .rule : (r.confidence == .low && r.categoryID == nil ? .fresh : .knowledge)
        var s = WalkSuggestion(kind: kind, categoryID: r.categoryID, person: r.person ?? t.person,
                               reason: r.reasons.last ?? "", source: source, confidence: r.confidence)
        if fromRule, let first = r.reasons.first(where: { $0.contains("bestätigt") || $0.contains("Feste Regel") }) { s.reason = first }

        // Geld von einer Person oder der eigenen GmbH, die dir noch etwas schuldet → Rückzahlung vorschlagen
        if t.amount.isPositive {
            let others = transactions.filter { $0.id != t.id }
            let open = PersonalAdvanceLedger.open(others, asOf: t.bookingDate, currency: t.amount.currency)
            let tokens = TextNormalizer.tokens("\(t.counterparty) \(t.purpose)")
            let company = companies.first { c in
                TextNormalizer.contains(phrase: TextNormalizer.tokens(c.name).filter { !["GMBH", "AG"].contains($0) }, in: tokens)
            }
            let candidates = [t.person, company?.name].compactMap { $0 }
            for name in candidates {
                let key = PersonTransferDetector.key(name)
                if let match = open.first(where: { $0.key == key }) {
                    s = WalkSuggestion(kind: .personalAdvanceRepaid, categoryID: nil, person: match.person,
                                       reason: "\(match.person) schuldet dir \(match.open.formatted()) seit \(match.since.swissFormatted) – das ist vermutlich die Rückzahlung.",
                                       source: .pairing, confidence: t.amount.magnitude <= match.open ? .high : .medium)
                    break
                }
            }
        }
        if t.openQuestions.contains(where: { $0.type == .voucher }) || r.questions.contains(where: { $0.type == .voucher }) {
            s.reason = "Gutschein oder Guthaben gekauft – wähle die Kategorie, für die du ihn verwendest (z. B. Lebensmittel)."
        }
        return s
    }

    /// Notiz deuten: zuerst nachvollziehbare Regeln, sonst die lokale KI.
    func interpretNote(_ note: String, for t: Transaction) async -> WalkSuggestion? {
        if let n = NoteInterpreter.interpret(note, amount: t.amount, categories: categories), let kind = n.kind {
            let person = n.forCompany ? companyAdvanceName : t.person
            return WalkSuggestion(kind: kind, categoryID: n.categoryID, person: person, reason: n.explanation, source: .note, confidence: .high)
        }
        if let ai = await LocalAI.shared.suggestTransaction(text: t.displayText, amount: t.amount, note: note, person: t.person, categories: categories, ownAccounts: ownAccountsForAI) {
            return WalkSuggestion(kind: ai.kind, categoryID: ai.categoryID, person: t.person, reason: ai.reason, source: .ai, confidence: .medium)
        }
        return nil
    }

    /// Eigene Konten und Name als Kontext für die lokale KI (bleibt auf dem Mac).
    var ownAccountsForAI: String {
        var lines = accounts.filter { !$0.isArchived }.map { a -> String in
            let inst = institutions.first { $0.id == a.institutionID }?.name
            var parts = ["- \(a.name) (\(a.type.label)"]
            if let inst { parts.append(", \(inst)") }
            if let iban = a.normalizedIBAN { parts.append(", IBAN …\(iban.suffix(4))") }
            if let c = a.cardLast4 { parts.append(", Karte …\(c)") }
            if let k = a.keywords, !k.isEmpty { parts.append(", Stichwörter: \(k.joined(separator: " / "))") }
            return parts.joined() + ")"
        }
        if !settings.ownerName.isEmpty { lines.append("- Benutzer heisst \(settings.ownerName) (Überweisung an diesen Namen = eigene Umbuchung)") }
        return lines.joined(separator: "\n")
    }

    func aiSuggestion(for t: Transaction) async -> WalkSuggestion? {
        guard settings.aiImportEnabled, let ai = await LocalAI.shared.suggestTransaction(text: t.displayText, amount: t.amount, note: nil,
                                                                                          person: t.person, categories: categories, ownAccounts: ownAccountsForAI) else { return nil }
        return WalkSuggestion(kind: ai.kind, categoryID: ai.categoryID, person: t.person, reason: ai.reason, source: .ai, confidence: .medium)
    }

    /// Entscheidung übernehmen: bestätigt die Buchung und lernt daraus (ausser bei Geld an/von Personen –
    /// dort kann jede Überweisung etwas anderes sein).
    func applyWalkDecision(_ id: UUID, kind: TransactionKind, categoryID: String?, person: String?, note: String, learn: Bool) {
        guard var t = transactions.first(where: { $0.id == id }) else { return }
        t.kind = kind
        t.categoryID = [.expense, .income, .refund].contains(kind) ? categoryID : nil
        if [.personalAdvance, .personalAdvanceRepaid].contains(kind) {
            let name = person?.trimmingCharacters(in: .whitespaces) ?? ""
            t.person = name.isEmpty ? t.person : name
        }
        if kind == .creditCardSettlement, t.linkedAccountID == nil, account(t.accountID)?.type != .creditCard {
            t.linkedAccountID = CardPayments.card(for: t, accounts: accounts, institutions: institutions)?.id
                ?? accounts.first { $0.type == .creditCard && !$0.isArchived }?.id
        }
        if !note.trimmingCharacters(in: .whitespaces).isEmpty { t.notes = note }
        let personal = [.personalAdvance, .personalAdvanceRepaid].contains(kind)
        confirm(t, learn: learn && !personal, alwaysUse: false, reason: "Durchsicht")
    }

    /// Kategorien in sinnvoller Reihenfolge: Vorschlag, dann die meistgenutzten.
    func rankedCategories(income: Bool, first: String?) -> [FinanceCategory] {
        var usage: [String: Int] = [:]
        for t in transactions.suffix(800) { if let c = t.categoryID { usage[c, default: 0] += 1 } }
        let list = categories.filter { c in
            !c.isArchived && !c.isSavings && c.isIncome == income && c.group != .geschaeft && c.id != CashbackAllocator.categoryID
        }
        .sorted { (usage[$0.id] ?? 0, $1.name) > (usage[$1.id] ?? 0, $0.name) }
        guard let first, let f = list.first(where: { $0.id == first }) else { return list }
        return [f] + list.filter { $0.id != first }
    }

    /// Wie oft die App diesen Händler schon von dir gelernt hat (für „Gelernt: 4× bestätigt“).
    func learnedCount(for t: Transaction) -> Int {
        RuleLookup.rule(for: t, in: rules)?.totalConfirmations ?? 0
    }
}
