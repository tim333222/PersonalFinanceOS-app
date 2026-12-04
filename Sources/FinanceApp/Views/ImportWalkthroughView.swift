import SwiftUI
import FinanceCore
import FinanceStore

/// Was eine Buchung ist – in Alltagssprache. Bestimmt die Art (und bei Cashback die Kategorie).
enum WalkChoice: String, CaseIterable, Identifiable {
    case expense, income, refund, cashback
    case ownTransfer, cardPaid, advance, repaid, companyAdvance, companyRepaid, ignore, keep
    case pillar3a, depot

    var id: String { rawValue }

    /// Oberste Auswahl: fünf verständliche Gruppen statt einer langen Liste.
    enum Group: String, CaseIterable, Identifiable {
        case spend, earn, back, neutral, save
        var id: String { rawValue }

        var title: String {
            switch self {
            case .spend: return "Ausgabe"
            case .earn: return "Einnahme"
            case .back: return "Geld zurück"
            case .neutral: return "Neutral"
            case .save: return "Sparen & Anlegen"
            }
        }

        var subtitle: String {
            switch self {
            case .spend: return "Konsum – zählt im Budget"
            case .earn: return "Lohn, Verkauf, Zins …"
            case .back: return "Retoure, Anteil, Cashback"
            case .neutral: return "Umbuchung, Auslage, GmbH"
            case .save: return "Säule 3a oder Depot"
            }
        }

        var icon: String {
            switch self {
            case .spend: return "cart.fill"
            case .earn: return "banknote.fill"
            case .back: return "arrow.uturn.backward.circle.fill"
            case .neutral: return "equal.circle.fill"
            case .save: return "chart.line.uptrend.xyaxis"
            }
        }

        var tint: Color {
            switch self {
            case .spend: return Theme.brand
            case .earn: return Theme.positive
            case .back: return Color.teal
            case .neutral: return Color.gray
            case .save: return Color.indigo
            }
        }

        static func options(outgoing: Bool) -> [Group] {
            outgoing ? [.spend, .neutral, .save] : [.earn, .back, .neutral, .save]
        }

        func choices(outgoing: Bool, includeKeep: Bool) -> [WalkChoice] {
            switch self {
            case .spend: return [.expense]
            case .earn: return [.income]
            case .back: return [.refund, .cashback]
            case .neutral:
                let base: [WalkChoice] = outgoing
                    ? [.ownTransfer, .cardPaid, .advance, .repaid, .companyAdvance, .ignore]
                    : [.ownTransfer, .cardPaid, .repaid, .companyRepaid, .advance, .ignore]
                return includeKeep ? [.keep] + base : base
            case .save: return outgoing ? [.pillar3a, .depot] : [.depot]
            }
        }
    }

    var group: Group {
        switch self {
        case .expense: return .spend
        case .income: return .earn
        case .refund, .cashback: return .back
        case .ownTransfer, .cardPaid, .advance, .repaid, .companyAdvance, .companyRepaid, .ignore, .keep: return .neutral
        case .pillar3a, .depot: return .save
        }
    }

    var title: String {
        switch self {
        case .expense: return "Ausgabe"
        case .income: return "Einnahme"
        case .refund: return "Rückerstattung"
        case .cashback: return "Cashback"
        case .ownTransfer: return "Umbuchung"
        case .cardPaid: return "Transfer an Kreditkarte"
        case .advance: return "Für jemanden ausgelegt"
        case .repaid: return "Rückzahlung Person"
        case .companyAdvance: return "Für GmbH bezahlt"
        case .companyRepaid: return "Rückerstattung GmbH"
        case .ignore: return "Zählt nicht"
        case .keep: return "Wie erkannt"
        case .pillar3a: return "Säule 3a"
        case .depot: return "Depot"
        }
    }

    var subtitle: String {
        switch self {
        case .expense: return "Konsum – zählt im Budget der gewählten Kategorie."
        case .income: return "Zählt als Einnahme."
        case .refund: return "Retoure, Anteil am Znacht, Rückerstattung – macht die Ausgabe der gewählten Kategorie kleiner."
        case .cashback: return "Wird anteilig auf alle Käufe dieser Abrechnung verteilt – jeder Kauf wird etwas günstiger."
        case .ownTransfer: return "Zwischen eigenen Konten (z. B. Revolut aufgeladen, aufs Sparkonto) – weder Ausgabe noch Einnahme."
        case .cardPaid: return "Kreditkartenrechnung bezahlt (Bankkonto → Karte) – interner Transfer, keine Ausgabe. Die einzelnen Käufe werden aus der Kreditkartenabrechnung eingelesen und dort gezählt."
        case .advance: return "Für eine Person bezahlt – kommt zurück, ist darum keine Ausgabe."
        case .repaid: return "Ausgelegtes Geld kommt zurück (oder du zahlst zurück) – keine Einnahme, keine Ausgabe."
        case .companyAdvance: return "Für deine GmbH vorausbezahlt – neutral, bis die GmbH es zurückerstattet."
        case .companyRepaid: return "Die GmbH erstattet Auslagen oder Spesen zurück – neutral, keine Einnahme."
        case .ignore: return "Zählt nirgends – z. B. Korrektur oder Geld hin und zurück."
        case .keep: return "Die erkannte Art bleibt (z. B. Darlehen oder Kapitaleinlage)."
        case .pillar3a: return "Einzahlung in die Säule 3a – Vermögen, keine Ausgabe."
        case .depot: return "Ein- oder Auszahlung Depot – Vermögen, keine Ausgabe."
        }
    }

