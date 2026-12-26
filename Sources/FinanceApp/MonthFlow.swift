import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

/// Der Monat als Ablauf: Belege → Durchsehen → Abstimmen → Abschliessen.
/// Die Regeln stehen in `MonthProgress` (FinanceCore, getestet); hier nur, was die Startseite zusätzlich braucht.
struct MonthFlowState {
    typealias Step = MonthProgress.Step
    enum Status { case done, current, upcoming, waiting }

    let progress: MonthProgress
    /// Konten mit Pflicht-Auszug (Bank, Karte, Sparkonto …).
    let coverage: [AccountCoverage]
    /// Konten mit freiwilligem Stand (Depot, 3a – Auszug meist nur quartals- oder jahresweise).
    let optionalCoverage: [AccountCoverage]
    let gaps: [(account: Account, gap: BalanceGap)]

    var month: YearMonth { progress.month }
    var isDue: Bool { progress.phase == .due }
    var openReview: Int { progress.openReview }
    var gapCount: Int { progress.openGaps }
    var closed: Bool { progress.closed }
    var missing: [Account] { coverage.filter { !$0.complete }.map(\.account) }
    var docsDone: Bool { progress.state(.documents) == .done }
    var reviewDone: Bool { progress.state(.review) == .done }
    var reconcileDone: Bool { progress.state(.reconcile) == .done }
    var next: Step? { progress.next }
    var doneCount: Int { progress.doneCount }
    var totalCount: Int { progress.activeSteps.count }

    func status(_ step: Step) -> Status {
        switch progress.state(step) {
        case .done: return .done
        case .later: return .waiting
        case .todo: return step == next ? .current : .upcoming
        }
    }

    /// Geschätzte Zeit für die Durchsicht (rund 10 Sekunden je Buchung).
    var reviewMinutes: Int { max(1, Int((Double(openReview) * 10 / 60).rounded(.up))) }
}

extension AppModel {
    var monthFlow: MonthFlowState {
        let target = monthTarget
        let month = target.month
        let all = coverage(for: month)
        let required = all.filter { MonthProgress.requiresStatement($0.account) }
        let optional = all.filter { !MonthProgress.requiresStatement($0.account) }
        // Für einen fälligen Monat zählen nur offene Buchungen bis Monatsende – spätere blockieren den Abschluss nicht
        let open = target.phase == .due ? reviewQueue.filter { $0.bookingDate.yearMonth <= month }.count : reviewQueue.count
        let gaps = balanceGaps(around: month)
        let progress = MonthProgress(month: month, phase: target.phase, requiredAccounts: required.count,
                                     missingAccounts: required.filter { !$0.complete }.count, openReview: open,
                                     openGaps: gaps.count, closed: closedMonthSet.contains(month))
        return MonthFlowState(progress: progress, coverage: required, optionalCoverage: optional, gaps: gaps)
    }

    /// Führt den nächsten Schritt des Monats aus.
    func performFlowStep(_ step: MonthFlowState.Step) {
        let flow = monthFlow
        switch step {
        case .documents: FileDialogs.pickAndImport(self)
        case .review: openWalkthroughForReview()
        case .reconcile: openCheckIn(flow.month, step: 0)
        case .close: openCheckIn(flow.month, step: flow.reviewDone ? 2 : 1)
        }
    }

    var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let base = hour < 11 ? "Guten Morgen" : (hour < 18 ? "Guten Tag" : "Guten Abend")
        let first = settings.ownerName.split(separator: " ").first.map(String.init)
        return first.map { "\(base), \($0)" } ?? base
    }
}

extension FileDialogs {
    /// Dateiauswahl für Belege; danach liest die App ein und öffnet die Durchsicht.
    @MainActor static func pickAndImport(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = importTypes
        panel.message = "Kontoauszüge, Kreditkartenrechnungen, Depot- oder 3a-Auszüge wählen – auch mehrere auf einmal"
        if panel.runModal() == .OK { model.enqueueImport(panel.urls) }
    }
}

