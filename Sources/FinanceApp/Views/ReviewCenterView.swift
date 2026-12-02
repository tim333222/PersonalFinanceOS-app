import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

struct ReviewCenterView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("reviewDetailedCards") private var detailed = false

    var body: some View {
        let open = (model.reviewQueue + model.hintQueue).sorted { $0.bookingDate < $1.bookingDate }
        let minutes = max(1, Int((Double(open.count) * 10 / 60).rounded(.up)))
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if open.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 46)).foregroundStyle(Theme.positive)
                        Text("Alles durchgesehen").font(.title.bold())
                        Text("Jede Buchung ist bestätigt und zählt in Budget und Auswertungen.").foregroundStyle(.secondary)
                        if let next = model.monthFlow.next, next != .review {
                            Button("Weiter: \(next == .documents ? "fehlende Auszüge einfügen" : (next == .reconcile ? "Differenz prüfen" : "Monat abschliessen"))") {
                                model.performFlowStep(next)
                            }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    HStack(spacing: 18) {
                        Image(systemName: "checkmark.circle").font(.system(size: 34, weight: .medium)).foregroundStyle(Theme.brand)
                            .frame(width: 60, height: 60).background(Theme.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(open.count) Buchung\(open.count == 1 ? "" : "en") warten auf dich").font(.system(size: 22, weight: .bold))
                            Text("Etwa \(minutes) Minute\(minutes == 1 ? "" : "n"). Sicher Erkanntes bestätigst du mit ⏎, bei Unklarem fragt die App nach – und merkt sich deine Antwort für alle Filialen und künftigen Auszüge.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button { model.openWalkthroughForReview() } label: {
                            Label("Durchsicht starten", systemImage: "play.fill").font(.callout.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    }
                    .padding(20)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))

                    HStack {
                        Text("Offen").font(.headline)
                        Spacer()
                        Toggle("Ausführliche Ansicht", isOn: $detailed).toggleStyle(.switch).controlSize(.small)
                            .help("Alle Felder je Buchung direkt bearbeiten (Kostenart, Monat, Bereich …)")
                    }
                    if detailed {
                        LazyVStack(spacing: 12) {
                            ForEach(open) { t in ReviewCard(original: t).id(t.id) }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(open) { t in
                                openRow(t)
                                if t.id != open.last?.id { Divider().padding(.leading, 56) }
                            }
                        }
                        .card()
                    }
                }
            }
            .pageLayout()
        }
    }

    private func openRow(_ t: Transaction) -> some View {
        let base = model.baseSuggestion(for: t)
        let s = (base.confidence != .high || base.source == .fresh) ? (model.aiSuggestionCache[t.id] ?? base) : base
        let category = model.category(s.categoryID)
        return Button { model.openWalkthroughForReview(startAt: t.id) } label: {
            HStack(spacing: 12) {
                CategoryAvatar(category: category, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.displayMerchant).font(.callout.weight(.medium)).lineLimit(1)
                    Text("\(t.bookingDate.swissFormatted) · \(model.account(t.accountID)?.name ?? "")").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    MoneyText(money: t.amount, flow: true).font(.callout.weight(.medium))
                    Text(s.categoryID != nil ? "\(s.source == .ai ? "✦ KI" : "Vorschlag"): \(model.categoryName(s.categoryID))" : (t.openQuestions.first?.prompt ?? s.kind.label))
                        .font(.caption).foregroundStyle(s.confidence == .high ? Theme.brand : Theme.warning).lineLimit(1)
                        .frame(maxWidth: 320, alignment: .trailing)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
