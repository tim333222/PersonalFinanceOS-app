import SwiftUI
import AppKit
import FinanceCore

/// Ein Eintrag der Befehlspalette.
struct PaletteItem: Identifiable {
    enum Kind: Int { case coach, section, action, category, transaction }
    let id: String
    let kind: Kind
    let icon: String
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    var score = 0
    let run: @MainActor () -> Void
}

extension AppModel {
    /// Bereiche, die das Coach-Fenster unten nicht zeigen – dort beantwortet die Seite „Coach“ die Frage.
    static let sectionsWithoutDock: Set<AppSection> = [.assistant, .settings, .importDocs, .transactions, .review]

    /// Frage oder Wunsch aus der Palette an den Coach geben.
    func askFromPalette(_ text: String) {
        let current = selection ?? .dashboard
        if Self.sectionsWithoutDock.contains(current) && current != .assistant { selection = .assistant }
        Task { await coachSend(text) }
    }

    /// Treffer der Befehlspalette: Coach, Bereiche, Aktionen, Budget-Kategorien, Buchungen.
    func paletteItems(for query: String) -> [PaletteItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [PaletteItem] = []

        // Bereiche
        for section in AppSection.allCases {
            let keywords = [section.title, section.subtitle] + section.paletteKeywords
            guard let score = q.isEmpty ? 0 : QuickMatch.score(q, in: keywords) else { continue }
            items.append(PaletteItem(id: "s-\(section.rawValue)", kind: .section, icon: section.icon, title: section.title,
                                     subtitle: section.subtitle, trailing: "Öffnen", score: score) { [weak self] in
                withAnimation { self?.selection = section }
            })
        }

        // Aktionen
        var actions: [(String, String, [String], @MainActor () -> Void)] = [
            ("Belege einlesen …", "tray.and.arrow.down", ["import", "pdf", "auszug", "csv", "hochladen"], { [weak self] in
                if let self { FileDialogs.pickAndImport(self) } }),
        ]
        if let due = checkInDueMonth {
            actions.append(("Monatsabschluss \(due.displayName)", "calendar.badge.checkmark", ["abschluss", "check-in", "monat"], { [weak self] in
                self?.openCheckIn(due) }))
        }
        if !reviewQueue.isEmpty {
            actions.insert(("\(reviewQueue.count) Buchungen durchsehen", "checkmark.seal", ["prüfen", "review", "offen", "bestätigen"], { [weak self] in
                self?.openWalkthroughForReview() }), at: 0)
        }
        if settings.marketDataEnabled {
            actions.append(("Kurse aktualisieren", "arrow.triangle.2.circlepath", ["börse", "wechselkurse", "aktien", "refresh"], { [weak self] in
                Task { await self?.refreshMarketData(manual: true) } }))
        }
        for kind in QuickEntryKind.allCases {
            actions.append((kind.title, kind.icon, ["erfassen", "neu", "manuell"], { [weak self] in self?.openQuickEntry(kind) }))
        }
        // Budget 2.0
        for (title, icon, words, request) in [("Sonderbudget anlegen …", "suitcase", ["sonderbudget", "ferien", "reise", "topf", "zeitraum"], "special"),
                                               ("Jahresplan des Budgets", "calendar", ["jahr", "jahresplan", "übersicht", "monate", "plan"], "year"),
                                               ("Alle Budgetbeträge bearbeiten …", "slider.horizontal.3", ["budget", "beträge", "ändern", "schnell ausfüllen", "vormonat"], "all")] {
            actions.append((title, icon, words, { [weak self] in
                self?.selection = .budget
                self?.budgetSheetRequest = request
            }))
        }
        for (index, action) in actions.enumerated() {
            guard let score = q.isEmpty ? (index < 3 ? 0 : nil) : QuickMatch.score(q, in: [action.0] + action.2) else { continue }
            items.append(PaletteItem(id: "a-\(index)", kind: .action, icon: action.1, title: action.0, trailing: "Ausführen",
                                     score: score, run: action.3))
        }

        guard !q.isEmpty else {
            // Ohne Eingabe: Beispiele für den Coach, die wichtigsten Aktionen, alle Bereiche
            let examples = coachExamples.prefix(3).enumerated().map { index, example in
                PaletteItem(id: "c-ex-\(index)", kind: .coach, icon: "sparkles", title: example, subtitle: "Frag den Coach") { [weak self] in
                    self?.askFromPalette(example)
                }
            }
            let sections = AppSection.allCases.filter { isSectionInUse($0) }.map { section in
                PaletteItem(id: "s-\(section.rawValue)", kind: .section, icon: section.icon, title: section.title, subtitle: section.subtitle) { [weak self] in
                    withAnimation { self?.selection = section }
                }
            }
            return examples + items.filter { $0.kind == .action } + sections
        }

        // Budget-Kategorien → Budget mit geöffneter Kategorie
        if q.count >= 2 {
            let month = today.yearMonth
            let lines = envelope(month).lines
            for line in lines {
                guard let cat = category(line.categoryID), let score = QuickMatch.score(q, in: cat.name) else { continue }
                let rest = line.available - line.spent
                items.append(PaletteItem(id: "k-\(cat.id)", kind: .category, icon: "chart.pie", title: cat.name,
                                         subtitle: "Budget \(line.budget.compact) · ausgegeben \(line.spent.compact)",
                                         trailing: rest.isNegative ? "\(rest.magnitude.compact) drüber" : "\(rest.compact) frei",
                                         score: score - 50) { [weak self] in
                    self?.budgetFocus = cat.id
                    withAnimation { self?.selection = .budget }
                })
            }
        }

        // Buchungen (Händler, Gegenpartei, Zweck)
        if q.count >= 2 {
            let hits = transactions.lazy
                .compactMap { t -> (Transaction, Int)? in
                    guard let s = QuickMatch.score(q, in: [t.displayMerchant, t.counterparty, t.purpose]), s >= 400 else { return nil }
                    return (t, s)
                }
            let top = hits.sorted { $0.0.bookingDate > $1.0.bookingDate }.prefix(6)
            for (t, score) in top {
                items.append(PaletteItem(id: "t-\(t.id)", kind: .transaction, icon: t.amount.isNegative ? "arrow.up.right" : "arrow.down.left",
                                         title: t.displayMerchant,
                                         subtitle: [t.bookingDate.swissFormatted, category(t.categoryID)?.name].compactMap { $0 }.joined(separator: " · "),
                                         trailing: t.amount.formatted(signed: true), score: score - 200) { [weak self] in
                    self?.transactionSearch = q
                    withAnimation { self?.selection = .transactions }
                })
            }
        }

        items.sort { a, b in a.score != b.score ? a.score > b.score : a.kind.rawValue < b.kind.rawValue }

        // Coach: bei Fragen und Wünschen zuoberst, sonst als letzte Möglichkeit
        let intent = BudgetIntentParser.parse(q, categories: categories, today: today.yearMonth, currency: base)
        let isForCoach = BudgetIntentParser.looksLikeQuestion(q) || intent.isActionable || q.split(separator: " ").count >= 4
        let coach = PaletteItem(id: "c-ask", kind: .coach, icon: "sparkles", title: q,
                                subtitle: intent.isActionable && !BudgetIntentParser.looksLikeQuestion(q) ? "Coach rechnet einen Vorschlag" : "Frag den Coach",
                                trailing: "↩︎") { [weak self] in
            self?.askFromPalette(q)
        }
        let top = Array(items.prefix(12))
        return isForCoach || top.isEmpty ? [coach] + top : top + [coach]
    }

