import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var detail: Account?
    @State private var editing: Account?
    @State private var chartAccounts: Set<UUID> = []
    @State private var months = 12

    var body: some View {
        let balances = model.balances(at: model.today)
        let base = model.base
        func sum(_ f: (AccountBalance) -> Bool) -> Money {
            balances.filter(f).compactMap { model.converter.convert($0.balance) }.reduce(Money.zero(base), +)
        }
        let liquid = sum { $0.account.owner.isPerson && $0.account.type.isLiquid }
        let cards = sum { $0.account.owner.isPerson && $0.account.type == .creditCard }
        let pension = sum { $0.account.owner.isPerson && $0.account.type.isRetirement }
        let lastYear = model.today.year - 1
        let closable = balances.filter { !$0.account.isArchived && $0.account.owner.isPerson && $0.account.type != .otherAsset }
        let closed = closable.filter { b in model.yearClosings.contains { $0.accountID == b.account.id && $0.year == lastYear } }
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                hero(balances: balances, liquid: liquid, cards: cards, pension: pension, closed: closed.count, closable: closable.count, lastYear: lastYear)
                ForEach([true, false], id: \.self) { isPrivate in
                    let items = balances.filter { $0.account.owner.isPerson == isPrivate && !$0.account.isArchived }
                    if !items.isEmpty {
                        HStack {
                            Text(isPrivate ? "Privat" : "GmbH").font(.title3.weight(.semibold))
                            Spacer()
                            if isPrivate {
                                Button { editing = Account(name: "", type: .checking, currency: model.base) } label: { Label("Konto hinzufügen", systemImage: "plus") }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Theme.gap)], spacing: Theme.gap) {
                            ForEach(items, id: \.account.id) { b in
                                AccountCard(balance: b, closedYear: model.yearClosings.first { $0.accountID == b.account.id && $0.year == lastYear }) {
                                    detail = b.account
                                }
                            }
                        }
                    }
                }
                LiquidityChart(selectedAccounts: $chartAccounts, months: $months)
            }
            .pageLayout()
        }
        .sheet(item: $detail) { account in AccountDetailSheet(account: account, onEdit: { editing = account }) }
        .sheet(item: $editing) { account in AccountEditor(account: account) }
    }
    private func hero(balances: [AccountBalance], liquid: Money, cards: Money, pension: Money, closed: Int, closable: Int, lastYear: Int) -> some View {
        let liquidItems = balances.filter { $0.account.owner.isPerson && $0.account.type.isLiquid && !$0.account.isArchived }
            .compactMap { b in model.converter.convert(b.balance).map { SplitBar.Item(id: b.account.name, value: $0.doubleValue) } }
        return PageHero(label: "Liquide verfügbar", value: liquid.formatted(fractionDigits: 0), tint: liquid.isNegative ? Theme.negative : nil) {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                if !cards.isZero {
                    HeroChip("Kreditkarten offen \(cards.magnitude.compact)", "creditcard", cards.isNegative ? Theme.warning : .secondary)
                }
                if !pension.isZero { HeroChip("Vorsorge \(pension.compact)", "shield.lefthalf.filled", Theme.brand) }
                if closable > 0 {
                    HeroChip(closed == closable ? "Jahr \(String(lastYear)) abgeschlossen" : "Jahresabschluss \(String(lastYear)): \(closed) von \(closable)",
                             closed == closable ? "lock.fill" : "lock.doc",
                             closed == closable ? Theme.positive : Theme.warning)
                }
            }
            if liquidItems.count > 1 {
                SplitBar(items: liquidItems, maxItems: 5).padding(.top, 8)
            }
        } trailing: {
            HeroSparkline(points: model.balanceHistory(balances.map(\.account).filter { $0.owner.isPerson && $0.type.isLiquid && !$0.isArchived }),
                          caption: "Liquidität per Monatsende")
        }
    }
}

