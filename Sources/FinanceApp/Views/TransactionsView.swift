import SwiftUI
import UniformTypeIdentifiers
import AppKit
import FinanceCore
import FinanceStore

struct TransactionFilter: Equatable {
    var from: LocalDate? = nil
    var to: LocalDate? = nil
    var accountID: UUID? = nil
    var institutionID: UUID? = nil
    var categoryID: String? = nil
    var kind: TransactionKind? = nil
    var scope: Int = 0 // 0 alle, 1 privat, 2 GmbH
    var recurrence: Int = 0 // 0 alle, 1 einmalig, 2 wiederkehrend
    var onlyPrepayments = false
    var onlyInvestments = false
    var status: Int = 0 // 0 alle, 1 ungeprüft, 2 geprüft
    var minAmount: Decimal? = nil
    var maxAmount: Decimal? = nil
    var currency: String = ""
    var text: String = ""
}

struct TransactionsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = TransactionFilter()
    @State private var sortOrder = [KeyPathComparator(\Transaction.bookingDate, order: .reverse)]
    @State private var selection: UUID?
    @State private var showFilters = false
    @State private var showNew = false
    @Environment(\.layoutWidth) private var layoutWidth

    func matches(_ t: Transaction, searchIDs: Set<String>?) -> Bool {
        if let f = filter.from, t.bookingDate < f { return false }
        if let to = filter.to, t.bookingDate > to { return false }
        if let a = filter.accountID, t.accountID != a { return false }
        if let i = filter.institutionID, model.account(t.accountID)?.institutionID != i { return false }
        if let c = filter.categoryID, t.categoryID != c { return false }
        if let k = filter.kind, t.kind != k { return false }
        if filter.scope == 1 && !t.scope.isPerson { return false }
        if filter.scope == 2 && t.scope.isPerson { return false }
        if filter.recurrence == 1 && t.recurrence != .oneTime { return false }
        if filter.recurrence == 2 && !t.recurrence.isRecurring { return false }
        if filter.onlyPrepayments && !t.isPrepayment { return false }
        if filter.onlyInvestments && ![TransactionKind.investmentTransfer, .pillar3aContribution].contains(t.kind) { return false }
        if filter.status == 1 && t.reviewStatus != .needsReview { return false }
        if filter.status == 2 && t.reviewStatus == .needsReview { return false }
        let absValue = t.amount.magnitude.decimalValue
        if let min = filter.minAmount, absValue < min { return false }
        if let max = filter.maxAmount, absValue > max { return false }
        if !filter.currency.isEmpty && t.amount.currency != filter.currency.uppercased() { return false }
        if let ids = searchIDs, !ids.contains(t.id.uuidString) {
            // Zusätzlich: Buchungen aus Dokumenten, deren Text den Suchbegriff enthält.
            return t.sourceDocumentID.map { ids.contains($0.uuidString) } ?? false
        }
        return true
    }

    var body: some View {
        let query = model.transactionSearch
        let searchIDs: Set<String>? = query.trimmingCharacters(in: .whitespaces).isEmpty ? nil
            : Set(((try? model.repo?.search(query, limit: 5000)) ?? []).map(\.id))
        let rows = model.transactions.filter { matches($0, searchIDs: searchIDs) }.sorted(using: sortOrder)
        let total = rows.reduce(MoneyAccumulator(converter: model.converter)) { acc, t in var a = acc; a.add(t.amount); return a }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { withAnimation(.easeOut(duration: 0.15)) { showFilters.toggle() } } label: {
                        Label(showFilters ? "Filter ausblenden" : "Filter", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    if !query.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                            Text("„\(query)“").lineLimit(1)
                            Button { model.transactionSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).help("Suche löschen")
                        }
                        .foregroundStyle(Theme.brand)
                    }
                    Spacer(minLength: 8)
                    Text("\(rows.count) Buchungen · \(total.total.formatted())").font(.callout).foregroundStyle(.secondary)
                        .monospacedDigit().lineLimit(1).truncationMode(.middle)
                    Menu {
                        Button("Gefilterte Buchungen als CSV …") { export(rows, xlsx: false) }
                        Button("Gefilterte Buchungen als Excel …") { export(rows, xlsx: true) }
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .fixedSize()
                    Button { showNew = true } label: { Image(systemName: "plus") }.help("Buchung manuell erfassen")
                }
                .padding(.horizontal, Theme.pageInset).padding(.top, 14).padding(.bottom, 10)
                if showFilters { FilterBar(filter: $filter).padding(.horizontal, Theme.pageInset).padding(.bottom, 12) }
                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Datum", value: \.bookingDate) { t in Text(t.bookingDate.swissFormatted).monospacedDigit() }.width(85)
                    TableColumn("Konto") { t in Text(model.account(t.accountID)?.name ?? "?").lineLimit(1).foregroundStyle(.secondary) }.width(min: 60, ideal: 100)
                    TableColumn("Händler / Text", value: \.counterparty) { t in
                        VStack(alignment: .leading) {
                            Text(t.displayMerchant).lineLimit(1)
                            if TextNormalizer.normalize(t.rawText) != TextNormalizer.normalize(t.displayMerchant) {
                                Text(t.rawText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .help(t.rawText)
                    }
                    .width(min: 150, ideal: 300)
                    TableColumn("Betrag", value: \.amount.minorUnits) { t in MoneyText(money: t.amount, flow: true) }.width(110)
                    TableColumn("Kategorie") { t in
                        HStack(spacing: 6) {
                            if let c = model.category(t.categoryID) {
                                Image(systemName: CategoryStyle.icon(c)).font(.caption).foregroundStyle(CategoryStyle.color(c)).frame(width: 14)
                            }
                            Text(t.categoryID.map { model.categoryName($0) } ?? "–").lineLimit(1)
                        }
                    }.width(min: 80, ideal: 150)
                    TableColumn("Art") { t in Text(t.kind.label).lineLimit(1).foregroundStyle(t.kind == .unclassified ? Theme.warning : .secondary) }.width(min: 60, ideal: 120)
                    TableColumn("Zeitraum") { t in Text(t.servicePeriod?.displayText ?? "").font(.caption).foregroundStyle(.secondary) }.width(min: 40, ideal: 110)
                    TableColumn("Status") { t in
                        if t.reviewStatus == .needsReview { ConfidenceBadge(confidence: t.confidence) } else { StatusBadge(status: t.reviewStatus) }
                    }.width(min: 70, ideal: 130)
                }
            }
            // Details als seitliches Panel, das sich der Fensterbreite anpasst (statt fixer Split-Ansicht)
            .inspector(isPresented: Binding(get: { selection != nil }, set: { if !$0 { selection = nil } })) {
                Group {
                    if let id = selection, let t = model.transactions.first(where: { $0.id == id }) {
                        TransactionDetailView(tx: t).id(t.id)
                    } else {
                        Color.clear
                    }
                }
                .inspectorColumnWidth(min: 320, ideal: 400, max: 560)
            }
        .sheet(isPresented: $showNew) { NewTransactionSheet() }
        // In kleinen Fenstern startet die Liste ohne Filterbereich – mehr Platz für Buchungen
        .onAppear { if layoutWidth < 1000 { showFilters = false } }
    }

    private func export(_ rows: [Transaction], xlsx: Bool) {
        guard let url = FileDialogs.save(name: "Transaktionen.\(xlsx ? "xlsx" : "csv")", types: [xlsx ? FileDialogs.xlsx : .commaSeparatedText]) else { return }
        model.exportTransactions(rows, to: url, asXLSX: xlsx)
    }
}

