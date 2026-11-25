import SwiftUI
import FinanceCore
import FinanceStore

/// Was eine Buchung ist – in Alltagssprache. Bestimmt Art (und bei Geschenken die Kategorie).
enum WalkChoice: String, CaseIterable, Identifiable {
    case expense, advance, giftGiven, ownTransfer, cardPaid, pillar3a, depot
    case income, refund, repaid, giftReceived

    var id: String { rawValue }

    var title: String {
        switch self {
        case .expense: return "Ausgabe"
        case .advance: return "Ausgelegt"
        case .giftGiven: return "Geschenk"
        case .ownTransfer: return "Umbuchung"
        case .cardPaid: return "Kreditkarte bezahlt"
        case .pillar3a: return "Säule 3a"
        case .depot: return "Investiert"
        case .income: return "Einnahme"
        case .refund: return "Geld zurück"
        case .repaid: return "Rückzahlung"
        case .giftReceived: return "Geschenk erhalten"
        }
    }

    var subtitle: String {
        switch self {
        case .expense: return "Konsum – zählt im Budget"
        case .advance: return "für jemanden – kommt zurück, keine Ausgabe"
        case .giftGiven: return "an jemanden – zählt als Ausgabe"
        case .ownTransfer: return "zwischen eigenen Konten"
        case .cardPaid: return "Einkäufe zählen auf der Karte"
        case .pillar3a: return "Sparen – keine Ausgabe"
        case .depot: return "ins Depot – keine Ausgabe"
        case .income: return "Lohn, Verkauf, Zins …"
        case .refund: return "Rückerstattung, Anteil am Znacht – reduziert die Ausgabe"
        case .repaid: return "Person zahlt Ausgelegtes zurück – keine Einnahme"
        case .giftReceived: return "ausserordentlich – verfälscht den Lohn nicht"
        }
    }

    var icon: String {
        switch self {
        case .expense: return "cart.fill"
        case .advance: return "person.fill.and.arrow.left.and.arrow.right"
        case .giftGiven: return "gift.fill"
        case .ownTransfer: return "arrow.left.arrow.right"
        case .cardPaid: return "creditcard.fill"
        case .pillar3a: return "shield.lefthalf.filled"
        case .depot: return "chart.line.uptrend.xyaxis"
        case .income: return "banknote.fill"
        case .refund: return "arrow.uturn.backward.circle.fill"
        case .repaid: return "person.crop.circle.badge.checkmark"
        case .giftReceived: return "gift.fill"
        }
    }

    var kind: TransactionKind {
        switch self {
        case .expense, .giftGiven: return .expense
        case .advance: return .personalAdvance
        case .ownTransfer: return .internalTransfer
        case .cardPaid: return .creditCardSettlement
        case .pillar3a: return .pillar3aContribution
        case .depot: return .investmentTransfer
        case .income, .giftReceived: return .income
        case .refund: return .refund
        case .repaid: return .personalAdvanceRepaid
        }
    }

    var fixedCategory: String? {
        switch self {
        case .giftGiven: return "geschenke_gemacht"
        case .giftReceived: return "geschenk_erhalten"
        default: return nil
        }
    }

    var needsCategory: Bool { [.expense, .income, .refund].contains(self) }
    var isPerson: Bool { self == .advance || self == .repaid }

    static func options(outgoing: Bool) -> [WalkChoice] {
        outgoing ? [.expense, .advance, .giftGiven, .ownTransfer, .cardPaid, .pillar3a, .depot]
                 : [.income, .refund, .repaid, .giftReceived, .ownTransfer, .depot]
    }

    static func from(kind: TransactionKind, category: String?, outgoing: Bool) -> WalkChoice {
        switch kind {
        case .personalAdvance: return outgoing ? .advance : .repaid
        case .personalAdvanceRepaid: return .repaid
        case .internalTransfer: return .ownTransfer
        case .creditCardSettlement: return outgoing ? .cardPaid : .ownTransfer
        case .pillar3aContribution: return outgoing ? .pillar3a : .ownTransfer
        case .investmentTransfer: return .depot
        case .refund: return outgoing ? .expense : .refund
        case .income, .dividendReceived, .loanInterestReceived:
            if !outgoing && category == "geschenk_erhalten" { return .giftReceived }
            return outgoing ? .expense : .income
        default:
            if outgoing && category == "geschenke_gemacht" { return .giftGiven }
            return outgoing ? .expense : .income
        }
    }
}

