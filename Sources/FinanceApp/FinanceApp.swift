import SwiftUI
import AppKit
import FinanceCore

@main
struct PersonalFinanceOSApp: App {
    @State private var model: AppModel

    init() {
        // CI: Screenshots aller Bereiche rendern und beenden (siehe SnapshotRenderer).
        if SnapshotRenderer.runIfRequested() { exit(0) }
        // CI: Qwen (MLX) im fertigen App-Paket prüfen.
        if QwenSelfTest.runIfRequested() { exit(0) }
        // CI: Selbsttest mit Wegwerf-Daten, sonst die echte lokale Datenbank.
        _model = State(initialValue: UISelfTest.reportPath != nil ? UISelfTest.makeModel() : AppModel())
        // Bei Start über `swift run` als normale App im Dock erscheinen.
        NSApplication.shared.setActivationPolicy(.regular)
        // Im App-Paket kommt das Icon aus AppIcon.icns. Beim Entwickeln mit `swift run` aus dem Projektordner laden.
        if Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil {
            let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Support/Icon/AppIcon-1024.png")
            if let image = NSImage(contentsOf: dev) { NSApplication.shared.applicationIconImage = image }
        }
    }

    var body: some Scene {
        WindowGroup("Personal Finance OS") {
            RootView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
                .task { if UISelfTest.reportPath != nil { await UISelfTest.run(model: model) } }
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Geschenk / Einnahme erfassen …") { model.openQuickEntry(.gift) }.keyboardShortcut("n")
                Button("Belege einlesen …") { FileDialogs.pickAndImport(model) }.keyboardShortcut("i")
                Button("Buchungen durchsehen") { model.openWalkthroughForReview() }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.reviewQueue.isEmpty)
                Button("Monatsabschluss …") { if let due = model.checkInDueMonth { model.openCheckIn(due) } }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(model.checkInDueMonth == nil)
                Divider()
                Button("Suchen oder Coach fragen …") { withAnimation(.easeOut(duration: 0.15)) { model.showPalette.toggle() } }.keyboardShortcut("k")
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.loadError {
                ContentUnavailableView("Datenbank nicht verfügbar", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text(error))
            } else if model.needsSetup {
                SetupWizardView()
            } else {
                NavigationSplitView {
                    SidebarView(selection: $model.selection)
                } detail: {
                    let section = model.selection ?? .dashboard
                    detail(for: section)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(Theme.page)
                        .id(section)
                        .measuresLayoutWidth()
                        .navigationTitle(section.title)
                        .navigationSubtitle(section.subtitle)
                        .toolbar { MainToolbar() }
                        .searchable(text: $model.transactionSearch, placement: .toolbar, prompt: "Buchungen suchen")
                        .onSubmit(of: .search) { withAnimation { model.selection = .transactions } }
                        .acceptsDocumentDrops()
                        // Klick neben das offene Coach-Fenster schliesst es
                        .overlay {
                            if model.dockIsOpen && !AppModel.sectionsWithoutDock.contains(section) {
                                Color.black.opacity(0.05).contentShape(Rectangle())
                                    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { model.dismissDock() } }
                                    .transition(.opacity)
                            }
                        }
                        .onChange(of: model.selection) { _, _ in model.dismissDock() }
                        .safeAreaInset(edge: .bottom) {
                            if !AppModel.sectionsWithoutDock.contains(section) { CoachDock() }
                        }
                        .measuresLayoutHeight()
                }
                .tint(Theme.brand)
                .overlay {
                    if model.showPalette {
                        CommandPalette().transition(.opacity)
                    }
                }
            }
        }
        .environment(\.locale, Locale(identifier: "de_CH"))
        // Sperre mit Touch ID: deckt den ganzen Inhalt ab
        .overlay {
            if AppLock.shared.isLocked { LockScreen(lock: AppLock.shared).transition(.opacity) }
        }
        .onAppear {
            let automated = UISelfTest.reportPath != nil || SnapshotRenderer.isActive
            AppLock.shared.start(enabled: model.settings.appLockEnabled && !automated && model.loadError == nil && !model.needsSetup)
        }
        .onChange(of: model.settings.appLockEnabled) { _, on in AppLock.shared.setEnabled(on) }
        .sheet(isPresented: $model.showQuickEntry) { QuickEntrySheet(initialKind: model.quickEntryKind) }
        .sheet(item: $model.timingRequest) { TimingSheet(transaction: $0) }
        .sheet(item: $model.splitRequest) { SplitSheet(transaction: $0) }
        .sheet(item: Binding(get: { model.showCheckIn ? nil : model.walkthrough }, set: { model.walkthrough = $0 })) {
            ImportWalkthroughView(session: $0, startAt: $0.startAt)
        }
        .sheet(isPresented: $model.showCheckIn) {
            if let m = model.checkInMonth { MonthlyCheckInView(month: m, initialStep: model.checkInStartStep) }
        }
        .task {
            // Lokale KI: offene Buchungen vorordnen, unklare Wertschriften einordnen (nur wenn verfügbar)
            if UISelfTest.reportPath == nil {
                model.precomputeAISuggestions()
                model.classifyUnknownSecuritiesWithAI()
            }
        }
        .task {
            // Kurse beim Start und danach regelmässig aktualisieren (nur wenn eingeschaltet)
            while !Task.isCancelled {
                if model.marketRefreshDue { await model.refreshMarketData() }
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
        .alert("Fehler", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .alert("Erledigt", isPresented: Binding(get: { model.infoMessage != nil }, set: { if !$0 { model.infoMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.infoMessage ?? "") }
    }

    @ViewBuilder
    private func detail(for section: AppSection) -> some View {
        switch section {
        case .dashboard: DashboardView()
        case .assistant: AssistantView()
        case .incomeExpenses: IncomeExpenseView()
        case .transactions: TransactionsView()
        case .importDocs: ImportView()
        case .review: ReviewCenterView()
        case .budget: BudgetView()
        case .accounts: AccountsView()
        case .investments: InvestmentsView()
        case .pillar3a: Pillar3aView()
        case .company: CompanyView()
        case .loans: LoansView()
        case .netWorth: NetWorthView()
        case .forecast: ForecastView()
        case .reports: ReportsView()
        case .taxes: TaxView()
        case .planner: YearPlanningView()
        case .settings: SettingsView()
        }
    }
}

/// Werkzeugleiste (native macOS-Toolbar): Prüfen, Kurse, Importieren, Erfassen.
struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.reviewQueue.isEmpty {
                Button { model.openWalkthroughForReview() } label: {
                    Label("\(model.reviewQueue.count) durchsehen", systemImage: "checkmark.seal")
                        .labelStyle(.titleAndIcon)
                }
                .tint(Theme.warning)
                .help("Offene Buchungen eine nach der anderen bestätigen – sie zählen erst danach (⇧⌘R)")
            }
            if model.settings.marketDataEnabled && !model.securities.isEmpty || !model.foreignCurrencies.isEmpty {
                Button { Task { await model.refreshMarketData(manual: true) } } label: {
                    if model.isRefreshingMarket {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Kurse", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .help("Kurse und Wechselkurse aktualisieren · zuletzt: \(model.lastMarketRefreshText)")
                .disabled(!model.settings.marketDataEnabled || model.isRefreshingMarket)
            }
            if let due = model.checkInDueMonth {
                Button { model.openCheckIn(due) } label: {
                    Label("Abschluss \(YearMonth.germanMonthNames[due.month - 1])", systemImage: "calendar.badge.checkmark").labelStyle(.titleAndIcon)
                }
                .tint(Theme.brand)
                .help("Belege hochladen, prüfen und Budget-Entscheidungen für \(due.displayName) treffen")
            }
            Button { FileDialogs.pickAndImport(model) } label: { Label("Belege einlesen", systemImage: "tray.and.arrow.down") }
                .help("Auszüge wählen – oder einfach irgendwo ins Fenster ziehen (⌘I)")
            Menu {
                ForEach(QuickEntryKind.allCases) { kind in
                    Button { model.openQuickEntry(kind) } label: { Label(kind.title, systemImage: kind.icon) }
                }
            } label: {
                Label("Erfassen", systemImage: "plus")
            } primaryAction: {
                model.openQuickEntry(.gift)
            }
            .help("Geschenk, Bargeld, Einnahme, Ausgabe oder Sachwert ohne Dokument erfassen (⌘N)")
        }
    }
}

/// Seitenleiste. Jeder Eintrag trägt seinen Bereich als `tag` – nur so kann die Liste
/// einen Klick der Auswahl zuordnen (Ursache des früheren „Klick ohne Wirkung“).
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: AppSection?
    @AppStorage("sidebarShowMore") private var showMore = true

    var body: some View {
        // Die Auswahl hier ausdrücklich lesen: So beobachtet die Seitenleiste Änderungen am Modell
        // (z. B. „Jetzt prüfen“-Knopf) und markiert den richtigen Eintrag.
        let current = selection
        ScrollViewReader { proxy in
        List(selection: $selection) {
            ForEach(SidebarGroup.allCases.filter { $0 != .more }, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.visibleSections(model), id: \.self) { section in
                        SidebarRow(section: section, badge: section == .review ? model.reviewQueue.count : 0,
                                   detail: detail(for: section), isSelected: current == section)
                            .tag(section).id(section)
                    }
                }
            }
            Section(SidebarGroup.more.title, isExpanded: $showMore) {
                ForEach(SidebarGroup.more.visibleSections(model), id: \.self) { section in
                    SidebarRow(section: section, badge: 0, isSelected: current == section).tag(section).id(section)
                }
            }
        }
        .onChange(of: selection) { _, new in
            guard let new else { return }
            if SidebarGroup.more.sections.contains(new) { showMore = true }
            // Bei kleinen Fenstern den gewählten Eintrag sichtbar machen (z. B. nach „Jetzt prüfen“)
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(new) } }
        }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        .safeAreaInset(edge: .top) { SidebarBrand() }
        .safeAreaInset(edge: .bottom) { SidebarFooter() }
    }

    /// Kleine Zahl neben dem Eintrag: was im Budget noch frei ist.
    private func detail(for section: AppSection) -> String? {
        guard section == .budget, !model.budgetLines.isEmpty else { return nil }
        let rest = model.flexibleRest(model.today.yearMonth)
        return rest.isNegative ? "−\(rest.magnitude.formatted(currencyCode: false, fractionDigits: 0))" : rest.formatted(currencyCode: false, fractionDigits: 0)
    }
}