struct FilterBar: View {
    @Environment(AppModel.self) private var model
    @Binding var filter: TransactionFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Felder fliessen je nach Fensterbreite in 1–4 Spalten
            FlexGridLayout(minItemWidth: 250, spacing: 14).callAsFunction {
                field("Zeitraum") {
                    HStack(spacing: 8) {
                        OptionalLocalDatePicker(title: "Von", date: $filter.from)
                        OptionalLocalDatePicker(title: "Bis", date: $filter.to)
                        Menu {
                            Button("Dieser Monat") { let m = YearMonth.current(); filter.from = m.firstDay; filter.to = m.lastDay }
                            Button("Letzter Monat") { let m = YearMonth.current().previous; filter.from = m.firstDay; filter.to = m.lastDay }
                            Button("Dieses Jahr") { let y = LocalDate.today().year; filter.from = LocalDate(year: y, month: 1, day: 1); filter.to = LocalDate(year: y, month: 12, day: 31) }
                            Button("Letztes Jahr") { let y = LocalDate.today().year - 1; filter.from = LocalDate(year: y, month: 1, day: 1); filter.to = LocalDate(year: y, month: 12, day: 31) }
                        } label: { Image(systemName: "calendar") }
                        .menuStyle(.borderlessButton).fixedSize().help("Schnellwahl")
                    }
                }
                field("Konto") {
                    AccountPicker(title: "", accounts: model.accounts, selection: $filter.accountID, noneLabel: "Alle Konten").labelsHidden()
                }
                field("Bank") {
                    Picker("", selection: $filter.institutionID) {
                        Text("Alle Institute").tag(UUID?.none)
                        ForEach(model.institutions) { Text($0.name).tag(UUID?.some($0.id)) }
                    }.labelsHidden()
                }
                field("Kategorie") {
                    CategoryPicker(title: "", categories: model.categories, selection: $filter.categoryID, noneLabel: "Alle Kategorien").labelsHidden()
                }
                field("Art") {
                    Picker("", selection: $filter.kind) {
                        Text("Alle Arten").tag(TransactionKind?.none)
                        ForEach(TransactionKind.allCases, id: \.self) { Text($0.label).tag(TransactionKind?.some($0)) }
                    }.labelsHidden()
                }
                field("Status") {
                    Picker("", selection: $filter.status) { Text("Alle").tag(0); Text("Ungeprüft").tag(1); Text("Geprüft").tag(2) }
                        .pickerStyle(.segmented).labelsHidden()
                }
                field("Bereich") {
                    Picker("", selection: $filter.scope) { Text("Alle").tag(0); Text("Privat").tag(1); Text("GmbH").tag(2) }
                        .pickerStyle(.segmented).labelsHidden()
                }
                field("Häufigkeit") {
                    Picker("", selection: $filter.recurrence) { Text("Alle").tag(0); Text("Einmalig").tag(1); Text("Wiederkehrend").tag(2) }
                        .pickerStyle(.segmented).labelsHidden()
                }
                field("Betrag") {
                    HStack(spacing: 6) {
                        TextField("ab", value: $filter.minAmount, format: .number).frame(minWidth: 60)
                        TextField("bis", value: $filter.maxAmount, format: .number).frame(minWidth: 60)
                        TextField("Währung", text: $filter.currency).frame(width: 64)
                    }
                }
            }
            HStack(spacing: 16) {
                Toggle("Nur Vorauszahlungen", isOn: $filter.onlyPrepayments)
                Toggle("Nur Investitionen / 3a", isOn: $filter.onlyInvestments)
                Spacer(minLength: 0)
                if filter != TransactionFilter(text: filter.text) {
                    Button("Filter zurücksetzen") { filter = TransactionFilter(text: filter.text) }.buttonStyle(.link)
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func field<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

}

// MARK: - Detail

struct TransactionDetailView: View {
    @Environment(AppModel.self) private var model
    @State var tx: Transaction
    @State private var reason = ""

    var body: some View {
        let original = model.originalData(tx.id)
        Form {
            Section("Buchung") {
                LabeledContent("Konto", value: model.account(tx.accountID)?.name ?? "?")
                LabeledContent("Betrag") { MoneyText(money: tx.amount, flow: true) }
                if let o = tx.originalAmount { LabeledContent("Originalbetrag") { MoneyText(money: o) } }
                TextField("Gegenpartei", text: $tx.counterparty)
                TextField("Text", text: $tx.purpose, axis: .vertical)
                TextField("Notizen", text: $tx.notes, axis: .vertical)
            }
            Section("Zeitliche Zuordnung") {
                LocalDatePicker(title: "Buchungsdatum", date: $tx.bookingDate)
                OptionalLocalDatePicker(title: "Transaktionsdatum", date: $tx.transactionDate)
                OptionalLocalDatePicker(title: "Valuta", date: $tx.valueDate)
                OptionalLocalDatePicker(title: "Zahlungsdatum", date: $tx.paymentDate)
                ServicePeriodEditor(period: $tx.servicePeriod, paymentDate: tx.cashDate)
                Picker("Budgetmonat (ohne Zeitraum)", selection: $tx.budgetMonthOverride) {
                    Text("Automatisch").tag(YearMonth?.none)
                    ForEach(-2...2, id: \.self) { o in
                        let m = tx.economicDate.yearMonth.adding(o)
                        Text(m.displayName).tag(YearMonth?.some(m))
                    }
                }
                AllocationPreview(item: tx)
                Button(tx.splits == nil ? "Auf mehrere Kategorien aufteilen …" : "Aufteilung ändern …") { model.splitRequest = tx }
                    .help("Sammelzahlung oder Einkauf mit verschiedenen Kategorien in Teile aufteilen")
                Button("Auf Monate verteilen / Monat festlegen …") { model.timingRequest = tx }
                    .help("Standard: Die Buchung zählt im Monat, in dem sie stattfand. Hier z. B. eine 3a-Einzahlung oder Jahresprämie verteilen.")
            }
            Section("Einordnung") {
                Picker("Art", selection: $tx.kind) {
                    ForEach(TransactionKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                CategoryPicker(title: "Kategorie", categories: model.categories, selection: $tx.categoryID)
                Picker("Bereich", selection: $tx.scope) {
                    Text("Privat").tag(EntityRef.person)
                    ForEach(model.companies) { Text($0.name).tag(EntityRef.company($0.id)) }
                }
                Picker("Häufigkeit", selection: $tx.recurrence) {
                    ForEach(Recurrence.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Darlehen", selection: $tx.loanID) {
                    Text("Keines").tag(UUID?.none)
                    ForEach(model.loans) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Toggle("13. Monatslohn", isOn: $tx.isThirteenthSalary)
                if !tx.reasons.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Begründung").font(.caption).foregroundStyle(.secondary)
                        ForEach(tx.reasons, id: \.self) { Text("• \($0)").font(.caption) }
                    }
                }
            }
            Section {
                TextField("Grund der Änderung (optional)", text: $reason)
                HStack {
                    Button("Speichern und bestätigen") {
                        var t = tx
                        t.reviewStatus = .confirmed
                        t.openQuestions = []
                        model.update(t, reason: reason.isEmpty ? "Manuell bearbeitet" : reason)
                    }.keyboardShortcut(.defaultAction)
                    Button("Löschen", role: .destructive) { model.deleteTransaction(tx, reason: reason.isEmpty ? nil : reason) }
                }
            }
            Section("Herkunft") {
                if let doc = model.document(tx.sourceDocumentID) {
                    LabeledContent("Dokument", value: doc.fileName)
                    Button("Originaldokument öffnen") { if let url = model.documentURL(doc) { NSWorkspace.shared.open(url) } }
                } else {
                    Text("Manuell erfasst").foregroundStyle(.secondary)
                }
                if let original {
                    LabeledContent("Importiert", value: original.importedAt)
                    DisclosureGroup("Extrahierte Originaldaten") {
                        ForEach(original.raw.sorted(by: { $0.key < $1.key }), id: \.key) { kv in
                            LabeledContent(kv.key, value: kv.value).font(.caption)
                        }
                        if let initial = original.initial {
                            LabeledContent("Ursprünglich vorgeschlagen", value: "\(initial.suggestedKind?.label ?? "–") · \(model.categoryName(initial.suggestedCategoryID))").font(.caption)
                        }
                    }
                }
            }
            Section("Änderungshistorie") {
                ForEach(model.auditTrail(for: tx.id.uuidString)) { e in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(e.action) · \(e.actor)").font(.caption.bold())
                            Text(e.at.swissDateTime).font(.caption2).foregroundStyle(.secondary)
                            if let r = e.reason { Text(r).font(.caption2) }
                        }
                        Spacer()
                        if e.undoneBy != nil { Text("rückgängig gemacht").font(.caption2).foregroundStyle(.secondary) }
                        else if e.action != "import" && e.action != "undo" { Button("Rückgängig") { model.undo(e) }.font(.caption) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ServicePeriodEditor: View {
    @Binding var period: ServicePeriod?
    let paymentDate: LocalDate

    var body: some View {
        Toggle("Leistungszeitraum", isOn: Binding(get: { period != nil }, set: {
            period = $0 ? (period ?? ServicePeriod.month(paymentDate.yearMonth)) : nil
        }))
        if let p = period {
            LocalDatePicker(title: "Beginn", date: Binding(get: { p.start }, set: { new in period = ServicePeriod(start: new, end: max(new, p.end)) }))
            LocalDatePicker(title: "Ende", date: Binding(get: { p.end }, set: { new in period = ServicePeriod(start: min(p.start, new), end: new) }))
            HStack {
                Button("Nächster Monat") { period = .month(paymentDate.yearMonth.next) }
                Button("12 Monate ab Zahlung") { period = ServicePeriod(start: paymentDate, end: paymentDate.adding(months: 12).adding(days: -1)) }
                Button("Folgejahr") { period = .year(paymentDate.year + 1) }
            }.buttonStyle(.link).font(.caption)
        }
    }
}

struct AllocationPreview: View {
    let item: Transaction
    var body: some View {
        let allocations = AccrualEngine.economicAllocations(for: item)
        VStack(alignment: .leading, spacing: 2) {
            Text("Cashflow: \(item.cashDate.yearMonth.displayName) · wirtschaftlich:").font(.caption).foregroundStyle(.secondary)
            Text(allocations.prefix(13).map { "\($0.month.shortName) \($0.amount.magnitude.formatted(currencyCode: false))" }.joined(separator: " · "))
                .font(.caption).monospacedDigit()
        }
    }
}

struct NewTransactionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var accountID: UUID?
    @State private var date = LocalDate.today()
    @State private var amount = Money.zero()
    @State private var isExpense = true
    @State private var counterparty = ""
    @State private var purpose = ""
    @State private var kind: TransactionKind = .expense
    @State private var categoryID: String?
    @State private var period: ServicePeriod?

    var body: some View {
        Form {
            AccountPicker(title: "Konto", accounts: model.accounts, selection: $accountID)
            LocalDatePicker(title: "Datum", date: $date)
            Picker("Richtung", selection: $isExpense) { Text("Abfluss").tag(true); Text("Zufluss").tag(false) }.pickerStyle(.segmented)
            MoneyField(title: "Betrag", money: $amount)
            TextField("Gegenpartei", text: $counterparty)
            TextField("Text", text: $purpose)
            Picker("Art", selection: $kind) { ForEach(TransactionKind.allCases, id: \.self) { Text($0.label).tag($0) } }
            CategoryPicker(title: "Kategorie", categories: model.categories, selection: $categoryID)
            ServicePeriodEditor(period: $period, paymentDate: date)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Erfassen") {
                    guard let acc = model.account(accountID) else { return }
                    let signed = isExpense ? -amount.magnitude : amount.magnitude
                    model.addManualTransaction(Transaction(accountID: acc.id, bookingDate: date, servicePeriod: period,
                                                           amount: Money(minorUnits: signed.minorUnits, currency: acc.currency),
                                                           counterparty: counterparty, purpose: purpose, kind: kind,
                                                           categoryID: categoryID, scope: acc.owner))
                    dismiss()
                }.disabled(accountID == nil || amount.isZero).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding()
    }
}
