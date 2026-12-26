import SwiftUI
import Charts
import FinanceCore

// MARK: - Betrag bearbeiten (nur Monat / ab Monat / Zeitraum)

/// Budget einer Kategorie ändern – mit klarer Gültigkeit und Vorschau, was danach gilt.
struct BudgetAmountEditor: View {
    @Environment(AppModel.self) private var model
    let categoryID: String
    let month: YearMonth

    enum ScopeKind: String, CaseIterable, Identifiable { case month, from, period; var id: String { rawValue } }

    @State private var amount = Money.zero()
    @State private var kind: ScopeKind = .from
    @State private var periodFrom = YearMonth.current()
    @State private var periodTo = YearMonth.current()
    @State private var fieldKey = UUID()
    @State private var loadedFor: String = ""

    var body: some View {
        let monthName = YearMonth.germanMonthNames[month.month - 1]
        let current = model.budgetAmounts(month)[categoryID] ?? .zero(model.base)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Budget pro Monat").font(.callout.weight(.semibold))
                Spacer()
                MoneyField(title: "Betrag", money: $amount).frame(width: 140).id(fieldKey)
            }
            Picker("Gilt", selection: $kind) {
                Text("Nur \(monthName)").tag(ScopeKind.month)
                Text("Ab \(monthName)").tag(ScopeKind.from)
                Text("Zeitraum").tag(ScopeKind.period)
            }
            .pickerStyle(.segmented).labelsHidden()
            if kind == .period {
                HStack(spacing: 8) {
                    Text("von").font(.caption).foregroundStyle(.secondary)
                    MonthStepper(month: $periodFrom)
                    Text("bis").font(.caption).foregroundStyle(.secondary)
                    MonthStepper(month: $periodTo)
                }
            }
            Text(preview(current: current)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                let average = model.averageSpending(categoryID: categoryID, before: month)
                if !average.isZero {
                    Button("Ø \(average.formatted(fractionDigits: 0))") { amount = average; fieldKey = UUID() }
                        .help("Durchschnitt der letzten drei Monate übernehmen")
                }
                if let previous = model.budgetAmounts(month.previous)[categoryID], previous != current {
                    Button("Wie Vormonat (\(previous.formatted(fractionDigits: 0)))") { amount = previous; fieldKey = UUID() }
                }
                Spacer()
                Button("Speichern") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(amount == current && kind == .from || periodTo < periodFrom && kind == .period)
                    .keyboardShortcut(.defaultAction)
            }
            .font(.caption)
        }
        .onAppear { load() }
        .onChange(of: categoryID) { _, _ in load() }
        .onChange(of: month) { _, _ in load() }
    }

    private var scope: BudgetScope {
        switch kind {
        case .month: return .month(month)
        case .from: return .from(month)
        case .period: return .period(min(periodFrom, periodTo), max(periodFrom, periodTo))
        }
    }

    private func load() {
        let key = "\(categoryID)|\(month)"
        guard loadedFor != key else { return }
        loadedFor = key
        amount = model.budgetAmounts(month)[categoryID] ?? .zero(model.base)
        if let p = model.periodLine(categoryID, in: month) {
            kind = p.validFrom == p.validTo ? .month : .period
            periodFrom = p.validFrom
            periodTo = p.validTo ?? p.validFrom
        } else {
            kind = .from
            periodFrom = month
            periodTo = month.adding(2)
        }
        fieldKey = UUID()
    }

    private func preview(current: Money) -> String {
        let a = amount.formatted(fractionDigits: 0)
        switch kind {
        case .month:
            let after = model.budgetAmounts(month.next)[categoryID]
            return "\(a) nur im \(month.displayName). Danach wieder \(after?.formatted(fractionDigits: 0) ?? "wie bisher")."
        case .from:
            return "\(a) ab \(month.displayName) dauerhaft (frühere Monate bleiben). Spätere Zeiträume, z. B. ein Plan, bleiben bestehen."
        case .period:
            let lo = min(periodFrom, periodTo), hi = max(periodFrom, periodTo)
            let after = model.budgetAmounts(hi.next)[categoryID]
            return "\(a) von \(lo.displayName) bis \(hi.displayName). Danach wieder \(after?.formatted(fractionDigits: 0) ?? "wie bisher")."
        }
    }

    private func save() {
        if case .from = scope {
            model.requestBudget(categoryID: categoryID, amount: amount, from: month)
        } else {
            model.editBudget(categoryID: categoryID, amount: amount, scope: scope)
        }
        loadedFor = ""
        load()
    }
}

