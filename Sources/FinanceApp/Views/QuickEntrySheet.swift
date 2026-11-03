import SwiftUI
import AppKit
import FinanceCore
import FinanceStore

/// Was ohne Dokument erfasst werden kann.
enum QuickEntryKind: String, CaseIterable, Identifiable {
    case gift, income, expense, cash, valuable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gift: return "Geschenk erhalten"
        case .income: return "Einnahme"
        case .expense: return "Ausgabe"
        case .cash: return "Bargeld abheben / einzahlen"
        case .valuable: return "Sachwert erhalten"
        }
    }

    var icon: String {
        switch self {
        case .gift: return "gift"
        case .income: return "arrow.down.circle"
        case .expense: return "arrow.up.circle"
        case .cash: return "banknote"
        case .valuable: return "shippingbox"
        }
    }

    var explanation: String {
        switch self {
        case .gift: return "Geldgeschenk, Erbschaft, Rückzahlung von Freunden oder ein Verkauf. Zählt als Einnahme, wird aber separat ausgewiesen und verfälscht deinen normalen Lohn nicht."
        case .income: return "Weitere Einnahme ohne Beleg, z. B. bar bezahlter Nebenverdienst."
        case .expense: return "Barzahlung oder Ausgabe ohne Auszug – mit Kategorie und optional Leistungszeitraum."
        case .cash: return "Geld zwischen Bankkonto und Bargeld verschieben. Das ist keine Ausgabe."
        case .valuable: return "Ein geschenkter Gegenstand mit Wert (z. B. Uhr, Velo). Erhöht dein Vermögen, ist aber kein Einkommen."
        }
    }
}