/// Import-Durchsicht: jede Buchung kurz durchgehen, mit Vorschlag (Regel, Abgleich oder lokale KI).
struct ImportWalkthroughView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: WalkthroughSession
    var startAt: UUID? = nil

    struct Draft {
        var choice: WalkChoice
        var categoryID: String?
        var person: String
        var note: String
        var learn: Bool
        var suggestion: WalkSuggestion
        var touched = false
    }

    @State private var current: UUID?
    @State private var drafts: [UUID: Draft] = [:]
    @State private var aiCache: [UUID: WalkSuggestion] = [:]
    @State private var aiLoading: Set<UUID> = []
    @State private var noteBusy = false
    @State private var noteResult: String?
    @FocusState private var noteFocused: Bool

    private var items: [Transaction] { session.transactionIDs.compactMap { id in model.transactions.first { $0.id == id } } }
    private func isDone(_ t: Transaction) -> Bool { t.reviewStatus == .confirmed }

    var body: some View {
        let list = items
        let doneCount = list.filter(isDone).count
        VStack(spacing: 0) {
            header(list: list, done: doneCount)
            Divider()
            HStack(spacing: 0) {
                sidebar(list)
                    .frame(width: 330)
                Divider()
                Group {
                    if doneCount == list.count {
                        completion(list)
                    } else if let id = current, let t = list.first(where: { $0.id == id }) {
                        detail(t)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 1120, height: 780)
        .background(Theme.page)
        .onAppear {
            if current == nil { current = startAt ?? list.first(where: { !isDone($0) })?.id ?? list.first?.id }
            if let id = current, let t = list.first(where: { $0.id == id }) { prepare(t, list: list) }
        }
        .onChange(of: current) { _, id in
            noteResult = nil
            if let id, let t = items.first(where: { $0.id == id }) { prepare(t, list: items) }
        }
    }

    // MARK: Kopf

    private func header(list: [Transaction], done: Int) -> some View {
        let confident = list.filter { !isDone($0) && model.isConfident($0) }
        return HStack(spacing: 16) {
            Image(systemName: "list.bullet.rectangle.portrait.fill")
                .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Theme.brand, Theme.brandDeep], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Buchungen durchgehen").font(.title2.bold())
                Text("\(session.title) · \(list.count) Buchungen · Vorschlag prüfen, mit ⏎ übernehmen").foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(done) von \(list.count) erledigt").font(.callout.weight(.medium)).monospacedDigit()
                ProgressView(value: Double(done), total: Double(max(list.count, 1))).frame(width: 200).tint(Theme.brand)
            }
            if !confident.isEmpty {
                Button {
                    for t in confident { model.confirm(t, learn: false, alwaysUse: false, reason: "Import-Durchsicht: sicher erkannt") }
                    current = items.first(where: { !isDone($0) })?.id
                } label: { Label("\(confident.count) sichere übernehmen", systemImage: "checkmark.circle") }
                .help("Alle sicher erkannten Buchungen ohne offene Fragen auf einmal bestätigen")
            }
            Button(done == list.count ? "Fertig" : "Später") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
    }

    // MARK: Liste links

    private func sidebar(_ list: [Transaction]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(list) { t in
                        let selected = t.id == current
                        Button { current = t.id } label: {
                            HStack(spacing: 10) {
                                statusIcon(t)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(merchant(t)).font(.callout.weight(selected ? .semibold : .regular)).lineLimit(1)
                                    Text("\(t.bookingDate.swissFormatted) · \(listLabel(t))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                MoneyText(money: t.amount, flow: true).font(.callout)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(selected ? Theme.brand.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(t.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: current) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
        }
        .background(Theme.subtle.opacity(0.35))
    }

    @ViewBuilder private func statusIcon(_ t: Transaction) -> some View {
        if isDone(t) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.positive)
        } else if t.reviewStatus == .needsReview || !t.openQuestions.isEmpty {
            Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.warning)
        } else {
            Image(systemName: "circle").foregroundStyle(.secondary)
        }
    }

    private func listLabel(_ t: Transaction) -> String {
        if isDone(t) {
            let c = WalkChoice.from(kind: t.kind, category: t.categoryID, outgoing: t.amount.isNegative)
            return c.needsCategory ? model.categoryName(t.categoryID) : c.title
        }
        if t.openQuestions.contains(where: { $0.type == .voucher }) { return "Gutschein – wofür?" }
        if t.person != nil && t.reviewStatus == .needsReview { return "Person – wofür?" }
        if t.reviewStatus == .needsReview { return "unklar" }
        return model.categoryName(t.categoryID ?? t.suggestedCategoryID)
    }

    private func merchant(_ t: Transaction) -> String {
        if let p = t.person { return p }
        let c = t.counterparty.trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? t.purpose : c
    }

    // MARK: Detail rechts

    private func detail(_ t: Transaction) -> some View {
        let outgoing = t.amount.isNegative
        let draft = drafts[t.id] ?? makeDraft(t)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Buchung
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(merchant(t)).font(.system(size: 24, weight: .bold)).lineLimit(2)
                            Text([t.bookingDate.swissFormatted, model.account(t.accountID)?.name].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                            if !t.purpose.isEmpty && t.purpose != t.counterparty {
                                Text(t.purpose).font(.callout).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(t.amount.formatted(signed: true))
                                .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(outgoing ? Color.primary : Theme.positive)
                            Text(outgoing ? "Belastung" : "Gutschrift").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(t.openQuestions) { q in
                        Label(q.prompt, systemImage: "questionmark.bubble.fill")
                            .font(.callout).foregroundStyle(Theme.warning)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    suggestionBox(t, draft: draft)

                    // Was ist es?
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Was ist es?").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], spacing: 8) {
                            ForEach(WalkChoice.options(outgoing: outgoing)) { c in
                                choiceTile(c, selected: draft.choice == c) { update(t) { d in
                                    d.choice = c
                                    if let fixed = c.fixedCategory { d.categoryID = fixed }
                                    else if c.needsCategory, let cat = d.categoryID,
                                            model.category(cat)?.isIncome != (c.kind == .income) { d.categoryID = nil }
                                    if c.isPerson { d.learn = false }
                                } }
                            }
                        }
                    }

                    if draft.choice.needsCategory && draft.choice.fixedCategory == nil {
                        categoryPicker(t, draft: draft)
                    }
                    if draft.choice.isPerson {
                        personField(t, draft: draft)
                    }
                    noteField(t, draft: draft)
                }
                .padding(24)
            }
            Divider()
            footer(t, draft: draft)
        }
    }

    private func suggestionBox(_ t: Transaction, draft: Draft) -> some View {
        let s = draft.suggestion
        let choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative)
        let icon: String = {
            switch s.source {
            case .ai: return "sparkles"
            case .rule: return "brain.head.profile"
            case .pairing: return "link"
            case .note: return "text.quote"
            case .knowledge: return "lightbulb.fill"
            }
        }()
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(s.source == .ai ? Color.purple : Theme.brand)
                .frame(width: 32, height: 32)
                .background((s.source == .ai ? Color.purple : Theme.brand).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Vorschlag").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(s.source.rawValue).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Theme.subtle, in: Capsule())
                    if aiLoading.contains(t.id) {
                        ProgressView().controlSize(.mini)
                        Text("KI denkt nach …").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(choice.needsCategory && choice.fixedCategory == nil
                     ? "\(choice.title) · \(s.categoryID.map { model.categoryName($0) } ?? "Kategorie wählen")"
                     : choice.title)
                    .font(.headline)
                if !s.reason.isEmpty { Text(s.reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            ConfidenceBadge(confidence: s.confidence)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func choiceTile(_ c: WalkChoice, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: c.icon).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Theme.brand)
                    .frame(width: 30, height: 30)
                    .background(selected ? Color.white.opacity(0.2) : Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(c.subtitle).font(.caption2).lineLimit(2).fixedSize(horizontal: false, vertical: true).opacity(0.75)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(10)
            .frame(minHeight: 58)
            .background(selected ? Theme.brand : Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Color.clear : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryPicker(_ t: Transaction, draft: Draft) -> some View {
        let income = draft.choice == .income
        let ranked = model.rankedCategories(income: income, first: draft.suggestion.categoryID)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(draft.choice == .refund ? "Welche Ausgabe wird reduziert?" : "Kategorie").font(.headline)
                if draft.categoryID == nil { Text("bitte wählen").font(.caption).foregroundStyle(Theme.warning) }
            }
            FlowLayout(spacing: 6) {
                ForEach(ranked.prefix(12)) { c in
                    let selected = draft.categoryID == c.id
                    Button { update(t) { $0.categoryID = c.id } } label: {
                        Text(c.name).font(.callout.weight(selected ? .semibold : .regular)).lineLimit(1)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background(selected ? Theme.brand : Theme.card, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.cardBorder))
                    }
                    .buttonStyle(.plain)
                }
                if ranked.count > 12 {
                    Menu("Weitere …") {
                        ForEach(ranked.dropFirst(12)) { c in Button(c.name) { update(t) { $0.categoryID = c.id } } }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
        }
    }

    private func personField(_ t: Transaction, draft: Draft) -> some View {
        let key = PersonTransferDetector.key(draft.person)
        let open = PersonalAdvanceLedger.open(model.transactions.filter { $0.id != t.id }, asOf: t.bookingDate, currency: t.amount.currency)
            .first { $0.key == key }?.open ?? .zero(t.amount.currency)
        let after = draft.choice == .advance ? open + t.amount.magnitude : open - t.amount.magnitude
        return VStack(alignment: .leading, spacing: 6) {
            Text("Person").font(.headline)
            HStack {
                TextField("Name, z. B. Lisa Muster", text: Binding(get: { draft.person }, set: { v in update(t) { $0.person = v } }))
                    .textFieldStyle(.roundedBorder).frame(width: 280)
                if !draft.person.isEmpty {
                    if after.isPositive {
                        Label("\(draft.person) schuldet dir danach \(after.formatted())", systemImage: "person.badge.clock")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if after.isZero {
                        Label("Damit ist alles ausgeglichen", systemImage: "checkmark.seal.fill").font(.callout).foregroundStyle(Theme.positive)
                    } else {
                        Label("Mehr zurück als ausgelegt (\(after.magnitude.formatted())) – evtl. Anteil oder Geschenk?", systemImage: "exclamationmark.circle")
                            .font(.callout).foregroundStyle(Theme.warning)
                    }
                }
            }
        }
    }

    private func noteField(_ t: Transaction, draft: Draft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Was war das? (optional)").font(.headline)
            HStack {
                TextField("z. B. „Lebensmittelgutscheine“, „für Lisa ausgelegt“, „Anteil Znacht“", text: Binding(get: { draft.note }, set: { v in update(t) { $0.note = v } }))
                    .textFieldStyle(.roundedBorder)
                    .focused($noteFocused)
                    .onSubmit { interpret(t) }
                Button { interpret(t) } label: {
                    if noteBusy { ProgressView().controlSize(.small) } else { Label("Einordnen", systemImage: "sparkles") }
                }
                .disabled(draft.note.trimmingCharacters(in: .whitespaces).count < 3 || noteBusy)
            }
            if let r = noteResult { Text(r).font(.caption).foregroundStyle(.secondary) }
            Toggle("Für ähnliche Buchungen merken", isOn: Binding(get: { draft.learn }, set: { v in update(t) { $0.learn = v } }))
                .toggleStyle(.checkbox)
                .help(draft.choice.isPerson ? "Bei Personen meist nicht sinnvoll – jede Überweisung kann etwas anderes sein" : "Nächstes Mal wird diese Buchung automatisch so eingeordnet")
        }
    }

    private func footer(_ t: Transaction, draft: Draft) -> some View {
        let list = items
        let idx = list.firstIndex { $0.id == t.id } ?? 0
        let valid = !(draft.choice.needsCategory && draft.categoryID == nil)
        return HStack(spacing: 10) {
            Button { if idx > 0 { current = list[idx - 1].id } } label: { Label("Zurück", systemImage: "chevron.left") }
                .disabled(idx == 0)
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button { goNext(after: t.id, skipDone: false) } label: { Label("Überspringen", systemImage: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Spacer()
            if isDone(t) { Label("bereits bestätigt – Änderung möglich", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.positive) }
            Button {
                model.applyWalkDecision(t.id, kind: draft.choice.kind, categoryID: draft.choice.fixedCategory ?? draft.categoryID,
                                        person: draft.person, note: draft.note, learn: draft.learn)
                goNext(after: t.id, skipDone: true)
            } label: {
                Label("Übernehmen", systemImage: "return").frame(minWidth: 140)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }

    // MARK: Fertig

    private func completion(_ list: [Transaction]) -> some View {
        let expenses = list.filter { $0.kind.flowClass == .consumption }
        var byCategory: [String: Money] = [:]
        for t in expenses { byCategory[t.categoryID ?? "sonstiges", default: .zero(model.base)] += -t.amount }
        let advances = PersonalAdvanceLedger.open(model.transactions, asOf: model.today, currency: model.base)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("Alles eingeordnet", systemImage: "checkmark.seal.fill").font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.positive)
                Text("\(list.count) Buchungen bestätigt. Sie zählen ab jetzt in Budget und Auswertungen.").foregroundStyle(.secondary)
                if !byCategory.isEmpty {
                    Panel(title: "Ausgaben nach Kategorie") {
                        ForEach(byCategory.sorted { $0.value > $1.value }.prefix(8), id: \.key) { k, v in
                            HStack { Text(model.categoryName(k)); Spacer(); MoneyText(money: v) }
                        }
                    }
                }
                if !advances.isEmpty {
                    Panel(title: "Offen bei Personen", subtitle: "Ausgelegt, noch nicht zurückbezahlt") {
                        ForEach(advances) { a in
                            HStack { Text(a.person); Text("seit \(a.since.swissFormatted)").font(.caption).foregroundStyle(.secondary); Spacer(); MoneyText(money: a.open) }
                        }
                    }
                }
                HStack {
                    Button("Zum Budget") { model.selection = .budget; dismiss() }
                    Button("Fertig") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Logik

    private func makeDraft(_ t: Transaction) -> Draft {
        var s = model.baseSuggestion(for: t)
        if let ai = aiCache[t.id], s.source != .pairing, s.source != .rule { s = ai }
        let choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative)
        return Draft(choice: choice, categoryID: s.categoryID, person: s.person ?? "", note: t.notes,
                     learn: !choice.isPerson, suggestion: s)
    }

    private func isWeak(_ t: Transaction, _ s: WalkSuggestion) -> Bool {
        guard s.source != .pairing, s.source != .rule else { return false }
        return s.confidence != .high || !t.openQuestions.isEmpty || (WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative).needsCategory && s.categoryID == nil)
    }

    private func prepare(_ t: Transaction, list: [Transaction]) {
        if drafts[t.id] == nil { drafts[t.id] = makeDraft(t) }
        // KI für dieses und die zwei nächsten Elemente vorbereiten
        let idx = list.firstIndex { $0.id == t.id } ?? 0
        for item in list[idx..<min(idx + 3, list.count)] where !isDone(item) {
            let base = model.baseSuggestion(for: item)
            guard isWeak(item, base), aiCache[item.id] == nil, !aiLoading.contains(item.id), LocalAI.shared.availability.isAvailable else { continue }
            aiLoading.insert(item.id)
            Task {
                let s = await model.aiSuggestion(for: item)
                aiLoading.remove(item.id)
                guard let s else { return }
                aiCache[item.id] = s
                if var d = drafts[item.id], !d.touched {
                    d.suggestion = s
                    d.choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: item.amount.isNegative)
                    d.categoryID = s.categoryID ?? d.categoryID
                    drafts[item.id] = d
                }
            }
        }
    }

    private func update(_ t: Transaction, _ change: (inout Draft) -> Void) {
        var d = drafts[t.id] ?? makeDraft(t)
        change(&d)
        d.touched = true
        drafts[t.id] = d
    }

    private func interpret(_ t: Transaction) {
        guard let note = drafts[t.id]?.note, note.trimmingCharacters(in: .whitespaces).count >= 3 else { return }
        noteBusy = true
        Task {
            if let s = await model.interpretNote(note, for: t) {
                update(t) { d in
                    d.suggestion = s
                    d.choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative)
                    if let c = s.categoryID { d.categoryID = c }
                    if d.choice.isPerson { d.learn = false }
                }
                noteResult = s.reason
            } else {
                noteResult = "Konnte die Notiz nicht eindeutig zuordnen – bitte oben die Art und Kategorie wählen."
            }
            noteBusy = false
        }
    }

    private func goNext(after id: UUID, skipDone: Bool) {
        let list = items
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let ordered = Array(list[(idx + 1)...]) + Array(list[..<idx])
        current = (skipDone ? ordered.first { !isDone($0) } : ordered.first)?.id ?? id
    }
}

/// Zeilenumbrechende Anordnung (für Kategorie-Chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width && x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, s.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}