/// Kleiner Monatswähler ohne Startmonat-Sperre (für Zeiträume in der Zukunft).
struct MonthStepper: View {
    @Binding var month: YearMonth

    var body: some View {
        HStack(spacing: 4) {
            Button { month = month.previous } label: { Image(systemName: "chevron.left") }
            Text(month.shortName).font(.callout.weight(.medium)).monospacedDigit().frame(minWidth: 70)
            Button { month = month.next } label: { Image(systemName: "chevron.right") }
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

// MARK: - Geld verschieben

/// Betrag von einer Kategorie in eine andere schieben – nur in diesem Monat.
struct MoveMoneySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    let categoryID: String
    @State private var other = ""
    @State private var intoThis = true
    @State private var amount = Money.zero()
    @State private var fieldKey = UUID()

    var body: some View {
        let env = model.envelope(month)
        let candidates = env.lines.filter { $0.categoryID != categoryID && !(model.category($0.categoryID)?.isSavings ?? false) }
        let source = intoThis ? other : categoryID
        let available = env.line(source)?.rest ?? .zero(model.base)
        VStack(alignment: .leading, spacing: 14) {
            Text("Geld verschieben").font(.title2.bold())
            Text("Nur im \(month.displayName) – das Budget der Kategorien bleibt, wie es ist.").font(.callout).foregroundStyle(.secondary)
            Picker("Richtung", selection: $intoThis) {
                Text("Zu \(model.shortCategoryName(categoryID))").tag(true)
                Text("Von \(model.shortCategoryName(categoryID)) weg").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden()
            Picker(intoThis ? "Woher" : "Wohin", selection: $other) {
                Text("Kategorie wählen").tag("")
                ForEach(candidates.sorted { $0.rest > $1.rest }) { l in
                    Text("\(model.categoryName(l.categoryID)) – noch \(l.rest.formatted(fractionDigits: 0))").tag(l.categoryID)
                }
            }
            HStack {
                MoneyField(title: "Betrag", money: $amount).frame(width: 160).id(fieldKey)
                if !source.isEmpty, available.isPositive {
                    Button("Alles (\(available.formatted(fractionDigits: 0)))") { amount = available; fieldKey = UUID() }.buttonStyle(.link)
                }
            }
            if !source.isEmpty, amount > available {
                Label("Dort sind nur noch \(available.formatted(fractionDigits: 0)) übrig – der Topf geht ins Minus.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.warning)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                Button("Verschieben") {
                    if intoThis { model.moveMoney(from: other, to: categoryID, amount: amount, month: month) }
                    else { model.moveMoney(from: categoryID, to: other, amount: amount, month: month) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(other.isEmpty || !amount.isPositive)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}

// MARK: - Sonderbudget anlegen / bearbeiten

struct SpecialBudgetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let original: BudgetSpecial?
    @State private var name = ""
    @State private var categoryID = "ferien"
    @State private var total = Money.zero()
    @State private var from = YearMonth.current()
    @State private var to = YearMonth.current()
    @State private var leftover: SpecialLeftoverPolicy = .ask
    @State private var fieldKey = UUID()

    init(special: BudgetSpecial?, month: YearMonth, categoryID: String? = nil) {
        original = special
        _name = State(initialValue: special?.name ?? "")
        _categoryID = State(initialValue: special?.categoryID ?? categoryID ?? "ferien")
        _total = State(initialValue: special?.total ?? .zero())
        _from = State(initialValue: special?.from ?? month)
        _to = State(initialValue: special?.to ?? month.adding(2))
        _leftover = State(initialValue: special?.leftover ?? .ask)
    }

    var body: some View {
        let draft = BudgetSpecial(id: original?.id ?? UUID(), name: name.isEmpty ? "Sonderbudget" : name, categoryID: categoryID, total: total,
                                  from: min(from, to), to: max(from, to), leftover: leftover, planID: original?.planID)
        let choices = model.categories.filter { !$0.isIncome && !$0.isArchived && !$0.isSavings && !$0.isExtraordinary }
            .sorted { $0.name < $1.name }
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Neues Sonderbudget" : "Sonderbudget bearbeiten").font(.title2.bold())
            Text("Ein Betrag für einen Zweck in einem Zeitraum – kommt zum normalen Budget der Kategorie dazu, wird auf die Monate verteilt und spart an, bis es gebraucht wird.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Wofür", text: $name, prompt: Text("z. B. London, Skiferien, Auto-Service"))
                Picker("Kategorie", selection: $categoryID) {
                    ForEach(choices) { Text($0.name).tag($0.id) }
                }
                LabeledContent("Betrag gesamt") { MoneyField(title: "Betrag", money: $total).frame(width: 160).id(fieldKey) }
                LabeledContent("Von") { MonthStepper(month: $from) }
                LabeledContent("Bis") { MonthStepper(month: $to) }
                Picker("Was am Ende übrig ist", selection: $leftover) {
                    Text("Im Monatsabschluss fragen").tag(SpecialLeftoverPolicy.ask)
                    Text("Zurück ins allgemeine Budget").tag(SpecialLeftoverPolicy.release)
                    Text("Im Folgemonat noch verfügbar").tag(SpecialLeftoverPolicy.keep)
                }
            }
            .formStyle(.grouped)
            if total.isPositive {
                let shares = monthsList(draft).map { "\($0.shortName) \(draft.share(in: $0).formatted(currencyCode: false, fractionDigits: 0))" }
                Text("\(draft.months) Monat\(draft.months == 1 ? "" : "e"): " + shares.prefix(6).joined(separator: " · ") + (shares.count > 6 ? " …" : ""))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack {
                if let original {
                    Button("Löschen", role: .destructive) { model.deleteSpecial(original); dismiss() }
                }
                Spacer()
                Button("Abbrechen") { dismiss() }
                Button("Speichern") { model.saveSpecial(draft); dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!total.isPositive || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 540)
    }

    private func monthsList(_ s: BudgetSpecial) -> [YearMonth] {
        var out: [YearMonth] = []
        var m = s.from
        while m <= s.to { out.append(m); m = m.next }
        return out
    }
}

// MARK: - Sonderbudgets auf der Budget-Seite

struct SpecialsSection: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    @Binding var editing: BudgetSpecial?
    @Binding var creating: Bool
    @State private var deleting: BudgetSpecial?

    var body: some View {
        let list = model.specialsToShow(around: month)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sonderbudgets").font(.title2.weight(.bold))
                    Text("laufen aus, Rest wird im Abschluss entschieden").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button { creating = true } label: { Label("Sonderbudget", systemImage: "plus") }.buttonStyle(.borderless)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 380), spacing: 12)], spacing: 12) {
                    ForEach(list) { card($0) }
                }
            }
            .confirmationDialog("Sonderbudget „\(deleting?.name ?? "")“ löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Löschen", role: .destructive) { if let d = deleting { model.deleteSpecial(d) }; deleting = nil }
                Button("Abbrechen", role: .cancel) { deleting = nil }
            } message: {
                Text("Der Betrag fällt in allen Monaten weg – auch in vergangenen. Zum Beenden ab jetzt „Ende diesen Monat“ wählen.")
            }
        }
    }