/// Kachel eines Kontos in der Übersicht.
struct AccountCard: View {
    @Environment(AppModel.self) private var model
    let balance: AccountBalance
    let closedYear: YearClosing?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let a = balance.account
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: a.type.symbol)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.brand)
                        .frame(width: 32, height: 32)
                        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text([model.institutions.first { $0.id == a.institutionID }?.name, a.type.label].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                Text(balance.balance.formatted())
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(balance.balance.isNegative ? Theme.negative : .primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    if !balance.isComplete {
                        Label("unvollständig", systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(Theme.warning)
                            .help(balance.basis)
                    } else {
                        Text(balance.basis).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let c = closedYear {
                        Label("\(String(c.year))", systemImage: c.isReconciled || c.computedBalance == nil ? "lock.fill" : "lock.trianglebadge.exclamationmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(c.isReconciled || c.computedBalance == nil ? Theme.positive : Theme.warning)
                            .help(c.isReconciled ? "Jahr \(c.year) abgeschlossen, Stand stimmt" : "Jahr \(c.year) abgeschlossen – Differenz \(c.difference?.formatted() ?? "–")")
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(hovering ? Theme.brand.opacity(0.5) : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Kontodetail als eigenes Fenster: Saldo, Stände, Auszüge, Jahresabschlüsse.
struct AccountDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    let onEdit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    if let b = model.balances(at: model.today).first(where: { $0.account.id == account.id }) {
                        AccountDetail(account: account, balance: b, onEdit: { dismiss(); onEdit() })
                    }
                    YearClosingList(account: account)
                    StatementTimeline(account: account)
                }
                .padding(22)
            }
            Divider()
            HStack { Spacer(); Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent) }.padding(14)
        }
        .frame(width: 860, height: 760)
    }
}

/// Jahresabschlüsse eines Kontos.
struct YearClosingList: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        let list = model.yearClosings.filter { $0.accountID == account.id }
        Panel(title: "Jahresabschlüsse", subtitle: list.isEmpty ? "Lade die Jahresbescheinigung (Saldobestätigung, Zinsausweis, Steuerauszug) hoch – das Konto wird automatisch abgeschlossen." : nil) {
            ForEach(list) { c in
                HStack {
                    Image(systemName: c.isReconciled || c.computedBalance == nil ? "lock.fill" : "lock.trianglebadge.exclamationmark")
                        .foregroundStyle(c.isReconciled || c.computedBalance == nil ? Theme.positive : Theme.warning)
                    Text("\(String(c.year))").bold()
                    Text("Stand per 31.12. gemäss Bescheinigung").foregroundStyle(.secondary)
                    Spacer()
                    MoneyText(money: c.statementBalance).bold()
                    if let d = c.difference, !c.isReconciled {
                        Text("Differenz \(d.formatted(signed: true))").font(.caption).foregroundStyle(Theme.warning)
                    } else if c.computedBalance != nil {
                        Text("stimmt").font(.caption).foregroundStyle(Theme.positive)
                    }
                }
            }
        }
    }
}

