import SwiftUI
import FinanceCore
import FinanceStore

/// Eingabe eines eigenen Kontos (Einrichtung und Kontoverwaltung).
struct AccountDraft: Equatable {
    var id: UUID?
    var type: AccountType = .checking
    var bank: String = ""
    var name: String = ""
    var nameEdited = false
    var currency: String = "CHF"
    /// Weitere Währungen im selben Konto (Mehrwährungskonto, z. B. Saxo, Revolut, Wise).
    var extraCurrencies: Set<String> = []
    var iban: String = ""
    var cardLast4: String = ""
    var keywords: String = ""
    var owner: EntityRef = .person

    init(type: AccountType = .checking, bank: String = "", name: String = "", currency: String = "CHF") {
        self.type = type
        self.bank = bank
        self.name = name
        self.currency = currency
        if name.isEmpty { self.name = suggestedName }
        // Broker und Neobanken führen oft mehrere Währungen
        if type == .brokerage { extraCurrencies = Set(["USD", "EUR"]).subtracting([currency]) }
    }

    init(account: Account, institutionName: String?) {
        id = account.id
        type = account.type
        bank = institutionName ?? ""
        name = account.name
        nameEdited = true
        currency = account.currency
        iban = account.iban ?? ""
        cardLast4 = account.cardLast4 ?? ""
        keywords = (account.keywords ?? []).joined(separator: ", ")
        extraCurrencies = Set(account.extraCurrencies ?? [])
        owner = account.owner
    }