    private func card(_ sp: BudgetSpecial) -> some View {
        let running = sp.covers(month)
        let upcoming = sp.from > month
        let left = running ? model.specialLeft(sp, in: month) : .zero(model.base)
        let status: String = upcoming ? "ab \(sp.from.displayName)"
            : (running ? (sp.to == month ? "endet diesen Monat" : "bis \(sp.to.displayName)") : (sp.resolved ? "beendet" : "beendet – Rest im Abschluss entscheiden"))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "suitcase.fill").font(.system(size: 13)).foregroundStyle(Theme.gold)
                    .frame(width: 32, height: 32).background(Theme.gold.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(sp.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text("\(model.shortCategoryName(sp.categoryID)) · \(sp.from.shortName) – \(sp.to.shortName)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Bearbeiten …") { editing = sp }
                    if running && sp.to > month {
                        Button("Ende \(month.displayName): Rest zurück ins Budget") { model.endSpecial(sp, at: month, leftover: .release) }
                        Button("Ende \(month.displayName): Rest behalten") { model.endSpecial(sp, at: month, leftover: .keep) }
                    }
                    // Gleicher Betrag pro Monat, ein Monat mehr – frühere Monate bleiben, wie sie waren
                    let longer = sp.extended()
                    Button("Um einen Monat verlängern (+\((longer.total - sp.total).formatted(fractionDigits: 0)))") { model.saveSpecial(longer) }
                    Divider()
                    Button("Löschen …", role: .destructive) { deleting = sp }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(sp.total.formatted(fractionDigits: 0)).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                Text(status).font(.caption.weight(.medium)).foregroundStyle(running ? Theme.brand : .secondary).lineLimit(1)
            }
            if running {
                let total = sp.allocated(through: month)
                ProgressView(value: total.isPositive ? min(1, max(0, left.doubleValue / total.doubleValue)) : 0)
                    .tint(Theme.gold)
                Text("+\(sp.share(in: month).formatted(currencyCode: false, fractionDigits: 0)) diesen Monat · im Topf noch \(left.formatted(fractionDigits: 0)) von \(total.formatted(fractionDigits: 0)) zugeteilt")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            Text(sp.leftover == .release ? "Rest am Ende: zurück ins Budget" : (sp.leftover == .keep ? "Rest am Ende: bleibt einen Monat" : "Rest am Ende: wird gefragt"))
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(running ? Theme.gold.opacity(0.45) : Theme.cardBorder))
    }
}

