import SwiftUI
import FinanceCore
import FinanceStore

struct HealRequest: Identifiable {
    let id = UUID()
    let categoryID: String
    let month: YearMonth
    let deficit: Money
}

enum HealSource: String, CaseIterable, Identifiable {
    case gift, reserve, category
    var id: String { rawValue }
    var label: String {
        switch self {
        case .gift: return "Geschenk / Einnahme"
        case .reserve: return "Aus Reserve"
        case .category: return "Andere Kategorie"
        }
    }
}

/// Budget heilen: einem Topf Geld zuteilen – aus einem Geschenk, der Reserve oder einer anderen Kategorie.
struct HealSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: HealRequest
    @State private var target = ""
    @State private var source: HealSource = .gift
    @State private var amount = Money.zero()
    @State private var giftID: UUID?
    @State private var fromCategory: String?
    @State private var note = ""

    var body: some View {
        let env = model.envelope(request.month)
        let gifts = model.giftsAvailableForBudget(upTo: request.month)
        let donors = env.lines.filter { $0.rest.isPositive && $0.categoryID != target }
        let maxAmount: Money? = {
            switch source {
            case .gift: return gifts.first { $0.transaction.id == giftID }?.remaining
            case .category: return donors.first { $0.categoryID == fromCategory }?.rest
            case .reserve: return nil
            }
        }()
        VStack(alignment: .leading, spacing: 14) {
            Text("Budget heilen").font(.title2.bold())
            if let line = env.line(target) {
                FlexRow(minItemWidth: 180) {
                    KPI(title: model.categoryName(target), value: line.rest.formatted(), detail: line.isOver ? "überzogen" : "Rest", warning: line.isOver)
                    KPI(title: "Nach der Zuteilung", value: (line.rest + amount).formatted(), warning: (line.rest + amount).isNegative)
                }
            }
            Form {
                Picker("Kategorie", selection: $target) {
                    ForEach(env.lines) { Text(model.categoryName($0.categoryID)).tag($0.categoryID) }
                }
                Picker("Woher kommt das Geld?", selection: $source) {
                    ForEach(HealSource.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                switch source {
                case .gift:
                    if gifts.isEmpty {
                        Text("Keine ausserordentlichen Einnahmen mit verfügbarem Rest. Erfasse ein Geschenk unter Erfassen (⌘N) oder kategorisiere eine Einnahme als „Geschenk erhalten“.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Picker("Einnahme", selection: $giftID) {
                            Text("Bitte wählen").tag(UUID?.none)
                            ForEach(gifts, id: \.transaction.id) { g in
                                Text("\(g.transaction.bookingDate.swissFormatted) · \(g.transaction.displayText) · noch \(g.remaining.formatted())").tag(UUID?.some(g.transaction.id))
                            }
                        }
                    }
                case .reserve:
                    Text("Gibt Geld aus deinem Puffer bzw. deinen Ersparnissen frei. Dein Sparziel diesen Monat (\(model.settings.savingsGoals.freeSavingMonthly.formatted())) und dein Puffer (\(model.settings.savingsGoals.bufferMonthly.formatted())) verringern sich entsprechend.")
                        .font(.caption).foregroundStyle(.secondary)
                case .category:
                    if donors.isEmpty {
                        Text("Keine andere Kategorie hat diesen Monat einen Rest.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Picker("Von Kategorie", selection: $fromCategory) {
                            Text("Bitte wählen").tag(String?.none)
                            ForEach(donors) { d in Text("\(model.categoryName(d.categoryID)) · Rest \(d.rest.formatted())").tag(String?.some(d.categoryID)) }
                        }
                    }
                }
                LabeledContent("Betrag") {
                    HStack {
                        InlineMoneyField(value: amount, width: 130) { amount = $0 }
                        if let m = maxAmount { Text("max. \(m.formatted())").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                TextField("Notiz (optional)", text: $note)
            }
            .formStyle(.grouped)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Zuteilen") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!valid(maxAmount))
            }
        }
        .padding(22)
        .frame(width: 640, height: 620)
        .onAppear {
            target = request.categoryID
            amount = request.deficit
            if let first = gifts.first { giftID = first.transaction.id } else { source = .reserve }
        }
    }

    private func valid(_ max: Money?) -> Bool {
        guard amount.isPositive, !target.isEmpty else { return false }
        switch source {
        case .gift: return giftID != nil && (max.map { amount <= $0 } ?? false)
        case .category: return fromCategory != nil && (max.map { amount <= $0 } ?? false)
        case .reserve: return true
        }
    }

    private func save() {
        let src: AllocationSource
        switch source {
        case .gift: src = .extraordinaryIncome(giftID!)
        case .reserve: src = .reserve
        case .category: src = .category(fromCategory!)
        }
        model.allocate(BudgetAllocation(month: request.month, categoryID: target, amount: Money(minorUnits: amount.minorUnits, currency: model.base),
                                        source: src, note: note))
        dismiss()
    }
}


/// Wann zählt diese Ausgabe? Im Zahlungsmonat (Standard) oder verteilt über die Monate, die eine Rechnung abdeckt.
struct TimingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let transaction: Transaction
    @State private var spread = false
    @State private var from = YearMonth.current()
    @State private var to = YearMonth.current()

    private var paymentMonth: YearMonth { transaction.economicDate.yearMonth }
    private var months: [YearMonth] { (-12...12).map { paymentMonth.adding($0) } }
    private var count: Int { max(from.months(until: to) + 1, 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(transaction.kind == .pillar3aContribution || transaction.kind == .investmentTransfer
                     ? "Auf welche Monate verteilt sich diese Einzahlung?"
                     : (transaction.amount.isPositive ? "Wann zählt diese Einnahme?" : "Wann zählt diese Ausgabe?")).font(.title2.bold())
                Text("\(transaction.displayText) · \(transaction.amount.magnitude.formatted()) · bezahlt am \(transaction.economicDate.swissFormatted)")
                    .foregroundStyle(.secondary)
            }
            Picker("", selection: $spread) {
                Text("Im Monat, in dem sie stattfand (\(paymentMonth.displayName))").tag(false)
                Text("Über mehrere Monate verteilen").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            Text("Standard: Jede Buchung zählt im Monat, in dem sie stattfand. Verteilen z. B. bei einer 3a-Jahreseinzahlung, einer grossen Depot-Einzahlung oder einer Jahresprämie.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if spread {
                HStack {
                    Picker("Von", selection: $from) { ForEach(months, id: \.self) { Text($0.displayName).tag($0) } }.frame(width: 230)
                    Picker("Bis", selection: $to) { ForEach(months.filter { $0 >= from }, id: \.self) { Text($0.displayName).tag($0) } }.frame(width: 230)
                }
                HStack(spacing: 10) {
                    Text("Schnellwahl:").font(.caption).foregroundStyle(.secondary)
                    Button("3 Monate rückwirkend (Abrechnung)") { from = paymentMonth.adding(-3); to = paymentMonth.previous }
                    Button("3 Monate ab jetzt") { from = paymentMonth; to = paymentMonth.adding(2) }
                    Button("4 Monate ab jetzt") { from = paymentMonth; to = paymentMonth.adding(3) }
                    Button("12 Monate (Jahresprämie)") { from = paymentMonth; to = paymentMonth.adding(11) }
                }
                .buttonStyle(.link).font(.caption)
                Text("= \(count) Monate à ca. \(transaction.amount.magnitude.allocate(weights: Array(repeating: Decimal(1), count: count)).first?.formatted() ?? "–")")
                    .font(.callout.weight(.medium))
            }
            Spacer(minLength: 0)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Übernehmen") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(spread && to < from)
            }
        }
        .padding(22)
        .frame(width: 640, height: 400)
        .onAppear {
            if let p = transaction.servicePeriod, AccrualEngine.periodApplies(transaction, category: model.category(transaction.categoryID ?? "")) {
                spread = true
                from = p.start.yearMonth
                to = p.end.yearMonth
            } else {
                from = paymentMonth
                to = paymentMonth.adding(2)
            }
        }
    }

    private func save() {
        var t = transaction
        if spread {
            t.servicePeriod = ServicePeriod(start: from.firstDay, end: to.lastDay)
        } else {
            t.servicePeriod = nil
            t.budgetMonthOverride = nil
        }
        t.servicePeriodManual = true
        model.update(t, reason: spread ? "Verteilt auf \(from.displayName) – \(to.displayName)" : "Zählt im Zahlungsmonat")
        dismiss()
    }
}