    /// GmbH und Darlehen nur zeigen, wenn es dafür Daten gibt (oder der Bereich gerade offen ist).
    func isSectionInUse(_ section: AppSection) -> Bool {
        switch section {
        case .company: return !companies.isEmpty || selection == .company
        case .loans: return !loans.isEmpty || selection == .loans
        default: return true
        }
    }
}

extension AppSection {
    /// Zusätzliche Suchwörter für die Palette.
    var paletteKeywords: [String] {
        switch self {
        case .dashboard: return ["Übersicht", "Home", "Start"]
        case .assistant: return ["KI", "Qwen", "Fragen", "Assistent", "Chat"]
        case .incomeExpenses: return ["Einnahmen", "Ausgaben", "Cashflow"]
        case .transactions: return ["Buchungen", "Zahlungen", "Liste"]
        case .importDocs: return ["Import", "Belege", "PDF", "Auszug"]
        case .review: return ["Prüfen", "offen", "Review"]
        case .budget: return ["Budget", "Töpfe", "Sparziel", "Limit"]
        case .accounts: return ["Konten", "Bank", "Kreditkarte", "Saldo"]
        case .investments: return ["Depot", "Aktien", "ETF", "Saxo", "Wertschriften"]
        case .pillar3a: return ["3a", "Vorsorge", "Säule", "Steuern"]
        case .company: return ["GmbH", "Firma", "Abschluss"]
        case .loans: return ["Darlehen", "Schuldschein", "Kredit"]
        case .netWorth: return ["Vermögen", "Nettovermögen", "Bilanz"]
        case .taxes: return ["Steuern", "Steuererklärung", "E-Steuerauszug", "Verrechnungssteuer", "Steuerprognose", "Aarau"]
        case .planner: return ["Jahresabschluss", "Startguthaben", "Überschuss", "Planen", "Anlegen", "Säule 3a", "Saxo", "Depot", "Schwamm drüber"]
        case .forecast: return ["Prognose", "Zukunft", "Planung"]
        case .reports: return ["Berichte", "Export", "Excel", "Steuern"]
        case .settings: return ["Einstellungen", "Backup", "KI", "Kategorien"]
        }
    }
}