// MARK: - Einnahmen für einen Monat / Zeitraum

struct IncomeEditor: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    var done: () -> Void = {}
    @State private var amount = Money.zero()
    @State private var from = YearMonth.current()
    @State private var to = YearMonth.current()
    @State private var fieldKey = UUID()

    var body: some View {
        let normal = model.settings.incomePlan.budgetableMonthlyIncome
        VStack(alignment: .leading, spacing: 10) {
            Text("Einnahmen für \(month.displayName)").font(.headline)
            Text("Normales Einkommen gemäss Einstellungen: \(normal.formatted(fractionDigits: 0)) pro Monat. Hier legst du ein anderes Einkommen für einzelne Monate fest (z. B. Studium, Teilzeit, Ferienjob).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                MoneyField(title: "Betrag", money: $amount).frame(width: 150).id(fieldKey)
                Text("pro Monat").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("von").font(.caption).foregroundStyle(.secondary)
                MonthStepper(month: $from)
                Text("bis").font(.caption).foregroundStyle(.secondary)
                MonthStepper(month: $to)
            }
            HStack {
                if model.incomePeriod(for: month) != nil {
                    Button("Wieder normales Einkommen") { model.setIncome(nil, from: min(from, to), to: max(from, to)); done() }
                }
                Spacer()
                Button("Speichern") { model.setIncome(amount, from: min(from, to), to: max(from, to)); done() }
                    .buttonStyle(.borderedProminent).disabled(!amount.isPositive)
            }
        }
        .padding(16)
        .frame(width: 400)
        .onAppear {
            let p = model.incomePeriod(for: month)
            amount = p?.monthlyAmount ?? model.budgetReport(month).plannedIncome
            from = p?.from ?? month
            to = p?.to ?? month
            fieldKey = UUID()
        }
    }
}

// MARK: - Verlauf einer Kategorie

/// Budget (verfügbar) und Ausgaben der letzten sechs Monate.
struct CategoryHistoryChart: View {
    @Environment(AppModel.self) private var model
    let categoryID: String
    let month: YearMonth

    struct Bar: Identifiable { let id = UUID(); let month: String; let kind: String; let value: Double }