    var icon: String {
        switch self {
        case .expense: return "cart.fill"
        case .income: return "banknote.fill"
        case .refund: return "arrow.uturn.backward.circle.fill"
        case .cashback: return "percent"
        case .ownTransfer: return "arrow.left.arrow.right"
        case .cardPaid: return "creditcard.fill"
        case .advance: return "person.fill.and.arrow.left.and.arrow.right"
        case .repaid: return "person.crop.circle.badge.checkmark"
        case .companyAdvance: return "briefcase.fill"
        case .companyRepaid: return "briefcase.circle.fill"
        case .ignore: return "minus.circle"
        case .keep: return "checkmark.seal"
        case .pillar3a: return "shield.lefthalf.filled"
        case .depot: return "chart.line.uptrend.xyaxis"
        }
    }

    /// Art der Buchung (bei `.keep` bleibt die bisherige Art – siehe Draft).
    var kind: TransactionKind {
        switch self {
        case .expense: return .expense
        case .income: return .income
        case .refund, .cashback: return .refund
        case .ownTransfer, .ignore: return .internalTransfer
        case .cardPaid: return .creditCardSettlement
        case .advance, .companyAdvance: return .personalAdvance
        case .repaid, .companyRepaid: return .personalAdvanceRepaid
        case .keep: return .unclassified
        case .pillar3a: return .pillar3aContribution
        case .depot: return .investmentTransfer
        }
    }

    var fixedCategory: String? { self == .cashback ? CashbackAllocator.categoryID : nil }
    var needsCategory: Bool { self == .expense || self == .income || self == .refund }
    var isPerson: Bool { self == .advance || self == .repaid }
    var isCompany: Bool { self == .companyAdvance || self == .companyRepaid }

    /// Arten, die die Durchsicht nicht selbst anbietet (Darlehen, Einlage …) – bleiben unverändert.
    static let keptKinds: Set<TransactionKind> = [.loanGranted, .loanRepaymentReceived, .loanInterestReceived, .loanTaken,
                                                  .loanRepaymentPaid, .loanInterestPaid, .capitalContribution, .dividendReceived, .tax]

    static func from(kind: TransactionKind, category: String?, outgoing: Bool, companyPerson: Bool) -> WalkChoice {
        if keptKinds.contains(kind) { return .keep }
        switch kind {
        case .expense: return outgoing ? .expense : .refund
        case .income: return outgoing ? .expense : .income
        case .refund:
            if category == CashbackAllocator.categoryID { return outgoing ? .expense : .cashback }
            return outgoing ? .expense : .refund
        case .personalAdvance:
            return companyPerson ? (outgoing ? .companyAdvance : .companyRepaid) : (outgoing ? .advance : .repaid)
        case .personalAdvanceRepaid:
            return companyPerson ? (outgoing ? .companyAdvance : .companyRepaid) : .repaid
        case .internalTransfer: return .ownTransfer
        case .creditCardSettlement: return .cardPaid
        case .pillar3aContribution: return outgoing ? .pillar3a : .ownTransfer
        case .investmentTransfer: return .depot
        default: return outgoing ? .expense : .income
        }
    }
}

