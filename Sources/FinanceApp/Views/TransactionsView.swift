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
    @State private var sort: TransactionSort = .newest
    @State private var quick: QuickFilter = .all
    @State private var limit = 300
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

    enum TransactionSort: String, CaseIterable { case newest = "Neueste zuerst", oldest = "Älteste zuerst", largest = "Grösste Beträge" }
    enum QuickFilter: Int, CaseIterable {
        case all, expenses, income, review
        var title: String { ["Alle", "Ausgaben", "Einnahmen", "Zu prüfen"][rawValue] }
        func matches(_ t: Transaction) -> Bool {
            switch self {
            case .all: return true
            case .expenses: return t.amount.isNegative
            case .income: return t.amount.isPositive
            case .review: return t.reviewStatus == .needsReview
            }
        }
    }

    private func sorted(_ rows: [Transaction]) -> [Transaction] {
        switch sort {
        case .newest: return rows.sorted { $0.bookingDate != $1.bookingDate ? $0.bookingDate > $1.bookingDate : $0.amount.minorUnits < $1.amount.minorUnits }
        case .oldest: return rows.sorted { $0.bookingDate != $1.bookingDate ? $0.bookingDate < $1.bookingDate : $0.amount.minorUnits < $1.amount.minorUnits }
        case .largest: return rows.sorted { $0.amount.magnitude.minorUnits > $1.amount.magnitude.minorUnits }
        }
    }

    /// Aufeinanderfolgende Buchungen desselben Tages zusammenfassen (Reihenfolge bleibt).
    private func days(_ rows: [Transaction]) -> [(day: LocalDate, items: [Transaction])] {
        var result: [(day: LocalDate, items: [Transaction])] = []
        for t in rows {
            if let last = result.last, last.day == t.bookingDate { result[result.count - 1].items.append(t) }
            else { result.append((t.bookingDate, [t])) }
        }
        return result
    }

    var body: some View {
        let query = model.transactionSearch
        let searchIDs: Set<String>? = query.trimmingCharacters(in: .whitespaces).isEmpty ? nil
            : Set(((try? model.repo?.search(query, limit: 5000)) ?? []).map(\.id))
        let filtered = model.transactions.filter { matches($0, searchIDs: searchIDs) }
        let reviewCount = filtered.filter { $0.reviewStatus == .needsReview }.count
        let rows = sorted(filtered.filter { quick.matches($0) })
        let shown = Array(rows.prefix(limit))
        var incomeAcc = MoneyAccumulator(converter: model.converter)
        var expenseAcc = MoneyAccumulator(converter: model.converter)
        for t in rows where t.reviewStatus != .needsReview { if t.amount.isPositive { incomeAcc.add(t.amount) } else { expenseAcc.add(t.amount) } }
        return VStack(spacing: 0) {
            toolbar(rows: rows.count, reviewCount: reviewCount, income: incomeAcc.total, expenses: expenseAcc.total, query: query, all: rows)
            if showFilters { FilterBar(filter: $filter).padding(.horizontal, Theme.pageInset).padding(.bottom, 12) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    if rows.isEmpty {
                        let emptyTitle: String = query.isEmpty ? "Keine Buchungen" : "Nichts gefunden"
                        let emptyText: String = query.isEmpty ? "Für diese Auswahl gibt es keine Buchungen." : "Keine Buchung passt zu „\(query)“."
                        ContentUnavailableView(emptyTitle, systemImage: "magnifyingglass", description: Text(emptyText))
                            .padding(.top, 60)
                    } else if sort == .largest {
                        dayCard(shown)
                    } else {
                        ForEach(days(shown), id: \.day) { group in
                            Section {
                                dayCard(group.items)
                            } header: {
                                dayHeader(group.day, group.items)
                            }
                        }
                    }
                    if rows.count > limit {
                        Button("Weitere \(min(300, rows.count - limit)) von \(rows.count - limit) laden") { limit += 300 }
                            .buttonStyle(.bordered).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, Theme.pageInset).padding(.bottom, 28)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: quick) { _, _ in limit = 300 }
            .onChange(of: filter) { _, _ in limit = 300 }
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
        .onAppear {
            if layoutWidth < 1000 { showFilters = false }
            if let request = model.transactionFilterRequest {
                filter = request
                showFilters = true
                model.transactionFilterRequest = nil
            }
        }
    }

    private func toolbar(rows: Int, reviewCount: Int, income: Money, expenses: Money, query: String, all: [Transaction]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(QuickFilter.allCases, id: \.self) { f in
                    Button { withAnimation(.easeOut(duration: 0.15)) { quick = f } } label: {
                        HStack(spacing: 5) {
                            Text(f.title)
                            if f == .review && reviewCount > 0 {
                                Text("\(reviewCount)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1).background(Theme.warning, in: Capsule())
                            }
                        }
                        .font(.callout.weight(quick == f ? .semibold : .regular))
                        .foregroundStyle(quick == f ? Color.white : Color.primary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(quick == f ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Theme.card), in: Capsule())
                        .overlay(Capsule().strokeBorder(quick == f ? Color.clear : Theme.cardBorder))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if !query.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass")
                        Text("„\(query)“").lineLimit(1)
                        Button { model.transactionSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).help("Suche löschen")
                    }
                    .font(.callout).foregroundStyle(Theme.brand)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.subtle, in: Capsule())
                }
                Spacer(minLength: 8)
                Menu {
                    Picker("Sortierung", selection: $sort) { ForEach(TransactionSort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.inline)
                } label: { Label(sort.rawValue, systemImage: "arrow.up.arrow.down") }
                .menuStyle(.borderlessButton).fixedSize()
                Button { withAnimation(.easeOut(duration: 0.15)) { showFilters.toggle() } } label: {
                    Label(filter == TransactionFilter() ? "Filter" : "Filter aktiv", systemImage: filter == TransactionFilter() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .foregroundStyle(filter == TransactionFilter() ? Color.primary : Theme.brand)
                Menu {
                    Button("Diese Buchungen als CSV …") { export(all, xlsx: false) }
                    Button("Diese Buchungen als Excel …") { export(all, xlsx: true) }
                } label: { Image(systemName: "square.and.arrow.up") }
                .menuStyle(.borderlessButton).fixedSize().help("Export")
                Button { showNew = true } label: { Image(systemName: "plus") }.help("Buchung manuell erfassen")
            }
            HStack(spacing: 18) {
                Text("\(rows) Buchungen").foregroundStyle(.secondary)
                if income.isPositive {
                    Label(income.formatted(signed: true, fractionDigits: 0), systemImage: "arrow.down.left").foregroundStyle(Theme.positive)
                }
                if expenses.isNegative {
                    Label(expenses.formatted(fractionDigits: 0), systemImage: "arrow.up.right").foregroundStyle(.primary)
                }
                if filter != TransactionFilter() {
                    Button("Filter zurücksetzen") { filter = TransactionFilter() }.buttonStyle(.link)
                }
            }
            .font(.callout.weight(.medium)).monospacedDigit()
        }
        .padding(.horizontal, Theme.pageInset).padding(.top, 14).padding(.bottom, 12)
        .frame(maxWidth: 1100 + 2 * Theme.pageInset)
        .frame(maxWidth: .infinity)
    }

    private func dayHeader(_ day: LocalDate, _ items: [Transaction]) -> some View {
        var acc = MoneyAccumulator(converter: model.converter)
        for t in items { acc.add(t.amount) }
        let net = acc.total
        return HStack {
            Text(Self.dayTitle(day, today: model.today)).font(.subheadline.weight(.semibold))
            Spacer()
            Text(net.formatted(signed: true, fractionDigits: 2)).font(.caption.weight(.medium)).monospacedDigit()
                .foregroundStyle(net.isPositive ? Theme.positive : Color.secondary)
        }
        .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 6)
        .background(Theme.page)
    }

    static func dayTitle(_ day: LocalDate, today: LocalDate) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_CH")
        f.timeZone = LocalDate.zurich
        f.dateFormat = day.year == today.year ? "EEEE, d. MMMM" : "EEEE, d. MMMM yyyy"
        let text = f.string(from: day.date())
        if day == today { return "Heute · " + text }
        if day == today.adding(days: -1) { return "Gestern · " + text }
        return text
    }

    private func dayCard(_ items: [Transaction]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, t in
                if index > 0 { Divider().padding(.leading, 62) }
                TransactionRow(tx: t, selected: selection == t.id)
                    .onTapGesture { selection = selection == t.id ? nil : t.id }
                    .contextMenu {
                        Button("Details …") { selection = t.id }
                        Button("Aufteilen …") { model.splitRequest = t }
                        Button("Zeitpunkt / verteilen …") { model.timingRequest = t }
                    }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.cardBorder))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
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
                if let decision = TaxableIncome.decide(tx, category: model.category(tx.categoryID)) {
                    Picker("Für die Steuern", selection: $tx.taxTreatment) {
                        let auto = TaxableIncome.decide({ () -> Transaction in var c = tx; c.taxTreatment = nil; return c }(), category: model.category(tx.categoryID))
                        Text("Automatisch (\(auto?.taxable == false ? "steuerfrei" : "steuerpflichtig"))").tag(TaxTreatment?.none)
                        Text("Steuerpflichtig").tag(TaxTreatment?.some(.taxable))
                        Text("Steuerfrei (Geschenk, Familie, Rückzahlung …)").tag(TaxTreatment?.some(.taxFree))
                    }
                    Text(decision.reason).font(.caption).foregroundStyle(decision.uncertain ? Theme.warning : .secondary)
                }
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

