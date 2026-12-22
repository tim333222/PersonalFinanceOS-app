import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

struct BudgetView: View {
    @Environment(AppModel.self) private var model
    @State private var month = YearMonth.current()
    @State private var editing = false
    @State private var drill: BudgetDrill?
    /// Aufgeklappte Kategorien: Buchungen direkt unter der Karte.
    @State private var expanded: Set<String> = []
    @State private var heal: HealRequest?
    @Environment(\.layoutWidth) private var layoutWidth

    var body: some View {
        let report = model.budgetReport(month)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack(spacing: 10) {
                    MonthPicker(month: $month)
                    Spacer(minLength: 8)
                    Button { model.openCheckIn(month) } label: { Label("Monatsabschluss", systemImage: "calendar.badge.checkmark") }
                    Button { editing = true } label: { Label("Beträge bearbeiten", systemImage: "slider.horizontal.3") }
                        .help("Alle Budgetbeträge ab \(month.displayName) bearbeiten")
                }
                BudgetCoachBar()
                if let proposal = model.coachProposal {
                    CoachProposalCard(proposal: proposal)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                let pending = model.transactions.filter { $0.reviewStatus == .needsReview && $0.bookingDate.yearMonth == month && $0.amount.isNegative }
                if !pending.isEmpty {
                    Banner(text: "\(pending.count) Ausgabe\(pending.count == 1 ? "" : "n") über \(Money.sum(pending.map(\.amount.magnitude)).formatted()) \(pending.count == 1 ? "ist" : "sind") noch nicht bestätigt und deshalb noch nicht im Budget.",
                           icon: "exclamationmark.circle.fill", tint: Theme.warning, actionTitle: "Durchsehen") { model.openWalkthroughForReview() }
                }
                let env = model.envelope(month)
                BudgetHero(month: month, env: env, report: report)
                SavingsTargetsSection(month: month)
                BudgetAdviceSection(month: month)
                BudgetPlanBar(month: month)
                AIBriefCard(kind: .budget(month))
                let locked = model.lockedCategoryIDs
                let fixed = env.lines.filter { locked.contains($0.categoryID) }
                let daily = env.lines.filter { !locked.contains($0.categoryID) }
                budgetSection("Flexibel", subtitle: "Hier entscheidest du jeden Tag – und hier passt die App an, wenn du ein Ziel setzt", lines: daily)
                budgetSection("Nicht verhandelbar", subtitle: "Miete, Krankenkasse … bleiben, wie sie sind. Mit dem Schloss änderst du das.", lines: fixed)
                if !report.unbudgeted.isEmpty {
                    Panel(title: "Ausgaben ohne Budget", subtitle: "Für diese Kategorien gibt es noch keinen Betrag – setze einen, dann zählt sie im Plan") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                            ForEach(report.unbudgeted) { line in
                                HStack(spacing: 10) {
                                    CategoryAvatar(category: model.category(line.categoryID), size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(line.categoryName).font(.callout.weight(.medium)).lineLimit(2)
                                        Text("ausgegeben \(line.actual.formatted())").font(.caption).foregroundStyle(Theme.warning)
                                    }
                                    Spacer(minLength: 4)
                                    InlineMoneyField(value: .zero(line.actual.currency), width: 90) { model.requestBudget(categoryID: line.categoryID, amount: $0, from: month) }
                                        .help("Monatsbudget setzen (gilt ab \(month.displayName))")
                                }
                                .padding(10)
                                .background(Theme.page.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    AddBudgetRow(month: month, existing: Set(report.lines.map(\.categoryID)))
                    Spacer()
                    Text("Total \(report.totalBudget.formatted()) · Einkommen gemäss Plan \(report.plannedIncome.formatted()) · frei für Sparen und Puffer \((report.plannedIncome - report.totalBudget).formatted())")
                        .font(.caption).foregroundStyle(report.plannedIncome < report.totalBudget ? Theme.negative : .secondary)
                }
                if !report.consistencyWarnings.isEmpty {
                    DisclosureGroup("\(report.consistencyWarnings.count) Hinweis\(report.consistencyWarnings.count == 1 ? "" : "e") zur Planung") {
                        WarningList(warnings: report.consistencyWarnings)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                FlexRow(minItemWidth: 340) {
                    Panel(title: "Überschreitungen und Auswirkung") {
                        if report.overspentLines.isEmpty && report.unbudgeted.isEmpty {
                            Text("Keine Kategorie über Budget.").foregroundStyle(.secondary)
                        } else {
                            ForEach(report.overspentLines) { l in
                                HStack { Text(l.categoryName); Spacer(); MoneyText(money: l.actual - l.budget, signed: true) }
                            }
                            Divider()
                            HStack { Text("Überschreitungen total"); Spacer(); MoneyText(money: report.totalOverspend).bold() }
                            HStack { Text("Netto-Abweichung (inkl. Unterschreitungen)"); Spacer(); MoneyText(money: report.netVariance, signed: true) }
                            Text(report.bufferAfterVariance.isNegative
                                 ? "Die Abweichung übersteigt den Puffer um \(report.bufferAfterVariance.magnitude.formatted()). Dein Sparziel bleibt bei \(report.freeSavingGoal.formatted()) – es wird nicht automatisch reduziert; die Lücke wird hier sichtbar gemacht."
                                 : "Die Abweichung ist durch den Puffer gedeckt. Das Sparziel von \(report.freeSavingGoal.formatted()) ist nicht betroffen.")
                                .font(.callout).foregroundStyle(report.bufferAfterVariance.isNegative ? .orange : .secondary)
                        }
                    }
                    Panel(title: "Sparziele", subtitle: "Ziele direkt anklicken und ändern") {
                        goalRow("Freies Sparen", goal: report.freeSavingGoal, actual: report.freeSavingActual) { v in
                            var s = model.settings; s.savingsGoals.freeSavingMonthly = v; model.saveSettings(s)
                        }
                        goalRow("Säule 3a", goal: report.pillar3aGoal, actual: report.pillar3aActual) { v in
                            var s = model.settings; s.savingsGoals.pillar3aMonthly = v; model.saveSettings(s)
                        }
                        let invested = model.monthSummary(month).investmentNetContributions
                        if !invested.isZero {
                            HStack {
                                Text("Ins Depot investiert")
                                Spacer()
                                MoneyText(money: invested)
                            }
                            Text("Zählt als Sparen, nie als Ausgabe. Grössere Beträge kannst du in der Buchung auf mehrere Monate verteilen.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        goalRow("Puffer (Ziel)", goal: report.configuredBuffer, actual: nil) { v in
                            var s = model.settings; s.savingsGoals.bufferMonthly = v; model.saveSettings(s)
                        }
                        Text("Freies Sparen = Einkommen − Konsumausgaben − 3a (wirtschaftlich). Budgetierbares Einkommen gemäss Plan: \(report.plannedIncome.formatted()).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .pageLayout()
        }
        .sheet(isPresented: $editing) { BudgetEditor(month: month) }
        .sheet(item: $drill) { BudgetCategoryDetail(drill: $0) }
        .sheet(item: $heal) { HealSheet(request: $0) }
        .sheet(item: Binding(get: { model.budgetProposal }, set: { model.budgetProposal = $0 })) { BudgetCapSheet(proposal: $0) }
        .animation(.easeOut(duration: 0.2), value: model.coachProposal?.id)
    }

    private var compact: Bool { layoutWidth < 1150 }

    @ViewBuilder private func budgetSection(_ title: String, subtitle: String, lines: [EnvelopeLine]) -> some View {
        if !lines.isEmpty {
            let available = Money.sum(lines.map(\.available))
            let spent = Money.sum(lines.map(\.spent))
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.semibold))
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(spent.formatted()) von \(available.formatted())").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach(lines.sorted { $0.utilization > $1.utilization }) { line in categoryCard(line) }
                }
            }
        }
    }

    private func categoryCard(_ line: EnvelopeLine) -> some View {
        let category = model.category(line.categoryID)
        let over = line.isOver
        let tint: Color = over ? Theme.negative : (line.utilization >= 0.85 ? Theme.warning : Theme.brand)
        let isExpanded = expanded.contains(line.categoryID)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                CategoryAvatar(category: category, size: 34)
                    .onTapGesture { toggle(line.categoryID) }
                VStack(alignment: .leading, spacing: 2) {
                    Button { toggle(line.categoryID) } label: {
                        HStack(spacing: 4) {
                            Text(model.categoryName(line.categoryID)).font(.callout.weight(.semibold)).lineLimit(2)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Buchungen dieser Kategorie anzeigen")
                    WrapLayout(spacing: 4, lineSpacing: 4) {
                        if line.accumulates { badge("spart an", "arrow.triangle.2.circlepath", Theme.brand) }
                        if !line.carryIn.isZero { badge("Vormonat \(line.carryIn.formatted(currencyCode: false, signed: true, fractionDigits: 0))", line.carryIn.isNegative ? "arrow.down.right" : "arrow.up.right", line.carryIn.isNegative ? Theme.negative : Theme.positive) }
                        if !line.allocated.isZero { badge("zugeteilt \(line.allocated.formatted(currencyCode: false, signed: true, fractionDigits: 0))", "plus.circle", Theme.positive) }
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(over ? "\(line.rest.magnitude.formatted(fractionDigits: 0)) zu viel" : "noch \(line.rest.formatted(fractionDigits: 0))")
                        .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(over ? Theme.negative : .primary)
                    Text("\(line.spent.formatted(currencyCode: false, fractionDigits: 0)) von \(line.available.formatted(currencyCode: false, fractionDigits: 0))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                let isLocked = model.budgetLocked(line.categoryID)
                Button { model.setBudgetLocked(line.categoryID, !isLocked) } label: {
                    Image(systemName: isLocked ? "lock.fill" : "lock.open").foregroundStyle(isLocked ? Theme.gold : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(isLocked ? "Nicht verhandelbar – wird nie automatisch gekürzt. Klicken: flexibel machen"
                               : "Flexibel – darf für Ziele und Limit angepasst werden. Klicken: nicht verhandelbar machen")
                Menu {
                    if over {
                        Button("Defizit heilen …") { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.rest.magnitude) }
                    }
                    Button("Geld zuteilen …") { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: over ? line.rest.magnitude : .zero(model.base)) }
                    Toggle("Rest übertragen (in nächsten Monat)", isOn: Binding(get: { line.accumulates }, set: { model.setAccumulate(line.categoryID, $0, from: month) }))
                    let average = model.averageSpending(categoryID: line.categoryID, before: month)
                    if !average.isZero {
                        Button("Ø 3 Monate als Budget (\(average.formatted(fractionDigits: 0)))") { model.requestBudget(categoryID: line.categoryID, amount: average, from: month) }
                    }
                    Divider()
                    Button("Ab \(month.displayName) aus dem Budget entfernen", role: .destructive) { model.removeBudget(categoryID: line.categoryID, from: month) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.subtle)
                    Capsule().fill(tint.gradient).frame(width: max(5, geo.size.width * min(max(line.utilization, 0), 1)))
                }
            }
            .frame(height: 8)
            .contentShape(Rectangle())
            .onTapGesture { toggle(line.categoryID) }
            .help("Klicken: Buchungen anzeigen")
            if !line.carryIn.isZero || !line.allocated.isZero {
                Text(formula(line)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text("Budget").font(.caption2).foregroundStyle(.secondary)
                InlineMoneyField(value: line.budget, width: 80) { model.requestBudget(categoryID: line.categoryID, amount: $0, from: month) }
                    .help("Monatsbudget ändern (gilt ab \(month.displayName))")
                Spacer(minLength: 4)
                if let why = model.explanation(line, month: month) {
                    Text(why).font(.caption2).foregroundStyle(over ? Theme.warning : .secondary).lineLimit(2)
                        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
            }
            if over {
                Button { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.rest.magnitude) } label: {
                    Label("Heilen", systemImage: "cross.circle.fill").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).tint(Theme.warning).controlSize(.small)
                .help("Defizit ausgleichen: mit einem Geschenk, aus der Reserve oder aus einer anderen Kategorie")
            }
            if isExpanded {
                CategoryEntriesInline(categoryID: line.categoryID, month: month) {
                    drill = BudgetDrill(categoryID: line.categoryID, month: month)
                }
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(over ? Theme.negative.opacity(0.45) : Theme.cardBorder))
    }

    /// „Budget 400 + Vormonat 50 + zugeteilt 20 = 470 verfügbar“ – woher das verfügbare Geld kommt.
    private func formula(_ line: EnvelopeLine) -> String {
        var parts = ["Budget \(line.budget.formatted(currencyCode: false, fractionDigits: 0))"]
        if !line.carryIn.isZero {
            parts.append("\(line.carryIn.isNegative ? "−" : "+") Vormonat \(line.carryIn.magnitude.formatted(currencyCode: false, fractionDigits: 0))")
        }
        if !line.allocated.isZero {
            parts.append("\(line.allocated.isNegative ? "−" : "+") zugeteilt \(line.allocated.magnitude.formatted(currencyCode: false, fractionDigits: 0))")
        }
        return parts.joined(separator: " ") + " = \(line.available.formatted(currencyCode: false, fractionDigits: 0)) verfügbar"
    }

    private func toggle(_ id: String) {
        withAnimation(.easeOut(duration: 0.18)) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    private func badge(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon).font(.caption2.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.1), in: Capsule())
            .lineLimit(1)
    }

    private func compactDetail(_ line: EnvelopeLine) -> String {
        var parts = ["verfügbar \(line.available.formatted())", "ausgegeben \(line.spent.formatted())"]
        if !line.carryIn.isZero { parts.append("Vormonat \(line.carryIn.formatted(signed: true))") }
        if !line.allocated.isZero { parts.append("Zuteilung \(line.allocated.formatted(signed: true))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func carryText(_ m: Money) -> some View {
        if m.isZero {
            Text("–").foregroundStyle(.tertiary)
        } else {
            Text(m.formatted(currencyCode: false, signed: true)).monospacedDigit()
                .foregroundStyle(m.isNegative ? Theme.negative : Theme.positive)
                .help(m.isNegative ? "Defizit aus dem Vormonat" : "Angespart aus dem Vormonat")
        }
    }

    private func goalRow(_ title: String, goal: Money, actual: Money?, onChange: @escaping (Money) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                if let actual {
                    MoneyText(money: actual)
                    Text("von").foregroundStyle(.secondary)
                }
                InlineMoneyField(value: goal, width: 100, onCommit: onChange)
            }
            if let actual, goal.isPositive {
                UsageBar(value: max(0, Double(actual.minorUnits) / Double(goal.minorUnits)), warnAt: 2)
            }
        }
    }
}

/// Budgetänderungen gelten ab einem Monat; frühere Monate behalten ihre damaligen Werte.
struct BudgetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    @State private var amounts: [String: Money] = [:]
    @State private var newCategory: String?

    var body: some View {
        let active = BudgetEngine.activeLines(model.budgetLines, in: month)
        VStack(alignment: .leading) {
            Text("Monatsbudget ab \(month.displayName)").font(.title3.bold())
            Text("Frühere Monate bleiben unverändert (versionierte Budgetwerte).").font(.caption).foregroundStyle(.secondary)
            Form {
                ForEach(active) { line in
                    HStack {
                        Text(model.categoryName(line.categoryID)).frame(width: 260, alignment: .leading)
                        MoneyField(title: "", money: Binding(get: { amounts[line.categoryID] ?? line.monthlyAmount },
                                                            set: { amounts[line.categoryID] = $0 }))
                        Button(role: .destructive) { amounts[line.categoryID] = .zero() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless).help("Ab diesem Monat kein Budget")
                    }
                }
                HStack {
                    CategoryPicker(title: "Kategorie hinzufügen", categories: model.categories.filter { c in !active.contains { $0.categoryID == c.id } && !c.isIncome },
                                   selection: $newCategory)
                    Button("Hinzufügen") {
                        if let c = newCategory { amounts[c] = amounts[c] ?? .zero(); newCategory = nil }
                    }.disabled(newCategory == nil)
                }
                ForEach(amounts.keys.filter { k in !active.contains { $0.categoryID == k } }.sorted(), id: \.self) { key in
                    HStack {
                        Text(model.categoryName(key)).frame(width: 260, alignment: .leading)
                        MoneyField(title: "", money: Binding(get: { amounts[key] ?? .zero() }, set: { amounts[key] = $0 }))
                    }
                }
                let total = active.reduce(Money.zero()) { $0 + (amounts[$1.categoryID] ?? $1.monthlyAmount) }
                    + amounts.filter { k, _ in !active.contains { $0.categoryID == k } }.values.reduce(Money.zero(), +)
                LabeledContent("Total") { MoneyText(money: total).bold() }
                if let cap = model.settings.spendingCap {
                    LabeledContent("Dein Limit") {
                        Text(total > cap ? "\(cap.formatted()) – um \((total - cap).formatted()) überschritten" : "\(cap.formatted()) – noch \((cap - total).formatted()) frei")
                            .foregroundStyle(total > cap ? Theme.negative : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") { save(active); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 680)
    }

    private func save(_ active: [BudgetLine]) {
        var changes: [BudgetLine] = []
        let maxOrder = (model.budgetLines.map(\.sortOrder).max() ?? 0) + 1
        for (index, entry) in amounts.enumerated() {
            let (categoryID, amount) = entry
            if let line = active.first(where: { $0.categoryID == categoryID }) {
                guard amount != line.monthlyAmount else { continue }
                if line.validFrom == month {
                    var l = line; l.monthlyAmount = amount; changes.append(l)
                } else {
                    var old = line; old.validTo = month.previous; changes.append(old)
                    changes.append(BudgetLine(categoryID: categoryID, monthlyAmount: amount, validFrom: month, sortOrder: line.sortOrder))
                }
            } else if amount.isPositive {
                changes.append(BudgetLine(categoryID: categoryID, monthlyAmount: amount, validFrom: month, sortOrder: maxOrder + index))
            }
        }
        model.saveAll(changes, reason: "Budget ab \(month.displayName) geändert")
    }
}

/// Neue Kategorie ins Budget aufnehmen.
struct AddBudgetRow: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let existing: Set<String>
    @State private var categoryID: String?
    @State private var amount = Money.zero()
    @State private var key = UUID()

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Theme.brand)
            CategoryPicker(title: "", categories: model.categories.filter { !$0.isIncome && !existing.contains($0.id) },
                           selection: $categoryID, noneLabel: "Kategorie hinzufügen …")
                .labelsHidden().frame(width: 280)
            if categoryID != nil {
                InlineMoneyField(value: amount) { amount = $0 }.id(key)
                Button("Hinzufügen") {
                    guard let c = categoryID else { return }
                    model.requestBudget(categoryID: c, amount: amount, from: month)
                    categoryID = nil
                    amount = .zero()
                    key = UUID()
                }
                .buttonStyle(.borderedProminent)
                .disabled(amount.isZero)
            }
            Spacer()
        }
        .padding(.top, 6)
    }
}


struct BudgetDrill: Identifiable {
    var id: String { categoryID + month.displayName }
    let categoryID: String
    let month: YearMonth
}

/// Was ist in dieser Budgetkategorie verbucht? Mit direkter Umbuchung, Aufteilen und Zeitpunkt.
struct BudgetCategoryDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let drill: BudgetDrill
    @State private var splitting: Transaction?
    @State private var timing: Transaction?

    var body: some View {
        let line = model.envelope(drill.month).line(drill.categoryID)
        let entries = model.categoryEntries(drill.categoryID, month: drill.month)
        let pending = model.pendingEntries(drill.categoryID, month: drill.month)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(model.categoryName(drill.categoryID)) · \(drill.month.displayName)").font(.title2.bold())
                if let line {
                    FlexRow(minItemWidth: 160) {
                        KPI(title: "Verfügbar", value: line.available.formatted())
                        KPI(title: "Ausgegeben", value: line.spent.formatted(), warning: line.isOver)
                        KPI(title: line.isOver ? "Zu viel" : "Noch da", value: line.rest.magnitude.formatted(), warning: line.isOver)
                    }
                }
                Text("Falsch verbucht? Kategorie direkt ändern, aufteilen oder einem anderen Monat zuordnen – das Budget rechnet sofort neu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(22)
            Divider()
            if entries.isEmpty && pending.isEmpty {
                ContentUnavailableView("Keine Buchungen in dieser Kategorie", systemImage: "tray")
            } else {
                List {
                    ForEach(entries) { e in row(e.transaction, item: e.item) }
                    if !pending.isEmpty {
                        Section("Noch nicht geprüft – zählen erst nach der Bestätigung") {
                            ForEach(pending) { t in row(t, item: nil) }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("\(entries.count) Buchung\(entries.count == 1 ? "" : "en")").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 900, height: 640)
        .sheet(item: $splitting) { SplitSheet(transaction: $0) }
        .sheet(item: $timing) { TimingSheet(transaction: $0) }
    }

    private func row(_ t: Transaction, item: CategoryItem?) -> some View {
        let part = item?.partID.flatMap { id in t.splits?.first { $0.id == id } }
        return HStack(spacing: 12) {
            Text((item?.date ?? t.economicDate).swissFormatted).monospacedDigit().foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(part.flatMap { $0.note.isEmpty ? nil : $0.note } ?? t.displayMerchant).lineLimit(1).help(t.rawText)
                HStack(spacing: 6) {
                    if part != nil { Text("Teil von \(t.amount.magnitude.formatted())").font(.caption2).foregroundStyle(Theme.brand) }
                    if let p = item?.spread { Text("verteilt \(p.start.yearMonth.shortName)–\(p.end.yearMonth.shortName)").font(.caption2).foregroundStyle(Theme.brand) }
                    if let acc = model.account(t.accountID) { Text(acc.name).font(.caption2).foregroundStyle(.tertiary) }
                }
            }
            Spacer()
            MoneyText(money: item.map { -$0.amount } ?? t.amount)
            Button { timing = t } label: { Image(systemName: "calendar") }
                .buttonStyle(.borderless).help("Wann zählt diese Buchung? Im Monat, in dem sie stattfand, oder verteilt")
            Button { splitting = t } label: { Image(systemName: "square.split.2x1") }
                .buttonStyle(.borderless).help(t.splits == nil ? "Auf mehrere Kategorien aufteilen" : "Aufteilung ändern")
            if part == nil {
                CategoryPicker(title: "", categories: model.categories.filter { !$0.isIncome },
                               selection: Binding(get: { t.categoryID ?? t.suggestedCategoryID }, set: { new in
                                   var u = t
                                   u.categoryID = new
                                   if u.kind == .unclassified { u.kind = .expense }
                                   model.update(u, reason: "Umgebucht von \(model.categoryName(t.categoryID)) nach \(model.categoryName(new))")
                               }))
                    .labelsHidden().frame(width: 220)
            } else {
                Text("in der Aufteilung ändern").font(.caption).foregroundStyle(.secondary).frame(width: 220, alignment: .leading)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Eine Buchung (oder ein Teil davon) unter einer Budgetkategorie.
struct CategoryEntry: Identifiable {
    let item: CategoryItem
    let transaction: Transaction
    var id: UUID { item.partID ?? item.transactionID }
}

/// Buchungen direkt unter einer Budgetkarte (aufgeklappt).
struct CategoryEntriesInline: View {
    @Environment(AppModel.self) private var model
    let categoryID: String
    let month: YearMonth
    let openAll: () -> Void
    @State private var splitting: Transaction?

    var body: some View {
        let entries = model.categoryEntries(categoryID, month: month)
        let pending = model.pendingEntries(categoryID, month: month)
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.bottom, 6)
            if entries.isEmpty {
                Text("Noch keine Buchungen in \(month.displayName).").font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
            }
            ForEach(Array(entries.prefix(12))) { e in
                let part = e.item.partID.flatMap { id in e.transaction.splits?.first { $0.id == id } }
                HStack(spacing: 8) {
                    Text(e.item.date.swissFormatted.prefix(6)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(part.flatMap { $0.note.isEmpty ? nil : $0.note } ?? e.transaction.displayMerchant).font(.caption).lineLimit(1)
                        if part != nil || e.item.spread != nil {
                            Text(part != nil ? "Teil einer Sammelzahlung" : "anteilig (verteilt)").font(.caption2).foregroundStyle(Theme.brand)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(e.item.amount.formatted(currencyCode: false)).font(.caption).monospacedDigit()
                        .foregroundStyle(e.item.amount.isNegative ? Theme.positive : .primary)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Aufteilen …") { splitting = e.transaction }
                    Button("Wann zählt sie …") { model.timingRequest = e.transaction }
                    Button("Bearbeiten …") { openAll() }
                }
            }
            if entries.count > 12 {
                Text("… und \(entries.count - 12) weitere").font(.caption2).foregroundStyle(.secondary).padding(.top, 2)
            }
            if !pending.isEmpty {
                Label("\(pending.count) ungeprüft – zählen erst nach der Bestätigung", systemImage: "questionmark.circle")
                    .font(.caption2).foregroundStyle(Theme.warning).padding(.top, 4)
            }
            HStack {
                Spacer()
                Button("Umbuchen, aufteilen …", action: openAll).buttonStyle(.link).font(.caption)
            }
            .padding(.top, 4)
        }
        .sheet(item: $splitting) { SplitSheet(transaction: $0) }
    }
}

extension AppModel {
    /// Buchungen, die im Budget dieser Kategorie zählen – mit derselben Rechnung wie das Budget (inkl. Teile und Verteilungen).
    func categoryEntries(_ categoryID: String, month: YearMonth) -> [CategoryEntry] {
        let items = CashflowAnalyzer.categoryItems(for: month, categoryID: categoryID, transactions: transactions, context: context())
        let byID = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return items.compactMap { i in byID[i.transactionID].map { CategoryEntry(item: i, transaction: $0) } }
    }

    /// Noch ungeprüfte Buchungen, die vermutlich in diese Kategorie gehören.
    func pendingEntries(_ categoryID: String, month: YearMonth) -> [Transaction] {
        transactions.filter { t in
            t.reviewStatus == .needsReview && (t.categoryID ?? t.suggestedCategoryID) == categoryID && t.economicDate.yearMonth == month
        }
        .sorted { $0.economicDate > $1.economicDate }
    }
}

/// Kopf des Budgets: Wie viel ist noch da – und wie viel pro Tag?
struct BudgetHero: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let env: EnvelopeMonth
    let report: BudgetReport

    var body: some View {
        let available = Money.sum(env.lines.map(\.available))
        let spent = Money.sum(env.lines.map(\.spent))
        let rest = available - spent
        let ratio = available.isPositive ? min(max(spent.doubleValue / available.doubleValue, 0), 1.2) : 0
        let isCurrent = month == model.today.yearMonth
        let daysLeft = isCurrent ? max(1, month.lastDay.day - model.today.day + 1) : 0
        let variableRest = Money.sum(env.lines.filter { model.category($0.categoryID)?.nature != .fixed && $0.rest.isPositive }.map(\.rest))
        let perDay = daysLeft > 0 ? Money(minorUnits: variableRest.minorUnits / Int64(daysLeft), currency: variableRest.currency) : nil
        let overCount = env.lines.filter(\.isOver).count
        HStack(alignment: .center, spacing: 24) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 12)
                Circle().trim(from: 0, to: min(ratio, 1))
                    .stroke(ratio > 1 ? Color(red: 1, green: 0.55, blue: 0.45) : Color.white, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int((ratio * 100).rounded())) %").font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("verbraucht").font(.caption2).opacity(0.8)
                }
            }
            .frame(width: 110, height: 110)
            VStack(alignment: .leading, spacing: 6) {
                Text(rest.isNegative ? "Überzogen im \(YearMonth.germanMonthNames[month.month - 1])" : "Noch verfügbar im \(YearMonth.germanMonthNames[month.month - 1])")
                    .font(.callout.weight(.medium)).opacity(0.85)
                Text(rest.magnitude.formatted(fractionDigits: 0)).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                if let perDay, perDay.isPositive {
                    Text("≈ \(perDay.formatted(fractionDigits: 0)) pro Tag für Alltagsausgaben · noch \(daysLeft) Tag\(daysLeft == 1 ? "" : "e")")
                        .font(.callout).opacity(0.9)
                } else if overCount > 0 {
                    Text("\(overCount) Kategorie\(overCount == 1 ? "" : "n") über Budget – mit „Heilen“ ausgleichen").font(.callout).opacity(0.9)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 10) {
                stat("Budget", report.totalBudget)
                stat("Ausgegeben", spent)
                if !env.totalCarryIn.isZero { stat("Übertrag Vormonat", env.totalCarryIn, signed: true) }
                stat("Sparen (Ziel)", report.freeSavingGoal + report.pillar3aGoal)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.36), Color(red: 0.03, green: 0.17, blue: 0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func stat(_ title: String, _ value: Money, signed: Bool = false) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(title).font(.caption).opacity(0.75)
            Text(value.formatted(signed: signed, fractionDigits: 0)).font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
}


/// Plan auf einen Blick: Limit, Fixkosten, Alltag, noch frei. Mit Limit kürzen neue Posten die anderen Alltagsposten anteilig.
struct BudgetPlanBar: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth

    var body: some View {
        let amounts = model.budgetAmounts(month)
        let fixedIDs = model.fixedCategoryIDs
        let fixed = Money.sum(amounts.filter { fixedIDs.contains($0.key) }.values, currency: model.base)
        let daily = Money.sum(amounts.filter { !fixedIDs.contains($0.key) }.values, currency: model.base)
        let total = fixed + daily
        let cap = model.settings.spendingCap
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dein Plan für \(month.displayName)").font(.headline)
                    Text(cap == nil ? "Lege fest, wie viel du höchstens ausgeben willst – dann bleibt dein Budget automatisch im Rahmen."
                                    : "Neue oder höhere Posten nehmen den flexiblen Posten anteilig etwas weg. Nicht verhandelbare bleiben, wie sie sind.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text("Höchstens ausgeben").font(.callout).foregroundStyle(.secondary)
                InlineMoneyField(value: cap ?? .zero(model.base), width: 110) { model.setSpendingCap($0) }
                    .help("Ausgabenlimit pro Monat (0 = kein Limit)")
                if cap != nil {
                    Menu {
                        Toggle("Andere Alltagsposten automatisch anpassen", isOn: Binding(get: { model.settings.budgetAutoAdjust }, set: { v in
                            var s = model.settings; s.budgetAutoAdjust = v; model.saveSettings(s)
                        }))
                        Button("Limit entfernen") { model.setSpendingCap(nil) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            let scale = max(cap ?? total, total)
            GeometryReader { geo in
                let w = geo.size.width
                let unit = scale.isPositive ? w / CGFloat(scale.doubleValue) : 0
                HStack(spacing: 2) {
                    segment(Theme.brand.opacity(0.55), width: CGFloat(fixed.doubleValue) * unit)
                    segment(Theme.brand, width: CGFloat(daily.doubleValue) * unit)
                    if let cap, cap > total { segment(Theme.subtle, width: CGFloat((cap - total).doubleValue) * unit) }
                }
                .overlay(alignment: .leading) {
                    if let cap, total > cap, scale.isPositive {
                        Rectangle().fill(Theme.negative).frame(width: 2, height: 22).offset(x: w * CGFloat(cap.doubleValue / scale.doubleValue) - 1)
                    }
                }
            }
            .frame(height: 16)
            HStack(spacing: 18) {
                legend(Theme.brand.opacity(0.55), "Nicht verhandelbar", fixed)
                legend(Theme.brand, "Flexibel", daily)
                if let cap {
                    if cap >= total {
                        legend(Theme.subtle, "noch frei", cap - total)
                    } else {
                        Label("\((total - cap).formatted(fractionDigits: 0)) über deinem Limit", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.negative)
                    }
                }
                Spacer()
                if let cap, cap > total, !BudgetRebalancer.fillUp(current: amounts, fixed: fixedIDs, cap: cap).isEmpty {
                    Button("Freies Geld auf Flexibles verteilen") { model.fillUpBudget(month) }.buttonStyle(.link).font(.caption)
                }
            }
            flowLine
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    /// Einkommen − Budget − fürs Sparen verplant = noch frei (eine Zeile, die jeder versteht).
    @ViewBuilder private var flowLine: some View {
        let income = model.budgetReport(month).plannedIncome
        if income.isPositive {
            let spending = BudgetRebalancer.total(model.spendingBudgets(month), currency: model.base)
            let reserved = model.reservedForSaving(month)
            let free = income - spending - reserved
            HStack(spacing: 6) {
                flowItem("Einkommen", income, .primary)
                Text("−").foregroundStyle(.tertiary)
                flowItem("Budget", spending, .primary)
                Text("−").foregroundStyle(.tertiary)
                flowItem("Sparen (3a, Puffer, Ziele)", reserved, Theme.brand)
                Text("=").foregroundStyle(.tertiary)
                flowItem(free.isNegative ? "fehlt" : "noch frei", free.magnitude, free.isNegative ? Theme.negative : Theme.positive)
                Spacer()
            }
            .font(.caption)
            .padding(.top, 2)
        }
    }

    private func flowItem(_ title: String, _ value: Money, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted(fractionDigits: 0)).fontWeight(.semibold).monospacedDigit().foregroundStyle(tint)
        }
    }

    private func segment(_ color: Color, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color).frame(width: max(0, width))
    }

    private func legend(_ color: Color, _ title: String, _ value: Money) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.formatted(fractionDigits: 0)).font(.caption.weight(.semibold)).monospacedDigit()
        }
    }
}

/// Bestätigung: Ein Posten sprengt das Limit – so werden die anderen Alltagsposten angepasst.
struct BudgetCapSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let proposal: BudgetCapProposal

    var body: some View {
        let name = model.categoryName(proposal.categoryID)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(proposal.isNew ? "Neuer Posten: \(name) \(proposal.amount.formatted(fractionDigits: 0))" : "\(name) auf \(proposal.amount.formatted(fractionDigits: 0))")
                    .font(.title2.bold())
                if let cap = model.settings.spendingCap {
                    Text("Dein Limit: \(cap.formatted(fractionDigits: 0)) pro Monat (ab \(proposal.month.displayName))").foregroundStyle(.secondary)
                }
            }
            if let by = proposal.exceedsBy {
                Label("Selbst wenn alle anderen Alltagsposten auf null gingen, fehlen \(by.formatted(fractionDigits: 0)). Fixkosten werden nie automatisch gekürzt.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                Text("Erhöhe dein Limit oder wähle einen kleineren Betrag.").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Damit du im Limit bleibst, werden diese Alltagsposten anteilig gekürzt:").font(.callout)
                VStack(spacing: 6) {
                    ForEach(proposal.changes, id: \.categoryID) { c in
                        HStack {
                            CategoryAvatar(category: model.category(c.categoryID), size: 22)
                            Text(model.categoryName(c.categoryID))
                            Spacer()
                            Text(c.from.formatted(currencyCode: false, fractionDigits: 0)).monospacedDigit().foregroundStyle(.secondary).strikethrough()
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                            Text(c.to.formatted(currencyCode: false, fractionDigits: 0)).monospacedDigit().bold().frame(minWidth: 60, alignment: .trailing)
                            Text(c.delta.formatted(currencyCode: false, signed: true, fractionDigits: 0)).font(.caption).monospacedDigit()
                                .foregroundStyle(Theme.negative).frame(width: 60, alignment: .trailing)
                        }
                    }
                }
                .padding(12)
                .background(Theme.subtle.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                if proposal.free.isPositive {
                    Text("Danach noch frei: \(proposal.free.formatted(fractionDigits: 0)) (Rundung auf ganze Franken).").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Abbrechen") { model.budgetProposal = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(proposal.exceedsBy == nil ? "Nur \(name) ändern (Limit überschreiten)" : "Trotzdem übernehmen (Limit überschreiten)") {
                    model.applyBudgetProposal(proposal, adjustOthers: false); dismiss()
                }
                if proposal.exceedsBy == nil {
                    Button("Anpassen und übernehmen") { model.applyBudgetProposal(proposal, adjustOthers: true); dismiss() }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}
