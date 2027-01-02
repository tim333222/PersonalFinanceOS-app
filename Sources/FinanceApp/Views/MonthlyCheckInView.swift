import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Entscheidung für einen überzogenen Budget-Topf im Monatsabschluss.
enum DeficitDecision: Hashable {
    /// Defizit in den nächsten Monat mitnehmen (wird dort vom Budget abgezogen).
    case carry
    /// Mit den Resten anderer Töpfe verrechnen (automatisch, grösstes Defizit zuerst).
    case offset
    case gift(UUID)
    /// „Schwamm drüber“: aus dem Ersparten decken – der Topf startet im nächsten Monat bei null.
    case reserve
    case category(String)
}

/// Was mit einem Rest passiert.
enum RestDecision: Hashable { case lapse, carryOnce, always }

/// Monatsabschluss: Belege hochladen → prüfen → Monatsbilanz → Budget-Entscheidungen → abschliessen.
struct MonthlyCheckInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: YearMonth
    @State private var step = 0
    @State private var deficitChoice: [String: DeficitDecision] = [:]
    @State private var restChoice: [String: RestDecision] = [:]
    @State private var showDeficitEntries: Set<String> = []
    @State private var acceptSuggestion: Set<String> = []
    @State private var specialChoice: [UUID: SpecialLeftoverPolicy] = [:]
    @State private var appliedSummary: [String] = []
    @State private var dropTargeted = false

    /// Dezember: zusätzlich der Jahresabschluss (Rückblick, Töpfe ins neue Jahr, Startguthaben, Überschuss planen).
    var steps: [String] {
        month.month == 12 ? ["Belege", "Prüfen", "Bilanz", "Entscheiden", "Jahr \(String(month.year))", "Abschluss"]
                          : ["Belege", "Prüfen", "Bilanz", "Entscheiden", "Abschluss"]
    }
    private var hasYearStep: Bool { month.month == 12 }
    private var lastStep: Int { steps.count - 1 }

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
                    case 2: MonthTraceView(month: month) { dismiss() }
                    case 3: decisions
                    case 4 where hasYearStep: YearClosingView(year: month.year)
                    default: finish
                    }
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 1000, height: 820)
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
                Text(hasYearStep ? "Belege, Bilanz und Entscheide – danach der Jahresabschluss \(String(month.year))"
                                 : "Belege ergänzen, prüfen und dein Budget für den nächsten Monat aufstellen").foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, title in
                    Button { if i < step { withAnimation { step = i } } } label: {
                        Text(title)
                            .font(.caption.weight(i == step ? .bold : .regular))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(i == step ? Theme.brand : (i < step ? Theme.subtle : Color.clear), in: Capsule())
                            .foregroundStyle(i == step ? Color.white : (i < step ? Theme.brand : Color.secondary))
                    }
                    .buttonStyle(.plain).disabled(i > step)
                    .help(i < step ? "Zurück zu „\(title)“" : "")
                }
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 16)
    }

    private var footer: some View {
        HStack {
            Button("Später") { dismiss() }
            Spacer()
            if step > 0 && step < lastStep { Button("Zurück") { withAnimation { step -= 1 } } }
            Button(nextTitle) { next() }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(step == 0 && !model.importInProgress.isEmpty)
        }
        .padding(.horizontal, 26).padding(.vertical, 14)
    }

    private var nextTitle: String {
        if step == 3 { return "Entscheidungen übernehmen" }
        if step == lastStep { return hasYearStep ? "Monat und Jahr \(String(month.year)) abschliessen" : "Monat abschliessen" }
        return "Weiter"
    }

    private func next() {
        if step == 3 { applyDecisions(); withAnimation { step += 1 }; return }
        if step == lastStep {
            model.completeCheckIn(month)
            if hasYearStep { model.closeYear(month.year) }
            dismiss()
            return
        }
        withAnimation { step += 1 }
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

    // MARK: 4 Entscheiden

    private var decisions: some View {
        let env = model.envelope(month)
        let over = env.lines.filter(\.isOver)
        let surplus = env.lines.filter { $0.rest.isPositive && !$0.accumulates }
        let gifts = model.giftsAvailableForBudget(upTo: month)
        let donors = env.lines.filter { $0.rest.isPositive }
        let suggestions = model.budgetSuggestions(for: month)
        let endingSpecials = BudgetSpecial.ending(in: month, model.settings.budgetSpecials)
        let deficitTotal = Money.sum(over.map(\.rest.magnitude), currency: model.base)
        let restTotal = Money.sum(donors.map(\.rest), currency: model.base)
        let offsetting = over.filter { (deficitChoice[$0.categoryID] ?? .carry) == .offset }
        // Verrechnet wird nur mit Resten, die sonst verfallen – angesparte Rückstellungen (z. B. Jahresprämien) bleiben unangetastet
        let preview = ClosingPlanner.offset(deficits: Self.pots(offsetting), rests: Self.pots(surplus))
        let covered = Money.sum(preview.map(\.amount), currency: model.base)
        let uncovered = ClosingPlanner.uncovered(deficits: Self.pots(offsetting), after: preview)
        let offsetText = "Mit Resten verrechnet: \(covered.formatted()) gedeckt"
            + (uncovered.isPositive ? " · \(uncovered.formatted()) reicht nicht und wird mitgenommen" : " – alles gedeckt")
        return VStack(alignment: .leading, spacing: 16) {
            // Übersicht
            FlexRow(minItemWidth: 200) {
                KPI(title: "Überzogen", value: deficitTotal.formatted(fractionDigits: 0), detail: "\(over.count) Töpfe", warning: deficitTotal.isPositive, icon: "exclamationmark.triangle")
                KPI(title: "Übrig", value: restTotal.formatted(fractionDigits: 0), detail: "\(donors.count) Töpfe (inkl. angesparte)", icon: "tray.full")
                KPI(title: "Unter dem Strich", value: (restTotal - deficitTotal).formatted(signed: true, fractionDigits: 0),
                    detail: (restTotal - deficitTotal).isNegative ? "mehr ausgegeben als budgetiert" : "weniger ausgegeben als budgetiert",
                    warning: (restTotal - deficitTotal).isNegative, icon: "equal.circle")
            }
            if !endingSpecials.isEmpty { specialsPanel(endingSpecials) }
            Panel(title: "Überzogene Töpfe (\(over.count))", subtitle: "Pro Topf wählen – oder oben für alle. Was nicht gedeckt wird, zieht als Defizit in den \(month.next.displayName) mit.") {
                if over.isEmpty {
                    Label("Kein Topf überzogen – stark!", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.positive)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("Für alle:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Button("Mit Resten verrechnen") { for l in over { deficitChoice[l.categoryID] = .offset } }
                                .disabled(surplus.isEmpty)
                                .help(surplus.isEmpty ? "Keine freien Reste – angesparte Töpfe (Rückstellungen, Sparziele) werden nicht angetastet. Einzeln „Von …“ wählen, um bewusst aus einem angesparten Topf zu nehmen."
                                                      : "Deckt die Defizite mit Resten, die sonst verfallen (grösstes Defizit zuerst)")
                            Button("Schwamm drüber") { for l in over { deficitChoice[l.categoryID] = .reserve } }
                                .help("Das Geld ist ausgegeben – die Töpfe starten im \(month.next.displayName) bei null. Das Defizit geht zulasten deines Ersparten.")
                            Button("Alles mitnehmen") { for l in over { deficitChoice[l.categoryID] = .carry } }
                        }
                        .controlSize(.small)
                        if !offsetting.isEmpty {
                            Label(offsetText, systemImage: "arrow.triangle.merge").font(.caption).foregroundStyle(Theme.brand)
                        }
                        ForEach(over) { l in deficitRow(l, gifts: gifts, donors: donors, preview: preview) }
                    }
                }
            }
            Panel(title: "Reste (\(surplus.count))", subtitle: "Angesparte Töpfe (Fixkosten, Rückstellungen) behalten ihren Rest automatisch. Für die übrigen wählst du:") {
                if surplus.isEmpty {
                    Text("Keine Reste ausserhalb der Spar-Töpfe.").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("Für alle:").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Button("Verfallen lassen") { for l in surplus { restChoice[l.categoryID] = .lapse } }
                            Button("In den \(month.next.displayName)") { for l in surplus { restChoice[l.categoryID] = .carryOnce } }
                        }
                        .controlSize(.small)
                        ForEach(surplus) { l in
                            let used = Money.sum(preview.filter { $0.from == l.categoryID }.map(\.amount), currency: model.base)
                            HStack(spacing: 10) {
                                CategoryAvatar(category: model.category(l.categoryID), size: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(model.categoryName(l.categoryID)).font(.callout.weight(.medium))
                                    Text("Rest \(l.rest.formatted())" + (used.isPositive ? " · davon \(used.formatted()) zum Verrechnen" : "")).font(.caption).foregroundStyle(Theme.positive)
                                }
                                Spacer()
                                Picker("", selection: Binding(get: { restChoice[l.categoryID] ?? .lapse }, set: { restChoice[l.categoryID] = $0 })) {
                                    Text("verfällt (bleibt gespart)").tag(RestDecision.lapse)
                                    Text("in den \(month.next.displayName)").tag(RestDecision.carryOnce)
                                    Text("immer ansparen").tag(RestDecision.always)
                                }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 420)
                            }
                        }
                        Text("„Verfällt“ heisst: Das Geld bleibt auf deinem Konto und zählt als gespart – der Topf startet im \(month.next.displayName) wieder mit seinem Budget.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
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

    static func pots(_ lines: [EnvelopeLine]) -> [ClosingPlanner.Pot] {
        lines.map { ClosingPlanner.Pot(id: $0.categoryID, rest: $0.rest) }
    }

    /// Ein überzogener Topf: Zahlen, Wahl, und auf Wunsch die Buchungen, die das Defizit erklären.
    private func deficitRow(_ l: EnvelopeLine, gifts: [(transaction: Transaction, remaining: Money)], donors: [EnvelopeLine],
                            preview: [ClosingPlanner.Transfer]) -> some View {
        let choice = deficitChoice[l.categoryID] ?? .carry
        let fromRests = Money.sum(preview.filter { $0.to == l.categoryID }.map(\.amount), currency: model.base)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                CategoryAvatar(category: model.category(l.categoryID), size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.categoryName(l.categoryID)).font(.callout.weight(.semibold))
                    Text("verfügbar \(l.available.formatted(fractionDigits: 0)) · ausgegeben \(l.spent.formatted(fractionDigits: 0))"
                         + (l.carryIn.isNegative ? " · Defizit aus Vormonat \(l.carryIn.magnitude.formatted(fractionDigits: 0))" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("− \(l.rest.magnitude.formatted())").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.negative)
                Picker("", selection: Binding(get: { choice }, set: { deficitChoice[l.categoryID] = $0 })) {
                    Text("In den \(month.next.displayName) mitnehmen").tag(DeficitDecision.carry)
                    Text("Mit freien Resten verrechnen").tag(DeficitDecision.offset)
                    Text("Schwamm drüber (Topf auf null)").tag(DeficitDecision.reserve)
                    if !gifts.isEmpty {
                        Divider()
                        ForEach(gifts, id: \.transaction.id) { g in
                            Text("Mit „\(g.transaction.displayText)“ (noch \(g.remaining.formatted(fractionDigits: 0)))").tag(DeficitDecision.gift(g.transaction.id))
                        }
                    }
                    if donors.contains(where: { $0.categoryID != l.categoryID }) {
                        Divider()
                        ForEach(donors.filter { $0.categoryID != l.categoryID }) { d in
                            Text("Von \(model.categoryName(d.categoryID)) (Rest \(d.rest.formatted(fractionDigits: 0)))").tag(DeficitDecision.category(d.categoryID))
                        }
                    }
                }
                .labelsHidden().frame(width: 280)
            }
            HStack(spacing: 12) {
                Text(effectText(choice, deficit: l.rest.magnitude, fromRests: fromRests)).font(.caption).foregroundStyle(Theme.brand)
                Spacer()
                Button(showDeficitEntries.contains(l.categoryID) ? "Buchungen ausblenden" : "Warum? Buchungen zeigen") {
                    if showDeficitEntries.contains(l.categoryID) { showDeficitEntries.remove(l.categoryID) } else { showDeficitEntries.insert(l.categoryID) }
                }
                .buttonStyle(.link).font(.caption)
            }
            .padding(.leading, 36)
            if showDeficitEntries.contains(l.categoryID) {
                CategoryEntriesInline(categoryID: l.categoryID, month: month) {
                    var f = TransactionFilter()
                    f.from = month.firstDay
                    f.to = month.lastDay
                    f.categoryID = l.categoryID
                    model.transactionFilterRequest = f
                    model.transactionSearch = ""
                    dismiss()
                    model.selection = .transactions
                }
                .padding(.leading, 36)
            }
        }
        .padding(10)
        .background(Theme.subtle.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func effectText(_ choice: DeficitDecision, deficit: Money, fromRests: Money) -> String {
        switch choice {
        case .carry: return "→ Der \(month.next.displayName) startet in diesem Topf mit − \(deficit.formatted(fractionDigits: 0))."
        case .offset:
            let rest = deficit - fromRests
            if !fromRests.isPositive { return "→ Keine freien Reste vorhanden – das Defizit wird mitgenommen. Für einen angesparten Topf „Von …“ wählen." }
            return rest.isPositive ? "→ \(fromRests.formatted()) aus Resten gedeckt, \(rest.formatted()) wird mitgenommen." : "→ Vollständig aus Resten anderer Töpfe gedeckt."
        case .reserve: return "→ Schwamm drüber: aus dem Ersparten gedeckt, der Topf startet im \(month.next.displayName) bei null."
        case .gift: return "→ Aus der ausserordentlichen Einnahme gedeckt (so weit sie reicht)."
        case .category(let id): return "→ Aus dem Rest von \(model.categoryName(id)) gedeckt (so weit er reicht)."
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
        // 1. Mit Resten verrechnen (alle gewählten Töpfe gemeinsam, grösstes Defizit zuerst)
        let offsetting = env.lines.filter { $0.isOver && (deficitChoice[$0.categoryID] ?? .carry) == .offset }
        let transfers = ClosingPlanner.offset(deficits: Self.pots(offsetting),
                                              rests: Self.pots(env.lines.filter { $0.rest.isPositive && !$0.accumulates }))
        for t in transfers {
            model.allocate(BudgetAllocation(month: month, categoryID: t.to, amount: t.amount, source: .category(t.from), note: "Monatsabschluss: mit Resten verrechnet"))
        }
        for l in offsetting {
            let got = Money.sum(transfers.filter { $0.to == l.categoryID }.map(\.amount), currency: model.base)
            let open = l.rest.magnitude - got
            done.append("\(model.categoryName(l.categoryID)): \(got.formatted()) aus Resten verrechnet" + (open.isPositive ? ", \(open.formatted()) in den \(month.next.displayName) übernommen" : ""))
        }
        // 2. Übrige Entscheide je Topf
        for l in env.lines where l.isOver {
            let deficit = l.rest.magnitude
            switch deficitChoice[l.categoryID] ?? .carry {
            case .offset:
                continue
            case .carry:
                done.append("\(model.categoryName(l.categoryID)): Defizit \(deficit.formatted()) in den \(month.next.displayName) übernommen")
            case .gift(let id):
                let available = model.giftsAvailableForBudget(upTo: month).first { $0.transaction.id == id }?.remaining ?? .zero(model.base)
                let amount = min(deficit, available)
                guard amount.isPositive else { continue }
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: amount, source: .extraordinaryIncome(id), note: "Monatsabschluss"))
                done.append("\(model.categoryName(l.categoryID)): \(amount.formatted()) aus Geschenk geheilt")
            case .reserve:
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: deficit, source: .reserve, note: "Monatsabschluss: Schwamm drüber"))
                done.append("\(model.categoryName(l.categoryID)): Schwamm drüber – \(deficit.formatted()) aus dem Ersparten, Start im \(month.next.displayName) bei null")
            case .category(let from):
                let available = model.envelope(month).line(from)?.rest ?? .zero(model.base)
                let amount = min(deficit, available)
                guard amount.isPositive else { continue }
                model.allocate(BudgetAllocation(month: month, categoryID: l.categoryID, amount: amount, source: .category(from), note: "Monatsabschluss"))
                done.append("\(model.categoryName(l.categoryID)): \(amount.formatted()) von \(model.categoryName(from)) umgeschichtet")
            }
        }
        // 3. Reste (nach dem Verrechnen neu berechnet)
        for (id, choice) in restChoice {
            switch choice {
            case .lapse: continue
            case .carryOnce:
                guard let l = model.envelope(month).line(id), l.rest.isPositive, !l.accumulates else { continue }
                model.allocate(BudgetAllocation(month: month.next, categoryID: id, amount: l.rest, source: .surplus(month), note: "Monatsabschluss"))
                done.append("\(model.categoryName(id)): Rest \(l.rest.formatted()) in den \(month.next.displayName) übertragen")
            case .always:
                model.setAccumulate(id, true, from: month)
                done.append("\(model.categoryName(id)): wird ab \(month.displayName) angespart")
            }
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