/// Buchungen bestätigen: jede Buchung kurz durchgehen – mit klarem Vorschlag, einem Tastendruck zum Bestätigen
/// und sofortigem Lernen aus jeder Entscheidung.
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
        var suggestion: WalkSuggestion
        /// Ursprüngliche Art, falls die Durchsicht sie nicht selbst anbietet (Darlehen …).
        var keptKind: TransactionKind?
        var touched = false
    }

    @State private var current: UUID?
    /// Unterdialoge direkt in der Durchsicht (ein Blatt über dem Blatt).
    @State private var splitting: Transaction?
    @State private var timing: Transaction?
    @State private var drafts: [UUID: Draft] = [:]
    @State private var aiCache: [UUID: WalkSuggestion] = [:]
    @State private var aiLoading: Set<UUID> = []
    @State private var noteBusy = false
    @State private var noteResult: String?
    @State private var showNote = false
    @State private var categorySearch = ""
    @State private var showAllCategories = false
    @State private var showNewCategory = false
    @State private var newCategoryName = ""
    @State private var newCategoryGroup: CategoryGroup = .sonstiges
    @State private var onlyOpen = false
    @State private var learnedToast: String?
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
                queue(list)
                    .frame(width: 320)
                Divider()
                Group {
                    if !list.isEmpty && doneCount == list.count && current == nil {
                        completion(list)
                    } else if let id = current, let t = list.first(where: { $0.id == id }) {
                        detail(t, list: list)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, idealWidth: 1140, minHeight: 620, idealHeight: 800)
        .background(Theme.page)
        .onAppear {
            if current == nil { current = startAt ?? list.first(where: { !isDone($0) })?.id }
            if let id = current, let t = list.first(where: { $0.id == id }) { prepare(t, list: list) }
        }
        .onChange(of: current) { _, id in
            noteResult = nil
            showNewCategory = false
            categorySearch = ""
            showAllCategories = false
            if let id, let t = items.first(where: { $0.id == id }) {
                showNote = !t.notes.isEmpty
                prepare(t, list: items)
            }
        }
    }

    // MARK: Kopf

    private func header(list: [Transaction], done: Int) -> some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Buchungen bestätigen").font(.title2.bold())
                Text(session.title).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 5) {
                Text(done == list.count ? "Alle \(list.count) bestätigt" : "\(done) von \(list.count) bestätigt")
                    .font(.callout.weight(.medium)).monospacedDigit()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.subtle)
                        Capsule().fill(Theme.brand)
                            .frame(width: max(6, geo.size.width * CGFloat(done) / CGFloat(max(list.count, 1))))
                    }
                }
                .frame(width: 220, height: 6)
            }
            Button(done == list.count ? "Fertig" : "Später weitermachen") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
    }

    // MARK: Liste links

    private func queue(_ list: [Transaction]) -> some View {
        let shown = onlyOpen ? list.filter { !isDone($0) || $0.id == current } : list
        return VStack(spacing: 0) {
            Picker("", selection: $onlyOpen) {
                Text("Alle (\(list.count))").tag(false)
                Text("Offen (\(list.filter { !isDone($0) }.count))").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { t in queueRow(t) }
                    }
                    .padding(8)
                }
                .onChange(of: current) { _, id in if let id { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } } }
            }
        }
        .background(Theme.subtle.opacity(0.35))
    }

    private func queueRow(_ t: Transaction) -> some View {
        let selected = t.id == current
        let draft = drafts[t.id]
        let category = model.category(draft?.categoryID ?? (isDone(t) ? t.categoryID : nil) ?? t.categoryID ?? t.suggestedCategoryID)
        return Button { current = t.id } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    CategoryAvatar(category: category, systemImage: rowIcon(t, category: category), tint: rowTint(t, category: category), size: 30)
                    if isDone(t) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.positive).background(Circle().fill(Theme.card))
                            .offset(x: 4, y: 4)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.displayMerchant).font(.callout.weight(selected ? .semibold : .regular)).lineLimit(1)
                    Text("\(t.bookingDate.swissFormatted) · \(rowLabel(t))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                MoneyText(money: t.amount, flow: true).font(.callout)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(selected ? Theme.brand.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(t.id)
    }

    private func rowIcon(_ t: Transaction, category: FinanceCategory?) -> String? {
        let choice = drafts[t.id]?.choice ?? WalkChoice.from(kind: isDone(t) ? t.kind : (t.suggestedKind ?? t.kind), category: t.categoryID,
                                                              outgoing: t.amount.isNegative, companyPerson: model.isCompanyPerson(t.person))
        if choice.needsCategory, category != nil { return nil }
        if !isDone(t) && t.reviewStatus == .needsReview && category == nil { return "questionmark" }
        return choice.icon
    }

    private func rowTint(_ t: Transaction, category: FinanceCategory?) -> Color? {
        if !isDone(t) && t.reviewStatus == .needsReview && category == nil { return Theme.warning }
        return category == nil ? Color.gray : nil
    }

    private func rowLabel(_ t: Transaction) -> String {
        if let d = drafts[t.id], d.touched || isDone(t) {
            return d.choice.needsCategory ? model.categoryName(d.categoryID) : d.choice.title
        }
        if isDone(t) {
            let c = WalkChoice.from(kind: t.kind, category: t.categoryID, outgoing: t.amount.isNegative, companyPerson: model.isCompanyPerson(t.person))
            return c.needsCategory ? model.categoryName(t.categoryID) : c.title
        }
        if t.openQuestions.contains(where: { $0.type == .voucher }) { return "Gutschein – wofür?" }
        if t.person != nil && t.reviewStatus == .needsReview { return "Person – wofür?" }
        if let c = t.categoryID ?? t.suggestedCategoryID { return model.categoryName(c) }
        return t.reviewStatus == .needsReview ? "neu – bitte einordnen" : (t.suggestedKind ?? t.kind).label
    }

    // MARK: Detail

    private func detail(_ t: Transaction, list: [Transaction]) -> some View {
        let outgoing = t.amount.isNegative
        let draft = drafts[t.id] ?? makeDraft(t)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    transactionCard(t, draft: draft)
                    if TransactionSplitter.isValid(t) {
                        splitSummary(t)
                    } else {
                        suggestionStrip(t, draft: draft)
                        groupPicker(t, draft: draft, outgoing: outgoing)
                        choiceDetails(t, draft: draft, outgoing: outgoing)
                        splitHint(t)
                    }
                    timingRow(t, draft: draft)
                    noteSection(t, draft: draft)
                }
                .padding(24)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer(t, draft: draft, list: list)
        }
        .background(shortcutButtons(t, draft: draft))
        .sheet(item: $splitting) { SplitSheet(transaction: $0) }
        .sheet(item: $timing) { TimingSheet(transaction: $0) }
    }

    private func transactionCard(_ t: Transaction, draft: Draft) -> some View {
        let outgoing = t.amount.isNegative
        let category = draft.choice.needsCategory ? model.category(draft.categoryID) : nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                CategoryAvatar(category: category, systemImage: category == nil ? draft.choice.icon : nil,
                               tint: category == nil ? draft.choice.group.tint : nil, size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.displayMerchant).font(.system(size: 25, weight: .bold)).lineLimit(2)
                    Text([t.bookingDate.swissFormatted, model.account(t.accountID)?.name].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(t.amount.formatted(signed: true))
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(outgoing ? Color.primary : Theme.positive)
                    if let original = t.originalAmount, original.currency != t.amount.currency {
                        Text(original.formatted()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text(outgoing ? "Belastung" : "Gutschrift").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if t.rawText.caseInsensitiveCompare(t.displayMerchant) != .orderedSame {
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext").font(.caption2)
                    Text(t.rawText).lineLimit(2).textSelection(.enabled)
                }
                .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(20)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func suggestionStrip(_ t: Transaction, draft: Draft) -> some View {
        let s = draft.suggestion
        let outgoing = t.amount.isNegative
        let suggested = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: outgoing, companyPerson: model.isCompanyPerson(s.person))
        let changed = draft.touched && (draft.choice != suggested || (suggested.needsCategory && draft.categoryID != s.categoryID))
        let learned = model.learnedCount(for: t)
        let (icon, tint): (String, Color) = {
            switch s.source {
            case .ai: return ("sparkles", Color.purple)
            case .rule: return ("brain.head.profile", Theme.brand)
            case .pairing: return ("link", Theme.brand)
            case .note: return ("text.quote", Theme.brand)
            case .knowledge: return ("lightbulb.fill", Theme.gold)
            case .confirmed: return ("checkmark.seal.fill", Theme.positive)
            case .fresh: return ("questionmark.circle.fill", Theme.warning)
            }
        }()
        let headline: String = {
            if s.source == .fresh { return "Neuer Händler – bitte einmal einordnen" }
            if suggested.needsCategory { return "\(suggested.title) · \(s.categoryID.map { model.categoryName($0) } ?? "Kategorie wählen")" }
            if suggested.isPerson, let p = s.person { return "\(suggested.title) · \(p)" }
            return suggested.title
        }()
        let questions = t.reviewStatus == .confirmed ? [] : t.openQuestions.filter { $0.type != .category && $0.type != .recurrence }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(s.source == .confirmed ? "Bestätigt" : "Vorschlag").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if s.source != .confirmed {
                        Text(learned > 0 ? "Gelernt · \(learned)× bestätigt" : s.source.rawValue)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(tint.opacity(0.13), in: Capsule())
                            .foregroundStyle(tint)
                    }
                    if aiLoading.contains(t.id) {
                        ProgressView().controlSize(.mini)
                        Text("Lokale KI denkt mit …").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(headline).font(.headline)
                if !s.reason.isEmpty && s.source != .confirmed {
                    Text(s.reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(questions) { q in
                    Label(q.prompt, systemImage: "questionmark.bubble.fill")
                        .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if changed {
                Button("Vorschlag übernehmen") { resetToSuggestion(t) }
                    .buttonStyle(.link).font(.caption)
            } else if s.source != .confirmed && s.source != .fresh {
                confidenceDots(s.confidence)
            }
        }
        .padding(14)
        .background(Theme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }

    private func confidenceDots(_ c: Confidence) -> some View {
        let level: Int = c == .high ? 3 : (c == .medium ? 2 : 1)
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i < level ? Theme.brand : Theme.subtle).frame(width: 14, height: 5)
                }
            }
            Text(c == .high ? "sicher" : (c == .medium ? "wahrscheinlich" : "unsicher")).font(.caption2).foregroundStyle(.secondary)
        }
    }

    // MARK: Auswahl

    private func groupPicker(_ t: Transaction, draft: Draft, outgoing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Was ist es?").font(.headline)
            HStack(spacing: 8) {
                ForEach(WalkChoice.Group.options(outgoing: outgoing)) { g in
                    groupTile(g, selected: draft.choice.group == g) { select(group: g, for: t, outgoing: outgoing) }
                }
            }
        }
    }

    private func groupTile(_ g: WalkChoice.Group, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: g.icon).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : g.tint)
                Text(g.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(g.subtitle).font(.caption2).lineLimit(2).fixedSize(horizontal: false, vertical: true).opacity(0.75)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(selected ? g.tint : Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Color.clear : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func choiceDetails(_ t: Transaction, draft: Draft, outgoing: Bool) -> some View {
        let choices = draft.choice.group.choices(outgoing: outgoing, includeKeep: draft.keptKind != nil)
        if choices.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 6) {
                    ForEach(choices) { c in
                        choiceChip(c, title: c == .keep ? (draft.keptKind?.label ?? c.title) : c.title, selected: draft.choice == c) {
                            update(t) { d in
                                d.choice = c
                                if let fixed = c.fixedCategory { d.categoryID = fixed } else if !c.needsCategory { d.categoryID = nil }
                            }
                        }
                    }
                }
                Text(draft.choice.subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if draft.choice != .expense && draft.choice != .income {
            Text(draft.choice.subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }

        if draft.choice.needsCategory {
            categorySection(t, draft: draft)
        }
        if draft.choice.isPerson {
            personField(t, draft: draft)
        }
        if draft.choice.isCompany {
            companyInfo(t, draft: draft)
        }
        if draft.choice == .cashback {
            cashbackInfo(t)
        }
    }

    private func choiceChip(_ c: WalkChoice, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: c.icon)
                .font(.callout.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? c.group.tint : Theme.card, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.cardBorder))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(c.subtitle)
    }

    // MARK: Kategorien

    private func quickCategories(_ t: Transaction, draft: Draft) -> [FinanceCategory] {
        let income = draft.choice == .income
        return Array(model.rankedCategories(income: income, first: draft.suggestion.categoryID).prefix(9))
    }

    private func categorySection(_ t: Transaction, draft: Draft) -> some View {
        let income = draft.choice == .income
        let all = model.rankedCategories(income: income, first: nil)
        let quick = quickCategories(t, draft: draft)
        let query = TextNormalizer.normalize(categorySearch)
        let filtered = query.isEmpty ? all : all.filter { TextNormalizer.normalize($0.name).contains(query) || TextNormalizer.normalize($0.group.label).contains(query) }
        let columns = [GridItem(.adaptive(minimum: 210), spacing: 8)]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(draft.choice == .refund ? "Welche Ausgabe wird kleiner?" : "Kategorie").font(.headline)
                if draft.categoryID == nil { Text("bitte wählen").font(.caption.weight(.medium)).foregroundStyle(Theme.warning) }
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Kategorie suchen", text: $categorySearch).textFieldStyle(.plain)
                    if !categorySearch.isEmpty {
                        Button { categorySearch = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .frame(width: 210)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.cardBorder))
            }
            if query.isEmpty && !showAllCategories {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(quick.enumerated()), id: \.element.id) { i, c in
                        categoryTile(c, selected: draft.categoryID == c.id, shortcut: i + 1) { pick(c, for: t) }
                    }
                }
                if all.count > quick.count {
                    Button { withAnimation(.easeOut(duration: 0.15)) { showAllCategories = true } } label: {
                        Label("Alle \(all.count) Kategorien anzeigen", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.link).font(.callout)
                }
            } else {
                let groups = CategoryGroup.allCases.filter { g in filtered.contains { $0.group == g } }
                ForEach(groups, id: \.self) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).tracking(0.6)
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(filtered.filter { $0.group == g }.sorted { $0.name < $1.name }) { c in
                                categoryTile(c, selected: draft.categoryID == c.id, shortcut: nil) { pick(c, for: t) }
                            }
                        }
                    }
                }
                if filtered.isEmpty && !showNewCategory {
                    Button {
                        newCategoryName = categorySearch.trimmingCharacters(in: .whitespaces)
                        newCategoryGroup = model.category(draft.categoryID)?.group ?? .sonstiges
                        showNewCategory = true
                    } label: { Label("„\(categorySearch)“ als neue Kategorie anlegen", systemImage: "plus.circle.fill") }
                    .buttonStyle(.link).font(.callout)
                }
                if query.isEmpty {
                    Button("Weniger anzeigen") { withAnimation(.easeOut(duration: 0.15)) { showAllCategories = false } }
                        .buttonStyle(.link).font(.callout)
                }
            }
            newCategoryRow(t, income: income, draft: draft)
        }
    }

    /// Eigene Kategorie direkt hier anlegen und gleich wählen.
    @ViewBuilder private func newCategoryRow(_ t: Transaction, income: Bool, draft: Draft) -> some View {
        if showNewCategory {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill").foregroundStyle(Theme.brand)
                TextField("Name der neuen Kategorie, z. B. Hund, Velo, Weiterbildung", text: $newCategoryName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { createCategory(for: t, income: income) }
                if !income {
                    Picker("", selection: $newCategoryGroup) {
                        ForEach(CategoryGroup.allCases.filter { $0 != .einkommen && $0 != .geschaeft }, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().frame(width: 190)
                    .help("Gruppe im Budget")
                }
                Button("Anlegen und wählen") { createCategory(for: t, income: income) }
                    .disabled(newCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button { showNewCategory = false; newCategoryName = "" } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
            }
            .padding(10)
            .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Button {
                newCategoryName = ""
                newCategoryGroup = model.category(draft.categoryID)?.group ?? .sonstiges
                showNewCategory = true
            } label: { Label("Eigene Kategorie anlegen", systemImage: "plus.circle") }
            .buttonStyle(.link).font(.callout)
        }
    }

    private func createCategory(for t: Transaction, income: Bool) {
        if let c = model.createCategory(name: newCategoryName, group: newCategoryGroup, isIncome: income) {
            showNewCategory = false
            newCategoryName = ""
            categorySearch = ""
            pick(c, for: t)
        }
    }

    private func categoryTile(_ c: FinanceCategory, selected: Bool, shortcut: Int?, action: @escaping () -> Void) -> some View {
        let color = CategoryStyle.color(c)
        return Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: CategoryStyle.icon(c)).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : color)
                    .frame(width: 26, height: 26)
                    .background(selected ? Color.white.opacity(0.22) : color.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(c.name).font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(2).truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let n = shortcut {
                    Text("⌘\(n)").font(.caption2.monospaced()).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 9).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? color : Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Color.clear : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(c.name)
    }

    // MARK: Personen, GmbH, Cashback

    private func personField(_ t: Transaction, draft: Draft) -> some View {
        let key = PersonTransferDetector.key(draft.person)
        let open = PersonalAdvanceLedger.open(model.transactions.filter { $0.id != t.id }, asOf: t.bookingDate, currency: t.amount.currency)
            .first { $0.key == key }?.open ?? .zero(t.amount.currency)
        let lending = draft.choice == .advance
        let after = lending ? open + t.amount.magnitude : open - t.amount.magnitude
        return VStack(alignment: .leading, spacing: 6) {
            Text("Person").font(.headline)
            HStack(spacing: 12) {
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

    private func companyInfo(_ t: Transaction, draft: Draft) -> some View {
        let name = model.companyAdvanceName
        let key = PersonTransferDetector.key(name)
        let open = PersonalAdvanceLedger.open(model.transactions.filter { $0.id != t.id }, asOf: t.bookingDate, currency: t.amount.currency)
            .first { $0.key == key }?.open ?? .zero(t.amount.currency)
        let after = draft.choice == .companyAdvance ? open + t.amount.magnitude : open - t.amount.magnitude
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "briefcase.fill").foregroundStyle(Color.brown)
                .frame(width: 30, height: 30)
                .background(Color.brown.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(after.isPositive ? "\(name) schuldet dir danach \(after.formatted())"
                     : (after.isZero ? "Damit sind alle Auslagen für \(name) zurückerstattet" : "Mehr erstattet als ausgelegt (\(after.magnitude.formatted()))"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(after.isNegative ? Theme.warning : Color.primary)
                Text("Zählt weder als Ausgabe noch als Einnahme. Offene Auslagen erscheinen im Vermögen unter „Ausgelegt für andere“.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func cashbackInfo(_ t: Transaction) -> some View {
        var probe = t
        probe.kind = .refund
        probe.categoryID = CashbackAllocator.categoryID
        let basis = CashbackAllocator.basis(for: probe, in: model.transactions)
        let total = Money.sum(basis.map(\.amount.magnitude), currency: t.amount.currency)
        let percent = total.minorUnits > 0 ? Double(t.amount.minorUnits) / Double(total.minorUnits) * 100 : 0
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "percent").foregroundStyle(Color.teal)
                .frame(width: 30, height: 30)
                .background(Color.teal.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                if basis.isEmpty {
                    Text("Noch keine Käufe dieser Abrechnung bestätigt").font(.callout.weight(.semibold))
                    Text("Sobald die Käufe bestätigt sind, wird der Cashback automatisch anteilig auf sie verteilt.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Verteilt auf \(basis.count) Käufe über \(total.formatted()) – je ca. \(String(format: "%.1f", percent)) % günstiger")
                        .font(.callout.weight(.semibold))
                    Text("Die Gutschrift erscheint nicht als Einnahme; jede Kategorie wird um ihren Anteil entlastet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    // MARK: Notiz

    /// In welchem Monat zählt die Buchung? Standard: Monat, in dem sie stattfand. Verteilen z. B. für eine 3a-Jahreseinzahlung.
    @ViewBuilder private func timingRow(_ t: Transaction, draft: Draft) -> some View {
        if [WalkChoice.pillar3a, .depot, .expense, .income].contains(draft.choice) {
            let current = model.transactions.first { $0.id == t.id } ?? t
            let month = current.economicDate.yearMonth
            let spread: ServicePeriod? = current.servicePeriodManual == true ? current.servicePeriod : nil
            let saving = draft.choice == .pillar3a || draft.choice == .depot
            HStack(spacing: 8) {
                Image(systemName: "calendar").foregroundStyle(Theme.brand)
                if let p = spread {
                    Text("Verteilt auf \(p.start.yearMonth.displayName) – \(p.end.yearMonth.displayName) (\(p.start.yearMonth.months(until: p.end.yearMonth) + 1) Monate)")
                        .font(.callout.weight(.medium))
                } else {
                    Text("Zählt im \(month.displayName)").font(.callout.weight(.medium))
                }
                Menu(saving ? "Auf Monate verteilen" : "Anders zuordnen") {
                    Button("Nur im \(month.displayName)") { setSpread(current, months: 1) }
                    ForEach([2, 3, 4, 6, 12], id: \.self) { n in
                        Button("Auf \(n) Monate ab \(month.displayName) (je ca. \(current.amount.magnitude.allocate(weights: Array(repeating: Decimal(1), count: n)).first?.formatted() ?? ""))") {
                            setSpread(current, months: n)
                        }
                    }
                    Divider()
                    Button("Selbst festlegen …") { timing = current }
                }
                .menuStyle(.borderlessButton).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Theme.subtle.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if saving && spread == nil && current.amount.magnitude.minorUnits >= 50_000 {
                Text("Grössere Einzahlung? Verteile sie auf mehrere Monate – dann ist dein Sparziel jeden Monat erfüllt statt einmal übererfüllt.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func setSpread(_ t: Transaction, months n: Int) {
        var c = t
        let m = t.economicDate.yearMonth
        if n <= 1 {
            c.servicePeriod = nil
            c.budgetMonthOverride = nil
        } else {
            c.servicePeriod = ServicePeriod(start: m.firstDay, end: m.adding(n - 1).lastDay)
        }
        c.servicePeriodManual = true
        model.update(c, reason: n <= 1 ? "Zählt im \(m.displayName)" : "Verteilt auf \(n) Monate ab \(m.displayName)")
    }

    @ViewBuilder private func noteSection(_ t: Transaction, draft: Draft) -> some View {
        if showNote {
            VStack(alignment: .leading, spacing: 6) {
                Text("Was war das?").font(.headline)
                HStack {
                    TextField("z. B. „für die GmbH bezahlt“, „Lebensmittelgutscheine“, „Anteil Znacht“",
                              text: Binding(get: { draft.note }, set: { v in update(t) { $0.note = v } }))
                        .textFieldStyle(.roundedBorder)
                        .focused($noteFocused)
                        .onSubmit { interpret(t) }
                    Button { interpret(t) } label: {
                        if noteBusy { ProgressView().controlSize(.small) } else { Label("Einordnen", systemImage: "sparkles") }
                    }
                    .disabled(draft.note.trimmingCharacters(in: .whitespaces).count < 3 || noteBusy)
                }
                if let r = noteResult { Text(r).font(.caption).foregroundStyle(.secondary) }
            }
        } else {
            Button { showNote = true; noteFocused = true } label: { Label("Notiz hinzufügen – die App ordnet danach ein", systemImage: "text.bubble") }
                .buttonStyle(.link).font(.callout)
        }
    }

    // MARK: Fuss

    private func footer(_ t: Transaction, draft: Draft, list: [Transaction]) -> some View {
        let idx = list.firstIndex { $0.id == t.id } ?? 0
        let valid = !(draft.choice.needsCategory && draft.categoryID == nil)
        return HStack(spacing: 10) {
            Button { if idx > 0 { current = list[idx - 1].id } } label: { Image(systemName: "chevron.left") }
                .disabled(idx == 0)
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .help("Vorherige (⌘←)")
            Button { goNext(after: t.id, skipDone: false) } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .help("Nächste (⌘→)")
            if let toast = learnedToast {
                Label(toast, systemImage: "brain.head.profile")
                    .font(.caption.weight(.medium)).foregroundStyle(Theme.brand)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.subtle, in: Capsule())
                    .lineLimit(1)
                    .transition(.opacity)
            }
            Spacer()
            Text(draft.choice.needsCategory ? "⏎ bestätigen · ⌘1–9 Kategorie · ⌘← ⌘→ blättern" : "⏎ bestätigen · ⌘← ⌘→ blättern")
                .font(.caption).foregroundStyle(.tertiary)
            Button { commit(t, draft) } label: {
                Label(isDone(t) ? "Änderung speichern" : "Bestätigen", systemImage: "checkmark").frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }

    /// Unsichtbare Knöpfe für ⌘1–⌘9 (Kategorien).
    @ViewBuilder private func shortcutButtons(_ t: Transaction, draft: Draft) -> some View {
        if draft.choice.needsCategory {
            let quick = quickCategories(t, draft: draft)
            ZStack {
                ForEach(Array(quick.enumerated()), id: \.element.id) { i, c in
                    Button("") { pick(c, for: t) }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    // MARK: Fertig

    private func completion(_ list: [Transaction]) -> some View {
        let expenses = list.filter { $0.kind.flowClass == .consumption && $0.amount.isNegative }
        var byCategory: [String: Money] = [:]
        for t in expenses { byCategory[t.categoryID ?? "sonstiges", default: .zero(model.base)] += -t.amount }
        let maxValue = byCategory.values.map(\.minorUnits).max() ?? 1
        let advances = PersonalAdvanceLedger.open(model.transactions, asOf: model.today, currency: model.base)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Theme.positive)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Alles bestätigt").font(.system(size: 28, weight: .bold))
                        Text("\(list.count) Buchungen zählen ab jetzt in Budget und Auswertungen. Die App hat sich jede Entscheidung gemerkt.")
                            .foregroundStyle(.secondary)
                    }
                }
                if !byCategory.isEmpty {
                    Panel(title: "Ausgaben dieser Durchsicht") {
                        ForEach(byCategory.sorted { $0.value > $1.value }.prefix(10), id: \.key) { k, v in
                            HStack(spacing: 10) {
                                CategoryAvatar(category: model.category(k), size: 26)
                                Text(model.categoryName(k)).frame(width: 220, alignment: .leading).lineLimit(1)
                                GeometryReader { geo in
                                    Capsule().fill(CategoryStyle.color(model.category(k)).opacity(0.7))
                                        .frame(width: max(4, geo.size.width * CGFloat(v.minorUnits) / CGFloat(max(maxValue, 1))))
                                }
                                .frame(height: 8)
                                MoneyText(money: v).frame(width: 110, alignment: .trailing)
                            }
                        }
                    }
                }
                if !advances.isEmpty {
                    Panel(title: "Offene Auslagen", subtitle: "Ausgelegt für Personen oder die GmbH, noch nicht zurückbezahlt") {
                        ForEach(advances) { a in
                            HStack {
                                Text(a.person)
                                Text("seit \(a.since.swissFormatted)").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                MoneyText(money: a.open)
                            }
                        }
                    }
                }
                let flow = model.monthFlow
                HStack(spacing: 12) {
                    Button("Zum Budget") { model.selection = .budget; dismiss() }
                    Spacer()
                    if let next = flow.next, next != .review {
                        Button("Zur Übersicht") { model.selection = .dashboard; dismiss() }
                        Button {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.performFlowStep(next) }
                        } label: {
                            Label(next == .documents ? "Weiter: fehlende Auszüge einfügen" : (next == .reconcile ? "Weiter: Differenz prüfen" : "Weiter: \(flow.month.displayName) abschliessen"),
                                  systemImage: "arrow.right")
                        }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        Button("Zur Übersicht") { model.selection = .dashboard; dismiss() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Logik

    private func makeDraft(_ t: Transaction) -> Draft {
        var s = model.baseSuggestion(for: t)
        if let ai = aiCache[t.id], s.source != .pairing, s.source != .rule, s.source != .confirmed, s.confidence != .high { s = ai }
        let outgoing = t.amount.isNegative
        let choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: outgoing, companyPerson: model.isCompanyPerson(s.person))
        let kept: TransactionKind? = choice == .keep ? s.kind : nil
        return Draft(choice: choice, categoryID: choice.needsCategory || choice == .cashback ? s.categoryID : nil,
                     person: s.person ?? "", note: t.notes, suggestion: s, keptKind: kept)
    }

    private func isWeak(_ t: Transaction, _ s: WalkSuggestion) -> Bool {
        guard s.source == .knowledge || s.source == .fresh else { return false }
        let choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative, companyPerson: false)
        return s.confidence != .high || (choice.needsCategory && s.categoryID == nil)
    }

    private func prepare(_ t: Transaction, list: [Transaction]) {
        if drafts[t.id] == nil { drafts[t.id] = makeDraft(t) }
        // Lokale KI für dieses und die zwei nächsten unsicheren Elemente vorbereiten
        let idx = list.firstIndex { $0.id == t.id } ?? 0
        for item in list[idx..<min(idx + 3, list.count)] where !isDone(item) {
            let base = model.baseSuggestion(for: item)
            guard isWeak(item, base), aiCache[item.id] == nil, !aiLoading.contains(item.id), LocalAI.shared.availability.isAvailable else { continue }
            aiLoading.insert(item.id)
            Task {
                let s: WalkSuggestion?
                if let cached = model.aiSuggestionCache[item.id] { s = cached } else { s = await model.aiSuggestion(for: item) }
                if let s { model.aiSuggestionCache[item.id] = s }
                aiLoading.remove(item.id)
                guard let s else { return }
                aiCache[item.id] = s
                if var d = drafts[item.id], !d.touched {
                    d.suggestion = s
                    d.choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: item.amount.isNegative,
                                               companyPerson: model.isCompanyPerson(s.person))
                    d.categoryID = d.choice.needsCategory ? (s.categoryID ?? d.categoryID) : d.choice.fixedCategory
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

    private func select(group g: WalkChoice.Group, for t: Transaction, outgoing: Bool) {
        update(t) { d in
            guard d.choice.group != g else { return }
            let options = g.choices(outgoing: outgoing, includeKeep: d.keptKind != nil)
            let suggested = WalkChoice.from(kind: d.suggestion.kind, category: d.suggestion.categoryID, outgoing: outgoing,
                                            companyPerson: model.isCompanyPerson(d.suggestion.person))
            let next = options.contains(suggested) ? suggested : (options.first { $0 != .keep } ?? options[0])
            d.choice = next
            if let fixed = next.fixedCategory {
                d.categoryID = fixed
            } else if next.needsCategory {
                // Kategorie behalten, wenn sie zur neuen Art passt (Einnahme ↔ Ausgabe)
                let wantsIncome = next == .income
                if let c = d.categoryID, model.category(c)?.isIncome != wantsIncome { d.categoryID = nil }
                if d.categoryID == nil, let s = d.suggestion.categoryID, model.category(s)?.isIncome == wantsIncome { d.categoryID = s }
            } else {
                d.categoryID = nil
            }
        }
    }

    private func pick(_ c: FinanceCategory, for t: Transaction) {
        update(t) { d in
            d.categoryID = c.id
            if !d.choice.needsCategory { d.choice = c.isIncome ? .income : (t.amount.isNegative ? .expense : .refund) }
        }
    }

    private func resetToSuggestion(_ t: Transaction) {
        var d = makeDraft(t)
        d.note = drafts[t.id]?.note ?? d.note
        drafts[t.id] = d
    }

    private func commit(_ t: Transaction, _ draft: Draft) {
        let kind = draft.choice == .keep ? (draft.keptKind ?? t.kind) : draft.choice.kind
        let person = draft.choice.isCompany ? model.companyAdvanceName : draft.person
        let category = draft.choice.fixedCategory ?? draft.categoryID
        model.applyWalkDecision(t.id, kind: kind, categoryID: category, person: person, note: draft.note,
                                learn: !draft.choice.isPerson && !draft.choice.isCompany)
        // Was die App gelernt hat – kurz anzeigen
        if !draft.choice.isPerson && !draft.choice.isCompany {
            let target = draft.choice.needsCategory ? model.categoryName(category) : draft.choice.title
            withAnimation(.easeOut(duration: 0.2)) { learnedToast = "Gemerkt: \(t.displayMerchant) → \(target)" }
            let shown = learnedToast
            Task {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if learnedToast == shown { withAnimation(.easeOut(duration: 0.3)) { learnedToast = nil } }
            }
        }
        // Vorschläge der übrigen Buchungen neu berechnen: das Gelernte fliesst sofort ein
        drafts = drafts.filter { $0.value.touched && $0.key != t.id }
        goNext(after: t.id, skipDone: true)
    }

    private func interpret(_ t: Transaction) {
        guard let note = drafts[t.id]?.note, note.trimmingCharacters(in: .whitespaces).count >= 3 else { return }
        noteBusy = true
        Task {
            if let s = await model.interpretNote(note, for: t) {
                update(t) { d in
                    d.suggestion = s
                    d.choice = WalkChoice.from(kind: s.kind, category: s.categoryID, outgoing: t.amount.isNegative,
                                               companyPerson: model.isCompanyPerson(s.person))
                    if let c = s.categoryID, d.choice.needsCategory { d.categoryID = c }
                    if !d.choice.needsCategory { d.categoryID = d.choice.fixedCategory }
                    if let p = s.person, d.choice.isPerson { d.person = p }
                }
                noteResult = s.reason
            } else {
                noteResult = "Konnte die Notiz nicht eindeutig zuordnen – bitte oben die Art und Kategorie wählen."
            }
            noteBusy = false
        }
    }

    /// Sammelzahlung? Auf mehrere Kategorien aufteilen.
    private func splitHint(_ t: Transaction) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.split.2x1").foregroundStyle(Theme.brand)
            Text("Mehrere Zahlungen in einer Buchung (z. B. E-Banking-Sammelauftrag) oder verschiedene Kategorien?")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Aufteilen …") { splitting = t }
        }
        .padding(10)
        .background(Theme.subtle.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Bereits aufgeteilt: Teile anzeigen, ändern oder weiter.
    private func splitSummary(_ t: Transaction) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Aufgeteilt in \(t.splits?.count ?? 0) Teile", systemImage: "square.split.2x1.fill").font(.headline)
            ForEach(t.splits ?? []) { part in
                HStack {
                    Text(part.amount.magnitude.formatted()).monospacedDigit().frame(width: 120, alignment: .trailing)
                    Text(part.categoryID.map { model.categoryName($0) } ?? part.kind.label).font(.callout.weight(.medium))
                    if !part.note.isEmpty { Text(part.note).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                }
            }
            HStack {
                Button("Aufteilung ändern …") { splitting = t }
                Spacer()
                Button("Weiter") { goNext(after: t.id, skipDone: true) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .background(Theme.subtle.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func goNext(after id: UUID, skipDone: Bool) {
        let list = items
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let ordered = Array(list[(idx + 1)...]) + Array(list[..<idx])
        let next = (skipDone ? ordered.first { !isDone($0) } : ordered.first)?.id
        current = next ?? (skipDone ? nil : id)
    }
}

/// Zeilenumbrechende Anordnung (für Auswahl-Chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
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