struct QuickEntrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: QuickEntryKind

    // Gemeinsame Felder
    @State private var accountID: UUID?
    @State private var date = LocalDate.today()
    @State private var amount = Money.zero()
    @State private var counterparty = ""
    @State private var note = ""
    @State private var categoryID: String?
    @State private var period: ServicePeriod?
    // Bargeld
    @State private var bankID: UUID?
    @State private var withdrawal = true
    // Sachwert
    @State private var valuableName = ""

    init(initialKind: QuickEntryKind) {
        _kind = State(initialValue: initialKind)
    }

    var extraordinaryCategories: [FinanceCategory] { model.categories.filter { $0.isExtraordinary && !$0.isArchived } }
    var incomeCategories: [FinanceCategory] { model.categories.filter { $0.isIncome && !$0.isArchived } }
    var expenseCategories: [FinanceCategory] { model.categories.filter { !$0.isIncome && !$0.isSavings && !$0.isArchived } }
    var personalAccounts: [Account] { model.accounts.filter { $0.owner.isPerson && !$0.isArchived && $0.type != .otherAsset } }
    var cashAccount: Account? { model.accounts.first { $0.type == .cash && $0.owner.isPerson && !$0.isArchived } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach(QuickEntryKind.allCases) { k in
                    Button { kind = k; resetForKind() } label: {
                        VStack(spacing: 6) {
                            Image(systemName: k.icon).font(.system(size: 18, weight: .medium))
                            Text(k.title).font(.caption).multilineTextAlignment(.center).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .foregroundStyle(kind == k ? Color.white : Color.primary)
                        .background(kind == k ? Theme.brand : Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)

            Text(kind.explanation).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 18)

            Form {
                switch kind {
                case .gift: giftFields
                case .income: incomeFields
                case .expense: expenseFields
                case .cash: cashFields
                case .valuable: valuableFields
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Erfassen") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(18)
        }
        .frame(width: 640, height: 640)
        .onAppear { resetForKind() }
    }

    // MARK: Felder

    @ViewBuilder private var giftFields: some View {
        Section("Geschenk") {
            MoneyField(title: "Betrag", money: $amount)
            TextField("Von wem? (z. B. Grosi, Götti)", text: $counterparty)
            TextField("Anlass / Notiz (z. B. Geburtstag)", text: $note)
            Picker("Art", selection: $categoryID) {
                ForEach(extraordinaryCategories) { Text($0.name).tag(String?.some($0.id)) }
            }
            LocalDatePicker(title: "Datum", date: $date)
        }
        Section("Wo ist das Geld?") {
            destinationPicker
        }
    }

    @ViewBuilder private var incomeFields: some View {
        Section("Einnahme") {
            MoneyField(title: "Betrag", money: $amount)
            TextField("Von wem?", text: $counterparty)
            TextField("Notiz", text: $note)
            CategoryPicker(title: "Kategorie", categories: incomeCategories, selection: $categoryID)
            LocalDatePicker(title: "Datum", date: $date)
        }
        Section("Wo ist das Geld?") { destinationPicker }
    }

    @ViewBuilder private var expenseFields: some View {
        Section("Ausgabe") {
            MoneyField(title: "Betrag", money: $amount)
            TextField("Wofür / bei wem?", text: $counterparty)
            TextField("Notiz", text: $note)
            CategoryPicker(title: "Kategorie", categories: expenseCategories, selection: $categoryID)
            LocalDatePicker(title: "Datum", date: $date)
            ServicePeriodEditor(period: $period, paymentDate: date)
        }
        Section("Bezahlt mit") { destinationPicker }
    }

    @ViewBuilder private var cashFields: some View {
        Section("Bargeld") {
            Picker("Richtung", selection: $withdrawal) {
                Text("Abheben (Bank → Bargeld)").tag(true)
                Text("Einzahlen (Bargeld → Bank)").tag(false)
            }
            .pickerStyle(.segmented)
            MoneyField(title: "Betrag", money: $amount)
            AccountPicker(title: "Bankkonto", accounts: model.accounts.filter { $0.owner.isPerson && ($0.type == .checking || $0.type == .savings) },
                          selection: $bankID)
            LocalDatePicker(title: "Datum", date: $date)
            TextField("Notiz", text: $note)
            if cashAccount == nil {
                Text("Ein Konto „Bargeld“ wird automatisch angelegt.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var valuableFields: some View {
        Section("Sachwert") {
            TextField("Bezeichnung (z. B. Armbanduhr, Geschenk von …)", text: $valuableName)
            MoneyField(title: "Geschätzter Wert", money: $amount)
            LocalDatePicker(title: "Erhalten am", date: $date)
            TextField("Notiz", text: $note)
            Text("Erscheint im Vermögen unter „Sonstige Vermögenswerte“. Den Wert kannst du später unter „Konten & Liquidität“ anpassen.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var destinationPicker: some View {
        Picker("Konto", selection: $accountID) {
            if cashAccount == nil { Text("Bargeld (neues Konto anlegen)").tag(UUID?.none) }
            ForEach(personalAccounts) { a in Text("\(a.name) · \(a.type.label)").tag(UUID?.some(a.id)) }
        }
    }

    // MARK: Logik

    private var canSave: Bool {
        guard !amount.isZero else { return false }
        switch kind {
        case .gift, .income: return categoryID != nil
        case .expense: return categoryID != nil
        case .cash: return bankID != nil
        case .valuable: return !valuableName.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func resetForKind() {
        switch kind {
        case .gift:
            categoryID = extraordinaryCategories.first { $0.id == "geschenk_erhalten" }?.id ?? extraordinaryCategories.first?.id
            accountID = cashAccount?.id
        case .income:
            categoryID = "einkommen_sonstiges"
            accountID = cashAccount?.id ?? personalAccounts.first?.id
        case .expense:
            categoryID = nil
            accountID = cashAccount?.id ?? personalAccounts.first?.id
        case .cash:
            bankID = model.accounts.first { $0.owner.isPerson && $0.type == .checking }?.id
        case .valuable:
            break
        }
    }

    private func save() {
        switch kind {
        case .gift, .income, .expense:
            let target = accountID.flatMap { model.account($0) } ?? model.ensureCashAccount()
            guard let account = target else { return }
            let isIncome = kind != .expense
            let value = Money(minorUnits: isIncome ? amount.magnitude.minorUnits : -amount.magnitude.minorUnits, currency: account.currency)
            let t = Transaction(accountID: account.id, bookingDate: date, servicePeriod: kind == .expense ? period : nil, amount: value,
                                counterparty: counterparty, purpose: note.isEmpty ? kind.title : note,
                                kind: isIncome ? .income : .expense, categoryID: categoryID, scope: .person,
                                recurrence: kind == .gift ? .oneTime : .unknown)
            model.addManualTransaction(t)
        case .cash:
            guard let bankID, let cash = cashAccount ?? model.ensureCashAccount() else { return }
            model.cashTransfer(bankID: bankID, cashID: cash.id, amount: amount, date: date, withdrawal: withdrawal, note: note)
        case .valuable:
            model.addValuable(name: valuableName, value: Money(minorUnits: amount.magnitude.minorUnits, currency: model.base), date: date, note: note)
        }
        dismiss()
    }
}
