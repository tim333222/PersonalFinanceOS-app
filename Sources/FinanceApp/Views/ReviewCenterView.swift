import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

struct ReviewCenterView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker("", selection: $tab) {
                    Text("Prüfung nötig (\(model.reviewQueue.count))").tag(0)
                    Text("Mit Hinweis zugeordnet (\(model.hintQueue.count))").tag(1)
                }
                .pickerStyle(.segmented).frame(width: 460)
                Spacer()
                let open = model.reviewQueue.count + model.hintQueue.count
                if open > 0 {
                    Button { model.openWalkthroughForReview() } label: {
                        Label("\(open) Buchungen durchgehen", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .help("Eine nach der anderen bestätigen – mit Vorschlag, ⏎ übernimmt ihn")
                }
            }
            .padding(.horizontal, Theme.pageInset).padding(.top, 18)
            let items = tab == 0 ? model.reviewQueue : model.hintQueue.sorted { $0.bookingDate > $1.bookingDate }
            if items.isEmpty {
                ContentUnavailableView(tab == 0 ? "Nichts zu prüfen" : "Keine Hinweise", systemImage: "checkmark.seal",
                                       description: Text(tab == 0 ? "Alle Buchungen sind eingeordnet." : "Alle mittel-sicheren Zuordnungen sind bestätigt."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(items) { t in ReviewCard(original: t).id(t.id) }
                    }.pageLayout()
                }
            }
        }
    }
}

enum CostChoice: String, CaseIterable, Identifiable {
    case oneTime, monthly, prepayment
    var id: String { rawValue }
    var label: String {
        switch self {
        case .oneTime: return "Einmalige Ausgabe"
        case .monthly: return "Monatliche Ausgabe"
        case .prepayment: return "Vorauszahlung (Zeitraum)"
        }
    }
}

struct ReviewCard: View {
    @Environment(AppModel.self) private var model
    let original: Transaction
    @State private var t: Transaction
    @State private var costChoice: CostChoice
    @State private var learn = true
    @State private var alwaysUse = false
    @State private var note = ""
    @State private var aiBusy = false
    @State private var aiNote: String?

    init(original: Transaction) {
        self.original = original
        var draft = original
        if draft.kind == .unclassified { draft.kind = original.suggestedKind ?? (original.amount.isNegative ? .expense : .income) }
        if draft.categoryID == nil { draft.categoryID = original.suggestedCategoryID }
        if draft.servicePeriod == nil { draft.servicePeriod = original.suggestedServicePeriod }
        _t = State(initialValue: draft)
        let initialChoice: CostChoice
        if let period = draft.servicePeriod {
            initialChoice = period.spansMultipleMonths ? .prepayment : .oneTime
        } else {
            initialChoice = draft.recurrence == .monthly ? .monthly : .oneTime
        }
        _costChoice = State(initialValue: initialChoice)
    }

    private var isLoanKind: Bool {
        [TransactionKind.loanGranted, .loanRepaymentReceived, .loanInterestReceived, .loanTaken, .loanRepaymentPaid, .loanInterestPaid].contains(t.kind)
    }