struct SidebarRow: View {
    let section: AppSection
    let badge: Int
    var detail: String? = nil
    var isSelected = false

    var body: some View {
        Label {
            HStack(spacing: 4) {
                Text(section.title).fontWeight(isSelected ? .semibold : .regular)
                Spacer(minLength: 4)
                if let detail, badge == 0 {
                    Text(detail).font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(detail.hasPrefix("−") ? Theme.negative : .secondary)
                }
            }
        } icon: {
            Image(systemName: section.icon).foregroundStyle(Theme.brand)
        }
        .badge(badge)
    }
}

struct SidebarBrand: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandMark().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Finance OS").font(.system(size: 14, weight: .bold))
                    Text("Persönliche Finanzzentrale").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
            }
            // Einstieg in die Befehlspalette: suchen, springen, Coach fragen
            Button { withAnimation(.easeOut(duration: 0.15)) { model.showPalette = true } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Theme.brand)
                    Text("Suchen oder fragen").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("⌘K").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .font(.callout)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Bereiche, Aktionen, Kategorien und Buchungen finden – oder den Coach etwas fragen (⌘K)")
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

/// Logo-Motiv als Vektor (gleiches Motiv wie das App-Icon).
struct BrandMark: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.24, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.09, green: 0.41, blue: 0.38), Color(red: 0.03, green: 0.15, blue: 0.16)],
                                         startPoint: .top, endPoint: .bottom))
                HStack(alignment: .bottom, spacing: w * 0.07) {
                    ForEach([0.22, 0.34, 0.48], id: \.self) { h in
                        RoundedRectangle(cornerRadius: w * 0.05).fill(Color(red: 0.96, green: 0.93, blue: 0.88))
                            .frame(width: w * 0.15, height: w * h)
                    }
                }
                .offset(y: w * 0.12)
                Circle().fill(Color(red: 0.89, green: 0.71, blue: 0.32))
                    .frame(width: w * 0.2, height: w * 0.2)
                    .offset(x: w * 0.22, y: -w * 0.28)
            }
        }
    }
}

struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let nw = model.personalNetWorth(at: model.today)
        VStack(alignment: .leading, spacing: 4) {
            Text("Nettovermögen").font(.caption).foregroundStyle(.secondary)
            Text(nw.netWorth.compact).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
            Label("Daten nur lokal", systemImage: "lock.shield.fill")
                .font(.caption2).foregroundStyle(Theme.brand)
            Text("Version \(AppModel.appVersion)").font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(10)
    }
}

enum SidebarGroup: CaseIterable {
    case start, month, wealth, system, more

    var title: String {
        switch self {
        case .start: return "Heute"
        case .month: return "Mein Monat"
        case .wealth: return "Vermögen"
        case .system: return "System"
        case .more: return "Mehr"
        }
    }

    /// In der Reihenfolge des Monatsablaufs: einlesen → durchsehen → Budget. Spezielles liegt unter „Mehr“ (letzte Gruppe).
    var sections: [AppSection] {
        switch self {
        case .start: return [.dashboard, .assistant]
        case .month: return [.importDocs, .review, .budget, .transactions]
        case .wealth: return [.accounts, .investments, .pillar3a, .netWorth, .taxes, .planner]
        case .system: return [.settings]
        case .more: return [.incomeExpenses, .forecast, .company, .loans, .reports]
        }
    }

    /// Ohne GmbH oder Darlehen bleiben diese Einträge weg – weniger Ballast in der Seitenleiste.
    @MainActor func visibleSections(_ model: AppModel) -> [AppSection] {
        sections.filter { model.isSectionInUse($0) }
    }
}