/// Monats-Fahrplan auf der Startseite.
struct MonthFlowCard: View {
    @Environment(AppModel.self) private var model
    @State private var dropTargeted = false

    var body: some View {
        let flow = model.monthFlow
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.greeting).font(.system(size: 24, weight: .bold))
                    Text(headline(flow)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                ProgressRing(done: flow.doneCount, total: max(1, flow.totalCount))
                    .frame(width: 54, height: 54)
                if let next = flow.next {
                    Button { model.performFlowStep(next) } label: {
                        Label(primaryTitle(next, flow), systemImage: icon(next))
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Label("Alles erledigt", systemImage: "checkmark.seal.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(Theme.positive)
                }
            }
            FlexRow(minItemWidth: 200) {
                ForEach(MonthFlowState.Step.allCases, id: \.self) { step in
                    stepTile(step, flow: flow)
                }
            }
            // Auszüge erst zeigen, wenn der Monat vorbei ist – vorher kann es sie gar nicht geben
            if flow.isDue && !(flow.coverage.isEmpty && flow.optionalCoverage.isEmpty) {
                accountStrip(flow)
            }
        }
        .padding(20)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropTargeted ? Theme.brand : Theme.cardBorder, style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: dropTargeted ? [6, 4] : [])))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            DropImport.handle(providers, model: model)
        }
    }

    private func headline(_ flow: MonthFlowState) -> String {
        guard let next = flow.next else {
            return flow.isDue ? "\(flow.month.displayName) ist abgeschlossen. Deine Zahlen sind vollständig und geprüft."
                              : "Alles aktuell – nichts zu tun. Der Abschluss für \(flow.month.displayName) steht ab dem 28. an, die Auszüge kommen Anfang \(YearMonth.germanMonthNames[flow.month.next.month - 1])."
        }
        switch next {
        case .documents:
            let names = flow.missing.prefix(3).map(\.name).joined(separator: ", ")
            return "Für \(flow.month.displayName) fehlen noch Auszüge: \(names)\(flow.missing.count > 3 ? " …" : ""). Einfach hierher ziehen."
        case .review:
            return "\(flow.openReview) Buchung\(flow.openReview == 1 ? "" : "en") warten auf dich – etwa \(flow.reviewMinutes) Minute\(flow.reviewMinutes == 1 ? "" : "n"). Erst danach zählen sie im Budget."
        case .reconcile:
            let first = flow.gaps.first
            let where_ = first.map { "„\($0.account.name)“ (Auszug per \($0.gap.to.swissFormatted), Differenz \($0.gap.difference.formatted(signed: true)))" } ?? "Ein Auszug"
            return "\(where_)\(flow.gapCount > 1 ? " und \(flow.gapCount - 1) weitere" : "") passt nicht zu den Buchungen – vermutlich fehlt etwas oder ist doppelt. Kurz prüfen oder als erklärt markieren."
        case .close:
            let ending = SpecialBudgetPlan.ending(in: flow.month, model.settings.specialPlans).filter { !$0.specials.isEmpty }
            return "Alles eingelesen und geprüft. Schliesse \(flow.month.displayName) ab: Bilanz ansehen und entscheiden, was mit Resten und überzogenen Töpfen passiert."
                + (ending.isEmpty ? "" : " Deine Sonderbudgets (\(ending.map(\.title).joined(separator: ", "))) enden – du entscheidest, wohin der Rest geht.")
        }
    }

    private func primaryTitle(_ step: MonthFlowState.Step, _ flow: MonthFlowState) -> String {
        switch step {
        case .documents: return "Auszüge einfügen"
        case .review: return "\(flow.openReview) durchsehen"
        case .reconcile: return "Differenz prüfen"
        case .close: return "\(YearMonth.germanMonthNames[flow.month.month - 1]) abschliessen"
        }
    }

    private func icon(_ step: MonthFlowState.Step) -> String {
        switch step {
        case .documents: return "tray.and.arrow.down.fill"
        case .review: return "checkmark.circle"
        case .reconcile: return "equal.circle"
        case .close: return "calendar.badge.checkmark"
        }
    }

    private func title(_ step: MonthFlowState.Step) -> String {
        switch step {
        case .documents: return "Belege"
        case .review: return "Durchsehen"
        case .reconcile: return "Abstimmen"
        case .close: return "Abschliessen"
        }
    }

    private func detail(_ step: MonthFlowState.Step, _ flow: MonthFlowState) -> String {
        switch step {
        case .documents:
            if flow.coverage.isEmpty { return "Lege zuerst deine Konten an" }
            if flow.docsDone { return "Alle \(flow.coverage.count) Konten bis Monatsende" }
            if !flow.isDue { return "Monat läuft – Auszüge kommen Anfang \(YearMonth.germanMonthNames[flow.month.next.month - 1])" }
            return "\(flow.coverage.count - flow.missing.count) von \(flow.coverage.count) Konten vollständig"
        case .review:
            return flow.reviewDone ? "Alle Buchungen bestätigt" : "\(flow.openReview) offen · ca. \(flow.reviewMinutes) Min."
        case .reconcile:
            if flow.reconcileDone { return "Auszüge und Buchungen stimmen" }
            let names = Set(flow.gaps.map(\.account.name)).sorted().joined(separator: ", ")
            return "\(flow.gapCount) Differenz\(flow.gapCount == 1 ? "" : "en") · \(names)"
        case .close:
            if flow.closed { return "\(flow.month.displayName) abgeschlossen" }
            return flow.isDue ? "Bilanz und Budget-Entscheide" : "ab \(flow.month.lastDay.day > 28 ? "28." : "Monatsende") \(YearMonth.germanMonthNames[flow.month.month - 1])"
        }
    }

    /// Stand je Konto für den Monat – kompakte Zeile unter den Schritten. Ein Klick öffnet die Möglichkeiten je Konto.
    private func accountStrip(_ flow: MonthFlowState) -> some View {
        WrapLayout(spacing: 6, lineSpacing: 6) {
            Text("Auszüge \(YearMonth.germanMonthNames[flow.month.month - 1]):").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.vertical, 4)
            Group {
                ForEach(flow.coverage.sorted { !$0.complete && $1.complete }, id: \.account.id) { c in
                    coverageChip(c, flow: flow)
                }
                ForEach(flow.optionalCoverage, id: \.account.id) { c in
                    coverageChip(c, flow: flow, optional: true)
                }
            }
        }
    }

    private func coverageChip(_ c: AccountCoverage, flow: MonthFlowState, optional: Bool = false) -> some View {
        let (icon, tint): (String, Color) = {
            switch c.state {
            case .complete: return ("checkmark.circle.fill", Theme.positive)
            case .confirmed: return ("checkmark.circle", Theme.positive)
            case .cycleClosed: return ("checkmark.circle.badge.clock", Theme.positive)
            case .notDue: return ("minus.circle", Color.secondary)
            case .missing: return (optional ? "minus.circle" : "circle.dashed", optional ? Color.secondary : Theme.warning)
            }
        }()
        let monthName = flow.month.displayName
        return Menu {
            Text(optional && !c.complete ? "Freiwillig – Depot/Vorsorge liefern meist nur Quartals- oder Jahresauszüge" : c.note)
            Divider()
            if !c.complete {
                Button("Auszug einfügen …") { FileDialogs.pickAndImport(model) }
                Button("Keine Bewegungen in \(monthName) – vollständig") { model.confirmCoverage(c.account, month: flow.month) }
            }
            if case .confirmed = c.state {
                Button("Bestätigung zurücknehmen") { model.confirmCoverage(c.account, month: flow.month, false) }
            }
            Menu("Auszug kommt …") {
                ForEach([(1, "monatlich"), (3, "quartalsweise"), (6, "halbjährlich"), (12, "jährlich")], id: \.0) { n, label in
                    Button {
                        model.setStatementInterval(c.account, months: n)
                    } label: {
                        if (c.account.statementIntervalMonths ?? 1) == n { Label(label, systemImage: "checkmark") } else { Text(label) }
                    }
                }
            }
            Button("Zu den Konten") { model.selection = .accounts }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(c.account.name).lineLimit(1)
            }
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(optional && !c.complete ? Color.secondary : Color.primary)
            .background(c.complete || optional ? Theme.subtle : Theme.warning.opacity(0.12), in: Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(c.note)
    }

    private func stepTile(_ step: MonthFlowState.Step, flow: MonthFlowState) -> some View {
        let status = flow.status(step)
        let isCurrent = status == .current
        return Button { model.performFlowStep(step) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().fill(status == .done ? Theme.positive : (isCurrent ? Theme.brand : Theme.subtle)).frame(width: 24, height: 24)
                        if status == .done {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        } else {
                            Text("\(step.rawValue + 1)").font(.caption.weight(.bold)).foregroundStyle(isCurrent ? Color.white : Color.secondary)
                        }
                    }
                    Text(title(step)).font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    if isCurrent { Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Theme.brand) }
                }
                Text(detail(step, flow)).font(.caption).foregroundStyle(status == .waiting ? Color.secondary.opacity(0.7) : Color.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(isCurrent ? Theme.subtle : Theme.page.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isCurrent ? Theme.brand.opacity(0.55) : Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(status == .waiting && step == .close)
        .contextMenu {
            if step == .close && flow.closed {
                Button("Abschluss \(flow.month.displayName) zurücknehmen") { model.reopenMonth(flow.month) }
            }
            if step == .reconcile && !flow.reconcileDone {
                Button("Differenzen ansehen …") { model.openCheckIn(flow.month, step: 0) }
            }
        }
    }
}