    var body: some View {
        let months = (0..<6).map { month.adding(-5 + $0) }.filter { m in model.trackingStartMonth.map { m >= $0 } ?? true }
        let bars = months.flatMap { m -> [Bar] in
            let line = model.envelope(m).line(categoryID)
            return [Bar(month: m.shortName, kind: "Budget", value: (line?.budget ?? .zero(model.base)).doubleValue + (line?.special ?? .zero(model.base)).doubleValue),
                    Bar(month: m.shortName, kind: "Ausgegeben", value: (line?.spent ?? .zero(model.base)).doubleValue)]
        }
        if months.count >= 2 {
            Chart(bars) { b in
                BarMark(x: .value("Monat", b.month), y: .value("CHF", b.value))
                    .foregroundStyle(by: .value("Art", b.kind))
                    .position(by: .value("Art", b.kind))
            }
            .chartForegroundStyleScale(["Budget": Theme.brand.opacity(0.28), "Ausgegeben": Theme.brand])
            .chartLegend(position: .bottom)
            .frame(height: 140)
        }
    }
}

// MARK: - Rückgängig

struct BudgetUndoBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let last = model.lastBudgetEdit {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.positive)
                Text("Gespeichert: \(last.reason)").font(.callout).lineLimit(2)
                Spacer()
                Button("Rückgängig") { withAnimation { model.undoLastBudgetEdit() } }
                Button { withAnimation { model.lastBudgetEdit = nil } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
            }
            .padding(10)
            .background(Theme.positive.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// MARK: - Alle Beträge auf einmal

/// Alle Budgetposten bearbeiten – mit Gültigkeit (nur Monat / ab Monat / Zeitraum) und „Schnell ausfüllen“.
struct BudgetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    @State private var amounts: [String: Money] = [:]
    @State private var removed: Set<String> = []
    @State private var kind: BudgetAmountEditor.ScopeKind = .from
    @State private var periodFrom: YearMonth
    @State private var periodTo: YearMonth
    @State private var newCategory: String?
    @State private var fieldKey = UUID()
    @State private var filled: String?

    init(month: YearMonth) {
        self.month = month
        _periodFrom = State(initialValue: month)
        _periodTo = State(initialValue: month.adding(2))
    }

    private var scope: BudgetScope {
        switch kind {
        case .month: return .month(month)
        case .from: return .from(month)
        case .period: return .period(min(periodFrom, periodTo), max(periodFrom, periodTo))
        }
    }

    var body: some View {
        let active = BudgetEngine.activeLines(model.budgetLines, in: month)
        let current = Dictionary(active.map { ($0.categoryID, $0.monthlyAmount) }, uniquingKeysWith: { a, _ in a })
        let ids = active.map(\.categoryID) + amounts.keys.filter { current[$0] == nil }.sorted()
        let fixedIDs = ids.filter { model.budgetLocked($0) }
        let flexibleIDs = ids.filter { !model.budgetLocked($0) }
        let monthName = YearMonth.germanMonthNames[month.month - 1]
        let total = Money.sum(ids.filter { !removed.contains($0) }.map { amounts[$0] ?? current[$0] ?? .zero(model.base) }, currency: model.base)
        let income = model.budgetReport(month).plannedIncome
        let changes = changeSet(current: current)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Budget bearbeiten").font(.title2.bold())
                Text(month.displayName).font(.title3).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(BudgetQuickFill.allCases) { fill in
                        Button(fill.label) { quickFill(fill, ids: flexibleIDs) }
                    }
                    Divider()
                    Button("Änderungen verwerfen") { amounts = [:]; removed = []; filled = nil; fieldKey = UUID() }
                } label: { Label("Schnell ausfüllen", systemImage: "wand.and.stars") }
                .fixedSize()
                .help("Alle flexiblen Posten auf einmal ausfüllen – Fixkosten bleiben")
            }
            Picker("Gilt", selection: $kind) {
                Text("Nur \(monthName)").tag(BudgetAmountEditor.ScopeKind.month)
                Text("Ab \(monthName) dauerhaft").tag(BudgetAmountEditor.ScopeKind.from)
                Text("Zeitraum").tag(BudgetAmountEditor.ScopeKind.period)
            }
            .pickerStyle(.segmented).labelsHidden()
            if kind == .period {
                HStack(spacing: 8) {
                    Text("von").font(.caption).foregroundStyle(.secondary)
                    MonthStepper(month: $periodFrom)
                    Text("bis").font(.caption).foregroundStyle(.secondary)
                    MonthStepper(month: $periodTo)
                    Text("danach wieder wie vorher").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let filled { Text(filled).font(.caption).foregroundStyle(Theme.brand) }
            Form {
                Section("Flexibel") { ForEach(flexibleIDs, id: \.self) { row($0, current: current) } }
                if !fixedIDs.isEmpty { Section("Fix (nicht verhandelbar)") { ForEach(fixedIDs, id: \.self) { row($0, current: current) } } }
                Section {
                    HStack {
                        CategoryPicker(title: "Kategorie hinzufügen", categories: model.categories.filter { c in !ids.contains(c.id) && !c.isIncome },
                                       selection: $newCategory)
                        Button("Hinzufügen") {
                            if let c = newCategory { amounts[c] = amounts[c] ?? .zero(model.base); newCategory = nil }
                        }.disabled(newCategory == nil)
                    }
                }
            }
            .formStyle(.grouped)
            .id(fieldKey)
            HStack(spacing: 18) {
                LabeledContent("Total") { Text(total.formatted(fractionDigits: 0)).bold().monospacedDigit() }.fixedSize()
                LabeledContent("Einnahmen") { Text(income.formatted(fractionDigits: 0)).monospacedDigit() }.fixedSize()
                if let cap = model.settings.spendingCap {
                    Text(total > cap ? "Limit \(cap.formatted(fractionDigits: 0)) um \((total - cap).formatted(fractionDigits: 0)) überschritten"
                                     : "Limit \(cap.formatted(fractionDigits: 0)) – noch \((cap - total).formatted(fractionDigits: 0)) frei")
                        .font(.caption).foregroundStyle(total > cap ? Theme.negative : .secondary)
                }
                Spacer()
            }
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Text(changes.isEmpty ? "Keine Änderungen" : "\(changes.count) Änderung\(changes.count == 1 ? "" : "en") \(model.scopeText(scope))")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Speichern") {
                    model.editBudgets(changes, scope: scope, reason: "\(changes.count) Budgetposten \(model.scopeText(scope))")
                    dismiss()
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(changes.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 680, height: 720)
    }

    private func row(_ id: String, current: [String: Money]) -> some View {
        let isRemoved = removed.contains(id)
        let before = current[id]
        return HStack(spacing: 8) {
            CategoryAvatar(category: model.category(id), size: 20)
            Text(model.categoryName(id)).lineLimit(1).strikethrough(isRemoved)
            if model.periodLine(id, in: month) != nil {
                Image(systemName: "calendar.badge.clock").font(.caption).foregroundStyle(Theme.brand).help("Gilt in diesem Monat nur für einen Zeitraum")
            }
            Spacer()
            if let before, let new = amounts[id], new != before {
                Text("bisher \(before.formatted(currencyCode: false, fractionDigits: 0))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            MoneyField(title: "", money: Binding(get: { amounts[id] ?? before ?? .zero(model.base) }, set: { amounts[id] = $0 }))
                .frame(width: 130).disabled(isRemoved)
            Button {
                if isRemoved { removed.remove(id) } else { removed.insert(id) }
            } label: { Image(systemName: isRemoved ? "arrow.uturn.backward.circle" : "xmark.circle") }
            .buttonStyle(.borderless)
            .help(isRemoved ? "Doch behalten" : "Kein Budget \(model.scopeText(scope))")
        }
    }

    private func changeSet(current: [String: Money]) -> [String: Money?] {
        var out: [String: Money?] = [:]
        for (id, value) in amounts where !removed.contains(id) && value != current[id] { out[id] = .some(value) }
        for id in removed where current[id] != nil { out[id] = .some(nil) }
        return out
    }

    private func quickFill(_ fill: BudgetQuickFill, ids: [String]) {
        let spent = (1...3).map { model.monthSummary(month.adding(-$0)).expensesByCategory }
        let values = BudgetQuickFill.values(fill, ids: ids, previousBudget: model.budgetAmounts(month.previous), spent: spent, currency: model.base)
        for (id, v) in values { amounts[id] = v }
        filled = "\(fill.label): \(values.count) flexible Posten ausgefüllt – prüfen und speichern."
        fieldKey = UUID()
    }
}

// MARK: - Jahresplan

/// Zwölf Monate auf einen Blick: was in welchem Monat budgetiert ist – inkl. Zeiträume (Pläne) und Sonderbudgets.
/// Klick auf eine Zelle öffnet den Monat mit der Kategorie.
struct BudgetYearPlanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var start: YearMonth
    var open: (YearMonth, String?) -> Void = { _, _ in }

    private let nameWidth: CGFloat = 210
    private let cellWidth: CGFloat = 78

    var body: some View {
        let months = (0..<12).map { start.adding($0) }
        let savings = Set(model.categories.filter(\.isSavings).map(\.id))
        let plan = BudgetYearPlan.build(months: months, lines: model.budgetLines, specials: model.settings.budgetSpecials, excluding: savings,
                                        income: { model.budgetReport($0).plannedIncome }, currency: model.base)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Jahresplan").font(.title2.bold())
                MonthStepper(month: $start)
                Text("bis \(months.last?.displayName ?? "")").font(.callout).foregroundStyle(.secondary)
                Spacer()
                legend(Theme.brand.opacity(0.12), "gilt nur im Zeitraum")
                legend(Theme.gold.opacity(0.25), "mit Sonderbudget")
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Was in welchem Monat gilt – Pläne des Coachs, „nur diesen Monat“-Änderungen und Sonderbudgets eingerechnet. Klick auf einen Betrag öffnet den Monat.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .trailing, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        Text("Kategorie").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: nameWidth, alignment: .leading)
                        ForEach(months, id: \.self) { m in
                            Button { open(m, nil); dismiss() } label: {
                                Text(m.shortName).font(.caption.weight(.semibold)).frame(width: cellWidth, alignment: .trailing)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(m == model.today.yearMonth ? Theme.brand : Color.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(plan.categoryIDs, id: \.self) { id in
                        GridRow {
                            HStack(spacing: 6) {
                                CategoryAvatar(category: model.category(id), size: 18)
                                Text(model.shortCategoryName(id)).font(.callout).lineLimit(1)
                            }
                            .frame(width: nameWidth, alignment: .leading)
                            ForEach(months, id: \.self) { m in cell(plan.cell(id, m), month: m, id: id, previous: plan.cell(id, m.previous)) }
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    summaryRow("Budget total", months) { plan.total($0, currency: model.base) }
                    summaryRow("Einnahmen", months) { plan.income[$0] ?? .zero(model.base) }
                    summaryRow("Sparen", months) { model.reservedForSaving($0) }
                    summaryRow("Frei", months, highlight: true) { m in (plan.income[m] ?? .zero(model.base)) - plan.total(m, currency: model.base) - model.reservedForSaving(m) }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(20)
        .frame(width: nameWidth + cellWidth * 12 + 60, height: 720)
    }

    private func cell(_ c: BudgetYearPlan.Cell?, month: YearMonth, id: String, previous: BudgetYearPlan.Cell?) -> some View {
        let total = c?.total ?? .zero(model.base)
        let changed = previous.map { $0.total != total } ?? false
        return Button { open(month, id); dismiss() } label: {
            VStack(alignment: .trailing, spacing: 0) {
                Text(total.isZero ? "–" : total.formatted(currencyCode: false, fractionDigits: 0))
                    .font(.callout.weight(changed ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(total.isZero ? .tertiary : .primary)
                if let c, c.special.isPositive {
                    Text("+\(c.special.formatted(currencyCode: false, fractionDigits: 0)) Sonder").font(.system(size: 9)).foregroundStyle(Theme.gold)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .frame(width: cellWidth, alignment: .trailing)
            .background((c?.special.isPositive ?? false) ? Theme.gold.opacity(0.14) : ((c?.isPeriod ?? false) ? Theme.brand.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(model.categoryName(id)) · \(month.displayName)")
    }

    private func summaryRow(_ title: String, _ months: [YearMonth], highlight: Bool = false, value: @escaping (YearMonth) -> Money) -> some View {
        GridRow {
            Text(title).font(.callout.weight(.semibold)).frame(width: nameWidth, alignment: .leading)
            ForEach(months, id: \.self) { m in
                let v = value(m)
                Text(v.formatted(currencyCode: false, fractionDigits: 0))
                    .font(.callout.weight(highlight ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(highlight ? (v.isNegative ? Theme.negative : Theme.positive) : .primary)
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .frame(width: cellWidth, alignment: .trailing)
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 14, height: 10)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}
