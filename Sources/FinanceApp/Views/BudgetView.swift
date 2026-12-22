import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Budget – bewusst einfach: oben eine Zahl, darunter ein Coach, dann die Kategorien als ruhige Liste.
/// Details (Budget ändern, Schloss, Übertrag, Buchungen) öffnen sich erst beim Klick auf eine Kategorie.
struct BudgetView: View {
    @Environment(AppModel.self) private var model
    @State private var month = YearMonth.current()
    @State private var editing = false
    @State private var drill: BudgetDrill?
    @State private var expanded: String?
    @State private var heal: HealRequest?
    @State private var showDetails = false
    @State private var capEditing = false

    var body: some View {
        let report = model.budgetReport(month)
        let env = model.envelope(month)
        let spendingLines = env.lines.filter { !(model.category($0.categoryID)?.isSavings ?? false) }
        let locked = model.lockedCategoryIDs
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                let pending = model.transactions.filter { $0.reviewStatus == .needsReview && $0.economicDate.yearMonth == month && $0.amount.isNegative }
                if !pending.isEmpty {
                    Banner(text: "\(pending.count) Ausgabe\(pending.count == 1 ? "" : "n") über \(Money.sum(pending.map(\.amount.magnitude)).formatted(fractionDigits: 0)) noch nicht bestätigt – zählen erst danach.",
                           icon: "exclamationmark.circle.fill", tint: Theme.warning, actionTitle: "Durchsehen") { model.openWalkthroughForReview() }
                }
                BudgetSummaryCard(month: month, lines: spendingLines, income: report.plannedIncome)
                BudgetCoachCard(month: month)
                SavingsTargetsSection(month: month)
                BudgetAdviceSection(month: month)
                categoryList("Flexibel", hint: "Passt die App an, wenn du ein Ziel setzt", lines: spendingLines.filter { !locked.contains($0.categoryID) })
                categoryList("Nicht verhandelbar", hint: "Bleibt, wie es ist", lines: spendingLines.filter { locked.contains($0.categoryID) })
                AddBudgetRow(month: month, existing: Set(env.lines.map(\.categoryID)))
                details(report)
            }
            .pageLayout()
        }
        .sheet(isPresented: $editing) { BudgetEditor(month: month) }
        .sheet(item: $drill) { BudgetCategoryDetail(drill: $0) }
        .sheet(item: $heal) { HealSheet(request: $0) }
        .sheet(item: Binding(get: { model.budgetProposal }, set: { model.budgetProposal = $0 })) { BudgetCapSheet(proposal: $0) }
        .animation(.easeOut(duration: 0.18), value: expanded)
        .animation(.easeOut(duration: 0.2), value: model.coachProposal?.id)
    }

    private var header: some View {
        HStack(spacing: 10) {
            MonthPicker(month: $month)
            Spacer(minLength: 8)
            Button { model.openCheckIn(month) } label: { Label("Monat abschliessen", systemImage: "calendar.badge.checkmark") }
            Menu {
                Button("Alle Beträge bearbeiten …") { editing = true }
                Button(model.settings.spendingCap == nil ? "Ausgabenlimit festlegen …" : "Ausgabenlimit ändern …") { capEditing = true }
                if model.settings.spendingCap != nil { Button("Ausgabenlimit entfernen") { model.setSpendingCap(nil) } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .popover(isPresented: $capEditing) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Höchstens so viel pro Monat ausgeben").font(.headline)
                    InlineMoneyField(value: model.settings.spendingCap ?? .zero(model.base), width: 140) { model.setSpendingCap($0); capEditing = false }
                    Text("Kommt ein neuer Posten dazu, werden die flexiblen Posten anteilig gekürzt.").font(.caption).foregroundStyle(.secondary)
                }
                .padding(16).frame(width: 320)
            }
        }
    }

    // MARK: Kategorien

    @ViewBuilder private func categoryList(_ title: String, hint: String, lines: [EnvelopeLine]) -> some View {
        if !lines.isEmpty {
            let available = Money.sum(lines.map(\.available))
            let spent = Money.sum(lines.map(\.spent))
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(spent.formatted(fractionDigits: 0)) von \(available.formatted(fractionDigits: 0))")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(lines.sorted { $0.utilization > $1.utilization }.enumerated()), id: \.element.id) { i, line in
                        if i > 0 { Divider().padding(.leading, 52) }
                        row(line)
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
            }
        }
    }

    private func row(_ line: EnvelopeLine) -> some View {
        let isOpen = expanded == line.categoryID
        let over = line.isOver
        let tint: Color = over ? Theme.negative : (line.utilization >= 0.85 ? Theme.warning : Theme.brand)
        return VStack(alignment: .leading, spacing: 0) {
            Button { expanded = isOpen ? nil : line.categoryID } label: {
                HStack(spacing: 12) {
                    CategoryAvatar(category: model.category(line.categoryID), size: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(model.categoryName(line.categoryID)).font(.callout.weight(.medium)).lineLimit(1)
                            if model.budgetLocked(line.categoryID) { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary) }
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.subtle)
                                Capsule().fill(tint).frame(width: max(4, geo.size.width * min(max(line.utilization, 0), 1)))
                            }
                        }
                        .frame(height: 6)
                    }
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(over ? "\(line.rest.magnitude.formatted(fractionDigits: 0)) zu viel" : "noch \(line.rest.formatted(fractionDigits: 0))")
                            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(over ? Theme.negative : .primary)
                        Text(line.available.isPositive ? "von \(line.available.formatted(currencyCode: false, fractionDigits: 0))"
                                                       : "Defizit Vormonat \(line.carryIn.magnitude.formatted(currencyCode: false, fractionDigits: 0))")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(width: 130, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen { rowDetail(line).padding(.horizontal, 14).padding(.bottom, 14).padding(.leading, 42) }
        }
    }

    /// Alles Weitere zu einer Kategorie – erst beim Aufklappen.
    private func rowDetail(_ line: EnvelopeLine) -> some View {
        let isLocked = model.budgetLocked(line.categoryID)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Text("Budget").font(.caption).foregroundStyle(.secondary)
                    InlineMoneyField(value: line.budget, width: 90) { model.requestBudget(categoryID: line.categoryID, amount: $0, from: month) }
                        .help("Monatsbudget (gilt ab \(month.displayName))")
                }
                if !line.carryIn.isZero || !line.allocated.isZero {
                    Text(formula(line)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(isOn: Binding(get: { isLocked }, set: { model.setBudgetLocked(line.categoryID, $0) })) {
                    Label("Nicht verhandelbar", systemImage: isLocked ? "lock.fill" : "lock.open")
                }
                .toggleStyle(.switch).controlSize(.small)
                .help("Nicht verhandelbare Posten werden bei Zielen und Limit nie gekürzt")
            }
            if let why = model.explanation(line, month: month) {
                Text(why).font(.caption).foregroundStyle(line.isOver ? Theme.warning : .secondary)
            }
            CategoryEntriesInline(categoryID: line.categoryID, month: month) { drill = BudgetDrill(categoryID: line.categoryID, month: month) }
            HStack(spacing: 10) {
                if line.isOver {
                    Button { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.rest.magnitude) } label: {
                        Label("Defizit ausgleichen", systemImage: "cross.circle.fill")
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.warning).controlSize(.small)
                }
                Menu("Mehr") {
                    Button("Geld zuteilen …") { heal = HealRequest(categoryID: line.categoryID, month: month, deficit: line.isOver ? line.rest.magnitude : .zero(model.base)) }
                    Toggle("Rest in den nächsten Monat übertragen", isOn: Binding(get: { line.accumulates }, set: { model.setAccumulate(line.categoryID, $0, from: month) }))
                    let average = model.averageSpending(categoryID: line.categoryID, before: month)
                    if !average.isZero {
                        Button("Ø 3 Monate als Budget (\(average.formatted(fractionDigits: 0)))") { model.requestBudget(categoryID: line.categoryID, amount: average, from: month) }
                    }
                    Divider()
                    Button("Ab \(month.displayName) aus dem Budget entfernen", role: .destructive) { model.removeBudget(categoryID: line.categoryID, from: month) }
                }
                .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                Spacer()
            }
        }
    }

    /// „Budget 400 + Vormonat 50 = 450 verfügbar“.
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

    // MARK: Details (selten gebraucht)

    private func details(_ report: BudgetReport) -> some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 14) {
                if !report.unbudgeted.isEmpty {
                    Text("Ausgaben ohne Budget").font(.headline)
                    ForEach(report.unbudgeted) { line in
                        HStack(spacing: 10) {
                            CategoryAvatar(category: model.category(line.categoryID), size: 26)
                            Text(line.categoryName).font(.callout)
                            Text("ausgegeben \(line.actual.formatted(fractionDigits: 0))").font(.caption).foregroundStyle(Theme.warning)
                            Spacer()
                            Text("Budget").font(.caption).foregroundStyle(.secondary)
                            InlineMoneyField(value: .zero(line.actual.currency), width: 90) { model.requestBudget(categoryID: line.categoryID, amount: $0, from: month) }
                        }
                    }
                    Divider()
                }
                Text("Sparen pro Monat").font(.headline)
                goalRow("Freies Sparen", goal: report.freeSavingGoal, actual: report.freeSavingActual) { v in
                    var s = model.settings; s.savingsGoals.freeSavingMonthly = v; model.saveSettings(s)
                }
                goalRow("Säule 3a", goal: report.pillar3aGoal, actual: report.pillar3aActual) { v in
                    var s = model.settings; s.savingsGoals.pillar3aMonthly = v; model.saveSettings(s)
                }
                goalRow("Puffer", goal: report.configuredBuffer, actual: nil) { v in
                    var s = model.settings; s.savingsGoals.bufferMonthly = v; model.saveSettings(s)
                }
                let invested = model.monthSummary(month).investmentNetContributions
                if !invested.isZero {
                    HStack { Text("Ins Depot investiert (zählt als Sparen)"); Spacer(); MoneyText(money: invested) }
                }
                if !report.consistencyWarnings.isEmpty {
                    Divider()
                    WarningList(warnings: report.consistencyWarnings)
                }
            }
            .padding(.top, 10)
        } label: {
            Text("Sparziele, Ausgaben ohne Budget und Hinweise").font(.callout.weight(.medium))
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func goalRow(_ title: String, goal: Money, actual: Money?, onChange: @escaping (Money) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let actual {
                MoneyText(money: actual)
                Text("von").foregroundStyle(.secondary)
            }
            InlineMoneyField(value: goal, width: 100, onCommit: onChange)
        }
    }
}

