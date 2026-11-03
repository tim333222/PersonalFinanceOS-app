import SwiftUI
import AppKit
import FinanceCore

@main
struct PersonalFinanceOSApp: App {
    @State private var model = AppModel()

    init() {
        // Bei Start über `swift run` als normale App im Dock erscheinen.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Personal Finance OS") {
            RootView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 720)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Dokumente importieren …") { model.selection = .importDocs }.keyboardShortcut("i")
                Button("Review-Center") { model.selection = .review }.keyboardShortcut("r", modifiers: [.command, .shift])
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
            } else {
                NavigationSplitView {
                    SidebarView(selection: $model.selection, reviewCount: model.reviewQueue.count)
                } detail: {
                    detail(for: model.selection ?? .dashboard)
                        .navigationTitle((model.selection ?? .dashboard).title)
                }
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
        case .settings: SettingsView()
        }
    }
}

struct SidebarView: View {
    @Binding var selection: AppSection?
    let reviewCount: Int

    var body: some View {
        List(selection: $selection) {
            ForEach(AppSection.allCases) { section in
                SidebarRow(section: section, badge: section == .review ? reviewCount : 0)
            }
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        .safeAreaInset(edge: .bottom) {
            Label("Alle Daten lokal, keine Netzwerkverbindung", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
        }
    }
}

struct SidebarRow: View {
    let section: AppSection
    let badge: Int

    var body: some View {
        NavigationLink(value: section) {
            Label(section.title, systemImage: section.icon)
        }
        .badge(badge)
    }
}
