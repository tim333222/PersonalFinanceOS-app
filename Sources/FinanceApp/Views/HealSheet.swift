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
                HStack(spacing: Theme.gap) {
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
