import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Entscheidung für einen überzogenen Budget-Topf im Monatsabschluss.
enum DeficitDecision: Hashable {
    case carry
    case gift(UUID)
    case reserve
    case category(String)
}

/// Monatsabschluss: Belege hochladen → prüfen → Monatsbilanz → Budget-Entscheidungen → abschliessen.
struct MonthlyCheckInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    @State private var step = 0
    @State private var deficitChoice: [String: DeficitDecision] = [:]
    @State private var surplusKeep: Set<String> = []
    @State private var surplusAlways: Set<String> = []
    @State private var acceptSuggestion: Set<String> = []
    @State private var specialChoice: [UUID: SpecialLeftoverPolicy] = [:]
    @State private var appliedSummary: [String] = []
    @State private var dropTargeted = false

    static let steps = ["Belege", "Prüfen", "Bilanz", "Entscheiden", "Abschluss"]

    init(month: YearMonth, initialStep: Int = 0) {
        self.month = month
        _step = State(initialValue: initialStep)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case 0: documents
                    case 1: review
                    case 2: balance
                    case 3: decisions
                    default: finish
                    }
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 920, height: 780)
        .background(Theme.page)
        .sheet(item: Binding(get: { model.walkthrough }, set: { model.walkthrough = $0 })) { ImportWalkthroughView(session: $0) }
    }

    // MARK: Kopf / Fuss

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "calendar.badge.checkmark").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Theme.brand, Theme.brandDeep], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Monatsabschluss \(month.displayName)").font(.title2.bold())
                Text("Belege ergänzen, prüfen und dein Budget für den nächsten Monat aufstellen").foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, title in
                    Text(title)
                        .font(.caption.weight(i == step ? .bold : .regular))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(i == step ? Theme.brand : (i < step ? Theme.subtle : Color.clear), in: Capsule())
                        .foregroundStyle(i == step ? Color.white : (i < step ? Theme.brand : Color.secondary))
                }
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 16)
    }

    private var footer: some View {
        HStack {
            Button("Später") { dismiss() }
            Spacer()
            if step > 0 && step < 4 { Button("Zurück") { withAnimation { step -= 1 } } }
            Button(nextTitle) { next() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(step == 0 && !model.importInProgress.isEmpty)
        }
        .padding(.horizontal, 26).padding(.vertical, 14)
    }

    private var nextTitle: String {
        switch step {
        case 3: return "Entscheidungen übernehmen"
        case 4: return "Monat abschliessen"
        default: return "Weiter"
        }
    }

    private func next() {
        switch step {
        case 3: applyDecisions(); withAnimation { step = 4 }
        case 4: model.completeCheckIn(month); dismiss()
        default: withAnimation { step += 1 }
        }
    }

    // MARK: 1 Belege

    private var documents: some View {
        let coverage = model.coverage(for: month)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Lade die Belege bis Ende \(month.displayName) hoch – Kontoauszüge, Kreditkartenrechnungen, Depotauszüge oder Bildschirmfotos aus der Banking-App.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            AutoDropZone(targeted: dropTargeted, compact: true) { pickFiles() }
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            if let url { Task { @MainActor in model.enqueueImport([url]) } }
                        }
                    }
                    return true
                }
            if !model.importInProgress.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Wird gelesen: \(model.importInProgress.joined(separator: ", "))") }
            }
            Panel(title: "Stand je Konto", subtitle: "Grün = Daten bis Monatsende vorhanden") {
                ForEach(coverage, id: \.account.id) { c in
                    HStack(spacing: 10) {
                        Image(systemName: c.complete ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(c.complete ? Theme.positive : Theme.warning)
                        Text(c.account.name).font(.callout.weight(.medium))
                        Spacer()
                        Text(c.note).font(.caption).foregroundStyle(c.complete ? Color.secondary : Theme.warning)
                        if !c.complete {
                            Button("Keine Bewegungen") { model.confirmCoverage(c.account, month: month) }
                                .controlSize(.small)
                                .help("Für \(month.displayName) gibt es keinen Auszug bzw. keine Buchungen – als vollständig zählen")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            reconciliationPanel
            ForEach(model.importRecords.filter { Date().timeIntervalSince($0.date) < 3600 }.prefix(4)) { ImportRecordCard(record: $0) }
        }
    }

    /// Abstimmung: Saldo Auszug ↔ Buchungen. Zeigt fehlende oder doppelte Buchungen.
    @ViewBuilder private var reconciliationPanel: some View {
        let gaps = model.balanceGaps(around: month)
        if !gaps.isEmpty {
            Panel(title: "Abstimmung mit den Auszügen", subtitle: "Die App rechnet jeden Kontostand aus den Buchungen nach. Weicht das Ergebnis vom Auszug ab, fehlt etwas oder ist zu viel eingelesen.") {
                ForEach(Array(gaps.enumerated()), id: \.offset) { _, item in
                    BalanceGapCard(account: item.account, gap: item.gap) { dismiss() }
                }
            }
        } else if model.hasCheckableStatements(around: month) {
            Label("Alle Auszüge stimmen mit den Buchungen überein – nichts fehlt, nichts ist doppelt.", systemImage: "checkmark.seal.fill")
                .font(.callout).foregroundStyle(Theme.positive)
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = FileDialogs.importTypes
        if panel.runModal() == .OK { model.enqueueImport(panel.urls) }
    }

    // MARK: 2 Prüfen

    private var review: some View {
        let open = model.reviewQueue.filter { $0.bookingDate.yearMonth <= month }
        return VStack(alignment: .leading, spacing: 14) {
            if open.isEmpty {
                Label("Alle Buchungen sind eingeordnet.", systemImage: "checkmark.seal.fill").font(.title3).foregroundStyle(Theme.positive)
            } else {
                HStack {
                    Text("\(open.count) Buchungen sind noch unklar. Sie zählen erst nach deiner Bestätigung – sonst stimmt das Budget nicht.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button { model.openWalkthroughForReview() } label: { Label("Eine nach der anderen durchgehen", systemImage: "list.bullet.rectangle.portrait") }
                        .buttonStyle(.borderedProminent)
                }
                ForEach(open.prefix(12)) { t in ReviewCard(original: t).id(t.id) }
                if open.count > 12 { Text("… und \(open.count - 12) weitere in der Durchsicht.").foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: 3 Bilanz

    private var balance: some View {
        let summary = model.monthSummary(month)
        let env = model.envelope(month)
        let over = env.lines.filter(\.isOver)
        let left = env.lines.filter { $0.rest.isPositive }
        return VStack(alignment: .leading, spacing: 14) {
            FlexRow(minItemWidth: 180) {
                KPI(title: "Einnahmen", value: summary.incomeEconomic.compact, icon: "arrow.down.circle")
                KPI(title: "Ausgaben", value: summary.expensesEconomic.compact, icon: "arrow.up.circle")
                KPI(title: "Gespart", value: summary.savingsAmount.compact, detail: summary.savingsRate.map { "Sparquote \($0.percentString())" },
                    warning: summary.savingsAmount.isNegative, icon: "banknote")
                KPI(title: "Budget-Rest", value: env.totalRest.compact, warning: env.totalRest.isNegative, icon: "tray.full")
            }
            FlexRow(minItemWidth: 340) {
                Panel(title: "Überzogen (\(over.count))") {
                    if over.isEmpty { Text("Kein Topf überzogen – stark!").foregroundStyle(Theme.positive) }
                    ForEach(over) { l in
                        HStack { Text(model.categoryName(l.categoryID)); Spacer(); MoneyText(money: l.rest, colored: true) }
                    }
                }
                Panel(title: "Übrig (\(left.count))") {
                    if left.isEmpty { Text("Nichts übrig").foregroundStyle(.secondary) }
                    ForEach(left) { l in
                        HStack {
                            Text(model.categoryName(l.categoryID))
                            if l.accumulates { Text("wird angespart").font(.caption).foregroundStyle(Theme.brand) }
                            Spacer()
                            MoneyText(money: l.rest)
                        }
                    }
                }
            }
        }
    }

    // MARK: 4 Entscheiden

    private var decisions: some View {
        let env = model.envelope(month)
        let over = env.lines.filter(\.isOver)
        let surplus = env.lines.filter { $0.rest.isPositive && !$0.accumulates }
        let gifts = model.giftsAvailableForBudget(upTo: month)
        let donors = env.lines.filter { $0.rest.isPositive }
        let suggestions = model.budgetSuggestions(for: month)
        let endingSpecials = BudgetSpecial.ending(in: month, model.settings.budgetSpecials)
        return VStack(alignment: .leading, spacing: 16) {
            if !endingSpecials.isEmpty { specialsPanel(endingSpecials) }
            Panel(title: "Überzogene Töpfe heilen", subtitle: "Was nicht geheilt wird, zieht als Defizit in den nächsten Monat mit") {
                if over.isEmpty { Text("Nichts zu tun.").foregroundStyle(.secondary) }
                ForEach(over) { l in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.categoryName(l.categoryID)).font(.callout.weight(.medium))
                            Text("Defizit \(l.rest.magnitude.formatted())").font(.caption).foregroundStyle(Theme.negative)
                        }
                        Spacer()
                        Picker("", selection: Binding(get: { deficitChoice[l.categoryID] ?? .carry }, set: { deficitChoice[l.categoryID] = $0 })) {
                            Text("In den nächsten Monat mitnehmen").tag(DeficitDecision.carry)
                            ForEach(gifts, id: \.transaction.id) { g in
                                Text("Mit „\(g.transaction.displayText)“ (noch \(g.remaining.formatted()))").tag(DeficitDecision.gift(g.transaction.id))
                            }
                            Text("Aus der Reserve").tag(DeficitDecision.reserve)
                            ForEach(donors.filter { $0.categoryID != l.categoryID }) { d in
                                Text("Von \(model.categoryName(d.categoryID)) (Rest \(d.rest.formatted()))").tag(DeficitDecision.category(d.categoryID))
                            }
                        }
                        .labelsHidden().frame(width: 360)
                    }
                    .padding(.vertical, 3)
                }
            }
            Panel(title: "Reste", subtitle: "Ohne Entscheidung verfällt der Rest (er bleibt einfach auf deinem Konto)") {
                if surplus.isEmpty { Text("Keine Reste ausserhalb der Spar-Töpfe.").foregroundStyle(.secondary) }
                ForEach(surplus) { l in
                    HStack {
                        Text(model.categoryName(l.categoryID)).font(.callout.weight(.medium))
                        MoneyText(money: l.rest)
                        Spacer()
                        Toggle("diesen Rest in den \(month.next.displayName) übertragen", isOn: Binding(
                            get: { surplusKeep.contains(l.categoryID) },
                            set: { if $0 { surplusKeep.insert(l.categoryID) } else { surplusKeep.remove(l.categoryID) } }))
                        Toggle("künftig immer ansparen", isOn: Binding(
                            get: { surplusAlways.contains(l.categoryID) },
                            set: { if $0 { surplusAlways.insert(l.categoryID) } else { surplusAlways.remove(l.categoryID) } }))
                    }
                    .toggleStyle(.checkbox)
                }
            }
            if !suggestions.isEmpty {
                Panel(title: "Budget anpassen?", subtitle: "Diese Töpfe waren in den letzten drei Monaten mehrfach überzogen") {
                    ForEach(suggestions, id: \.categoryID) { s in
                        Toggle(isOn: Binding(get: { acceptSuggestion.contains(s.categoryID) },
                                             set: { if $0 { acceptSuggestion.insert(s.categoryID) } else { acceptSuggestion.remove(s.categoryID) } })) {
                            Text("\(model.categoryName(s.categoryID)): von \(s.current.formatted()) auf \(s.suggested.formatted()) ab \(month.next.displayName)")
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
    }

    /// Sonderbudgets enden mit diesem Monat: Was ist übrig, und was passiert damit?
    private func specialsPanel(_ specials: [BudgetSpecial]) -> some View {
        Panel(title: "Sonderbudgets enden mit \(month.displayName)", subtitle: "Was übrig ist, geht zurück ins allgemeine Budget – oder bleibt im \(month.next.displayName) noch verfügbar") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(specials) { sp in
                    let left = model.specialLeft(sp, in: month)
                    let choice = specialChoice[sp.id] ?? (sp.leftover == .keep ? .keep : .release)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            CategoryAvatar(category: model.category(sp.categoryID), size: 22)
                            Text(sp.name).font(.callout.weight(.semibold))
                            Text("\(model.categoryName(sp.categoryID)) · geplant \(sp.total.formatted(fractionDigits: 0))").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(left.isPositive ? "übrig \(left.formatted(fractionDigits: 0))" : "aufgebraucht")
                                .font(.callout.weight(.semibold)).foregroundStyle(left.isPositive ? Theme.positive : .secondary)
                        }
                        if left.isPositive {
                            Picker("", selection: Binding(get: { choice }, set: { specialChoice[sp.id] = $0 })) {
                                Text("Zurück ins allgemeine Budget").tag(SpecialLeftoverPolicy.release)
                                Text("Im \(month.next.displayName) noch verfügbar").tag(SpecialLeftoverPolicy.keep)
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460)
                        }
                    }
                }
                Text("Vorausgewählt ist, was du beim Anlegen festgelegt hast. Ein überzogener Topf wird unten bei „Überzogene Töpfe heilen“ behandelt.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func applyDecisions() {
        let env = model.envelope(month)
        var done: [String] = []
        for sp in BudgetSpecial.ending(in: month, model.settings.budgetSpecials) {
            let choice = specialChoice[sp.id] ?? (sp.leftover == .keep ? .keep : .release)
            let left = model.specialLeft(sp, in: month)
            model.resolveSpecial(sp, policy: choice)
            done.append(left.isPositive
                ? (choice == .release ? "\(sp.name): Rest \(left.formatted(fractionDigits: 0)) zurück ins allgemeine Budget"
                                      : "\(sp.name): Rest \(left.formatted(fractionDigits: 0)) bleibt im \(month.next.displayName) verfügbar")
                : "\(sp.name): aufgebraucht")
        }
        // Pläne, die mit diesem Monat enden, sind damit abgeschlossen
        for plan in model.settings.specialPlans where plan.to == month && !plan.resolved {
            var s = model.settings
            if let i = s.specialPlans.firstIndex(where: { $0.id == plan.id }) { s.specialPlans[i].resolved = true }
            model.save(s, reason: "Plan \(plan.from.displayName) – \(plan.to.displayName) abgeschlossen")
        }
        for l in env.lines where l.isOver {
            let deficit = l.rest.magnitude
            switch deficitChoice[l.categoryID] ?? .carry {
            case .carry:
                done.append("\(model.categoryName(l.categoryID)): Defizit \(deficit.formatted()) in den \(month.next.displayName) übernommen")
            case .gift(let id):
                let available = model.giftsAvailableForBudget(upTo: month).first { $0.transaction.id == id }?.remaining ?? .zero(model.base)
                let amount = min(deficit, available)
                guard amount.isPositive else { continue }
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: amount, source: .extraordinaryIncome(id), note: "Monatsabschluss"))
                done.append("\(model.categoryName(l.categoryID)): \(amount.formatted()) aus Geschenk geheilt")
            case .reserve:
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: deficit, source: .reserve, note: "Monatsabschluss"))
                done.append("\(model.categoryName(l.categoryID)): \(deficit.formatted()) aus der Reserve geheilt")
            case .category(let from):
                let available = model.envelope(month).line(from)?.rest ?? .zero(model.base)
                let amount = min(deficit, available)
                guard amount.isPositive else { continue }
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: amount, source: .category(from), note: "Monatsabschluss"))
                done.append("\(model.categoryName(l.categoryID)): \(amount.formatted()) von \(model.categoryName(from)) umgeschichtet")
            }
        }
        for id in surplusKeep {
            guard let l = model.envelope(month).line(id), l.rest.isPositive else { continue }
            model.allocate(BudgetAllocation(month: month.next, categoryID: id, amount: l.rest, source: .surplus(month), note: "Monatsabschluss"))
            done.append("\(model.categoryName(id)): Rest \(l.rest.formatted()) in den \(month.next.displayName) übertragen")
        }
        for id in surplusAlways {
            model.setAccumulate(id, true, from: month)
            done.append("\(model.categoryName(id)): wird ab \(month.displayName) angespart")
        }
        for s in model.budgetSuggestions(for: month) where acceptSuggestion.contains(s.categoryID) {
            model.setBudget(categoryID: s.categoryID, amount: s.suggested, from: month.next)
            done.append("\(model.categoryName(s.categoryID)): Budget ab \(month.next.displayName) \(s.suggested.formatted())")
        }
        appliedSummary = done
    }

    // MARK: 5 Abschluss

    private var finish: some View {
        let next = model.envelope(month.next)
        return VStack(alignment: .leading, spacing: 14) {
            Label("Bereit zum Abschluss", systemImage: "checkmark.seal.fill").font(.title2.bold()).foregroundStyle(Theme.positive)
            if appliedSummary.isEmpty {
                Text("Keine Änderungen – dein Budget läuft unverändert weiter.").foregroundStyle(.secondary)
            } else {
                Panel(title: "Deine Entscheidungen") {
                    ForEach(appliedSummary, id: \.self) { Label($0, systemImage: "checkmark").font(.callout) }
                }
            }
            Panel(title: "Start in den \(month.next.displayName)") {
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Verfügbar", value: next.totalAvailable.compact, detail: "Budget + Übertrag + Zuteilung")
                    KPI(title: "Übernommene Defizite", value: next.totalDeficitIn.compact, warning: next.totalDeficitIn.isNegative)
                    KPI(title: "Angespart", value: Money.sum(next.lines.map(\.carryIn).filter(\.isPositive)).compact)
                }
            }
        }
    }
}


/// Eine Differenz Auszug ↔ Buchungen – in Alltagssprache, mit den Buchungen, die sie genau erklären würden.
struct BalanceGapCard: View {
    @Environment(AppModel.self) private var model
    let account: Account
    let gap: BalanceGap
    /// Fenster schliessen, bevor die Buchungsliste geöffnet wird.
    var close: () -> Void = {}

    var body: some View {
        let g = gap
        let tooMuch = g.difference.isPositive   // Buchungen ergeben zu wenig → zu viel abgezogen
        let amount = g.difference.magnitude.formatted()
        let candidates = BalanceContinuity.candidates(for: g, transactions: model.balanceTransactions, snapshots: model.snapshots)
        let impossibleMinus = g.expected.isNegative && !g.reported.isNegative && [AccountType.checking, .savings, .cash].contains(account.type)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                Text(account.name).font(.callout.weight(.semibold))
                Text("\(g.from.swissFormatted) – \(g.to.swissFormatted)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(tooMuch ? "\(amount) zu viel abgezogen" : "\(amount) zu viel gutgeschrieben")
                    .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.warning)
            }
            // Rechnung in drei Zeilen
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 3) {
                GridRow {
                    Text("Laut Auszug am \(g.to.swissFormatted)").foregroundStyle(.secondary)
                    Text(g.reported.formatted()).monospacedDigit().gridColumnAlignment(.trailing)
                }
                GridRow {
                    Text("Nachgerechnet: Stand \(g.from.swissFormatted) + \(g.bookingCount) Buchungen").foregroundStyle(.secondary)
                    Text(g.expected.formatted()).monospacedDigit()
                }
                GridRow {
                    Text("Unterschied").fontWeight(.semibold)
                    Text(g.difference.formatted(signed: true)).monospacedDigit().fontWeight(.semibold)
                }
            }
            .font(.caption)
            .padding(10)
            .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(tooMuch
                 ? "Die eingelesenen Buchungen ziehen zusammen \(amount) mehr ab, als wirklich vom Konto ging. Typisch: eine Buchung ist doppelt, eine Zahlung war beim Auszug noch ausstehend oder wurde storniert – oder eine Gutschrift (z. B. Aufladung, Rückerstattung) fehlt."
                 : "Die eingelesenen Buchungen schreiben zusammen \(amount) mehr gut, als wirklich aufs Konto kam. Typisch: eine Gutschrift ist doppelt – oder eine Belastung fehlt.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if impossibleMinus {
                Label("Nachgerechnet wäre das Konto im Minus (\(g.expected.formatted())) – das geht bei diesem Konto nicht. Die eingelesenen Buchungen sind also sicher unvollständig oder doppelt.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            if !candidates.isEmpty {
                Text(candidates.first?.count == 1 ? "Diese Buchung hat genau den Betrag der Differenz:" : "Diese Buchungen ergeben zusammen genau die Differenz:")
                    .font(.caption.weight(.semibold))
                ForEach(Array(candidates.enumerated()), id: \.offset) { _, group in
                    ForEach(group) { t in
                        HStack(spacing: 8) {
                            Text(t.bookingDate.swissFormatted).monospacedDigit().foregroundStyle(.secondary)
                            Text(t.displayMerchant).lineLimit(1)
                            Spacer()
                            Text(t.amount.formatted(signed: t.amount.isPositive)).monospacedDigit()
                            if model.transactions.contains(where: { $0.id == t.id }) {
                                Button("Entfernen") {
                                    model.deleteTransaction(t, reason: "Abstimmung \(account.name) per \(g.to.swissFormatted): Buchung erklärt die Differenz (doppelt/ausstehend/storniert)")
                                }
                                .buttonStyle(.link)
                                .help("Nur entfernen, wenn die Buchung auf dem Auszug nicht (oder nur einmal) gebucht ist")
                            }
                        }
                        .font(.caption)
                    }
                }
            }
            HStack(spacing: 16) {
                Button("Buchungen \(g.from.adding(days: 1).swissFormatted)–\(g.to.swissFormatted) ansehen") {
                    var f = TransactionFilter()
                    f.accountID = account.id
                    f.from = g.from.adding(days: 1)
                    f.to = g.to
                    model.transactionFilterRequest = f
                    model.transactionSearch = ""
                    close()
                    model.selection = .transactions
                }
                .buttonStyle(.link)
                Button("Differenz ist erklärt") { model.acceptBalanceGap(g, account: account) }
                    .buttonStyle(.link)
                    .help("Zum Beispiel Zins, Gebühr oder Rundung, die auf keinem Auszug als eigene Buchung steht. Ändert sich der Betrag (z. B. nach einem weiteren Import), erscheint sie wieder.")
            }
            .font(.caption)
        }
        .padding(.vertical, 6)
    }
}