/// Die eine Zahl, die zählt – und woher sie kommt.
struct BudgetSummaryCard: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let lines: [EnvelopeLine]
    let income: Money

    var body: some View {
        let available = Money.sum(lines.map(\.available))
        let spent = Money.sum(lines.map(\.spent))
        let rest = available - spent
        let ratio = available.isPositive ? min(max(spent.doubleValue / available.doubleValue, 0), 1) : 0
        let isCurrent = month == model.today.yearMonth
        let daysLeft = isCurrent ? max(1, month.lastDay.day - model.today.day + 1) : 0
        let flexibleRest = Money.sum(lines.filter { !model.budgetLocked($0.categoryID) && $0.rest.isPositive }.map(\.rest))
        let perDay = daysLeft > 0 ? Money(minorUnits: flexibleRest.minorUnits / Int64(daysLeft), currency: flexibleRest.currency) : nil
        let budget = BudgetRebalancer.total(model.spendingBudgets(month), currency: model.base)
        let saving = model.reservedForSaving(month)
        let free = income - budget - saving
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rest.isNegative ? "Überzogen im \(YearMonth.germanMonthNames[month.month - 1])" : "Noch verfügbar im \(YearMonth.germanMonthNames[month.month - 1])")
                        .font(.callout.weight(.medium)).opacity(0.85)
                    Text(rest.magnitude.formatted(fractionDigits: 0)).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                }
                Spacer()
                if let perDay, perDay.isPositive {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("≈ \(perDay.formatted(fractionDigits: 0)) pro Tag").font(.title3.weight(.semibold)).monospacedDigit()
                        Text("für Flexibles · noch \(daysLeft) Tag\(daysLeft == 1 ? "" : "e")").font(.caption).opacity(0.8)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.white).frame(width: max(6, geo.size.width * ratio))
                    }
                }
                .frame(height: 8)
                Text("\(spent.formatted(fractionDigits: 0)) von \(available.formatted(fractionDigits: 0)) ausgegeben").font(.caption).opacity(0.85)
            }
            if income.isPositive {
                HStack(spacing: 0) {
                    figure("Einkommen", income)
                    sign("−")
                    figure("Budget", budget)
                    sign("−")
                    figure("Sparen", saving)
                    sign("=")
                    figure(free.isNegative ? "fehlt" : "frei", free.magnitude, highlight: true)
                    Spacer(minLength: 0)
                }
                .help("Plan pro Monat: Einkommen gemäss Einstellungen, Budget ohne Sparen, Sparen = Säule 3a, Puffer und deine Ziele")
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.36), Color(red: 0.03, green: 0.2, blue: 0.21)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func figure(_ title: String, _ value: Money, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).opacity(0.75)
            Text(value.formatted(fractionDigits: 0)).font(.callout.weight(highlight ? .bold : .semibold)).monospacedDigit()
        }
    }

    private func sign(_ s: String) -> some View { Text(s).font(.callout).opacity(0.5).padding(.horizontal, 12) }
}