struct AccountDetail: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let balance: AccountBalance
    let onEdit: () -> Void
    @State private var snapDate = LocalDate.today()
    @State private var snapValue = Money.zero()

    var body: some View {
        let snaps = model.snapshots.filter { $0.accountID == account.id }.sorted { $0.date > $1.date }
        Panel(title: account.name, subtitle: "\(account.type.label) · \(account.currency)\(account.iban.map { " · \($0)" } ?? "")") {
            HStack {
                KPI(title: "Saldo heute", value: balance.balance.formatted(), detail: balance.basis, warning: !balance.isComplete)
                VStack(alignment: .leading) {
                    if let inst = model.institutions.first(where: { $0.id == account.institutionID }) {
                        Text(inst.name).bold()
                        Text(inst.integrationNote).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Kontostand erfassen …") { model.quickEntryAccountID = account.id; model.openQuickEntry(.balance) }
                        .buttonStyle(.borderedProminent)
                    Button("Konto bearbeiten …", action: onEdit)
                    Button("Buchungen anzeigen") { model.selection = .transactions }
                }
            }
            Text("Bestätigte Stände").font(.subheadline.bold()).padding(.top, 6)
            Text("Ein Stand aus einem Auszug ist die Basis; spätere Buchungen werden fortgeschrieben.").font(.caption).foregroundStyle(.secondary)
            ForEach(snaps.prefix(24)) { s in
                HStack {
                    Text(s.date.swissFormatted).monospacedDigit()
                    Text(s.source.label).font(.caption).foregroundStyle(.secondary)
                    if let doc = model.document(s.documentID) { Text(doc.fileName).font(.caption).lineLimit(1) }
                    Spacer()
                    MoneyText(money: s.balance)
                    Button(role: .destructive) { model.delete(s, reason: "Stand entfernt") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
            HStack {
                LocalDatePicker(title: "Stand per", date: $snapDate).frame(width: 220)
                MoneyField(title: "Betrag", money: Binding(get: { Money(minorUnits: snapValue.minorUnits, currency: account.currency) },
                                                           set: { snapValue = $0 })).frame(width: 200)
                Button("Manuell erfassen") {
                    model.save(BalanceSnapshot(accountID: account.id, date: snapDate,
                                               balance: Money(minorUnits: snapValue.minorUnits, currency: account.currency),
                                               source: .manual), reason: "Manueller Stand")
                }.disabled(snapValue.isZero && account.type != .creditCard)
            }
        }
    }
}

struct LiquidityChart: View {
    @Environment(AppModel.self) private var model
    @Binding var selectedAccounts: Set<UUID>
    @Binding var months: Int

    var body: some View {
        let accounts = model.accounts.filter { !$0.isArchived && $0.owner.isPerson }
        let chosen = selectedAccounts.isEmpty ? Set(accounts.filter { $0.type.isLiquid || $0.type == .creditCard }.map(\.id)) : selectedAccounts
        let current = model.today.yearMonth
        let points = YearMonth.range(model.clampToStart(current.adding(-(months - 1))), current).flatMap { m -> [ChartPoint] in
            let date = m == current ? model.today : m.lastDay
            return accounts.filter { chosen.contains($0.id) }.map { a in
                let b = BalanceEngine.balance(of: a, at: date, snapshots: model.snapshots, transactions: model.balanceTransactions)
                return ChartPoint(date: m.chartDate, label: m.shortName, value: (model.converter.convert(b.balance) ?? b.balance).doubleValue, series: a.name)
            }
        }
        Panel(title: "Entwicklung Liquidität und Konten", subtitle: "Saldo per Monatsende je Konto") {
            HStack {
                Picker("", selection: $months) { Text("6 M").tag(6); Text("12 M").tag(12); Text("24 M").tag(24) }
                    .pickerStyle(.segmented).frame(width: 200).labelsHidden()
                Menu("Konten (\(chosen.count))") {
                    ForEach(accounts) { a in
                        Button { toggle(a.id, defaults: chosen) } label: {
                            Label(a.name, systemImage: chosen.contains(a.id) ? "checkmark" : "")
                        }
                    }
                    Divider()
                    Button("Standard (liquide Konten)") { selectedAccounts = [] }
                }.frame(width: 160)
            }
            Chart(points) { p in
                LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(by: .value("Konto", p.series))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
            }
            .chartForegroundStyleScale(range: Theme.chart)
            .frame(height: 240)
        }
    }

    private func toggle(_ id: UUID, defaults: Set<UUID>) {
        var s = selectedAccounts.isEmpty ? defaults : selectedAccounts
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        selectedAccounts = s
    }
}

struct AccountEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var account: Account
    @State private var hasOpening: Bool
    @State private var newInstitution = ""
    @State private var mergeTarget: Account?

    init(account: Account) {
        _account = State(initialValue: account)
        _hasOpening = State(initialValue: account.openingBalance != nil)
    }

    var body: some View {
        Form {
            TextField("Name", text: $account.name)
            Picker("Institut", selection: $account.institutionID) {
                Text("Keines").tag(UUID?.none)
                ForEach(model.institutions) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            HStack {
                TextField("Neues Institut", text: $newInstitution)
                Button("Anlegen") {
                    let inst = Institution(name: newInstitution, kind: .bank, integrationNote: "Manueller Import über Auszüge.")
                    model.save(inst, reason: "Institut angelegt")
                    account.institutionID = inst.id
                    newInstitution = ""
                }.disabled(newInstitution.isEmpty)
            }
            Picker("Typ", selection: $account.type) { ForEach(AccountType.allCases, id: \.self) { Text($0.label).tag($0) } }
            Picker("Inhaber", selection: $account.owner) {
                Text("Privat").tag(EntityRef.person)
                ForEach(model.companies) { Text("GmbH: \($0.name)").tag(EntityRef.company($0.id)) }
            }
            TextField("Währung", text: $account.currency)
            TextField("IBAN (für automatische Zuordnung von Auszügen und Transfers)", text: Binding(get: { account.iban ?? "" }, set: { account.iban = $0.isEmpty ? nil : $0 }))
            if account.type == .creditCard {
                TextField("Letzte 4 Kartenziffern", text: Binding(get: { account.cardLast4 ?? "" },
                                                                   set: { let d = String($0.filter(\.isNumber).prefix(4)); account.cardLast4 = d.isEmpty ? nil : d }))
            }
            TextField("Weitere Währungen (z. B. USD, EUR)", text: Binding(get: { (account.extraCurrencies ?? []).joined(separator: ", ") }, set: { v in
                let list = v.uppercased().split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init)
                    .filter { $0.count == 3 && $0.allSatisfy(\.isLetter) && $0 != account.currency }
                account.extraCurrencies = list.isEmpty ? nil : Array(Set(list)).sorted()
            }))
            .help("Mehrwährungskonto: Guthaben und Buchungen in diesen Währungen gehören ebenfalls zu diesem Konto")
            TextField("Erkennungswörter (Komma trennt)", text: Binding(get: { (account.keywords ?? []).joined(separator: ", ") }, set: { v in
                let list = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                account.keywords = list.isEmpty ? nil : list
            }))
            .help("Wörter, die auf Auszügen oder Überweisungen dieses Kontos stehen – z. B. Kontonummer oder „Sparkonto Ferien“")
            Toggle("Anfangssaldo erfassen", isOn: $hasOpening)
            if hasOpening {
                MoneyField(title: "Anfangssaldo", money: Binding(get: { account.openingBalance ?? .zero(account.currency) }, set: { account.openingBalance = $0 }))
                LocalDatePicker(title: "per", date: Binding(get: { account.openingDate ?? LocalDate.today() }, set: { account.openingDate = $0 }))
            }
            Toggle("Archiviert", isOn: $account.isArchived)
            TextField("Notizen", text: $account.notes)
            let others = model.accounts.filter { $0.id != account.id && !$0.isArchived && $0.owner == account.owner }
            if model.accounts.contains(where: { $0.id == account.id }) && !others.isEmpty {
                Menu("Doppelt angelegt? Mit anderem Konto zusammenführen …") {
                    ForEach(others) { other in
                        Button("In „\(other.name)“ zusammenführen") { mergeTarget = other }
                    }
                }
                .help("Buchungen, Stände und Kennungen dieses Kontos wandern zum gewählten Konto; dieses Konto wird archiviert.")
            }
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    var a = account
                    a.currency = a.currency.uppercased()
                    if !hasOpening { a.openingBalance = nil; a.openingDate = nil }
                    else if a.openingDate == nil { a.openingDate = LocalDate.today() }
                    if let ob = a.openingBalance { a.openingBalance = Money(minorUnits: ob.minorUnits, currency: a.currency) }
                    model.save(a, reason: "Konto gespeichert")
                    model.reclassifyOpenAfterNewAccount()
                    dismiss()
                }.disabled(account.name.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .padding()
        .confirmationDialog("„\(account.name)“ in „\(mergeTarget?.name ?? "")“ zusammenführen?",
                            isPresented: Binding(get: { mergeTarget != nil }, set: { if !$0 { mergeTarget = nil } })) {
            Button("Zusammenführen") {
                if let target = mergeTarget, let source = model.accounts.first(where: { $0.id == account.id }) {
                    model.mergeAccount(source, into: target)
                }
                mergeTarget = nil
                dismiss()
            }
        } message: {
            Text("Alle Buchungen, Kontostände und gelernten Kennungen wandern zum Zielkonto. Dieses Konto wird archiviert – es wird nichts gelöscht.")
        }
    }
}


/// Zeitleiste der importierten Auszüge eines Kontos: Startwert, Fortsetzungen, Lücken.
struct StatementTimeline: View {
    @Environment(AppModel.self) private var model
    let account: Account

    var body: some View {
        let records = model.importRecords.filter { $0.accountID == account.id && !$0.undone }
            .sorted { ($0.period?.start ?? LocalDate.today()) > ($1.period?.start ?? LocalDate.today()) }
        if !records.isEmpty {
            let periods = records.compactMap(\.period)
            let problems = records.filter { $0.continuity?.isProblem == true }.count
            Panel(title: "Auszüge", subtitle: periods.isEmpty ? nil
                  : "Abgedeckt: \(periods.map(\.start).min()!.swissFormatted) – \(periods.map(\.end).max()!.swissFormatted) · \(problems == 0 ? "lückenlos" : "\(problems) Hinweise")") {
                ForEach(records) { r in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(r.continuity))
                            .foregroundStyle(r.continuity?.isProblem == true ? Theme.warning : Theme.brand)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(r.period.map { "\($0.start.swissFormatted) – \($0.end.swissFormatted)" } ?? r.fileName).font(.callout.weight(.medium))
                                Text(label(r.continuity)).font(.caption).foregroundStyle(.secondary)
                            }
                            if let note = r.notices.first { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            if let o = r.period?.opening { Text("Anfang \(o.formatted())").font(.caption).monospacedDigit() }
                            if let c = r.period?.closing { Text("Ende \(c.formatted())").font(.caption).monospacedDigit() }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func icon(_ s: ContinuityStatus?) -> String {
        switch s {
        case .first?: return "flag.fill"
        case .continuous?: return "link"
        case .gap?: return "exclamationmark.triangle.fill"
        case .balanceMismatch?: return "exclamationmark.triangle.fill"
        case .overlap?: return "square.on.square"
        case .earlier?: return "arrow.uturn.backward"
        case nil: return "doc"
        }
    }

    private func label(_ s: ContinuityStatus?) -> String {
        switch s {
        case .first?: return "Startwert"
        case .continuous?: return "Fortsetzung"
        case .gap?: return "Lücke davor"
        case .balanceMismatch?: return "Saldo weicht ab"
        case .overlap?: return "Überschneidung"
        case .earlier?: return "Älterer Auszug"
        case nil: return ""
        }
    }
}