/// Eine Buchung in der Liste: Symbol der Kategorie, Händler gross, darunter Kategorie und Konto, rechts der Betrag.
struct TransactionRow: View {
    @Environment(AppModel.self) private var model
    let tx: Transaction
    var selected = false
    @State private var hovering = false

    var body: some View {
        let category = model.category(tx.categoryID)
        let needsReview = tx.reviewStatus == .needsReview
        let isTransfer = [TransactionKind.internalTransfer, .creditCardSettlement, .investmentTransfer, .pillar3aContribution].contains(tx.kind)
        let tint: Color = needsReview && category == nil ? Theme.warning : (category.map { CategoryStyle.color($0) } ?? (isTransfer ? Theme.brand : .gray))
        let icon = category.map { CategoryStyle.icon($0) } ?? (needsReview ? "questionmark" : (isTransfer ? "arrow.left.arrow.right" : "circle.dashed"))
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(tx.displayMerchant).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                HStack(spacing: 5) {
                    Text(category?.name ?? tx.kind.label)
                    Text("·").foregroundStyle(.tertiary)
                    Text(model.account(tx.accountID)?.name ?? "?")
                    if let period = tx.servicePeriod, tx.servicePeriodManual == true || period.start.yearMonth != period.end.yearMonth {
                        Text("·").foregroundStyle(.tertiary)
                        Label(period.displayText, systemImage: "calendar").labelStyle(.titleAndIcon)
                    }
                    if TextNormalizer.normalize(tx.rawText) != TextNormalizer.normalize(tx.displayMerchant) {
                        Text("·").foregroundStyle(.tertiary)
                        Text(tx.rawText).foregroundStyle(.tertiary)
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 10)
            if needsReview {
                Text("prüfen").font(.caption2.weight(.semibold)).foregroundStyle(Theme.warning)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.warning.opacity(0.14), in: Capsule())
                    .help("Zählt erst in Auswertungen, wenn bestätigt (Sicherheit: \(tx.confidence.label))")
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(tx.amount.formatted(signed: tx.amount.isPositive))
                    .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(tx.amount.isPositive ? Theme.positive : (needsReview ? Color.secondary : Color.primary))
                if let original = tx.originalAmount, original.currency != tx.amount.currency {
                    Text(original.formatted()).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 110, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(selected ? Theme.brand.opacity(0.12) : (hovering ? Theme.subtle : Color.clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(tx.rawText)
    }
}
