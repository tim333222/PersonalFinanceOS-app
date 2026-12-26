import SwiftUI
import Charts
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Budget – eine Frage oben („Wie viel darf ich noch ausgeben?“), flexible Kategorien als Kacheln,
/// Fixkosten eingeklappt, Details rechts in der Seitenleiste, Coach als Leiste unten.
struct BudgetView: View {
    @Environment(AppModel.self) private var model
    @State private var month = YearMonth.current()
    @State private var editing = false
    @State private var drill: BudgetDrill?
    @State private var heal: HealRequest?
    @State private var showSavings = false
    @State private var capEditing = false
    @State private var adviceOpen = false
    @State private var fixedOpen = false
    @State private var adding = false
    @State private var editingSpecial: BudgetSpecial?
    @State private var creatingSpecial = false

    var body: some View {
        @Bindable var m = model
        let env = model.envelope(month)
        let spendingLines = env.lines.filter { !(model.category($0.categoryID)?.isSavings ?? false) }
        let locked = model.lockedCategoryIDs
        let flexible = spendingLines.filter { !locked.contains($0.categoryID) }
        let fixed = spendingLines.filter { locked.contains($0.categoryID) }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let notice = model.coachNotice {
                    Banner(text: notice, icon: "checkmark.seal.fill", tint: Theme.positive, actionTitle: "OK") { model.coachNotice = nil }
                }
                if let plan = SpecialBudgetPlan.active(in: month, model.settings.specialPlans).first {
                    planBanner(plan)
                }
                BudgetUndoBanner()
                BudgetHeroV3(month: month, flexible: flexible, fixed: fixed)
                SpecialsSection(month: month, editing: $editingSpecial, creating: $creatingSpecial)
                if !model.settings.savingsTargets.isEmpty { goalsRow }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Flexibel").font(.title2.weight(.bold))
                        Text("hier entscheidest du jeden Tag").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button { adding = true } label: { Label("Kategorie", systemImage: "plus") }
                            .buttonStyle(.borderless)
                            .popover(isPresented: $adding) { AddBudgetRow(month: month, existing: Set(env.lines.map(\.categoryID))).padding(14).frame(width: 520) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 320), spacing: 12)], spacing: 12) {
                        ForEach(flexible.sorted { $0.utilization > $1.utilization }) { tile($0) }
                    }
                }
                fixedCard(fixed)
            }
            .pageLayout()
        }
        .inspector(isPresented: Binding(get: { model.budgetFocus != nil }, set: { if !$0 { model.budgetFocus = nil } })) {
            if let id = model.budgetFocus {
                BudgetInspector(categoryID: id, month: month, drill: $drill, heal: $heal)
                    .inspectorColumnWidth(min: 320, ideal: 380, max: 480)
            }
        }
        .onAppear { if let m = model.budgetMonthRequest { month = m; model.budgetMonthRequest = nil } }
        .onChange(of: model.budgetMonthRequest) { _, new in if let new { month = new; model.budgetMonthRequest = nil } }
        .sheet(isPresented: $editing) { BudgetEditor(month: month) }
        .sheet(item: $editingSpecial) { SpecialBudgetEditor(special: $0, month: month) }
        .sheet(isPresented: $creatingSpecial) { SpecialBudgetEditor(special: nil, month: month) }
        .sheet(isPresented: $showSavings) { BudgetSavingsSheet(month: month) }
        .sheet(item: $drill) { BudgetCategoryDetail(drill: $0) }
        .sheet(item: $heal) { HealSheet(request: $0) }
        .sheet(item: $m.budgetProposal) { BudgetCapSheet(proposal: $0) }
        .animation(.easeOut(duration: 0.2), value: model.coachProposal?.id)
    }

    // MARK: Kopf

    private var header: some View {
        HStack(spacing: 10) {
            MonthPicker(month: $month)
            Spacer(minLength: 8)
            let pending = model.transactions.filter { $0.reviewStatus == .needsReview && $0.economicDate.yearMonth == month && $0.amount.isNegative }
            if !pending.isEmpty {
                pill("\(pending.count) offen", "exclamationmark.circle.fill", Theme.warning) { model.openWalkthroughForReview() }
                    .help("\(pending.count) Ausgaben noch nicht bestätigt – zählen erst danach im Budget")
            }
            let advice = model.budgetAdvice(month)
            if !advice.isEmpty {
                pill("\(advice.count) Vorschl\(advice.count == 1 ? "ag" : "äge")", "lightbulb.fill", Theme.gold) { adviceOpen = true }
                    .popover(isPresented: $adviceOpen) { BudgetAdviceSection(month: month).frame(width: 560).padding(4) }
            }
            Button { creatingSpecial = true } label: { Label("Sonderbudget", systemImage: "suitcase") }
                .help("Betrag für einen Zweck in einem Zeitraum – läuft am Ende aus")
            Button { model.openCheckIn(month) } label: { Label("Abschliessen", systemImage: "calendar.badge.checkmark") }
            Menu {
                Button("Alle Beträge bearbeiten …") { editing = true }
                Button("Sparen, Puffer und Hinweise …") { showSavings = true }
                Button(model.settings.spendingCap == nil ? "Ausgabenlimit festlegen …" : "Ausgabenlimit ändern …") { capEditing = true }
                if model.settings.spendingCap != nil { Button("Ausgabenlimit entfernen") { model.setSpendingCap(nil) } }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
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

    private func pill(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.callout.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Dieser Monat gehört zu einem Plan des Coachs – kurz zeigen, was gilt, und ihn aufheben lassen.
    private func planBanner(_ plan: SpecialBudgetPlan) -> some View {
        var parts: [String] = ["Plan \(plan.from.displayName) – \(plan.to.displayName) aktiv"]
        if let income = plan.income ?? model.settings.incomeOverride(for: month) { parts.append("Einnahmen \(income.formatted(fractionDigits: 0))") }
        if !plan.specials.isEmpty { parts.append("Sonderbudgets: " + plan.specials.map { "\($0.name) \($0.amount.formatted(fractionDigits: 0))" }.joined(separator: ", ")) }
        return HStack(spacing: 10) {
            Image(systemName: "calendar.badge.clock").foregroundStyle(Theme.brand)
            Text(parts.joined(separator: " · ")).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Menu {
                if !plan.request.isEmpty { Text("„\(plan.request.prefix(120))…“") }
                Button("Plan aufheben (Budget wie vorher)", role: .destructive) { model.removePeriodPlan(plan) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(12)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Ziele

    private var goalsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(model.settings.savingsTargets) { t in
                    let progress = t.plannedProgress(at: month)
                    let ratio = t.amount.isPositive ? min(1, progress.doubleValue / t.amount.doubleValue) : 0
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().stroke(Theme.subtle, lineWidth: 5)
                            Circle().trim(from: 0, to: ratio).stroke(Theme.brand, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                            Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(Theme.brand)
                        }
                        .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.name).font(.callout.weight(.semibold)).lineLimit(1)
                            Text("\(t.monthlyPlan.formatted(fractionDigits: 0))/Monat · \(t.amount.formatted(fractionDigits: 0)) bis \(t.deadline.shortName)")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Menu {
                            Button("Ziel entfernen", role: .destructive) { model.removeSavingsTarget(t) }
                        } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.cardBorder))
                }
            }
        }
    }

    // MARK: Kacheln

    private func tile(_ line: EnvelopeLine) -> some View {
        let over = line.isOver
        let ratio = min(max(line.utilization, 0), 1)
        let tint: Color = over ? Theme.negative : (line.utilization >= 0.85 ? Theme.warning : Theme.brand)
        let selected = model.budgetFocus == line.categoryID
        let category = model.category(line.categoryID)
        return Button { model.budgetFocus = selected ? nil : line.categoryID } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    CategoryAvatar(category: category, size: 32)
                    Spacer()
                    ZStack {
                        Circle().stroke(Theme.subtle, lineWidth: 4)
                        Circle().trim(from: 0, to: ratio).stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    .frame(width: 26, height: 26)
                }
                HStack(spacing: 4) {
                    Text(model.shortCategoryName(line.categoryID)).font(.callout.weight(.medium)).lineLimit(1).foregroundStyle(.secondary)
                    if line.special.isPositive {
                        Image(systemName: "suitcase.fill").font(.caption2).foregroundStyle(Theme.gold)
                            .help("inkl. Sonderbudget \(line.special.formatted(fractionDigits: 0)) diesen Monat")
                    }
                    if model.periodLine(line.categoryID, in: month) != nil {
                        Image(systemName: "calendar.badge.clock").font(.caption2).foregroundStyle(Theme.brand)
                            .help("Budget gilt nur in einem Zeitraum")
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(over ? "−\(line.rest.magnitude.formatted(currencyCode: false, fractionDigits: 0))" : line.rest.formatted(currencyCode: false, fractionDigits: 0))
                        .font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(over ? Theme.negative : .primary)
                    Text(over ? "zu viel ausgegeben" : "CHF übrig von \(line.available.formatted(currencyCode: false, fractionDigits: 0))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? Theme.brand : (over ? Theme.negative.opacity(0.4) : Theme.cardBorder), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Details, Buchungen und Budget")
    }

    // MARK: Fixkosten (eingeklappt)

    @ViewBuilder private func fixedCard(_ lines: [EnvelopeLine]) -> some View {
        if !lines.isEmpty {
            let total = Money.sum(lines.map(\.budget))
            let paid = lines.filter { $0.budget.isPositive && $0.spent.minorUnits * 10 >= $0.budget.minorUnits * 9 }.count
            let over = lines.filter(\.isOver)
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.easeOut(duration: 0.18)) { fixedOpen.toggle() } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.fill").foregroundStyle(Theme.gold).frame(width: 32, height: 32)
                            .background(Theme.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fixkosten & nicht verhandelbar").font(.headline)
                            Text("\(lines.count) Posten · \(paid) bezahlt\(over.isEmpty ? "" : " · \(over.count) höher als geplant")")
                                .font(.caption).foregroundStyle(over.isEmpty ? Color.secondary : Theme.warning)
                        }
                        Spacer()
                        Text(total.formatted(fractionDigits: 0)).font(.title3.weight(.semibold)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(fixedOpen ? 90 : 0))
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if fixedOpen {
                    Divider()
                    ForEach(lines.sorted { $0.budget > $1.budget }) { line in
                        Button { model.budgetFocus = line.categoryID } label: {
                            HStack(spacing: 10) {
                                CategoryAvatar(category: model.category(line.categoryID), size: 24)
                                Text(model.categoryName(line.categoryID)).font(.callout).lineLimit(1)
                                Spacer()
                                if line.isOver {
                                    Text("\(line.rest.magnitude.formatted(fractionDigits: 0)) mehr").font(.caption).foregroundStyle(Theme.warning)
                                } else if line.spent.isPositive {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.positive).font(.caption)
                                }
                                Text(line.budget.formatted(currencyCode: false, fractionDigits: 0)).font(.callout).monospacedDigit().frame(width: 70, alignment: .trailing)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
        }
    }
}

/// Oben: wie viel darf ich noch ausgeben – und bin ich im Tempo?
struct BudgetHeroV3: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let flexible: [EnvelopeLine]
    let fixed: [EnvelopeLine]

    struct Point: Identifiable { let id: Int; let day: Int; let value: Double }

    var body: some View {
        let available = Money.sum(flexible.map(\.available))
        let spent = Money.sum(flexible.map(\.spent))
        let rest = available - spent
        let days = month.lastDay.day
        let isCurrent = month == model.today.yearMonth
        let today = isCurrent ? model.today.day : (month < model.today.yearMonth ? days : 0)
        let daysLeft = isCurrent ? max(1, days - model.today.day + 1) : 0
        let perDay = daysLeft > 0 && rest.isPositive ? Money(minorUnits: rest.minorUnits / Int64(daysLeft), currency: rest.currency) : nil
        let curve = spendingCurve(upTo: today)
        let planned = available.isPositive ? available.doubleValue * Double(max(today, 1)) / Double(days) : 0
        let actual = curve.last?.value ?? 0
        let pace = planned > 0 ? (actual - planned) / planned : 0
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text(rest.isNegative ? "Überzogen" : "Noch frei für \(YearMonth.germanMonthNames[month.month - 1])")
                    .font(.headline).foregroundStyle(.secondary)
                Text(rest.magnitude.formatted(fractionDigits: 0))
                    .font(.system(size: 52, weight: .heavy, design: .rounded)).monospacedDigit()
                    .foregroundStyle(rest.isNegative ? Theme.negative : .primary)
                WrapLayout(spacing: 8, lineSpacing: 8) {
                    if let perDay {
                        chip("≈ \(perDay.formatted(fractionDigits: 0)) pro Tag", "sun.max.fill", Theme.brand)
                        chip("noch \(daysLeft) Tage", "calendar", .secondary)
                    }
                    if isCurrent && planned > 0 {
                        chip(pace <= 0.03 ? (pace < -0.03 ? "\(Int((-pace * 100).rounded())) % unter Plan" : "genau im Plan")
                                          : "\(Int((pace * 100).rounded())) % über Plan",
                             pace <= 0.03 ? "tortoise.fill" : "hare.fill", pace <= 0.03 ? Theme.positive : Theme.warning)
                    }
                }
                AllocationBar(month: month, flexibleBudget: Money.sum(flexible.map(\.budget)), fixedBudget: Money.sum(fixed.map(\.budget)))
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Chart {
                ForEach(curve) { p in
                    AreaMark(x: .value("Tag", p.day), y: .value("Ausgegeben", p.value), series: .value("s", "Ist"))
                        .foregroundStyle(LinearGradient(colors: [Theme.brand.opacity(0.35), Theme.brand.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Tag", p.day), y: .value("Ausgegeben", p.value), series: .value("s", "Ist"))
                        .foregroundStyle(Theme.brand).lineStyle(StrokeStyle(lineWidth: 2.5))
                }
                LineMark(x: .value("Tag", 1), y: .value("Plan", 0), series: .value("s", "Plan"))
                    .foregroundStyle(Color.secondary.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                LineMark(x: .value("Tag", days), y: .value("Plan", available.doubleValue), series: .value("s", "Plan"))
                    .foregroundStyle(Color.secondary.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
            .chartXScale(domain: 1...days)
            .chartXAxis { AxisMarks(values: [1, 10, 20, days]) { _ in AxisValueLabel() } }
            .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine(); AxisValueLabel() } }
            .frame(minWidth: 240, idealWidth: 360, maxWidth: 380, minHeight: 190, maxHeight: 190)
            .overlay(alignment: .topLeading) {
                Text("Ausgaben im Monat · gestrichelt: Plan").font(.caption2).foregroundStyle(.secondary).offset(y: -16)
            }
        }
        .padding(24)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func chip(_ text: String, _ icon: String, _ tint: Color) -> some View {
        Label(text, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(tint).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tint.opacity(0.1), in: Capsule())
    }

    /// Kumulierte flexible Ausgaben je Tag (Darstellung – die Beträge selbst rechnet die App in Rappen).
    private func spendingCurve(upTo day: Int) -> [Point] {
        guard day > 0 else { return [] }
        var byDay = Array(repeating: Int64(0), count: month.lastDay.day + 1)
        for line in flexible {
            for e in model.categoryEntries(line.categoryID, month: month) {
                let d = e.item.date.yearMonth == month ? e.item.date.day : 1
                byDay[min(max(d, 1), month.lastDay.day)] += e.item.amount.minorUnits
            }
        }
        var total: Int64 = 0
        return (1...day).map { d in
            total += byDay[d]
            return Point(id: d, day: d, value: Double(total) / 100)
        }
    }
}

/// Wohin dein Einkommen geht: ein Balken, vier Teile.
struct AllocationBar: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    let flexibleBudget: Money
    let fixedBudget: Money
    @State private var incomeOpen = false

    var body: some View {
        let income = model.budgetReport(month).plannedIncome
        let saving = model.reservedForSaving(month)
        let special = Money.sum(BudgetSpecial.shares(model.settings.budgetSpecials, in: month).values.map { $0 }, currency: model.base)
        let used = fixedBudget + flexibleBudget + special + saving
        let free = income - used
        let scale = max(income, used)
        if scale.isPositive {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        segment(Theme.gold.opacity(0.75), fixedBudget, scale, geo.size.width)
                        segment(Theme.brand, flexibleBudget, scale, geo.size.width)
                        if special.isPositive { segment(Theme.gold, special, scale, geo.size.width) }
                        segment(Color.indigo.opacity(0.7), saving, scale, geo.size.width)
                        if free.isPositive { segment(Theme.subtle, free, scale, geo.size.width) }
                    }
                }
                .frame(height: 12)
                WrapLayout(spacing: 16, lineSpacing: 6) {
                    legend(Theme.gold.opacity(0.75), "Fix", fixedBudget)
                    legend(Theme.brand, "Flexibel", flexibleBudget)
                    if special.isPositive { legend(Theme.gold, "Sonder", special) }
                    legend(Color.indigo.opacity(0.7), "Sparen", saving)
                    if free.isNegative {
                        Label("\(free.magnitude.formatted(fractionDigits: 0)) mehr verplant als Einkommen", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.negative)
                    } else {
                        legend(Theme.subtle, "frei", free)
                    }
                }
                Button { incomeOpen = true } label: {
                    HStack(spacing: 4) {
                        Text("Einkommen \(income.formatted(fractionDigits: 0)) pro Monat")
                        if let p = model.incomePeriod(for: month) {
                            Text("· \(p.from == p.to ? "nur \(p.from.shortName)" : "\(p.from.shortName)–\(p.to.shortName)")")
                        }
                        Image(systemName: "pencil").font(.caption2)
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Einnahmen für diesen Monat oder einen Zeitraum ändern")
                .popover(isPresented: $incomeOpen) { IncomeEditor(month: month) { incomeOpen = false } }
            }
        }
    }

    private func segment(_ color: Color, _ value: Money, _ scale: Money, _ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color)
            .frame(width: max(0, width * CGFloat(value.doubleValue / scale.doubleValue) - 3))
    }

    private func legend(_ color: Color, _ title: String, _ value: Money) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.formatted(fractionDigits: 0)).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .fixedSize()
    }
}

/// Seitenleiste rechts: alles zu einer Kategorie.
struct BudgetInspector: View {
    @Environment(AppModel.self) private var model
    let categoryID: String
    let month: YearMonth
    @Binding var drill: BudgetDrill?
    @Binding var heal: HealRequest?
    @State private var moving = false
    @State private var newSpecial = false

    var body: some View {
        if let line = model.envelope(month).line(categoryID) {
            let over = line.isOver
            let isLocked = model.budgetLocked(categoryID)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        CategoryAvatar(category: model.category(categoryID), size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.categoryName(categoryID)).font(.title3.weight(.semibold)).lineLimit(2)
                            Text(month.displayName).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { model.budgetFocus = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                            .buttonStyle(.plain).foregroundStyle(.tertiary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(over ? "zu viel ausgegeben" : "noch übrig").font(.caption).foregroundStyle(.secondary)
                        Text(line.rest.magnitude.formatted(fractionDigits: 0)).font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(over ? Theme.negative : .primary)
                        ProgressView(value: min(max(line.utilization, 0), 1)).tint(over ? Theme.negative : Theme.brand)
                        Text("\(line.spent.formatted(fractionDigits: 0)) ausgegeben von \(line.available.formatted(fractionDigits: 0))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        if !line.carryIn.isZero || !line.allocated.isZero || line.special.isPositive {
                            Text(formula(line)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        if let why = model.explanation(line, month: month) {
                            Text(why).font(.caption).foregroundStyle(over ? Theme.warning : .secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if over {
                        Button { heal = HealRequest(categoryID: categoryID, month: month, deficit: line.rest.magnitude) } label: {
                            Label("Defizit ausgleichen", systemImage: "cross.circle.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.warning)
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            BudgetAmountEditor(categoryID: categoryID, month: month)
                            Divider()
                            Toggle("Nicht verhandelbar (wird nie automatisch gekürzt)", isOn: Binding(get: { isLocked }, set: { model.setBudgetLocked(categoryID, $0) }))
                            Toggle("Rest in den nächsten Monat (ansparen)", isOn: Binding(get: { line.accumulates }, set: { model.setAccumulate(categoryID, $0, from: month) }))
                            HStack(spacing: 14) {
                                Button("Geld verschieben …") { moving = true }
                                Button("Geld zuteilen …") { heal = HealRequest(categoryID: categoryID, month: month, deficit: over ? line.rest.magnitude : .zero(model.base)) }
                                Button("Sonderbudget …") { newSpecial = true }
                            }
                            .buttonStyle(.link).font(.caption)
                        }
                        .padding(4)
                    }
                    let specials = model.specials(overlapping: month).filter { $0.categoryID == categoryID }
                    if !specials.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Sonderbudgets in dieser Kategorie").font(.headline)
                            ForEach(specials) { sp in
                                HStack {
                                    Image(systemName: "suitcase.fill").foregroundStyle(Theme.gold)
                                    Text(sp.name)
                                    Spacer()
                                    Text("+\(sp.share(in: month).formatted(fractionDigits: 0)) diesen Monat · bis \(sp.to.shortName)").font(.caption).foregroundStyle(.secondary)
                                }
                                .font(.callout)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Verlauf").font(.headline)
                        CategoryHistoryChart(categoryID: categoryID, month: month)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Buchungen").font(.headline)
                        CategoryEntriesInline(categoryID: categoryID, month: month) { drill = BudgetDrill(categoryID: categoryID, month: month) }
                    }
                    Menu("Budget entfernen") {
                        Button("Nur im \(month.displayName) kein Budget") { model.editBudget(categoryID: categoryID, amount: nil, scope: .month(month)) }
                        Button("Ab \(month.displayName) aus dem Budget entfernen", role: .destructive) {
                            model.removeBudget(categoryID: categoryID, from: month)
                            model.budgetFocus = nil
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize().font(.caption)
                }
                .padding(18)
            }
            .sheet(isPresented: $moving) { MoveMoneySheet(month: month, categoryID: categoryID) }
            .sheet(isPresented: $newSpecial) {
                SpecialBudgetEditor(special: nil, month: month, categoryID: categoryID)
            }
        } else {
            ContentUnavailableView("Keine Daten", systemImage: "tray")
        }
    }

    private func formula(_ line: EnvelopeLine) -> String {
        var parts = ["Budget \(line.budget.formatted(currencyCode: false, fractionDigits: 0))"]
        if line.special.isPositive { parts.append("+ Sonderbudget \(line.special.formatted(currencyCode: false, fractionDigits: 0))") }
        if !line.carryIn.isZero {
            parts.append("\(line.carryIn.isNegative ? "−" : "+") Vormonat \(line.carryIn.magnitude.formatted(currencyCode: false, fractionDigits: 0))")
        }
        if !line.allocated.isZero {
            parts.append("\(line.allocated.isNegative ? "−" : "+") zugeteilt \(line.allocated.magnitude.formatted(currencyCode: false, fractionDigits: 0))")
        }
        return parts.joined(separator: " ") + " = \(line.available.formatted(currencyCode: false, fractionDigits: 0)) verfügbar"
    }
}

/// Seltenes: Sparziele (frei, 3a, Puffer), Ausgaben ohne Budget, Hinweise.
struct BudgetSavingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth

    var body: some View {
        let report = model.budgetReport(month)
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("Sparen pro Monat") {
                    row("Freies Sparen", report.freeSavingGoal) { v in var s = model.settings; s.savingsGoals.freeSavingMonthly = v; model.saveSettings(s) }
                    row("Säule 3a", report.pillar3aGoal) { v in var s = model.settings; s.savingsGoals.pillar3aMonthly = v; model.saveSettings(s) }
                    row("Puffer", report.configuredBuffer) { v in var s = model.settings; s.savingsGoals.bufferMonthly = v; model.saveSettings(s) }
                    let invested = model.monthSummary(month).investmentNetContributions
                    if !invested.isZero { LabeledContent("Ins Depot investiert (zählt als Sparen)") { MoneyText(money: invested) } }
                }
                if !report.unbudgeted.isEmpty {
                    Section("Ausgaben ohne Budget") {
                        ForEach(report.unbudgeted) { line in
                            LabeledContent("\(line.categoryName) – ausgegeben \(line.actual.formatted(fractionDigits: 0))") {
                                InlineMoneyField(value: .zero(line.actual.currency), width: 90) { model.requestBudget(categoryID: line.categoryID, amount: $0, from: month) }
                            }
                        }
                    }
                }
                if !report.consistencyWarnings.isEmpty {
                    Section("Hinweise") { WarningList(warnings: report.consistencyWarnings) }
                }
            }
            .formStyle(.grouped)
            HStack { Spacer(); Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction) }.padding(14)
        }
        .frame(width: 560, height: 560)
    }

    private func row(_ title: String, _ value: Money, _ onCommit: @escaping (Money) -> Void) -> some View {
        LabeledContent(title) { InlineMoneyField(value: value, width: 110, onCommit: onCommit) }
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
                Label("Selbst wenn alle anderen Alltagsposten bis zur realistischen Untergrenze sinken (Ferien und Ausgang bis null, Lebensmittel nicht unter CHF 250), fehlen \(by.formatted(fractionDigits: 0)). Fixkosten werden nie automatisch gekürzt.",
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