    /// Vorschlag für den Namen, solange der Benutzer ihn nicht selbst geändert hat.
    var suggestedName: String {
        let typeWord: String
        switch type {
        case .checking: typeWord = "Privatkonto"
        case .savings: typeWord = "Sparkonto"
        case .creditCard: typeWord = "Kreditkarte"
        case .brokerage: typeWord = "Depot"
        case .pillar3a: typeWord = "Säule 3a"
        case .vestedBenefits: typeWord = "Freizügigkeit"
        case .cash: return "Bargeld"
        default: typeWord = type.label
        }
        let parts = [bank.trimmingCharacters(in: .whitespaces), typeWord, cardLast4.count == 4 ? "··\(cardLast4)" : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    var normalizedIBAN: String { IBANUtil.normalize(iban) }
    var ibanValid: Bool { iban.isEmpty || (15...34).contains(normalizedIBAN.count) && normalizedIBAN.prefix(2).allSatisfy(\.isLetter) }
    var cardValid: Bool { cardLast4.isEmpty || (cardLast4.count == 4 && cardLast4.allSatisfy(\.isNumber)) }
    var keywordList: [String] {
        keywords.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && ibanValid && cardValid }

    /// Wonach die App dieses Konto erkennt – in Worten.
    var recognitionSummary: String {
        var parts: [String] = []
        if !bank.isEmpty { parts.append(bank) }
        if !normalizedIBAN.isEmpty { parts.append("IBAN ··\(normalizedIBAN.suffix(4))") }
        if cardLast4.count == 4 { parts.append("Karte ··\(cardLast4)") }
        if !extraCurrencies.isEmpty { parts.append(([currency] + extraCurrencies.sorted()).joined(separator: "/")) }
        if !keywordList.isEmpty { parts.append(keywordList.count == 1 ? "Stichwort „\(keywordList[0])“" : "\(keywordList.count) Stichwörter") }
        return parts.isEmpty ? "nur Name und Kontoart" : parts.joined(separator: " · ")
    }
}

/// Bekannte Institute passend zur Kontoart (für die Auswahl).
enum InstitutionSuggestions {
    static func names(for type: AccountType) -> [String] {
        let kinds: Set<InstitutionKind>
        switch type {
        case .checking, .savings: kinds = [.bank]
        case .creditCard: kinds = [.creditCardIssuer, .bank]
        case .brokerage: kinds = [.broker, .bank]
        case .pillar3a, .vestedBenefits: kinds = [.pension, .bank, .broker]
        default: kinds = [.bank]
        }
        return KnownInstitution.all.filter { kinds.contains($0.kind) }.map(\.name)
    }

    static func known(matching name: String) -> KnownInstitution? {
        let tokens = TextNormalizer.tokens(name)
        guard !tokens.isEmpty else { return nil }
        return KnownInstitution.all.first { inst in
            TextNormalizer.normalize(inst.name) == TextNormalizer.normalize(name) || inst.phrases.contains { TextNormalizer.contains(phrase: $0, in: tokens) }
        }
    }
}

extension AppModel {

    /// Speichert ein selbst angelegtes Konto samt Erkennungsmerkmalen und ordnet offene Buchungen neu ein.
    @discardableResult
    func saveOwnAccount(_ d: AccountDraft) -> Account? {
        guard let repo, d.isValid else { return nil }
        do {
            var institutionID: UUID?
            let bank = d.bank.trimmingCharacters(in: .whitespaces)
            if !bank.isEmpty {
                let known = InstitutionSuggestions.known(matching: bank)
                let name = known?.name ?? bank
                let n = TextNormalizer.normalize(name)
                if let existing = institutions.first(where: { TextNormalizer.normalize($0.name) == n || TextNormalizer.normalize($0.name).hasPrefix(n) }) {
                    institutionID = existing.id
                } else {
                    let inst = Institution(name: name, kind: known?.kind ?? (d.type == .creditCard ? .creditCardIssuer : .bank),
                                           integrationNote: "In der Einrichtung angelegt.")
                    try repo.save(inst, reason: "Institut angelegt", actor: "Benutzer")
                    institutionID = inst.id
                }
            }
            var account = d.id.flatMap { id in accounts.first { $0.id == id } }
                ?? Account(name: d.name, type: d.type, currency: d.currency)
            account.name = d.name.trimmingCharacters(in: .whitespaces)
            account.type = d.type
            account.currency = d.currency.uppercased()
            account.institutionID = institutionID ?? account.institutionID
            account.owner = d.owner
            account.iban = d.normalizedIBAN.isEmpty ? nil : d.normalizedIBAN
            account.cardLast4 = d.cardLast4.isEmpty ? nil : d.cardLast4
            account.keywords = d.keywordList.isEmpty ? nil : d.keywordList
            let extra = d.extraCurrencies.subtracting([account.currency]).sorted()
            account.extraCurrencies = extra.isEmpty ? nil : extra
            try repo.save(account, reason: d.id == nil ? "Konto angelegt: \(account.name)" : "Konto geändert: \(account.name)", actor: "Benutzer")
            reload()
            reclassifyOpenAfterNewAccount()
            return account
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Zwei Konten zusammenführen (z. B. ein beim Import doppelt angelegtes Konto): Buchungen, Stände, Positionen,
    /// gelernte Kennungen und Importprotokolle wandern zum Zielkonto; das alte Konto wird archiviert (nichts wird gelöscht).
    func mergeAccount(_ source: Account, into target: Account) {
        guard let repo, source.id != target.id else { return }
        do {
            let moved = allTransactions.compactMap { t -> Transaction? in
                guard t.accountID == source.id || t.linkedAccountID == source.id else { return nil }
                var x = t
                if x.accountID == source.id { x.accountID = target.id }
                if x.linkedAccountID == source.id { x.linkedAccountID = target.id }
                // Umbuchung zwischen den beiden zusammengeführten Konten gibt es nicht mehr
                if x.linkedAccountID == x.accountID { x.linkedAccountID = nil }
                return x
            }
            if !moved.isEmpty { try repo.updateTransactions(moved, reason: "Konto „\(source.name)“ mit „\(target.name)“ zusammengeführt") }
            for var s in snapshots where s.accountID == source.id { s.accountID = target.id; try repo.save(s, reason: "Konten zusammengeführt", actor: "Benutzer") }
            for var p in positionSnapshots where p.accountID == source.id { p.accountID = target.id; try repo.save(p, reason: "Konten zusammengeführt", actor: "Benutzer") }
            for var y in yearClosings where y.accountID == source.id { y.accountID = target.id; try repo.save(y, reason: "Konten zusammengeführt", actor: "Benutzer") }
            for var r in importRecords where r.accountID == source.id { r.accountID = target.id; try repo.save(r, reason: "Konten zusammengeführt", actor: "Benutzer") }
            for var link in try repo.all(AccountLink.self) where link.accountID == source.id {
                link.accountID = target.id
                try repo.save(link, reason: "Konten zusammengeführt", actor: "Benutzer")
            }
            var t = target
            if t.iban == nil { t.iban = source.iban }
            if t.cardLast4 == nil { t.cardLast4 = source.cardLast4 }
            if t.institutionID == nil { t.institutionID = source.institutionID }
            let extra = Set((t.extraCurrencies ?? []) + (source.extraCurrencies ?? []) + [source.currency]).subtracting([t.currency]).sorted()
            t.extraCurrencies = extra.isEmpty ? nil : extra
            let keywords = Array(Set((t.keywords ?? []) + (source.keywords ?? []))).sorted()
            t.keywords = keywords.isEmpty ? nil : keywords
            try repo.save(t, reason: "Konten zusammengeführt", actor: "Benutzer")
            var old = source
            old.isArchived = true
            old.iban = nil
            old.cardLast4 = nil
            old.notes = (old.notes.isEmpty ? "" : old.notes + "\n") + "Zusammengeführt mit „\(target.name)“."
            try repo.save(old, reason: "Konto nach Zusammenführung archiviert", actor: "Benutzer")
            reload()
            infoMessage = "„\(source.name)“ wurde mit „\(target.name)“ zusammengeführt (\(moved.count) Buchungen übernommen)."
        } catch { errorMessage = "Zusammenführen nicht möglich, es wurde nichts geändert: \(error.localizedDescription)" }
    }

    /// Eigene Kategorie anlegen (Durchsicht, Einstellungen). Gibt die neue Kategorie zurück oder meldet, warum nicht.
    @discardableResult
    func createCategory(name: String, group: CategoryGroup, isIncome: Bool) -> FinanceCategory? {
        switch CategoryFactory.make(name: name, group: group, isIncome: isIncome, existing: categories) {
        case .success(let c):
            save(c, reason: "Kategorie angelegt: \(c.name)")
            return categories.first { $0.id == c.id } ?? c
        case .failure(.emptyName):
            errorMessage = "Bitte einen Namen für die Kategorie eingeben."
        case .failure(.duplicateName(let existing)):
            errorMessage = "Die Kategorie „\(existing)“ gibt es schon – du findest sie über die Suche."
        }
        return nil
    }

    /// Hat das Konto bereits Daten (dann nicht löschen, nur archivieren)?
    func accountHasData(_ a: Account) -> Bool {
        allTransactions.contains { $0.accountID == a.id } || snapshots.contains { $0.accountID == a.id }
    }
}

/// Vorlagen zum schnellen Anlegen.
struct AccountPreset: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let type: AccountType
    let bank: String

    static let all: [AccountPreset] = [
        AccountPreset(title: "UBS Privatkonto", detail: "Lohnkonto", type: .checking, bank: "UBS"),
        AccountPreset(title: "UBS Sparkonto", detail: "Sparen", type: .savings, bank: "UBS"),
        AccountPreset(title: "Kreditkarte", detail: "Viseca, Swisscard, Cembra …", type: .creditCard, bank: ""),
        AccountPreset(title: "Neobank", detail: "neon, Yuh, Revolut …", type: .checking, bank: ""),
        AccountPreset(title: "Saxo Depot", detail: "Wertschriften", type: .brokerage, bank: "Saxo"),
        AccountPreset(title: "Säule 3a", detail: "frankly, VIAC, finpension …", type: .pillar3a, bank: ""),
        AccountPreset(title: "Bargeld", detail: "Portemonnaie", type: .cash, bank: "")
    ]
}

/// Liste der eigenen Konten mit Anlegen/Bearbeiten – Herzstück der Einrichtung.
struct OwnAccountsEditor: View {
    @Environment(AppModel.self) private var model
    // Nicht-optionaler Entwurf + Schalter: Ein aus einem Optional abgeleitetes Binding stürzt ab, wenn der Entwurf
    // beim Schliessen entfernt wird, während das Formular noch gezeichnet wird (Absturz 0.28 in Picker.body).
    @State private var draft = AccountDraft()
    @State private var editing = false
    @State private var confirmDelete: Account?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let order: [AccountType] = [.checking, .savings, .creditCard, .brokerage, .pillar3a, .vestedBenefits, .cash]
            let mine = model.accounts.filter { !$0.isArchived }.sorted { a, b in
                let ia = order.firstIndex(of: a.type) ?? order.count, ib = order.firstIndex(of: b.type) ?? order.count
                return ia != ib ? ia < ib : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            let existingNames = Set(mine.map { TextNormalizer.normalize($0.name) })
            if !mine.isEmpty {
                VStack(spacing: 0) {
                    ForEach(mine) { a in
                        accountRow(a)
                        if a.id != mine.last?.id { Divider().padding(.leading, 56) }
                    }
                }
                .card()
            }
            if editing {
                AccountDraftForm(draft: $draft, onSave: {
                    if model.saveOwnAccount(draft) != nil { editing = false }
                }, onCancel: { editing = false })
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(mine.isEmpty ? "Womit möchtest du beginnen?" : "Weiteres Konto hinzufügen").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], spacing: 8) {
                        ForEach(AccountPreset.all.filter { !existingNames.contains(TextNormalizer.normalize($0.title)) }) { p in
                            Button {
                                draft = AccountDraft(type: p.type, bank: p.bank, currency: model.base); editing = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: p.type.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.brand)
                                        .frame(width: 30, height: 30).background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(p.title).font(.callout.weight(.medium))
                                        Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus").foregroundStyle(.secondary)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardBorder))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button {
                        draft = AccountDraft(currency: model.base); editing = true
                    } label: { Label("Anderes Konto", systemImage: "plus.circle") }
                    .buttonStyle(.link)
                }
            }
        }
        .confirmationDialog("Konto „\(confirmDelete?.name ?? "")“ entfernen?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Entfernen", role: .destructive) {
                if let a = confirmDelete { model.delete(a, reason: "Konto in der Einrichtung entfernt") }
                confirmDelete = nil
            }
        }
    }

    private func accountRow(_ a: Account) -> some View {
        let inst = model.institutions.first { $0.id == a.institutionID }?.name
        let d = AccountDraft(account: a, institutionName: inst)
        return HStack(spacing: 12) {
            Image(systemName: a.type.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.brand)
                .frame(width: 34, height: 34).background(Theme.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).font(.callout.weight(.semibold))
                Text("\(a.type.label) · erkannt an: \(d.recognitionSummary)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button("Bearbeiten") { draft = d; editing = true }.buttonStyle(.link)
            if !model.accountHasData(a) {
                Button { confirmDelete = a } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Konto entfernen")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

/// Formular für ein Konto.
struct AccountDraftForm: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: AccountDraft
    var onSave: () -> Void
    var onCancel: () -> Void

    static let types: [AccountType] = [.checking, .savings, .creditCard, .brokerage, .pillar3a, .vestedBenefits, .cash]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.id == nil ? "Neues Konto" : "Konto bearbeiten").font(.headline)
            // Kontoart
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                ForEach(Self.types, id: \.self) { t in
                    let selected = draft.type == t
                    Button {
                        draft.type = t
                        if !draft.nameEdited { draft.name = draft.suggestedName }
                    } label: {
                        Label(shortLabel(t), systemImage: t.symbol).font(.callout.weight(selected ? .semibold : .regular))
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background(selected ? Theme.brand : Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? Color.clear : Theme.cardBorder))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                if draft.type != .cash {
                    GridRow {
                        Text("Bank / Anbieter").gridColumnAlignment(.trailing)
                        HStack(spacing: 6) {
                            TextField("z. B. UBS, Viseca, Saxo", text: Binding(get: { draft.bank }, set: { draft.bank = $0; if !draft.nameEdited { draft.name = draft.suggestedName } }))
                                .textFieldStyle(.roundedBorder)
                            Menu {
                                ForEach(InstitutionSuggestions.names(for: draft.type), id: \.self) { n in
                                    Button(n) { draft.bank = n; if !draft.nameEdited { draft.name = draft.suggestedName } }
                                }
                            } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .help("Bekannte Banken und Anbieter")
                        }
                    }
                }
                GridRow {
                    Text("Dein Name für das Konto")
                    TextField("z. B. Lohnkonto, Ferienkonto, Visa Gold", text: Binding(get: { draft.name }, set: { draft.name = $0; draft.nameEdited = true }))
                        .textFieldStyle(.roundedBorder)
                }
                if draft.type == .creditCard {
                    GridRow {
                        Text("Letzte 4 Kartenziffern")
                        HStack {
                            TextField("1234", text: Binding(get: { draft.cardLast4 }, set: {
                                draft.cardLast4 = String($0.filter(\.isNumber).prefix(4))
                                if !draft.nameEdited { draft.name = draft.suggestedName }
                            }))
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                            Text("stehen auf jeder Abrechnung – so findet die App die richtige Karte").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else if draft.type != .cash {
                    GridRow {
                        Text("IBAN (optional)")
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("CH00 0000 0000 0000 0000 0", text: $draft.iban).textFieldStyle(.roundedBorder)
                            if !draft.ibanValid { Text("Bitte vollständige IBAN eingeben (oder leer lassen).").font(.caption).foregroundStyle(Theme.warning) }
                        }
                    }
                }
                GridRow {
                    Text("Hauptwährung")
                    Picker("", selection: $draft.currency) {
                        ForEach(["CHF", "EUR", "USD", "GBP"], id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 240)
                }
                if draft.type != .cash {
                    GridRow {
                        Text("Weitere Währungen")
                        HStack(spacing: 6) {
                            ForEach(["CHF", "EUR", "USD", "GBP", "JPY"].filter { $0 != draft.currency }, id: \.self) { c in
                                let on = draft.extraCurrencies.contains(c)
                                Button {
                                    if on { draft.extraCurrencies.remove(c) } else { draft.extraCurrencies.insert(c) }
                                } label: {
                                    Label(c, systemImage: on ? "checkmark.circle.fill" : "circle")
                                        .font(.callout.weight(on ? .semibold : .regular))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .foregroundStyle(on ? Color.white : Color.primary)
                                        .background(on ? Theme.brand : Theme.card, in: Capsule())
                                        .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.cardBorder))
                                }
                                .buttonStyle(.plain)
                            }
                            Text("z. B. Saxo mit USD-, EUR- und CHF-Guthaben").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !model.companies.isEmpty {
                    GridRow {
                        Text("Gehört")
                        Picker("", selection: $draft.owner) {
                            Text("mir privat").tag(EntityRef.person)
                            ForEach(model.companies) { Text($0.name).tag(EntityRef.company($0.id)) }
                        }
                        .labelsHidden().frame(width: 260)
                    }
                }
                GridRow(alignment: .top) {
                    Text("Erkennungswörter (optional)")
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("z. B. Kontonummer, „Sparkonto Ferien“, Kartenname", text: $draft.keywords).textFieldStyle(.roundedBorder)
                        Text("Wörter, die auf Auszügen oder Überweisungen dieses Kontos stehen. Komma trennt mehrere.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Abbrechen", action: onCancel)
                Spacer()
                Button(draft.id == nil ? "Konto anlegen" : "Speichern", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.isValid)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.brand.opacity(0.35)))
    }

    private func shortLabel(_ t: AccountType) -> String {
        switch t {
        case .checking: return "Privatkonto"
        case .savings: return "Sparkonto"
        case .creditCard: return "Kreditkarte"
        case .brokerage: return "Depot"
        case .pillar3a: return "Säule 3a"
        case .vestedBenefits: return "Freizügigkeit"
        case .cash: return "Bargeld"
        default: return t.label
        }
    }
}