    private var loanEventType: LoanEventType? {
        switch t.kind {
        case .loanGranted, .loanTaken: return .disbursement
        case .loanRepaymentReceived, .loanRepaymentPaid: return .repayment
        case .loanInterestReceived, .loanInterestPaid: return .interestPayment
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(original.displayMerchant).font(.headline)
                    Text("\(original.bookingDate.swissFormatted) · \(model.account(original.accountID)?.name ?? "?") · \(original.purpose)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                MoneyText(money: original.amount, font: .title3.weight(.semibold), flow: true)
                ConfidenceBadge(confidence: original.confidence)
            }
            ForEach(original.openQuestions) { q in
                Label(q.prompt, systemImage: "questionmark.circle").foregroundStyle(Theme.warning)
            }
            if !original.reasons.isEmpty {
                Text(original.reasons.joined(separator: " ")).font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("Art")
                    Picker("", selection: $t.kind) {
                        ForEach(TransactionKind.allCases.filter { $0 != .unclassified }, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().frame(width: 280)
                }
                GridRow {
                    Text("")
                    Button { model.convertToBalance(original) } label: {
                        Label("Ist ein Kontostand – keine Einnahme/Ausgabe", systemImage: "flag.checkered")
                    }
                    .help("Diese Zeile ist ein Kontostand (z. B. „Kontostand per …“). Sie wird als Stand gespeichert und zählt nicht als Geldbewegung.")
                }
                if t.kind.flowClass == .consumption || t.kind.flowClass == .income {
                    GridRow {
                        Text("Kategorie")
                        HStack {
                            CategoryPicker(title: "", categories: model.categories, selection: $t.categoryID).labelsHidden().frame(width: 280)
                            if LocalAI.shared.availability.isAvailable {
                                Button { askAI() } label: { Label(aiBusy ? "Fragt …" : "KI fragen", systemImage: "sparkles") }
                                    .disabled(aiBusy).help("Kategorie lokal von Apple Intelligence vorschlagen lassen")
                            }
                            if let aiNote { Text(aiNote).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if t.kind == .expense || t.kind == .tax {
                    GridRow {
                        Text("Kostenart")
                        Picker("", selection: $costChoice) { ForEach(CostChoice.allCases) { Text($0.label).tag($0) } }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 460)
                            .onChange(of: costChoice) { _, new in applyCostChoice(new) }
                    }
                    GridRow {
                        Text("Monat")
                        HStack {
                            let pay = original.cashDate.yearMonth
                            Button("Zahlungsmonat (\(pay.shortName))") { t.servicePeriod = nil; t.budgetMonthOverride = nil; costChoice = .oneTime }
                            Button("Nächster Monat (\(pay.next.shortName))") { t.servicePeriod = .month(pay.next); costChoice = .oneTime }
                        }.buttonStyle(.bordered)
                    }
                }
                if t.kind == .income && t.categoryID == "lohn" {
                    GridRow { Text("13. Monatslohn"); Toggle("", isOn: $t.isThirteenthSalary).labelsHidden() }
                }
                GridRow {
                    Text("Bereich")
                    Picker("", selection: $t.scope) {
                        Text("Privat").tag(EntityRef.person)
                        ForEach(model.companies) { Text("GmbH: \($0.name)").tag(EntityRef.company($0.id)) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 340)
                }
                if isLoanKind {
                    GridRow {
                        Text("Darlehen")
                        HStack {
                            Picker("", selection: $t.loanID) {
                                Text("Bitte wählen").tag(UUID?.none)
                                ForEach(model.loans) { Text($0.name).tag(UUID?.some($0.id)) }
                            }.labelsHidden().frame(width: 280)
                            if model.loans.isEmpty { Text("Zuerst unter „Darlehen & Schuldscheine“ erfassen.").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if [TransactionKind.internalTransfer, .creditCardSettlement, .pillar3aContribution, .investmentTransfer].contains(t.kind) {
                    GridRow {
                        Text("Gegenkonto")
                        AccountPicker(title: "", accounts: model.accounts.filter { $0.id != t.accountID }, selection: $t.linkedAccountID)
                            .labelsHidden().frame(width: 280)
                    }
                }
            }
            if t.servicePeriod != nil || costChoice == .prepayment {
                ServicePeriodEditor(period: $t.servicePeriod, paymentDate: original.cashDate)
                if t.servicePeriod != nil { AllocationPreview(item: t) }
            }
            HStack {
                Toggle("Für ähnliche Buchungen merken", isOn: $learn)
                Toggle("Immer so zuordnen", isOn: $alwaysUse).disabled(!learn)
                TextField("Notiz / Grund (optional)", text: $note).frame(maxWidth: 260)
                Spacer()
                Button("Bestätigen") {
                    var final = t
                    if !note.isEmpty { final.notes = note }
                    if costChoice == .monthly { final.recurrence = .monthly }
                    if costChoice == .oneTime && final.recurrence == .unknown { final.recurrence = .oneTime }
                    model.confirm(final, learn: learn, alwaysUse: alwaysUse, reason: note.isEmpty ? nil : note,
                                  loanEventType: isLoanKind ? loanEventType : nil)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLoanKind && t.loanID == nil)
            }
        }
        .card(highlighted: true)
    }

    private func askAI() {
        aiBusy = true
        let text = [original.counterparty, original.purpose].filter { !$0.isEmpty }.joined(separator: " – ")
        Task {
            if let id = await LocalAI.shared.suggestCategory(text: text, amount: original.amount, categories: model.categories) {
                t.categoryID = id
                aiNote = "Vorschlag der KI – bitte prüfen"
            } else {
                aiNote = "Kein sicherer Vorschlag"
            }
            aiBusy = false
        }
    }

    private func applyCostChoice(_ c: CostChoice) {
        switch c {
        case .oneTime: t.recurrence = .oneTime
        case .monthly: t.recurrence = .monthly
        case .prepayment:
            if t.servicePeriod == nil || !(t.servicePeriod?.spansMultipleMonths ?? false) {
                let start = original.cashDate
                t.servicePeriod = ServicePeriod(start: start, end: start.adding(months: 12).adding(days: -1))
            }
            t.recurrence = .annual
        }
    }
}