/// Der eine KI-Bereich im Budget: Wunsch eingeben → Vorschlag. Ohne Wunsch: kurze Einschätzung des Monats.
struct BudgetCoachCard: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    @State private var text = ""
    @State private var showAll = false
    @State private var loading = false
    @FocusState private var focused: Bool

    var body: some View {
        let ai = LocalAI.shared
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(LinearGradient(colors: [Theme.brand, Theme.gold], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                Text("Coach").font(.headline)
                Spacer()
                Text(ai.availability.isAvailable ? (ai.qwenUsable ? "Qwen · lokal" : "Apple Intelligence · lokal") : "ohne KI")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .help(ai.availability.message)
            }
            HStack(spacing: 8) {
                TextField("Was hast du vor? z. B. „Bis Juni 3'000 sparen, Miete ist fix“", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(send)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Theme.page, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? Theme.brand.opacity(0.6) : Theme.cardBorder))
                Button(action: send) {
                    if model.coachBusy { ProgressView().controlSize(.small).frame(width: 24) }
                    else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 24)) }
                }
                .buttonStyle(.plain).foregroundStyle(Theme.brand)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || model.coachBusy)
            }
            if model.coachBusy {
                Label("Rechne einen Vorschlag …", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
            } else if let proposal = model.coachProposal {
                CoachProposalCard(proposal: proposal, embedded: true)
            } else {
                advice
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
        .task(id: month.description) {
            guard model.aiReady, model.aiBudgetAdvice[month] == nil else { return }
            loading = true
            await model.loadBudgetAdvice(month)
            loading = false
        }
    }

    /// Kurze Einschätzung: drei Zeilen, auf Wunsch alles.
    @ViewBuilder private var advice: some View {
        if let advice = model.aiBudgetAdvice[month] {
            let lines = advice.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array((showAll ? lines : Array(lines.prefix(3))).enumerated()), id: \.offset) { _, line in
                    Text(LocalizedStringKey(line)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    if lines.count > 3 { Button(showAll ? "Weniger" : "Ganze Einschätzung") { showAll.toggle() }.buttonStyle(.link) }
                    Button("Neu einschätzen") {
                        Task { loading = true; await model.loadBudgetAdvice(month, force: true); loading = false }
                    }
                    .buttonStyle(.link).disabled(loading)
                    Button("Frage stellen …") { model.selection = .assistant }.buttonStyle(.link)
                }
                .font(.caption)
            }
        } else if loading {
            Label("Schaue mir deinen Monat an …", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        } else {
            WrapLayout(spacing: 6, lineSpacing: 6) {
                ForEach(["Bis Juni 3'000 für Ferien sparen, Miete ist fix", "Höchstens 3'500 pro Monat ausgeben"], id: \.self) { example in
                    Button { text = example; send() } label: {
                        Text(example).font(.caption).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty, !model.coachBusy else { return }
        Task { await model.askCoach(t) }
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