/// Befehlspalette (⌘K) im Stil von Spotlight: tippen, ↑↓ wählen, ↩︎ ausführen, esc schliessen.
struct CommandPalette: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    var body: some View {
        let items = model.paletteItems(for: query)
        ZStack(alignment: .top) {
            Color.black.opacity(0.22).ignoresSafeArea()
                .onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle.magnifyingglass").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.brand)
                    TextField("Suchen, springen oder den Coach fragen …", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 20))
                        .focused($focused)
                        .onSubmit { run(items) }
                        .onKeyPress(.downArrow) { move(1, count: items.count); return .handled }
                        .onKeyPress(.upArrow) { move(-1, count: items.count); return .handled }
                        .onKeyPress(.escape) { close(); return .handled }
                    Button(action: close) {
                        HStack(spacing: 4) {
                            Text("esc").font(.caption.weight(.semibold))
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Schliessen")
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index == 0 || items[index - 1].kind != item.kind {
                                    Text(header(item.kind)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 12).padding(.top, index == 0 ? 4 : 10).padding(.bottom, 2)
                                }
                                row(item, selected: index == highlighted)
                                    .id(index)
                                    .onTapGesture { highlighted = index; run(items) }
                                    .onHover { if $0 { highlighted = index } }
                            }
                            if items.isEmpty {
                                Text("Nichts gefunden").foregroundStyle(.secondary).padding(20)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 420)
                    .onChange(of: highlighted) { _, new in withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(new) } }
                }
                Divider()
                HStack(spacing: 14) {
                    hint("↑↓", "auswählen"); hint("↩︎", "ausführen"); hint("⌘K", "öffnen/schliessen")
                    Spacer()
                    let ai = LocalAI.shared
                    Label(ai.availability.isAvailable ? "Coach: \(ai.backendName), lokal" : "Coach ohne KI – Wünsche rechnet er trotzdem",
                          systemImage: "lock.shield").font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 9)
            }
            .frame(width: 640)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.cardBorder))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 12)
            .padding(.top, 90)
        }
        .onAppear { focused = true }
        .onExitCommand { close() }
        .onChange(of: query) { _, _ in highlighted = 0 }
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(item.kind == .coach ? .white : Theme.brand)
                .frame(width: 30, height: 30)
                .background(item.kind == .coach
                            ? AnyShapeStyle(LinearGradient(colors: [Theme.brand, Theme.gold], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Theme.subtle),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                if let subtitle = item.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            if let trailing = item.trailing {
                Text(trailing).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(selected ? Theme.brand : .secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(selected ? Theme.brand.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func header(_ kind: PaletteItem.Kind) -> String {
        switch kind {
        case .coach: return "Coach"
        case .section: return "Bereiche"
        case .action: return "Aktionen"
        case .category: return "Budget"
        case .transaction: return "Buchungen"
        }
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            Text(text).font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    private func run(_ items: [PaletteItem]) {
        guard items.indices.contains(highlighted) else { return }
        let item = items[highlighted]
        close()
        item.run()
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { model.showPalette = false }
    }
}