/// Fortschrittsring „2 von 4“.
struct ProgressRing: View {
    let done: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Theme.subtle, lineWidth: 6)
            Circle().trim(from: 0, to: CGFloat(done) / CGFloat(max(total, 1)))
                .stroke(done == total ? Theme.positive : Theme.brand, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(done)/\(total)").font(.caption.weight(.bold)).monospacedDigit()
        }
        .help("\(done) von \(total) Schritten erledigt")
    }
}

/// Dateien per Drag & Drop einlesen (überall im Fenster).
enum DropImport {
    @MainActor static func handle(_ providers: [NSItemProvider], model: AppModel) -> Bool {
        var accepted = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.enqueueImport([url]) } }
            }
        }
        return accepted
    }
}

/// Ganzes Fenster als Ablage für Belege + Fortschrittsanzeige beim Einlesen.
struct WindowDropModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL], isTargeted: $targeted) { DropImport.handle($0, model: model) }
            .overlay {
                if targeted {
                    ZStack {
                        Theme.page.opacity(0.88)
                        VStack(spacing: 12) {
                            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 44)).foregroundStyle(Theme.brand)
                            Text("Loslassen zum Einlesen").font(.title2.bold())
                            Text("Die App erkennt Bank und Konto, liest alle Buchungen und führt dich danach durch die Durchsicht.")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.brand, style: StrokeStyle(lineWidth: 3, dash: [10, 6])).padding(14))
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                if !model.importInProgress.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.importInProgress.count == 1 ? "Lese 1 Dokument …" : "Lese \(model.importInProgress.count) Dokumente …")
                                .font(.callout.weight(.semibold))
                            Text(model.importInProgress.first ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: 320, alignment: .leading)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.cardBorder))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: targeted)
            .animation(.easeOut(duration: 0.25), value: model.importInProgress.isEmpty)
    }
}

extension View {
    func acceptsDocumentDrops() -> some View { modifier(WindowDropModifier()) }
}


/// Einfacher Umbruch-Layout: Elemente nebeneinander, bei Platzmangel auf die nächste Zeile (linksbündig).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += lineHeight + lineSpacing; lineHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
