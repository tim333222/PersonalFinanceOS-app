import SwiftUI
import AppKit
import FinanceCore
import FinanceStore
import FinanceImport

/// Rendert Screenshots aller Bereiche für die Design-Kontrolle im CI.
///
/// Aufruf: `PersonalFinanceOS --render-snapshots <Ordner>`
/// Verwendet eine WEGWERF-Datenbank im temporären Ordner mit Darstellungs-Testdaten.
/// Die echte Datenbank des Benutzers wird nie geöffnet oder verändert.
@MainActor
enum SnapshotRenderer {
    /// Läuft gerade das Rendern der Bildschirmfotos (dann keine Sperre, keine Hintergrundarbeit)?
    static var isActive = false

    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-snapshots"), i + 1 < args.count else { return false }
        isActive = true
        let out = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        // Zeilenweise ausgeben: bleibt ein Bild hängen, zeigt das Protokoll, wo
        setvbuf(stdout, nil, _IOLBF, 0)
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.finishLaunching()
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try render(to: out)
            print("Snapshots gespeichert in \(out.path)")
        } catch {
            print("Snapshot-Fehler: \(error)")
        }
        return true
    }

    static func render(to out: URL) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try FinanceRepository(rootDirectory: root)
        try repo.seedDefaultsIfNeeded(startMonth: YearMonth.current())
        try SnapshotFixture.populate(repo)
        let model = AppModel(repository: repo)

        for appearance in [("hell", NSAppearance.Name.aqua), ("dunkel", NSAppearance.Name.darkAqua)] {
            for section in AppSection.allCases {
                if appearance.0 == "dunkel" && ![AppSection.dashboard, .review, .budget].contains(section) { continue }
                model.selection = section
                print("Bild: \(section.rawValue)-\(appearance.0)")
                let height: CGFloat = section == .dashboard || section == .budget ? 2400 : (section == .netWorth || section == .investments ? 1800 : 1000)
                let image = capture(RootView().environment(model), size: NSSize(width: 1440, height: height), appearance: appearance.1)
                try image?.write(to: out.appendingPathComponent("\(section.rawValue)-\(appearance.0).png"))
            }
        }
        // Budget-Coach: Vorschlag zu einem Wunsch in Alltagssprache, dazu ein angenommenes Sparziel
        do {
            let month = model.today.yearMonth
            let accepted = BudgetIntentParser.parse("In einem Jahr 2'400 für ein Velo", categories: model.categories, today: month)
            model.acceptCoach(model.makeCoachProposal(request: "In einem Jahr 2'400 für ein Velo", intent: accepted, usedAI: false))
            let text = "Bis Juni 6'000 für Ferien in Japan sparen. Miete und Krankenkasse sind nicht verhandelbar, beim Ausgang kann ich kürzen."
            model.coachProposal = model.makeCoachProposal(request: text, intent: BudgetIntentParser.parse(text, categories: model.categories, today: month), usedAI: false)
            model.selection = .budget
            for appearance in [("hell", NSAppearance.Name.aqua), ("dunkel", NSAppearance.Name.darkAqua)] {
                try capture(RootView().environment(model), size: NSSize(width: 1440, height: 2600), appearance: appearance.1)?
                    .write(to: out.appendingPathComponent("budget-coach-\(appearance.0).png"))
            }
            // Kategorie geöffnet: Seitenleiste mit Details
            model.coachProposal = nil
            model.budgetFocus = model.envelope(month).lines.first { !model.budgetLocked($0.categoryID) && $0.spent.isPositive }?.categoryID
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1300), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget-detail-hell.png"))
            model.budgetFocus = nil
            // Einkommen sinkt: Rückfrage, dann Vorschlag
            let incomeText = "Ich will mein Budget für die nächsten Monate umstrukturieren da ich ab Mai weniger Einnahmen habe"
            model.coachProposal = model.makeCoachProposal(request: incomeText, intent: BudgetIntentParser.parse(incomeText, categories: model.categories, today: month), usedAI: false)
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1400), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget-coach-frage-hell.png"))
            let income = model.budgetReport(month).plannedIncome
            model.answerCoachIncome(income - .chf(400))
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1600), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget-coach-einkommen-hell.png"))
            model.coachProposal = nil
            // Gespräch: Vorgaben, dann „Ausgang lieber 200“
            let full = "Ich verdiene 5'000 im Monat, will 1'000 pro Monat sparen, Restaurants 300 und Ausgang 150."
            let firstIntent = BudgetIntentParser.parse(full, categories: model.categories, today: month)
            let first = model.makeCoachProposal(request: full, intent: firstIntent, usedAI: false)
            let follow = BudgetIntentParser.parse("Ausgang lieber 200", categories: model.categories, today: month)
            var talk = model.makeCoachProposal(request: full, intent: firstIntent.updated(with: follow), usedAI: false)
            talk.conversation = [ChatMessage(fromUser: true, text: "Ausgang lieber 200"),
                                 ChatMessage(fromUser: false, text: model.coachSummary(old: first, new: talk, change: model.describe(follow)))]
            model.coachProposal = talk
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1800), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget-coach-gespraech-hell.png"))
            model.coachProposal = nil
            let periodText = "ich werde Januar bis Mai 3300CHF einnahmen haben. Ich will davon nur 1300CHF ausgeben (inkl. Miete und Krankenkasse etc). Dann Sonderbudget in diesen 4 Monaten: fürs Auto CHF800, für Skifahre (also Ferien) CHF 400, Für Tunesien-Ferien CHF 1000, für London CHF 1000 (ferien). Den rest des Geldes der übrig bleibt (in diesen4 monaten je 1200chf pro monat will ich sparen)!"
            model.coachProposal = model.makeCoachProposal(request: periodText, intent: BudgetIntentParser.parse(periodText, categories: model.categories, today: month), usedAI: false)
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 2000), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget-coach-zeitraum-hell.png"))
            model.coachProposal = nil
        }
        // Budget 2.0: Sonderbudgets, Bearbeiten mit Gültigkeit, Geld verschieben, Einnahmen
        print("Bilder: Budget 2.0")
        do {
            let month = model.today.yearMonth
            model.saveSpecial(BudgetSpecial(name: "Sommerferien", categoryID: "ferien", total: .chf(1800), from: month, to: month.adding(5)))
            model.saveSpecial(BudgetSpecial(name: "Auto-Service", categoryID: "autowartung", total: .chf(600), from: month.previous, to: month, leftover: .release))
            model.editBudget(categoryID: "restaurants", amount: .chf(150), scope: .month(month))
            model.selection = .budget
            model.budgetMonthRequest = month
            for appearance in [("hell", NSAppearance.Name.aqua), ("dunkel", NSAppearance.Name.darkAqua)] {
                try capture(RootView().environment(model), size: NSSize(width: 1440, height: 2600), appearance: appearance.1)?
                    .write(to: out.appendingPathComponent("budget2-\(appearance.0).png"))
            }
            model.budgetFocus = "ferien"
            try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1500), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-kategorie-hell.png"))
            model.budgetFocus = nil
            let de = Locale(identifier: "de_CH")
            try capture(SpecialBudgetEditor(special: model.settings.budgetSpecials.first, month: month).environment(model).environment(\.locale, de),
                        size: NSSize(width: 560, height: 640), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-sonderbudget.png"))
            try capture(BudgetAmountEditor(categoryID: "restaurants", month: month).padding(20).frame(width: 420).environment(model).environment(\.locale, de),
                        size: NSSize(width: 440, height: 260), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-betrag.png"))
            try capture(MoveMoneySheet(month: month, categoryID: "lebensmittel").environment(model).environment(\.locale, de),
                        size: NSSize(width: 500, height: 360), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-verschieben.png"))
            try capture(IncomeEditor(month: month).environment(model).environment(\.locale, de),
                        size: NSSize(width: 420, height: 260), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-einnahmen.png"))
            try capture(BudgetEditor(month: month).environment(model).environment(\.locale, de),
                        size: NSSize(width: 680, height: 720), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-alle-betraege.png"))
            // Zeitraum-Plan übernehmen (Beispiel des Auftraggebers) und im Jahresplan und im ersten Plan-Monat zeigen
            let periodText = "ich werde Januar bis April 3300CHF einnahmen haben. Ich will davon nur 1300CHF ausgeben (inkl. Miete und Krankenkasse etc). Dann Sonderbudget in diesen 4 Monaten: fürs Auto CHF800, für Skifahre (also Ferien) CHF 400, Für Tunesien-Ferien CHF 1000, für London CHF 1000 (ferien). Den rest des Geldes will ich sparen. Was übrig bleibt, geht Ende April zurück ins allgemeine Budget."
            let periodProposal = model.makeCoachProposal(request: periodText, intent: BudgetIntentParser.parse(periodText, categories: model.categories, today: month), usedAI: false)
            model.acceptCoach(periodProposal)
            print("Plan übernommen: \(model.coachNotice ?? "–")")
            try capture(BudgetYearPlanSheet(start: month).environment(model).environment(\.locale, de),
                        size: NSSize(width: 1250, height: 720), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-jahresplan.png"))
            if let from = periodProposal.periodFrom {
                model.selection = .budget
                model.budgetMonthRequest = from
                try capture(RootView().environment(model), size: NSSize(width: 1440, height: 2400), appearance: .aqua)?
                    .write(to: out.appendingPathComponent("budget2-plan-\(from.month).png"))
            }
            model.coachNotice = nil
            // Monatsabschluss mit endendem Sonderbudget („Auto-Service“ endet diesen Monat)
            try capture(MonthlyCheckInView(month: month, initialStep: 3).environment(model).environment(\.locale, de),
                        size: NSSize(width: 1000, height: 900), appearance: .aqua)?
                .write(to: out.appendingPathComponent("budget2-abschluss-sonderbudget.png"))
        }
        // Befehlspalette (⌘K) über dem Start
        model.selection = .dashboard
        model.showPalette = true
        try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1000), appearance: .aqua)?
            .write(to: out.appendingPathComponent("befehlspalette-hell.png"))
        try capture(RootView().environment(model), size: NSSize(width: 1440, height: 1000), appearance: .darkAqua)?
            .write(to: out.appendingPathComponent("befehlspalette-dunkel.png"))
        model.showPalette = false
        // Leerer Zustand (Willkommensseite)
        let emptyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-snapshot-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: emptyRoot) }
        let emptyRepo = try FinanceRepository(rootDirectory: emptyRoot)
        try emptyRepo.seedDefaultsIfNeeded()
        let emptyModel = AppModel(repository: emptyRepo)
        emptyModel.selection = .dashboard
        try capture(RootView().environment(emptyModel), size: NSSize(width: 1440, height: 900), appearance: .aqua)?
            .write(to: out.appendingPathComponent("willkommen-hell.png"))
        // Regressionstest Absturz 0.17: Einstellungen mit nur EINER Einkommenszeile (weniger als im Standard)
        var oneLine = model.settings
        oneLine.incomePlan = IncomePlan(lines: [IncomePlanLine(name: "Lohn", monthlyAmount: .chf(4800), kind: .netSalary)],
                                        salaryPaymentsPerYear: 13, thirteenthSalaryMonth: 11)
        model.saveSettings(oneLine)
        for pane in SettingsPane.allCases {
            try capture(SettingsView(initialPane: pane).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                        size: NSSize(width: 1100, height: 900), appearance: .aqua)?
                .write(to: out.appendingPathComponent("einstellungen-\(pane.rawValue).png"))
        }
        print("Einstellungen: alle \(SettingsPane.allCases.count) Bereiche mit 1 Einkommenszeile geöffnet – kein Absturz")

        // Monatsabschluss: Bilanz und Entscheidungen fotografieren
        let checkMonth = LocalDate.today().yearMonth.previous
        for (i, name) in [(2, "bilanz"), (3, "entscheiden")] {
            try capture(MonthlyCheckInView(month: checkMonth, initialStep: i).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                        size: NSSize(width: 1000, height: 820), appearance: .aqua)?
                .write(to: out.appendingPathComponent("monatsabschluss-\(name).png"))
        }
        // Abschluss mit Budget seit einem halben Jahr (überzogene Töpfe, Reste) – eigene Wegwerf-Datenbank
        let closeRoot = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-snapshot-close-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: closeRoot) }
        let closeRepo = try FinanceRepository(rootDirectory: closeRoot)
        try closeRepo.seedDefaultsIfNeeded(startMonth: YearMonth.current().adding(-6))
        try SnapshotFixture.populate(closeRepo)
        let closeModel = AppModel(repository: closeRepo)
        for (i, name) in [(2, "bilanz"), (3, "entscheiden"), (4, "jahr")] {
            try capture(MonthlyCheckInView(month: checkMonth, initialStep: i).environment(closeModel).environment(\.locale, Locale(identifier: "de_CH")),
                        size: NSSize(width: 1000, height: 820), appearance: .aqua)?
                .write(to: out.appendingPathComponent("abschluss-mit-budget-\(name).png"))
        }
        // Jahresabschluss (Dezember des Vorjahres): Schritt „Jahr“ und die eigene Seite
        let december = YearMonth(LocalDate.today().year - 1, 12)
        try capture(MonthlyCheckInView(month: december, initialStep: 4).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                    size: NSSize(width: 1000, height: 820), appearance: .aqua)?
            .write(to: out.appendingPathComponent("jahresabschluss-schritt.png"))
        try capture(ScrollView { MonthTraceView(month: december).padding(26) }.frame(width: 1000).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                    size: NSSize(width: 1000, height: 2200), appearance: .aqua)?
            .write(to: out.appendingPathComponent("monat-nachvollziehen-lang.png"))
        try capture(ScrollView { YearClosingView(year: december.year).padding(26) }.frame(width: 1100).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                    size: NSSize(width: 1100, height: 2600), appearance: .aqua)?
            .write(to: out.appendingPathComponent("jahresabschluss-lang.png"))

        // Einrichtungsassistent: jeden Schritt mit Beispielwerten fotografieren
        let setupRoot = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-snapshot-setup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: setupRoot) }
        let setupRepo = try FinanceRepository(rootDirectory: setupRoot)
        try setupRepo.seedDefaultsIfNeeded()
        let setupModel = AppModel(repository: setupRepo)
        var demo = SetupProfile()
        demo.salaryPerPayment = .chf(Decimal(string: "4430.77")!)
        demo.sideIncomeGross = .chf(500)
        for (cat, amount, interval) in [("wohnen", Decimal(1200), CostInterval.monthly), ("krankenkasse", 500, .monthly), ("telekom", 70, .monthly),
                                        ("parkplatz", 200, .monthly), ("autoversicherung", 1680, .yearly), ("halbtax", 190, .yearly)] {
            if let i = demo.fixedCosts.firstIndex(where: { $0.categoryID == cat }) {
                demo.fixedCosts[i].amount = .chf(amount); demo.fixedCosts[i].interval = interval; demo.fixedCosts[i].isActive = true
            }
        }
        demo.savingsAmount = .chf(1000)
        demo.pillar3aMonthly = .chf(250)
        demo.priorities["ausgang"] = .important
        demo.wishes = [Wish(name: "Ferien Japan", amount: .chf(3000), targetMonth: LocalDate.today().yearMonth.adding(10))]
        for step in 0...6 {
            demo.step = step
            setupModel.saveSetupDraft(demo)
            let height: CGFloat = step == 3 ? 1500 : 980
            try capture(SetupWizardView().environment(setupModel).environment(\.locale, Locale(identifier: "de_CH")),
                        size: NSSize(width: 1280, height: height), appearance: .aqua)?
                .write(to: out.appendingPathComponent("setup-\(step)-\(SetupWizardView.steps[step]).png"))
        }
        // Budget übernehmen und prüfen
        let proposal = BudgetPlanner.propose(demo, month: LocalDate.today().yearMonth)
        setupModel.applySetup(demo, proposal: proposal)
        let total = Money.sum(BudgetEngine.activeLines(setupModel.budgetLines, in: LocalDate.today().yearMonth).map(\.monthlyAmount))
        print("Einrichtung: Budget \(total.formatted()), Einkommen \(setupModel.settings.incomePlan.budgetableMonthlyIncome.formatted()), Sparziel \(setupModel.settings.savingsGoals.freeSavingMonthly.formatted())")

        // Erfassen-Dialog
        model.selection = .dashboard
        try capture(QuickEntrySheet(initialKind: .gift).environment(model).environment(\.locale, Locale(identifier: "de_CH")), size: NSSize(width: 640, height: 640), appearance: .aqua)?
            .write(to: out.appendingPathComponent("erfassen-geschenk.png"))
    }

    /// Fenster, das auch in der CI-Umgebung Tastatur-/Mausfokus annehmen darf.
    final class KeyableWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    static func findView<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let found = findView(type, in: sub) { return found } }
        return nil
    }

    /// Rendert eine View in einem unsichtbaren Fenster (inkl. AppKit-Steuerelemente).
    static func capture<V: View>(_ view: V, size: NSSize, appearance: NSAppearance.Name) -> Data? {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: 0, y: 0))
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        return rep.representation(using: .png, properties: [:])
    }
}

/// Darstellungs-Testdaten – ausschliesslich für CI-Screenshots in einer Wegwerf-Datenbank.
/// Erfundene Werte, nie Teil der echten App-Daten.
@MainActor
enum SnapshotFixture {
    static func populate(_ repo: FinanceRepository) throws {
        let today = LocalDate.today()
        let company = CompanyProfile(name: "Muster Consulting GmbH", matchKeywords: ["Muster Consulting"])
        let bank = Account(name: "Privatkonto", type: .checking, iban: "CH93 0076 2011 6238 5295 7")
        let card = Account(name: "Visa", type: .creditCard)
        let cash = Account(name: "Bargeld", type: .cash)
        let saxo = Account(name: "Saxo Depot", type: .brokerage)
        let frankly = Account(name: "frankly 3a", type: .pillar3a)
        let gmbh = Account(name: "GmbH Geschäftskonto", owner: .company(company.id), type: .checking)
        try repo.saveAll([company])
        try repo.saveAll([bank, card, cash, saxo, frankly, gmbh])

        var snaps: [BalanceSnapshot] = []
        let start = today.yearMonth.adding(-6)
        snaps.append(BalanceSnapshot(accountID: bank.id, date: start.firstDay.adding(days: -1), balance: .chf(8200), source: .statement))
        snaps.append(BalanceSnapshot(accountID: card.id, date: start.firstDay.adding(days: -1), balance: .zero(), source: .statement))
        snaps.append(BalanceSnapshot(accountID: cash.id, date: start.firstDay.adding(days: -1), balance: .chf(120), source: .manual))
        snaps.append(BalanceSnapshot(accountID: gmbh.id, date: start.firstDay.adding(days: -1), balance: .chf(31000), source: .statement))
        var depot = Decimal(20000)
        var pillar = Decimal(14000)
        for i in 0...6 {
            let m = start.adding(i)
            depot += Decimal(i % 3 == 1 ? -300 : 450)
            pillar += 250
            snaps.append(BalanceSnapshot(accountID: saxo.id, date: m.lastDay, balance: .chf(depot), source: .valuation))
            snaps.append(BalanceSnapshot(accountID: frankly.id, date: m.lastDay, balance: .chf(pillar), source: .valuation))
        }
        try repo.saveAll(snaps)

        var txs: [Transaction] = []
        func add(_ acc: Account, _ date: LocalDate, _ amount: Decimal, _ cp: String, _ kind: TransactionKind, _ cat: String?,
                 period: ServicePeriod? = nil, status: ReviewStatus = .confirmed, confidence: Confidence = .high) {
            txs.append(Transaction(accountID: acc.id, bookingDate: date, servicePeriod: period, amount: .chf(amount), counterparty: cp,
                                   purpose: cp, kind: kind, categoryID: cat, reviewStatus: status, confidence: confidence,
                                   reasons: ["Darstellungs-Testdaten"]))
        }
        for i in 0...6 {
            let m = start.adding(i)
            func day(_ d: Int) -> LocalDate { LocalDate(year: m.year, month: m.month, day: min(d, m.numberOfDays))! }
            if day(25) <= today {
                add(bank, day(25), Decimal(string: "4430.77")!, "Arbeitgeber AG Lohn", .income, "lohn")
                add(bank, day(25), -1200, "Hausverwaltung Miete", .expense, "wohnen", period: .month(m.next))
            }
            if day(2) <= today {
                add(bank, day(2), -500, "SWICA Prämie", .expense, "krankenkasse")
                add(bank, day(3), -250, "frankly Einzahlung 3a", .pillar3aContribution, "saeule3a")
                add(bank, day(4), -200, "EPARTNERS Parkplatz", .expense, "parkplatz")
            }
            for (d, amt, cp, cat) in [(5, -86.40, "Migros", "lebensmittel"), (9, -64.20, "Coop", "lebensmittel"),
                                      (12, -112.00, "Bar Rossi", "ausgang"), (16, -58.90, "Shell", "benzin"),
                                      (19, -71.30, "Swisscom", "telekom"), (21, -94.50, "Restaurant Linde", "restaurants"),
                                      (23, -139.00, "Zalando", "kleidung")] where day(d) <= today {
                add(card, day(d), Decimal(amt), cp, .expense, cat)
            }
            if day(28) <= today { add(bank, day(28), -580, "Viseca Kreditkartenabrechnung", .creditCardSettlement, nil) }
        }
        add(cash, today.adding(days: -3), 300, "Grosi – Geburtstag", .income, "geschenk_erhalten")
        add(bank, today, 250, "TWINT von Mama", .income, "einkommen_sonstiges")   // steuerfrei (Familie)
        add(bank, today.adding(days: -1), -450, "Atelier Lenz", .unclassified, nil, status: .needsReview, confidence: .low)
        add(bank, today.adding(days: -2), -890, "Swisscom (Schweiz) AG", .unclassified, nil, status: .needsReview, confidence: .low)
        try repo.updateTransactions(txs, reason: "Darstellungs-Testdaten")

        let vwrl = Security(name: "Vanguard FTSE All-World", isin: "IE00B3RBWM25", symbol: "VWRL.SW", currency: "CHF", assetClass: .etf)
        let spi = Security(name: "iShares Core SPI", isin: "CH0237935652", symbol: "CHSPI.SW", currency: "CHF", assetClass: .etf)
        let apple = Security(name: "Apple Inc.", isin: "US0378331005", symbol: "AAPL", currency: "USD", assetClass: .equity)
        let noTicker = Security(name: "Fonds ohne Ticker", isin: "CH0000000000", currency: "CHF", assetClass: .fund)
        try repo.saveAll([vwrl, spi, apple, noTicker])
        try repo.save(PositionSnapshot(accountID: saxo.id, date: today.adding(days: -20), positions: [
            .init(securityID: vwrl.id, name: vwrl.name, isin: vwrl.isin, quantity: 120, price: 110, marketValue: .chf(13200), costBasis: .chf(11800)),
            .init(securityID: spi.id, name: spi.name, isin: spi.isin, quantity: 40, price: 160, marketValue: .chf(6400), costBasis: .chf(6000)),
            .init(securityID: apple.id, name: apple.name, isin: apple.isin, quantity: 5, price: 220, marketValue: Money(1100, currency: "USD"), costBasis: nil),
            .init(securityID: noTicker.id, name: noTicker.name, isin: noTicker.isin, quantity: 10, price: 50, marketValue: .chf(500), costBasis: nil)
        ]))

        let loan = Loan(name: "Schuldschein 2025", creditor: .person, debtor: .company(company.id), principal: .chf(20000),
                        disbursementDate: today.adding(months: -10), interestRatePercent: Decimal(string: "1.5")!)
        try repo.save(loan)
        let year = today.year - 1
        try repo.save(CompanyStatement(companyID: company.id, periodStart: LocalDate(year: year, month: 1, day: 1)!,
                                       periodEnd: LocalDate(year: year, month: 12, day: 31)!, cash: .chf(31000), receivables: .chf(12500),
                                       fixedAssets: .chf(4200), liabilitiesThirdParty: .chf(6800), shareholderLoans: .chf(20000),
                                       reportedEquity: .chf(20900), revenue: .chf(148000), operatingResult: .chf(18400), netIncome: .chf(14200)))
    }
}


/// Selbsttest in der laufenden App (normale macOS-Ereignisschleife):
/// `PersonalFinanceOS --ui-selftest <Berichtsdatei>`
/// Klickt Einträge der Seitenleiste an, prüft den Bereichswechsel in beide Richtungen und beendet die App.
@MainActor
enum UISelfTest {
    static var reportPath: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--ui-selftest"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Wegwerf-Datenbank mit Darstellungs-Testdaten (nie die echte Datenbank).
    static func makeModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-selftest-\(UUID().uuidString)")
        guard let repo = try? FinanceRepository(rootDirectory: root) else { return AppModel() }
        try? repo.seedDefaultsIfNeeded()
        try? SnapshotFixture.populate(repo)
        return AppModel(repository: repo)
    }

    static func run(model: AppModel) async {
        guard let path = reportPath else { return }
        var lines: [String] = []
        try? await Task.sleep(for: .seconds(3))
        let window = NSApplication.shared.windows.first { $0.isVisible && $0.contentView != nil }
        lines.append("Fenster gefunden: \(window != nil), key=\(window?.isKeyWindow ?? false), App aktiv=\(NSApplication.shared.isActive)")
        guard let window, let content = window.contentView,
              let table = SnapshotRenderer.findView(NSTableView.self, in: content) else {
            finish(lines + ["FEHLER: Seitenleiste nicht gefunden"], path: path)
            return
        }
        var rows: [AppSection?] = []
        for group in SidebarGroup.allCases {
            rows.append(nil)
            rows.append(contentsOf: group.visibleSections(model).map { Optional($0) })
        }
        lines.append("Zeilen: \(table.numberOfRows) (erwartet \(rows.count))")
        var failures = 0

        // 1) Mausklick → Bereich wechselt
        for target in [AppSection.budget, .accounts, .settings, .investments, .pillar3a, .review, .assistant, .dashboard] {
            guard let row = rows.firstIndex(of: target), row < table.numberOfRows else { continue }
            let rect = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            let t = ProcessInfo.processInfo.systemUptime
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: t,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
               let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: t + 0.05,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                NSApplication.shared.postEvent(up, atStart: false)
                table.mouseDown(with: down)
            }
            try? await Task.sleep(for: .milliseconds(700))
            let ok = model.selection == target
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") Klick „\(target.title)“ → Bereich: \(model.selection?.title ?? "keiner"), markierte Zeile \(table.selectedRow)/\(row)")
        }

        // 2) Bereich per Knopf wechseln → Seitenleiste markiert mit
        for target in [AppSection.loans, .importDocs, .netWorth] {
            model.selection = target
            try? await Task.sleep(for: .milliseconds(700))
            let current = SnapshotRenderer.findView(NSTableView.self, in: content) ?? table
            let expected = rows.firstIndex(of: target) ?? -1
            let ok = current.selectedRow == expected
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") Knopf → „\(target.title)“: Seitenleiste markiert Zeile \(current.selectedRow) (erwartet \(expected))")
        }
        // 2b) Befehlspalette (⌘K): Bereich finden, Coach-Frage erkennen, Kategorie öffnen
        do {
            model.selection = .dashboard
            model.showPalette = true
            try? await Task.sleep(for: .milliseconds(700))
            if let png = captureWindow(window) { try? png.write(to: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("app-befehlspalette.png")) }
            let budget = model.paletteItems(for: "budg")
            var ok = budget.first?.title == AppSection.budget.title
            if ok { model.showPalette = false; budget.first?.run() }
            try? await Task.sleep(for: .milliseconds(500))
            ok = ok && model.selection == .budget
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") Palette „budg“ → \(budget.first?.title ?? "nichts") → Bereich \(model.selection?.title ?? "keiner")")
            let question = model.paletteItems(for: "Wie viel habe ich für Restaurants ausgegeben?")
            let qOK = question.first?.kind == .coach
            if !qOK { failures += 1 }
            lines.append("\(qOK ? "OK    " : "FEHLER") Palette: Frage geht zuerst an den Coach (\(question.first?.subtitle ?? "–"))")
            let wish = model.paletteItems(for: "Bis Juni 3'000 sparen")
            let wOK = wish.first?.kind == .coach && wish.first?.subtitle == "Coach rechnet einen Vorschlag"
            if !wOK { failures += 1 }
            lines.append("\(wOK ? "OK    " : "FEHLER") Palette: Wunsch → Vorschlag des Coachs (\(wish.first?.subtitle ?? "–"))")
            if let cat = model.envelope(model.today.yearMonth).lines.compactMap({ model.category($0.categoryID) }).first {
                let hit = model.paletteItems(for: cat.name).first { $0.kind == .category }
                hit?.run()
                try? await Task.sleep(for: .milliseconds(400))
                let cOK = hit != nil && model.budgetFocus == cat.id && model.selection == .budget
                if !cOK { failures += 1 }
                lines.append("\(cOK ? "OK    " : "FEHLER") Palette: Kategorie „\(cat.name)“ öffnet das Budget mit Details")
                model.budgetFocus = nil
            }
            // Coach-Fenster: ✕/esc/Klick daneben schliesst, Vorschlag bleibt erhalten
            model.selection = .budget
            try? await Task.sleep(for: .milliseconds(400))
            let wishText = "Bis Juni 3'000 sparen"
            model.coachProposal = model.makeCoachProposal(request: wishText, intent: BudgetIntentParser.parse(wishText, categories: model.categories, today: model.today.yearMonth), usedAI: false)
            model.dockHidden = false
            let wasOpen = model.dockIsOpen
            model.dismissDock()
            let dOK = wasOpen && !model.dockIsOpen && model.coachProposal != nil
            if !dOK { failures += 1 }
            lines.append("\(dOK ? "OK    " : "FEHLER") Coach-Fenster schliessen: offen=\(wasOpen) → zu=\(!model.dockIsOpen), Vorschlag behalten=\(model.coachProposal != nil)")
            model.coachProposal = nil
            model.dockHidden = false
            // Gespräch mit dem Coach: Budget nach Vorgaben, dann Antwort auf den Vorschlag
            let full = "Ich verdiene 5'000 im Monat, will 1'000 pro Monat sparen, Restaurants 300 und Ausgang 150."
            await model.coachSend(full)
            let first = model.coachProposal
            let fOK = first?.pins["restaurants"] == .chf(300) && first?.pins["ausgang"] == .chf(150) && first?.newIncome == .chf(5000)
            if !fOK { failures += 1 }
            lines.append("\(fOK ? "OK    " : "FEHLER") Coach versteht Budget-Vorgaben (\(first?.understood.joined(separator: ", ") ?? "kein Vorschlag"))")
            await model.coachSend("Ausgang lieber 200")
            let second = model.coachProposal
            let rOK = second?.pins["ausgang"] == .chf(200) && second?.pins["restaurants"] == .chf(300) && (second?.conversation.count ?? 0) == 2
            if !rOK { failures += 1 }
            lines.append("\(rOK ? "OK    " : "FEHLER") Antwort auf den Vorschlag passt ihn an: \(second?.conversation.last?.text ?? "–")")
            await model.coachSend("nur 800 sparen")
            let third = model.coachProposal
            let tOK = third?.intent.monthlyAmount == .chf(800) && (third?.conversation.count ?? 0) == 4
            if !tOK { failures += 1 }
            lines.append("\(tOK ? "OK    " : "FEHLER") Zweite Antwort: Sparrate \(third?.intent.monthlyAmount?.formatted() ?? "–")")
            try? await Task.sleep(for: .milliseconds(600))
            if let png = captureWindow(window) { try? png.write(to: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("app-coach-gespraech.png")) }
            model.coachProposal = nil
            // Zeitraum-Plan (Beispiel des Auftraggebers): Januar bis Mai, Einnahmen, Limit, Sonderbudgets, Rest sparen
            let periodText = "ich werde Januar bis Mai 3300CHF einnahmen haben. Ich will davon nur 1300CHF ausgeben (inkl. Miete und Krankenkasse etc). Dann Sonderbudget in diesen 4 Monaten: fürs Auto CHF800, für Skifahre (also Ferien) CHF 400, Für Tunesien-Ferien CHF 1000, für London CHF 1000 (ferien). Den rest des Geldes der übrig bleibt (in diesen4 monaten je 1200chf pro monat will ich sparen)!"
            await model.coachSend(periodText)
            let pp = model.coachProposal
            let pOK = pp?.isPeriod == true && pp?.period?.months == 5 && pp?.intent.specials.count == 4 && pp?.period?.income == .chf(3300)
            if !pOK { failures += 1 }
            lines.append("\(pOK ? "OK    " : "FEHLER") Zeitraum-Plan: \(pp?.understood.joined(separator: ", ") ?? "kein Vorschlag")")
            if let r = pp?.period {
                lines.append("       pro Monat: Einnahmen \(r.income.formatted()), laufend \(r.regularAfter.formatted()), Sonderbudgets \(r.specialsPerMonth.formatted()), Sparen \(r.savingsPerMonth.formatted())")
                lines.append(contentsOf: r.notes.map { "       Hinweis: \($0)" })
            }
            await model.coachSend("London 800")
            let london = model.coachProposal?.intent.specials.first { $0.name == "London" }
            let lOK = london?.amount == .chf(800) && london?.categoryID == "ferien" && model.coachProposal?.intent.specials.count == 4
            if !lOK { failures += 1 }
            lines.append("\(lOK ? "OK    " : "FEHLER") Antwort „London 800“ ändert nur dieses Sonderbudget")
            let fixedBefore = model.coachProposal?.period?.fixedTotal
            await model.coachSend("Parkplatz 0")
            let parkOK = model.coachProposal?.intent.categoryAmounts["parkplatz"] == .chf(0)
                && (model.coachProposal?.period?.fixedTotal ?? .chf(1_000_000)) <= (fixedBefore ?? .chf(0))
            if !parkOK { failures += 1 }
            lines.append("\(parkOK ? "OK    " : "FEHLER") Antwort „Parkplatz 0“: fix \(fixedBefore?.formatted() ?? "–") → \(model.coachProposal?.period?.fixedTotal.formatted() ?? "–")")
            try? await Task.sleep(for: .milliseconds(600))
            if let png = captureWindow(window) { try? png.write(to: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("app-coach-zeitraum.png")) }
            model.adjustCoachPeriod(months: 4)
            let mOK = model.coachProposal?.period?.months == 4 && model.coachProposal?.periodTo == YearMonth(model.coachProposal?.periodFrom?.year ?? 0, 4)
            if !mOK { failures += 1 }
            lines.append("\(mOK ? "OK    " : "FEHLER") Mit 4 Monaten rechnen → \(model.coachProposal?.periodTo?.displayName ?? "–")")
            // Rückfrage darf den Plan nicht verändern – nur die Regel für den Rest
            let beforeReply = model.coachProposal
            await model.coachSend("perfekt genau, und dann ende april wenn geld übrig in den sonderbudgets wird das zurück ins allg. gegeben")
            let afterReply = model.coachProposal
            let rOK2 = afterReply?.intent.specialLeftover == .release && afterReply?.isPeriod == true
                && afterReply?.intent.specials == beforeReply?.intent.specials && afterReply?.intent.spendingCap == beforeReply?.intent.spendingCap
                && afterReply?.target == nil && afterReply?.period?.months == 4
            if !rOK2 { failures += 1 }
            lines.append("\(rOK2 ? "OK    " : "FEHLER") Rückfrage zum Rest ändert nur die Regel: \(afterReply?.conversation.last?.text ?? "–")")
            await model.coachSend("perfekt danke")
            let ackOK = model.coachProposal?.period?.months == 4 && ((model.coachProposal?.conversation.last?.text.contains("Übernehmen") ?? false) || (model.coachProposal?.conversation.last?.text.contains("aufgehen") ?? false))
            if !ackOK { failures += 1 }
            lines.append("\(ackOK ? "OK    " : "FEHLER") Zustimmung ändert nichts: \(model.coachProposal?.conversation.last?.text ?? "–")")
            // Übernehmen → Sonderbudgets gemerkt, Ansparen an; Ende April: Rest zurück
            if let p = model.coachProposal, let to = p.periodTo, let from = p.periodFrom {
                let before = model.spendingBudgets(from)
                let incomeBefore = model.budgetReport(from).plannedIncome
                model.acceptCoach(p)
                // Übernommen = gespeichert: Januar zeigt den Plan, Mai wieder das alte Budget
                let jan = model.spendingBudgets(from)
                let may = model.spendingBudgets(to.next)
                let saveOK = jan != before && model.budgetReport(from).plannedIncome == .chf(3300) && may == before
                    && model.budgetReport(to.next).plannedIncome == incomeBefore && model.coachNotice != nil
                if !saveOK { failures += 1 }
                lines.append("\(saveOK ? "OK    " : "FEHLER") Übernommen und gespeichert: \(from.displayName) Ferien \(jan["ferien"]?.formatted() ?? "–"), Lebensmittel \(jan["lebensmittel"]?.formatted() ?? "–"), Einnahmen \(model.budgetReport(from).plannedIncome.formatted()); \(to.next.displayName) wieder wie vorher")
                // Plan aufheben → alles wie vorher; erneut übernehmen
                if let plan = model.settings.specialPlans.last {
                    model.removePeriodPlan(plan)
                    let undoOK = model.spendingBudgets(from) == before && model.budgetReport(from).plannedIncome == incomeBefore
                    if !undoOK { failures += 1 }
                    lines.append("\(undoOK ? "OK    " : "FEHLER") Plan aufheben stellt das Budget wieder her")
                }
                // Zweimal übernehmen (z. B. erst 4, dann 3 Monate) ersetzt den alten Plan statt ihn zu überlagern
                var shorter = p.intent
                shorter.periodTo = from.adding(2)
                model.acceptCoach(model.makeCoachProposal(request: p.request, intent: shorter, usedAI: false))
                model.acceptCoach(p)
                let replaceOK = model.settings.specialPlans.filter { !$0.resolved && $0.overlaps(from, to) }.count == 1
                    && model.spendingBudgets(to.next) == before && model.spendingBudgets(to) == jan
                if !replaceOK { failures += 1 }
                lines.append("\(replaceOK ? "OK    " : "FEHLER") Neuer Plan ersetzt den alten (ein Plan aktiv, \(to.displayName) wie geplant, \(to.next.displayName) wie vorher)")
                let plan = model.settings.specialPlans.last
                let own = model.settings.budgetSpecials.filter { $0.planID == plan?.id }
                let ferienJan = model.envelope(from).line("ferien")
                let ferienAfter = model.envelope(to.next).line("ferien")
                let accOK = plan?.leftover == .release && plan?.to == to && own.count == 4
                    && ferienJan?.accumulates == true && (ferienJan?.special.isPositive ?? false)
                    && (ferienAfter?.special.isZero ?? true)
                if !accOK { failures += 1 }
                lines.append("\(accOK ? "OK    " : "FEHLER") Plan übernommen: \(own.count) Sonderbudgets bis \(to.displayName), Ferien \(from.displayName) +\(ferienJan?.special.formatted(fractionDigits: 0) ?? "–") und angespart, Rest-Regel \(plan?.leftover.rawValue ?? "–")")
                if let plan {
                    let done = model.resolveSpecialPlan(plan, month: to, policy: .release)
                    let resOK = model.settings.specialPlans.first { $0.id == plan.id }?.resolved == true
                        && model.settings.budgetSpecials.filter { $0.planID == plan.id }.allSatisfy(\.resolved)
                    if !resOK { failures += 1 }
                    lines.append("\(resOK ? "OK    " : "FEHLER") Ende \(to.displayName): " + done.joined(separator: "; "))
                }
            }
            model.coachProposal = nil
            // Budget 2.0: Gültigkeit (nur Monat / ab Monat / Zeitraum), Rückgängig, Sonderbudget, Geld verschieben, Einnahmen
            let two = await budgetTwoSelfTest(model, window: window, folder: URL(fileURLWithPath: path).deletingLastPathComponent())
            lines.append(contentsOf: two.lines)
            failures += two.failures
            lines.append("Seitenleiste: GmbH \(model.isSectionInUse(.company) ? "sichtbar" : "ausgeblendet"), Darlehen \(model.isSectionInUse(.loans) ? "sichtbar" : "ausgeblendet")")
        }
        lines.append(failures == 0 ? "ERGEBNIS: BESTANDEN" : "ERGEBNIS: \(failures) FEHLER")

        // 3) Live-Kurse (Information, kein Pflichtkriterium: hängt von externen Diensten ab)
        lines.append("")
        lines.append("--- Live-Kurse ---")
        for _ in 0..<120 where model.isRefreshingMarket { try? await Task.sleep(for: .milliseconds(500)) }
        lines.append("Automatische Aktualisierung beim Start: \(model.marketStatus ?? "keine")")
        await model.refreshMarketData(manual: true)
        lines.append(model.marketStatus ?? "kein Status")
        lines.append(contentsOf: model.marketProblems.map { "Hinweis: \($0)" })
        for sec in model.securities {
            if let q = model.quotes.filter({ $0.securityID == sec.id }).max(by: { $0.recordedAt < $1.recordedAt }) {
                lines.append("\(sec.symbol ?? "-"): \(q.currency) \(q.price) per \(q.date.swissFormatted) (\(q.source))")
            }
        }
        for r in model.fxRates { lines.append("FX 1 \(r.currency) = \(r.rate) \(model.base) (\(r.source), \(r.date.swissFormatted))") }
        if let saxo = model.accounts.first(where: { $0.type == .brokerage }), let live = model.liveValuation(of: saxo) {
            lines.append("Live-Depotwert: \(live.value.formatted()) (\(live.priced)/\(live.total) Positionen mit Kurs)")
        }
        lines.append("Handelsplätze für IE00BK5BQT80 (Yahoo + OpenFIGI):")
        for l in await model.searchListings("IE00BK5BQT80") {
            lines.append("  \(l.symbol) · \(l.exchange) · \(l.currency ?? "?") \(l.price.map { "\($0)" } ?? "–") · \(l.typeLabel) · \(l.sources.joined(separator: "+"))")
        }
        lines.append("Protokoll der Internetzugriffe:")
        for r in model.externalRequests().prefix(20) { lines.append("  \(r.host)\(r.path) – \(r.purpose) – \(r.status)") }

        // 3b) Ende-November-Szenario: Kreditkarte mit teuren Ferien + Bankauszug mit Kartenabbuchung
        lines.append("")
        lines.append("--- Szenario Ende November ---")
        let nov = await novemberScenario()
        lines.append(contentsOf: nov.lines)
        failures += nov.failures

        // 3c) Import-Durchsicht: Gutschein (Poinz), Geld an/von Person, Notiz deuten
        lines.append("")
        lines.append("--- Import-Durchsicht ---")
        let walk = await walkthroughScenario(snapshotFolder: URL(fileURLWithPath: path).deletingLastPathComponent())
        lines.append(contentsOf: walk.lines)
        failures += walk.failures

        // 3d) Einrichtung mit eigenen Konten: Zuordnung der Auszüge und Umbuchungen
        lines.append("")
        lines.append("--- Einrichtung mit eigenen Konten ---")
        let setup = await setupScenario(snapshotFolder: URL(fileURLWithPath: path).deletingLastPathComponent())
        lines.append(contentsOf: setup.lines)
        failures += setup.failures

        // 4) Automatischer Dokumentimport (leere Datenbank, Testdokumente)
        lines.append("")
        lines.append("--- Automatischer Import ---")
        let autoReport = await autoImportCheck()
        lines.append(contentsOf: autoReport.lines)
        failures += autoReport.failures
        lines.append(failures == 0 ? "ERGEBNIS GESAMT: BESTANDEN" : "ERGEBNIS GESAMT: \(failures) FEHLER")

        // 5) Bildschirmfotos der laufenden App (inkl. Werkzeugleiste)
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        window.setContentSize(NSSize(width: 1440, height: 960))
        for section in AppSection.allCases {
            model.selection = section
            try? await Task.sleep(for: .milliseconds(900))
            if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-\(section.rawValue).png")) }
            if section == .dashboard || section == .investments, let png = captureLayers(window) {
                try? png.write(to: folder.appendingPathComponent("app-\(section.rawValue)-ebenen.png"))
            }
        }
        // Fenstergrössen: klein (halber Laptop-Bildschirm), mittel, gross – zeigt, ob sich der Inhalt anpasst
        for (w, h, name) in [(CGFloat(980), CGFloat(660), "klein"), (1280, 800, "mittel"), (1680, 1050, "gross")] {
            window.setContentSize(NSSize(width: w, height: h))
            try? await Task.sleep(for: .milliseconds(400))
            lines.append("Fenster \(name): \(Int(window.contentView?.bounds.width ?? 0))×\(Int(window.contentView?.bounds.height ?? 0))")
            for section in [AppSection.dashboard, .accounts, .investments, .budget, .transactions, .importDocs, .review, .settings, .netWorth, .pillar3a] {
                model.selection = section
                try? await Task.sleep(for: .milliseconds(700))
                if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("groesse-\(name)-\(section.rawValue).png")) }
            }
        }
        window.setContentSize(NSSize(width: 1440, height: 960))
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        for section in [AppSection.dashboard, .budget] {
            model.selection = section
            try? await Task.sleep(for: .milliseconds(900))
            if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-\(section.rawValue)-dunkel.png")) }
        }
        finish(lines, path: path)
    }

    /// Budget 2.0 im laufenden Fenster: Gültigkeit, Rückgängig, Sonderbudgets, Geld verschieben, Einnahmen je Monat.
    static func budgetTwoSelfTest(_ model: AppModel, window: NSWindow, folder: URL) async -> (lines: [String], failures: Int) {
        var failures = 0
        var out: [String] = ["--- Budget 2.0 ---"]
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            out.append("\(ok ? "OK    " : "FEHLER") \(text)")
        }
        let now = model.today.yearMonth
        // Ausserhalb des Coach-Plans von vorhin prüfen (dessen Zeilen bleiben bestehen)
        let m = max(now, model.settings.specialPlans.map(\.to).max() ?? now).adding(2)
        let cat = "restaurants"
        func amount(_ month: YearMonth) -> Money? { model.budgetAmounts(month)[cat] }
        let before = amount(m), beforePrev = amount(m.previous), beforeNext = amount(m.next)
        // Nur ein Monat
        model.editBudget(categoryID: cat, amount: .chf(123), scope: .month(m))
        check(amount(m) == .chf(123) && amount(m.previous) == beforePrev && amount(m.next) == beforeNext,
              "Nur \(m.displayName): Restaurants 123, \(m.previous.displayName) und \(m.next.displayName) unverändert (\(beforeNext?.formatted(fractionDigits: 0) ?? "–"))")
        model.undoLastBudgetEdit()
        check(amount(m) == before && model.lastBudgetEdit == nil, "Rückgängig: wieder \(before?.formatted(fractionDigits: 0) ?? "kein Budget")")
        // Ab einem Monat
        model.editBudget(categoryID: cat, amount: .chf(200), scope: .from(m))
        check(amount(m) == .chf(200) && amount(m.adding(12)) == .chf(200) && amount(m.previous) == beforePrev,
              "Ab \(m.displayName): 200 auch in einem Jahr, \(m.previous.displayName) bleibt \(beforePrev?.formatted(fractionDigits: 0) ?? "–")")
        // Zeitraum mitten in der Ab-Änderung, danach wieder dauerhaft
        model.editBudget(categoryID: cat, amount: .chf(80), scope: .period(m.next, m.adding(2)))
        check(amount(m) == .chf(200) && amount(m.next) == .chf(80) && amount(m.adding(2)) == .chf(80) && amount(m.adding(3)) == .chf(200),
              "Zeitraum \(m.next.displayName) – \(m.adding(2).displayName): 80, davor und danach 200")
        model.editBudget(categoryID: cat, amount: .chf(250), scope: .from(m))
        check(amount(m) == .chf(250) && amount(m.next) == .chf(80) && amount(m.adding(3)) == .chf(250),
              "Neue Ab-Änderung lässt den späteren Zeitraum bestehen (\(m.next.displayName) weiterhin 80)")
        model.editBudget(categoryID: cat, amount: nil, scope: .period(m.next, m.adding(2)))
        check(amount(m.next) == .chf(0) && amount(m.adding(3)) == .chf(250), "Zeitraum ohne Budget: \(m.next.displayName) 0, danach 250")
        model.undoLastBudgetEdit()
        check(amount(m.next) == .chf(80), "Rückgängig: Zeitraum wieder 80")

        // Sonderbudget: verteilt, spart an, Rest-Regel am Ende
        let trip = BudgetSpecial(name: "Kleiderkauf Herbst", categoryID: "kleidung", total: .chf(900), from: now, to: now.adding(2), leftover: .release)
        model.saveSpecial(trip)
        let k0 = model.envelope(now).line("kleidung")
        let k1 = model.envelope(now.next).line("kleidung")
        let k3 = model.envelope(now.adding(3)).line("kleidung")
        let reportLine = model.budgetReport(now).lines.first { $0.categoryID == "kleidung" }
        check(k0?.special == .chf(300) && k0?.accumulates == true && k1?.carryIn == k0?.rest && (k3?.special ?? .zero(model.base)).isZero
              && reportLine?.budget == (model.budgetAmounts(now)["kleidung"] ?? .zero(model.base)) + .chf(300),
              "Sonderbudget 900 über 3 Monate: +300 pro Monat, wird angespart (\(now.next.displayName) Übertrag \(k1?.carryIn.formatted(fractionDigits: 0) ?? "–")), danach 0")
        let released = model.envelope(now.adding(3)).line("kleidung")?.carryIn ?? .zero(model.base)
        let endRest = model.envelope(now.adding(2)).line("kleidung")?.rest ?? .zero(model.base)
        model.resolveSpecial(trip, policy: .keep)
        let kept = model.envelope(now.adding(3)).line("kleidung")?.carryIn ?? .zero(model.base)
        let expected = max(Money.zero(model.base), min(endRest, Money.chf(900)))
        check(kept - released == expected,
              "Rest am Ende \(endRest.formatted(fractionDigits: 0)): „zurück ins Budget“ → Übertrag \(released.formatted(fractionDigits: 0)), „behalten“ → \(kept.formatted(fractionDigits: 0))")
        // Vorzeitig beenden: Zugeteiltes bleibt, Rest fällt weg
        let concert = BudgetSpecial(name: "Konzerte", categoryID: "ausgang", total: .chf(400), from: now, to: now.adding(3))
        model.saveSpecial(concert)
        model.endSpecial(concert, at: now.next, leftover: .release)
        let ended = model.settings.budgetSpecials.first { $0.id == concert.id }
        check(ended?.to == now.next && ended?.total == .chf(200) && ended?.resolved == true
              && (model.envelope(now.adding(2)).line("ausgang")?.special ?? .zero(model.base)).isZero,
              "Vorzeitig beendet: \(ended?.total.formatted(fractionDigits: 0) ?? "–") bis \(ended?.to.displayName ?? "–"), danach nichts mehr")
        model.deleteSpecial(concert)
        check(!model.settings.budgetSpecials.contains { $0.id == concert.id }, "Sonderbudget gelöscht")
        // Für die Bildschirmfotos: ein laufendes Sonderbudget mit offener Rest-Frage
        var shown = trip
        shown.resolved = false
        shown.leftover = .ask
        model.saveSpecial(shown)

        // Geld verschieben (nur diesen Monat)
        let a = model.envelope(now).line("restaurants")?.available ?? .zero(model.base)
        let b = model.envelope(now).line("lebensmittel")?.available ?? .zero(model.base)
        model.moveMoney(from: "restaurants", to: "lebensmittel", amount: .chf(50), month: now)
        let a2 = model.envelope(now).line("restaurants")?.available ?? .zero(model.base)
        let b2 = model.envelope(now).line("lebensmittel")?.available ?? .zero(model.base)
        check(a - a2 == .chf(50) && b2 - b == .chf(50), "Geld verschieben: Restaurants \(a.formatted(fractionDigits: 0)) → \(a2.formatted(fractionDigits: 0)), Lebensmittel \(b.formatted(fractionDigits: 0)) → \(b2.formatted(fractionDigits: 0))")

        // Einnahmen für einzelne Monate
        let i0 = m.adding(6)
        let incomeNormal = model.budgetReport(i0.adding(2)).plannedIncome
        model.setIncome(.chf(4200), from: i0, to: i0.next)
        check(model.budgetReport(i0).plannedIncome == .chf(4200) && model.budgetReport(i0.next).plannedIncome == .chf(4200)
              && model.budgetReport(i0.adding(2)).plannedIncome == incomeNormal,
              "Einnahmen \(i0.displayName) – \(i0.next.displayName): 4'200, danach wieder \(incomeNormal.formatted(fractionDigits: 0))")
        model.setIncome(nil, from: i0.next, to: i0.next)
        check(model.budgetReport(i0).plannedIncome == .chf(4200) && model.budgetReport(i0.next).plannedIncome == incomeNormal,
              "\(i0.next.displayName) wieder normales Einkommen, \(i0.displayName) bleibt 4'200")
        model.setIncome(nil, from: i0, to: i0)

        // Budget-Seite mit Sonderbudget und geöffneter Kategorie fotografieren
        let size = window.contentView?.bounds.size ?? NSSize(width: 1024, height: 700)
        window.setContentSize(NSSize(width: 1440, height: 960))
        model.coachNotice = nil
        model.selection = .budget
        model.budgetMonthRequest = now
        try? await Task.sleep(for: .milliseconds(900))
        if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-budget-sonderbudget.png")) }
        model.budgetFocus = "kleidung"
        try? await Task.sleep(for: .milliseconds(900))
        if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-budget-kategorie.png")) }
        // Schmales Fenster mit Details: Kopfzeile nur mit Symbolen
        window.setContentSize(NSSize(width: 1100, height: 760))
        try? await Task.sleep(for: .milliseconds(900))
        if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-budget-schmal.png")) }
        model.budgetFocus = nil
        window.setContentSize(size)
        return (out, failures)
    }

    static func walkthroughScenario(snapshotFolder: URL) async -> (lines: [String], failures: Int) {
        var lines: [String] = []
        var failures = 0
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") \(text)")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pfos-walk-\(UUID().uuidString)")
        let root = fm.temporaryDirectory.appendingPathComponent("pfos-walk-db-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let repo = try? FinanceRepository(rootDirectory: root) else { return (["FEHLER: Datenbank"], 1) }
        defer { repo.db.close(); try? fm.removeItem(at: root); try? fm.removeItem(at: dir) }
        try? repo.seedDefaultsIfNeeded()
        let model = AppModel(repository: repo)
        var st = model.settings
        st.marketDataEnabled = false
        st.aiImportEnabled = false
        st.onboardingCompleted = true
        try? repo.save(st)
        model.reload()
        let statement = dir.appendingPathComponent("UBS_November.txt")
        try? """
        UBS Switzerland AG
        Kontoauszug 01.11.2026 - 30.11.2026
        IBAN CH93 0076 2011 6238 5295 7 Privatkonto
        Saldovortrag 2'000.00
        02.11.2026 Lohn November Arbeitgeber AG 4'800.00 6'800.00
        05.11.2026 POINZ AG Gutschein 150.00 6'650.00
        08.11.2026 TWINT Senden an Lisa Muster 60.00 6'590.00
        10.11.2026 Migros Zuerich 45.00 6'545.00
        18.11.2026 TWINT Empfangen von Lisa Muster 60.00 6'605.00
        Schlusssaldo 6'605.00
        """.write(to: statement, atomically: true, encoding: .utf8)
        await model.autoImport([statement], refreshMarket: false)
        let batch = model.importRecords.first?.batchID
        check(batch != nil, "Import mit Buchungsstapel")
        model.openWalkthrough(batches: batch.map { [$0] } ?? [], title: "UBS_November.txt")
        check(model.walkthrough?.transactionIDs.count == 5, "Durchsicht enthält alle 5 Buchungen (\(model.walkthrough?.transactionIDs.count ?? 0))")
        func find(_ s: String) -> Transaction? { model.transactions.first { $0.displayText.contains(s) } }
        let poinz = find("POINZ"), twOut = find("Senden an Lisa"), twIn = find("Empfangen von Lisa")
        for t in model.transactions.sorted(by: { $0.bookingDate < $1.bookingDate }) {
            let s = model.baseSuggestion(for: t)
            lines.append("    \(t.bookingDate.swissFormatted) \(t.displayText) \(t.amount.formatted()) → \(s.kind.label) \(s.categoryID.map { model.categoryName($0) } ?? "") [\(s.source.rawValue)] \(t.person.map { "Person: \($0)" } ?? "")")
        }
        check(poinz?.reviewStatus == .needsReview && poinz?.openQuestions.contains { $0.type == .voucher } == true, "Poinz-Gutschein: wird nachgefragt (wofür?)")
        check(twOut?.person == "Lisa Muster" && twOut?.reviewStatus == .needsReview, "TWINT an Lisa: Person erkannt, wird nachgefragt")

        // Testbild der Durchsicht (vor den Entscheidungen)
        if let session = model.walkthrough {
            try? SnapshotRenderer.capture(ImportWalkthroughView(session: session).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                          size: NSSize(width: 1120, height: 780), appearance: .aqua)?
                .write(to: snapshotFolder.appendingPathComponent("import-durchsicht.png"))
            for (name, t) in [("poinz", poinz), ("person", twOut)] {
                guard let t else { continue }
                try? SnapshotRenderer.capture(ImportWalkthroughView(session: session, startAt: t.id).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                              size: NSSize(width: 1120, height: 780), appearance: .aqua)?
                    .write(to: snapshotFolder.appendingPathComponent("import-durchsicht-\(name).png"))
            }
        }

        // Notiz deuten (ohne KI, nachvollziehbare Regeln)
        if let p = poinz {
            let s = await model.interpretNote("Lebensmittelgutscheine für Migros", for: p)
            check(s?.kind == .expense && s?.categoryID == "lebensmittel", "Notiz „Lebensmittelgutscheine“ → Ausgabe · Lebensmittel")
            model.applyWalkDecision(p.id, kind: .expense, categoryID: "lebensmittel", person: nil, note: "Lebensmittelgutscheine", learn: true)
        }
        if let o = twOut { model.applyWalkDecision(o.id, kind: .personalAdvance, categoryID: nil, person: "Lisa Muster", note: "", learn: false) }
        let mid = model.personalNetWorth(at: LocalDate(year: 2026, month: 11, day: 12)!)
        check(mid.assets.first { $0.label == "Ausgelegt für andere" }?.amount == .chf(60), "Lisa schuldet 60 – im Vermögen als Guthaben")
        if let i = twIn.flatMap({ id in model.transactions.first { $0.id == id.id } }) {
            let s = model.baseSuggestion(for: i)
            lines.append("    Vorschlag für Rückzahlung: \(s.kind.label) – \(s.reason)")
            check(s.kind == .personalAdvanceRepaid && s.source == .pairing, "TWINT von Lisa → automatisch als Rückzahlung erkannt")
            model.applyWalkDecision(i.id, kind: s.kind, categoryID: nil, person: s.person, note: "", learn: false)
        }
        check(PersonalAdvanceLedger.open(model.transactions, asOf: LocalDate(year: 2026, month: 11, day: 30)!).isEmpty, "Nach Rückzahlung ausgeglichen")
        let s = model.monthSummary(YearMonth(2026, 11))
        lines.append("November: Einnahmen \(s.incomeEconomic.formatted()), Ausgaben \(s.expensesEconomic.formatted())")
        check(s.expensesByCategory["lebensmittel"] == .chf(195), "Lebensmittel = Gutschein 150 + Migros 45")
        check(s.incomeEconomic == .chf(4800), "Rückzahlung von Lisa ist keine Einnahme")

        // Gelernt: nächster Poinz-Kauf wird automatisch Lebensmittel
        let next = dir.appendingPathComponent("UBS_Dezember.txt")
        try? """
        UBS Switzerland AG
        Kontoauszug 01.12.2026 - 31.12.2026
        IBAN CH93 0076 2011 6238 5295 7 Privatkonto
        Saldovortrag 6'605.00
        03.12.2026 POINZ AG Gutschein 80.00 6'525.00
        Schlusssaldo 6'525.00
        """.write(to: next, atomically: true, encoding: .utf8)
        await model.autoImport([next], refreshMarket: false)
        let poinz2 = model.transactions.first { $0.displayText.contains("POINZ") && $0.bookingDate.month == 12 }
        check((poinz2?.categoryID ?? poinz2?.suggestedCategoryID) == "lebensmittel", "Gelernt: Poinz im Dezember → Lebensmittel")
        return (lines, failures)
    }

    static func novemberScenario() async -> (lines: [String], failures: Int) {
        var lines: [String] = []
        var failures = 0
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") \(text)")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pfos-nov-\(UUID().uuidString)")
        let root = fm.temporaryDirectory.appendingPathComponent("pfos-nov-db-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let repo = try? FinanceRepository(rootDirectory: root) else { return (["FEHLER: Datenbank"], 1) }
        defer { repo.db.close(); try? fm.removeItem(at: root); try? fm.removeItem(at: dir) }
        try? repo.seedDefaultsIfNeeded()
        let model = AppModel(repository: repo)
        var st = model.settings
        st.marketDataEnabled = false
        st.aiImportEnabled = false
        st.onboardingCompleted = true
        try? repo.save(st)
        model.reload()
        // Budget: Ferien 150 (ansparen), Lebensmittel 600
        for l in model.budgetLines { try? repo.delete(l) }
        try? repo.saveAll([BudgetLine(categoryID: "ferien", monthlyAmount: .chf(150), validFrom: YearMonth(2026, 1)),
                           BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(600), validFrom: YearMonth(2026, 1))])
        model.reload()
        let docs: [(String, String)] = [
            ("UBS_Oktober.txt", """
            UBS Switzerland AG
            Kontoauszug 01.10.2026 - 31.10.2026
            IBAN CH93 0076 2011 6238 5295 7 Privatkonto
            Saldovortrag 2'000.00
            02.10.2026 Lohn Oktober Arbeitgeber AG 4'800.00 6'800.00
            15.10.2026 Migros Zuerich 120.00 6'680.00
            Schlusssaldo 6'680.00
            """),
            ("Swisscard_November.txt", """
            Swisscard AECS GmbH
            Monatsrechnung vom 20.11.2026
            Kartennummer 3742 XXXXXX X1004
            Saldo letzte Rechnung 0.00
            03.11.2026 03.11.2026 SWISS INTERNATIONAL AIR LINES ZURICH 1'200.00
            05.11.2026 06.11.2026 BOOKING.COM HOTEL AMSTERDAM 380.00
            10.11.2026 11.11.2026 MIGROS ZUERICH 56.50
            Neuer Saldo 1'636.50
            """),
            ("UBS_November.txt", """
            UBS Switzerland AG
            Kontoauszug 01.11.2026 - 30.11.2026
            IBAN CH93 0076 2011 6238 5295 7 Privatkonto
            Saldovortrag 6'680.00
            02.11.2026 Lohn November Arbeitgeber AG 4'800.00 11'480.00
            25.11.2026 LSV Swisscard AECS GmbH 1'636.50 9'843.50
            Schlusssaldo 9'843.50
            """)
        ]
        for (name, text) in docs {
            let url = dir.appendingPathComponent(name)
            try? text.write(to: url, atomically: true, encoding: .utf8)
            await model.autoImport([url], refreshMarket: false)
        }
        // Benutzer bestätigt alle vorgeschlagenen Kategorien im Review-Center
        for t in model.reviewQueue where t.categoryID != nil || t.kind == .creditCardSettlement {
            var c = t
            c.reviewStatus = .confirmed
            model.update(c, reason: "Test: bestätigt")
        }
        model.reload()
        let novM = YearMonth(2026, 11)
        for t in model.transactions.filter({ $0.bookingDate.yearMonth == novM }).sorted(by: { $0.bookingDate < $1.bookingDate }) {
            lines.append("    \(t.bookingDate.swissFormatted) \(t.displayText) \(t.amount.formatted()) · \(t.kind.rawValue) · \(t.categoryID ?? "–") · \(t.reviewStatus.rawValue)")
        }
        let s = model.monthSummary(novM)
        lines.append("November: Einnahmen \(s.incomeEconomic.formatted()), Ausgaben \(s.expensesEconomic.formatted()), ungeprüft \(s.pendingReviewCount)")
        check(s.expensesEconomic == .chf(Decimal(string: "1636.50")!), "Ausgaben November = Kartenkäufe 1'636.50 (Abbuchung nicht doppelt)")
        check(s.incomeEconomic == .chf(4800), "Einnahmen November = Lohn 4'800")
        let lsv = model.transactions.first { $0.displayText.contains("LSV") }
        check(lsv?.kind == .creditCardSettlement, "Kartenabbuchung als Kreditkartenausgleich erkannt")
        check(lsv?.linkedAccountID == model.accounts.first { $0.type == .creditCard }?.id, "Abbuchung mit der Swisscard verknüpft")
        let envNov = model.envelope(novM)
        if let f = envNov.line("ferien") {
            lines.append("Ferien November: Übertrag \(f.carryIn.formatted()), Budget \(f.budget.formatted()), verfügbar \(f.available.formatted()), ausgegeben \(f.spent.formatted()), Rest \(f.rest.formatted())")
            lines.append("    Erklärung: \(model.explanation(f, month: novM) ?? "–")")
            check(f.carryIn == .chf(150), "Ferien: Oktober-Budget angespart (+150)")
            check(f.spent == .chf(1580), "Ferien: Flug + Hotel = 1'580")
            check(f.rest == .chf(-1280), "Ferien: Defizit −1'280 (150 + 150 − 1'580)")
        } else { check(false, "Ferien-Topf vorhanden") }
        let dec = model.envelope(novM.next).line("ferien")
        check(dec?.carryIn == .chf(-1280), "Defizit zieht in den Dezember mit")
        check(dec?.rest == .chf(-1130), "Dezember: −1'280 + 150 Budget = −1'130 (wird abgebaut)")
        if let card = model.accounts.first(where: { $0.type == .creditCard }) {
            let at20 = model.balances(at: LocalDate(year: 2026, month: 11, day: 20)!).first { $0.account.id == card.id }?.balance
            let at30 = model.balances(at: LocalDate(year: 2026, month: 11, day: 30)!).first { $0.account.id == card.id }?.balance
            lines.append("Kreditkartensaldo 20.11.: \(at20?.formatted() ?? "–"), 30.11.: \(at30?.formatted() ?? "–")")
            check(at20 == .chf(Decimal(string: "-1636.50")!), "Kartenschuld per Rechnung 20.11. = −1'636.50 (Schuld, nicht Guthaben)")
            check(at30?.isZero ?? false, "Nach Abbuchung am 25.11. ist die Karte ausgeglichen (0.00)")
        }
        check(!(model.transactions.first { $0.displayText.contains("SWISS") }?.displayText.contains("2026") ?? true), "Kein Datum im Buchungstext")
        let insights = model.insights(for: novM)
        for i in insights { lines.append("    Hinweis: \(i.title) – \(i.detail)") }
        check(insights.contains { $0.title.contains("Ferien") }, "Hinweis zum Ferien-Defizit erscheint")
        check(insights.contains { $0.title.contains("Kreditkartenabrechnung") }, "Hinweis: Kartenabbuchung zählt nicht doppelt")
        return (lines, failures)
    }

    /// Importiert typische Dokumente in eine leere Wegwerf-Datenbank und prüft Erkennung und Kontozuordnung.
    static func autoImportCheck() async -> (lines: [String], failures: Int) {
        var lines: [String] = []
        var failures = 0
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pfos-autoimport-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let root = fm.temporaryDirectory.appendingPathComponent("pfos-autoimport-db-\(UUID().uuidString)")
        guard let repo = try? FinanceRepository(rootDirectory: root) else { return (["FEHLER: Datenbank"], 1) }
        try? repo.seedDefaultsIfNeeded()
        let model = AppModel(repository: repo)
        var s = model.settings
        s.marketDataEnabled = false
        try? repo.save(s)
        model.reload()

        let docs: [(String, String)] = [
            ("Swisscard_Oktober.txt", """
            Swisscard AECS GmbH · Postfach · 8810 Horgen
            Monatsrechnung vom 25.10.2026
            Kartennummer 3742 XXXXXX X1004
            Saldo letzte Rechnung 812.40
            02.10.2026 03.10.2026 MIGROS ZUERICH 86.40
            05.10.2026 06.10.2026 BOOKING.COM AMSTERDAM EUR 120.00 0.9350 112.20
            10.10.2026 10.10.2026 IHRE ZAHLUNG - DANKE 812.40-
            14.10.2026 15.10.2026 SBB CFF FFS 58.00
            Neuer Saldo 256.60
            """),
            ("UBS_Kontoauszug.txt", """
            UBS Switzerland AG
            Kontoauszug 01.10.2026 - 31.10.2026
            IBAN CH93 0076 2011 6238 5295 7 Privatkonto
            Saldovortrag 5'000.00
            03.10.2026 SWICA Krankenversicherung 500.00 4'500.00
            25.10.2026 Lohn Oktober Arbeitgeber AG 4'430.77 8'930.77
            Schlusssaldo 8'930.77
            """),
            ("SaxoTraderGO_Positions_2026-10-31.csv", """
            Instrument;ISIN;Anzahl;Kurs;Marktwert;Währung
            Vanguard FTSE All-World;IE00BK5BQT80;120;118.34;14200.80;CHF
            iShares Core SPI;CH0237935652;40;165.10;6604.00;CHF
            """),
            ("frankly_Vermoegensausweis.txt", """
            frankly Vorsorge · Zürcher Kantonalbank
            Vermögensausweis Säule 3a per 30.09.2026
            Vorsorgekonto Nr. 1100-5521.889
            Vorsorgeguthaben CHF 15'512.40
            """),
            ("Jahresrechnung_2025.txt", """
            Muster Consulting GmbH, Zürich
            Jahresrechnung 2025 – Bilanz per 31.12.2025
            Aktiven
            Flüssige Mittel 45'230
            Forderungen aus Lieferungen 12'500
            Total Aktiven 61'930
            Passiven
            Darlehen Gesellschafter 20'000
            Total Eigenkapital 30'500
            Erfolgsrechnung 2025
            Nettoerlöse 148'000
            Jahresgewinn 12'400
            """),
            ("Schuldschein.txt", """
            Schuldschein
            Darlehensgeber: Tim Muster
            Darlehensnehmer: Muster Consulting GmbH
            Darlehensbetrag CHF 20'000.00, Zins 1.5 % p.a., ausbezahlt am 15.01.2026
            """),
            ("Swisscard_November.txt", """
            Swisscard AECS GmbH
            Monatsrechnung vom 25.11.2026
            Kartennummer 3742 XXXXXX X1004
            03.11.2026 04.11.2026 COOP ZUERICH 42.10
            08.11.2026 09.11.2026 SPOTIFY 12.95
            """)
        ]
        for (name, text) in docs {
            let url = dir.appendingPathComponent(name)
            try? text.write(to: url, atomically: true, encoding: .utf8)
            await model.autoImport([url], refreshMarket: false)
        }
        model.reload()
        for r in model.importRecords.reversed() {
            let account = r.accountID.flatMap { model.account($0) }?.name ?? "–"
            lines.append("\(r.fileName): \(r.kind.label) · \(r.institutionName ?? "?") · Konto: \(account)\(r.accountCreated ? " (neu)" : "") · übernommen \(r.imported), Duplikate \(r.skippedDuplicates), Review \(r.toReview)")
            for n in r.notices { lines.append("    Hinweis: \(n)") }
        }
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") \(text)")
        }
        let cards = model.accounts.filter { $0.type == .creditCard }
        check(cards.count == 1, "Genau eine Kreditkarte angelegt (\(cards.map(\.name).joined(separator: ", ")))")
        check(cards.first.map { c in model.transactions.filter { $0.accountID == c.id }.count == 6 } ?? false,
              "Beide Swisscard-Rechnungen auf derselben Karte (6 Buchungen)")
        check(model.accounts.contains { $0.type == .checking && $0.normalizedIBAN == "CH9300762011623852957" }, "UBS-Konto mit IBAN angelegt")
        check(model.accounts.contains { $0.type == .brokerage && $0.name.contains("Saxo") }, "Saxo-Depot angelegt")
        check(model.positionSnapshots.contains { $0.positions.count == 2 }, "2 Saxo-Positionen übernommen (CSV)")
        check(model.accounts.contains { $0.type == .pillar3a && $0.name.contains("frankly") }, "frankly Säule 3a angelegt")
        check(model.snapshots.contains { $0.balance == .chf(Decimal(string: "15512.40")!) }, "3a-Stand 15'512.40 übernommen")
        check(model.companies.first?.name == "Muster Consulting GmbH", "GmbH aus Abschluss erkannt")
        check(model.statements.first?.cash == .chf(45230), "Bilanzwert Flüssige Mittel übernommen")
        check(model.loans.first?.principal == .chf(20000), "Schuldschein 20'000 erfasst")
        let swisscardExpenses = model.transactions.filter { t in cards.contains { $0.id == t.accountID } && t.amount.isNegative }.count
        check(swisscardExpenses == 5, "Kartenkäufe als Ausgaben, Zahlung als Eingang (\(swisscardExpenses) Ausgaben)")
        // Erneuter Import derselben Datei → nichts doppelt
        await model.autoImport([dir.appendingPathComponent("Swisscard_Oktober.txt")], refreshMarket: false)
        check(model.transactions.filter { t in cards.contains { $0.id == t.accountID } }.count == 6, "Erneuter Import erzeugt keine Duplikate")
        // Rückgängig
        if let rec = model.importRecords.first(where: { $0.fileName == "Swisscard_November.txt" }) {
            model.undoImport(rec)
            check(model.transactions.filter { t in cards.contains { $0.id == t.accountID } }.count == 4, "Rückgängig entfernt die Buchungen des Imports")
        }

        // --- Echte PDF-Dateien mit Tabellenspalten (wie von einer Bank gedruckt) ---
        lines.append("")
        lines.append("--- PDF mit Spalten, Fortsetzung, Depot-PDF ---")
        let col: (date: CGFloat, text: CGFloat, debitEnd: CGFloat, creditEnd: CGFloat, valuta: CGFloat, balanceEnd: CGFloat) = (40, 100, 360, 440, 460, 555)
        func statementPDF(_ name: String, period: String, opening: String, rows: [(String, String, String?, String?, String)], closing: String) -> URL {
            var items: [PDFItem] = [
                .init("UBS Switzerland AG", 40, 790, bold: true),
                .init("Kontoauszug \(period)", 40, 770),
                .init("IBAN CH56 0483 5012 3456 7800 9   Privatkonto Tim Muster", 40, 755),
                .init("Saldovortrag", 40, 725), .init(opening, col.balanceEnd, 725, right: true),
                .init("Datum", col.date, 705, bold: true), .init("Text", col.text, 705, bold: true),
                .init("Belastung", 320, 705, bold: true), .init("Gutschrift", 400, 705, bold: true),
                .init("Valuta", col.valuta, 705, bold: true), .init("Saldo", 525, 705, bold: true)
            ]
            var y: CGFloat = 688
            for r in rows {
                items.append(.init(r.0, col.date, y))
                items.append(.init(r.1, col.text, y))
                if let d = r.2 { items.append(.init(d, col.debitEnd, y, right: true)) }
                if let c = r.3 { items.append(.init(c, col.creditEnd, y, right: true)) }
                items.append(.init(r.0, col.valuta, y))
                items.append(.init(r.4, col.balanceEnd, y, right: true))
                y -= 16
            }
            items.append(.init("Schlusssaldo", 40, y - 10, bold: true))
            items.append(.init(closing, col.balanceEnd, y - 10, right: true))
            let url = dir.appendingPathComponent(name)
            makePDF(items, to: url)
            return url
        }
        let oct = statementPDF("UBS_Oktober.pdf", period: "01.10.2026 - 31.10.2026", opening: "5'000.00",
                               rows: [("03.10.2026", "SWICA Krankenversicherung", "500.00", nil, "4'500.00"),
                                      ("25.10.2026", "Lohn Oktober Arbeitgeber AG", nil, "4'430.77", "8'930.77")], closing: "8'930.77")
        let nov = statementPDF("UBS_November.pdf", period: "01.11.2026 - 30.11.2026", opening: "8'930.77",
                               rows: [("02.11.2026", "Migros Zuerich", "120.00", nil, "8'810.77")], closing: "8'810.77")
        let saxoItems: [PDFItem] = [
            .init("Saxo Bank (Schweiz) AG", 40, 790, bold: true),
            .init("Portfolio-Auszug per 31.10.2026", 40, 770),
            .init("Account ID: 8764521", 40, 755),
            .init("Instrument", 40, 720, bold: true), .init("Symbol", 210, 720, bold: true), .init("ISIN", 275, 720, bold: true),
            .init("Anzahl", 360, 720, bold: true), .init("Kurs", 425, 720, bold: true), .init("Marktwert CHF", 490, 720, bold: true),
            .init("Vanguard FTSE All-World UCITS ETF", 40, 703), .init("VWRL:xswx", 210, 703), .init("IE00BK5BQT80", 275, 703),
            .init("120", 395, 703, right: true), .init("118.34", 460, 703, right: true), .init("14'200.80", 555, 703, right: true),
            .init("iShares Core SPI ETF", 40, 687), .init("CHSPI:xswx", 210, 687), .init("CH0237935652", 275, 687),
            .init("40", 395, 687, right: true), .init("165.10", 460, 687, right: true), .init("6'604.00", 555, 687, right: true),
            .init("Cash", 40, 665), .init("1'613.55", 555, 665, right: true),
            .init("Total Portfolio CHF", 40, 645, bold: true), .init("22'418.35", 555, 645, right: true)
        ]
        let saxoPDF = dir.appendingPathComponent("Saxo_Portfolio_Oktober.pdf")
        makePDF(saxoItems, to: saxoPDF)
        // Diagnose: Was liest die App aus den PDFs?
        for url in [oct, saxoPDF] {
            lines.append("Text aus \(url.lastPathComponent) – \(PDFTextExtractor.diagnose(url).joined(separator: "; ")):")
            if case .text(let pdfLines, _, _, _)? = try? DocumentReader.read(url) {
                for l in pdfLines.prefix(16) { lines.append("    |\(l)") }
            } else { lines.append("    (nicht lesbar)") }
        }
        for url in [nov, oct, saxoPDF] {   // bewusst in „falscher“ Reihenfolge: November vor Oktober
            await model.autoImport([url], refreshMarket: false)
        }
        model.reload()
        for r in model.importRecords.filter({ $0.fileName.hasSuffix(".pdf") }).reversed() {
            lines.append("\(r.fileName): \(r.kind.label) · Konto: \(r.accountID.flatMap { model.account($0) }?.name ?? "–") · übernommen \(r.imported)")
            for n in r.notices { lines.append("    \(n)") }
        }
        let ubs2 = model.accounts.first { $0.normalizedIBAN == "CH5604835012345678009" }
        check(ubs2 != nil, "PDF: UBS-Konto über IBAN erkannt und angelegt")
        let ubsTx = model.transactions.filter { $0.accountID == ubs2?.id }.sorted { $0.bookingDate < $1.bookingDate }
        check(ubsTx.map(\.amount) == [.chf(-500), .chf(Decimal(string: "4430.77")!), .chf(-120)],
              "PDF-Spalten: Belastung/Gutschrift richtig (\(ubsTx.map { $0.amount.formatted() }.joined(separator: ", ")))")
        let octRecord = model.importRecords.first { $0.fileName == "UBS_Oktober.pdf" }
        let novRecord = model.importRecords.first { $0.fileName == "UBS_November.pdf" }
        check(novRecord?.continuity == .first && octRecord?.continuity == .earlier,
              "Reihenfolge egal: November zuerst = Start, Oktober danach = älterer Auszug (\(novRecord?.continuity?.rawValue ?? "-"), \(octRecord?.continuity?.rawValue ?? "-"))")
        if let account = ubs2 {
            let balance = BalanceEngine.balance(of: account, at: LocalDate(iso: "2026-11-30")!, snapshots: model.snapshots, transactions: model.transactions)
            check(balance.balance == .chf(Decimal(string: "8810.77")!), "Saldo Ende November stimmt (\(balance.balance.formatted()))")
            let early = BalanceEngine.balance(of: account, at: LocalDate(iso: "2026-10-02")!, snapshots: model.snapshots, transactions: model.transactions)
            check(early.balance == .chf(5000), "Anfangswert aus ältestem Auszug: \(early.balance.formatted()) am 02.10.")
        }
        check(model.accounts.filter { $0.type == .brokerage }.count == 1, "Saxo-PDF aktualisiert dasselbe Depot wie der CSV-Export")
        // Gleicher Stichtag wie der CSV-Export: der neuere Auszug (PDF) gilt
        let pdfPositions = model.positionSnapshots.filter { $0.date == LocalDate(iso: "2026-10-31") }
            .max { ($0.editSequence ?? 0) < ($1.editSequence ?? 0) }
        check(pdfPositions?.positions.filter { $0.securityID != nil }.count == 2, "Saxo-PDF: 2 Positionen gelesen")
        check(pdfPositions?.positions.contains { $0.name == "Liquidität" && $0.marketValue == .chf(Decimal(string: "1613.55")!) } == true, "Saxo-PDF: Liquidität 1'613.55")
        check(model.securities.contains { $0.symbol == "VWRL.SW" }, "Saxo-Kürzel VWRL:xswx → Ticker VWRL.SW")

        // --- Kontostand-Zeilen ---
        lines.append("")
        lines.append("--- Kontostände ---")
        let raiffeisen = dir.appendingPathComponent("Raiffeisen_Export.csv")
        try? """
        Datum;Text;Betrag
        02.11.2026;Migros Zürich;-120.00
        03.11.2026;Coop Pronto;-15.50
        04.11.2026;Kontostand per 04.11.2026;1915.21
        """.write(to: raiffeisen, atomically: true, encoding: .utf8)
        await model.autoImport([raiffeisen], refreshMarket: false)
        let rec = model.importRecords.first { $0.fileName == "Raiffeisen_Export.csv" }
        let raiAccount = rec?.accountID.flatMap { model.account($0) }
        let raiTx = model.transactions.filter { $0.accountID == raiAccount?.id }
        check(raiTx.count == 2 && !raiTx.contains { $0.displayText.contains("Kontostand") }, "Kontostand-Zeile nicht als Buchung eingelesen (\(raiTx.count) Buchungen)")
        check(model.snapshots.contains { $0.accountID == raiAccount?.id && $0.balance == .chf(Decimal(string: "1915.21")!) }, "Kontostand 1'915.21 als Stand gespeichert")
        if let acc = raiAccount {
            // Altlast nachstellen: Kontostand als Einnahme gespeichert → Reparatur
            var wrong = Transaction(accountID: acc.id, bookingDate: LocalDate(iso: "2026-10-31")!, amount: .chf(Decimal(string: "2035.21")!),
                                    counterparty: "Kontostand per 31.10.2026", purpose: "Kontostand per 31.10.2026", kind: .income,
                                    importBatchID: UUID())
            wrong.reviewStatus = .needsReview
            try? repo.updateTransaction(wrong, reason: "Testfall Altlast", actor: "Test")
            model.reload()
            model.repairBalanceLinesImportedAsTransactions()
            check(!model.transactions.contains { $0.id == wrong.id }, "Alte falsch eingelesene Kontostand-Zeile automatisch korrigiert")
            model.setBalance(acc, date: LocalDate(iso: "2026-11-05")!, balance: .chf(2000))
            check(BalanceEngine.balance(of: acc, at: LocalDate(iso: "2026-11-05")!, snapshots: model.snapshots, transactions: model.transactions).balance == .chf(2000),
                  "Kontostand manuell erfasst: CHF 2'000")
        }
        check(model.portfolioAccounts.allSatisfy { $0.type == .brokerage }, "Säule 3a erscheint nicht unter Investments")

        // --- Bildschirmfoto aus einer Banking-App (Texterkennung) ---
        lines.append("")
        lines.append("--- Bildschirmfoto, Jahresabschluss, GmbH-Quartal ---")
        let shot = dir.appendingPathComponent("IMG_Banking.png")
        makeScreenshot(rows: [("Privatkonto", nil, false), ("Kontostand CHF 3'210.55", nil, true), ("Heute", nil, true),
                              ("Migros Zürich", "−23.40", false), ("Gestern", nil, true), ("Lohn November Arbeitgeber", "+4'430.77", false),
                              ("Mo., 3. November", nil, true), ("SBB Mobile Ticket", "−58.00", false)], to: shot)
        let txBefore = Set(model.transactions.map(\.id))
        await model.autoImport([shot], refreshMarket: false)
        let shotRec = model.importRecords.first { $0.fileName == "IMG_Banking.png" }
        let newTx = model.transactions.filter { !txBefore.contains($0.id) }
        lines.append("Bildschirmfoto: \(shotRec?.notices.joined(separator: " | ") ?? "kein Ergebnis")")
        for t in newTx { lines.append("    \(t.bookingDate.swissFormatted) \(t.displayText) \(t.amount.formatted())") }
        check(newTx.count >= 3, "Bildschirmfoto: \(newTx.count) Buchungen gelesen")
        check(newTx.contains { $0.displayText.contains("Migros") && $0.amount.isNegative } && newTx.contains { $0.displayText.contains("Lohn") && $0.amount.isPositive },
              "Bildschirmfoto: Ausgabe negativ, Lohn positiv")
        check(!newTx.contains { $0.displayText.contains("Kontostand") }, "Bildschirmfoto: Kontostand nicht als Buchung")

        // --- Jahresbescheinigung ---
        let saldo = dir.appendingPathComponent("UBS_Saldobestaetigung_2025.txt")
        try? "UBS Switzerland AG\nSaldobestätigung per 31.12.2025\nIBAN CH93 0076 2011 6238 5295 7 Privatkonto\nSaldo per 31.12.2025   4'500.00\n".write(to: saldo, atomically: true, encoding: .utf8)
        await model.autoImport([saldo], refreshMarket: false)
        let closing = model.yearClosings.first { $0.year == 2025 }
        lines.append("Jahresabschluss: \(model.importRecords.first { $0.fileName == saldo.lastPathComponent }?.notices.first ?? "–")")
        check(closing?.statementBalance == .chf(4500), "Jahresbescheinigung erkannt: Konto für 2025 abgeschlossen (CHF 4'500)")

        // --- GmbH-Quartalsabschluss ---
        let q3 = dir.appendingPathComponent("Zwischenabschluss_Q3_2026.txt")
        try? "Muster Consulting GmbH\nZwischenabschluss per 30.09.2026\nBilanz\nAktiven\nFlüssige Mittel 52'000\nTotal Aktiven 70'000\nPassiven\nDarlehen Gesellschafter 20'000\nTotal Eigenkapital 50'000\nErfolgsrechnung\n".write(to: q3, atomically: true, encoding: .utf8)
        await model.autoImport([q3], refreshMarket: false)
        let nwNow = model.personalNetWorth(at: model.today)
        lines.append("GmbH: \(model.importRecords.first { $0.fileName == q3.lastPathComponent }?.notices.first ?? "–")")
        check(nwNow.participationIncluded && nwNow.participationValue == .chf(50000), "GmbH-Anteile im Privatvermögen: \(nwNow.participationValue?.formatted() ?? "–")")

        // --- Budget-Töpfe: Übertrag und Heilen ---
        lines.append("")
        lines.append("--- Budget-Töpfe ---")
        let thisMonth = model.today.yearMonth
        // Wie in der Einrichtung: Überträge beginnen im Startmonat (Vormonat) – nicht bei den ältesten Testdaten
        var startSettings = model.settings
        startSettings.envelopeStart = thisMonth.previous
        model.saveSettings(startSettings)
        model.setBudget(categoryID: "ausgang", amount: .chf(10), from: thisMonth.previous)
        if let acc = model.accounts.first(where: { $0.type == .checking }) {
            var out = Transaction(accountID: acc.id, bookingDate: thisMonth.previous.firstDay.adding(days: 2), amount: .chf(-90),
                                  counterparty: "Bar Testfall", purpose: "Ausgang", kind: .expense, categoryID: "ausgang")
            out.reviewStatus = .confirmed
            try? repo.updateTransaction(out, reason: "Test", actor: "Test")
            model.reload()
        }
        let before = model.envelope(thisMonth).line("ausgang")
        lines.append("Ausgang: Übertrag \(before?.carryIn.formatted() ?? "–"), verfügbar \(before?.available.formatted() ?? "–")")
        check((before?.carryIn ?? .zero()).isNegative, "Überzogener Topf zieht als Defizit in den neuen Monat")
        if let deficit = before?.carryIn.magnitude {
            model.allocate(BudgetAllocation(month: thisMonth.previous, categoryID: "ausgang", amount: deficit, source: .reserve, note: "Test"))
            check(model.envelope(thisMonth).line("ausgang")?.carryIn.isZero ?? false, "Defizit mit Reserve geheilt – kein Übertrag mehr")
        }
        check(model.checkInDueMonth != nil, "Monatsabschluss wird angeboten (\(model.checkInDueMonth?.displayName ?? "–"))")
        if let due = model.checkInDueMonth {
            model.completeCheckIn(due)
            check(model.settings.lastCheckInMonth == due, "Monatsabschluss gespeichert")
        }

        // --- Sammelzahlung aufteilen, Buchungen unter der Kategorie, Belege bestätigen ---
        lines.append("")
        lines.append("--- Aufteilen ---")
        if let acc = model.accounts.first(where: { $0.type == .checking }) {
            let foodBefore = model.monthSummary(thisMonth).expensesByCategory["lebensmittel"] ?? .zero()
            var collective = Transaction(accountID: acc.id, bookingDate: thisMonth.firstDay.adding(days: 1), amount: .chf(-300),
                                         counterparty: "E-Banking Sammelauftrag", purpose: "2 Zahlungen", kind: .expense, categoryID: "ausgang")
            collective.reviewStatus = .confirmed
            try? repo.updateTransaction(collective, reason: "Test", actor: "Test")
            model.reload()
            model.applySplit(collective, splits: [TransactionSplit(amount: .chf(-200), kind: .expense, categoryID: "lebensmittel", note: "Coop"),
                                                  TransactionSplit(amount: .chf(-100), kind: .expense, categoryID: "ausgang")])
            let stored = model.transactions.first { $0.id == collective.id }
            check(stored?.splits?.count == 2, "Aufteilung gespeichert (\(stored?.splits?.count ?? 0) Teile)")
            let foodAfter = model.monthSummary(thisMonth).expensesByCategory["lebensmittel"] ?? .zero()
            check(foodAfter - foodBefore == .chf(200), "Teil zählt in Lebensmittel: +\((foodAfter - foodBefore).formatted())")
            let entries = model.categoryEntries("lebensmittel", month: thisMonth)
            check(entries.contains { $0.transaction.id == collective.id && $0.item.partID != nil && $0.item.amount == .chf(200) },
                  "Teil erscheint unter der Kategorie Lebensmittel (\(entries.count) Buchungen)")
            let spent = model.envelope(thisMonth).line("lebensmittel")?.spent
            let listed = Money.sum(entries.map(\.item.amount))
            check(spent == nil || spent == listed, "Liste unter der Kategorie = ausgegeben im Budget (\(listed.formatted()))")
            model.applySplit(stored ?? collective, splits: nil)
            check(model.transactions.first { $0.id == collective.id }?.splits == nil, "Aufteilung aufgehoben")
        }
        let flowMonth = model.monthFlow.month
        if let open = model.coverage(for: flowMonth).first(where: { !$0.complete }) {
            model.confirmCoverage(open.account, month: flowMonth)
            check(model.coverage(for: flowMonth).first { $0.account.id == open.account.id }?.complete ?? false,
                  "Konto ohne Bewegung als vollständig bestätigt (\(open.account.name))")
            model.confirmCoverage(open.account, month: flowMonth, false)
        }

        // --- Ausgabenlimit: neuer Posten kürzt die Alltagsposten, Fixkosten bleiben ---
        lines.append("")
        lines.append("--- Ausgabenlimit ---")
        let capMonth = thisMonth
        let before035 = model.budgetAmounts(capMonth)
        let fixedBefore = before035.filter { model.fixedCategoryIDs.contains($0.key) }
        let totalBefore = BudgetRebalancer.total(before035, currency: model.base)
        model.setSpendingCap(totalBefore)
        let newCat = model.categories.first { !$0.isIncome && !$0.isSavings && $0.nature != .fixed && before035[$0.id] == nil }?.id
        if let newCat {
            model.requestBudget(categoryID: newCat, amount: .chf(100), from: capMonth)
            check(model.budgetProposal != nil && model.budgetProposal?.changes.isEmpty == false,
                  "Neuer Posten über dem Limit → Vorschlag zur Anpassung (\(model.budgetProposal?.changes.count ?? 0) Posten)")
            if let p = model.budgetProposal { model.applyBudgetProposal(p, adjustOthers: true) }
            let after = model.budgetAmounts(capMonth)
            let totalAfter = BudgetRebalancer.total(after, currency: model.base)
            check(totalAfter <= totalBefore, "Total bleibt im Limit: \(totalAfter.formatted()) ≤ \(totalBefore.formatted())")
            check(fixedBefore.allSatisfy { after[$0.key] == $0.value }, "Fixkosten unverändert")
            check(after[newCat] == .chf(100), "Neuer Posten gespeichert")
        }
        model.setSpendingCap(nil)
        check(model.settings.spendingCap == nil, "Limit entfernt")

        // --- Budget-Coach: Wunsch → Vorschlag → annehmen ---
        lines.append("")
        lines.append("--- Budget-Coach ---")
        do {
            let month = model.today.yearMonth
            let lockedBefore = model.lockedCategoryIDs
            let budgetsBefore = model.spendingBudgets(month)
            let free = model.freeForSaving(month)
            lines.append("Frei fürs Sparen: \(free.formatted())")
            // Ziel, das sicher Kürzungen braucht: freier Betrag + 200 pro Monat während 6 Monaten
            let need = max(free, .zero(model.base)) + .chf(200)
            let amount = need.multiplied(by: 6)
            let text = "In 6 Monaten \(amount.formatted(currencyCode: false, fractionDigits: 0)) für Ferien sparen. Miete und Krankenkasse sind fix, beim Ausgang kann ich kürzen."
            let intent = BudgetIntentParser.parse(text, categories: model.categories, today: month)
            check(intent.targetAmount != nil && intent.deadline == month.adding(5), "Satz verstanden: \(intent.targetAmount?.formatted() ?? "–") bis \(intent.deadline?.displayName ?? "–")")
            let p = model.makeCoachProposal(request: text, intent: intent, usedAI: false)
            check(p.plan != nil, "Plan berechnet (nötig \(p.plan?.monthlyNeed.formatted() ?? "–") pro Monat, \(p.plan?.changes.count ?? 0) Anpassungen)")
            if let plan = p.plan {
                check(!plan.changes.contains { lockedBefore.contains($0.categoryID) || $0.categoryID == "wohnen" || $0.categoryID == "krankenkasse" },
                      "Nicht verhandelbare Posten bleiben unverändert")
                if plan.feasible {
                    model.acceptCoach(p)
                    let after = model.spendingBudgets(month)
                    check(model.settings.savingsTargets.contains { $0.name.hasPrefix("Ferien") }, "Sparziel gespeichert")
                    check(plan.changes.allSatisfy { after[$0.categoryID] == $0.to }, "Budget gemäss Vorschlag angepasst")
                    check(after["wohnen"] == budgetsBefore["wohnen"], "Miete unverändert")
                } else {
                    check(plan.earliestDeadline != nil || plan.reachableAmount != nil, "Nicht machbar → Alternative angeboten")
                }
            }
            // Einkommen sinkt ab Mai: Rückfrage → Vorschlag nur mit flexiblen Posten
            let incomeText = "Ich will mein Budget für die nächsten Monate umstrukturieren da ich ab Mai weniger Einnahmen habe"
            let ip = model.makeCoachProposal(request: incomeText, intent: BudgetIntentParser.parse(incomeText, categories: model.categories, today: month), usedAI: false)
            check(ip.needsIncomeAmount && ip.incomeFrom != nil, "Einkommensänderung erkannt, App fragt nach dem Betrag (ab \(ip.incomeFrom?.displayName ?? "–"))")
            model.coachProposal = ip
            let lowered = model.budgetReport(ip.incomeFrom ?? month).plannedIncome - .chf(300)
            model.answerCoachIncome(lowered)
            if let answered = model.coachProposal, let plan = answered.plan {
                check(answered.newIncome == lowered, "Neues Einkommen übernommen: \(lowered.formatted())")
                let wrong = plan.changes.filter { model.lockedCategoryIDs.contains($0.categoryID) }.map { model.categoryName($0.categoryID) }
                check(wrong.isEmpty && answered.lockChanges.isEmpty,
                      "Nur flexible Posten angepasst (\(plan.changes.count))\(wrong.isEmpty ? "" : " – gesperrt: " + wrong.joined(separator: ", "))\(answered.lockChanges.isEmpty ? "" : " – Schloss geändert: " + answered.lockChanges.keys.joined(separator: ", "))")
            } else {
                check(false, "Vorschlag nach Antwort berechnet")
            }
            model.coachProposal = nil
            // Schloss umschalten
            if let flexible = model.spendingBudgets(month).keys.sorted().first(where: { !model.budgetLocked($0) }) {
                model.setBudgetLocked(flexible, true)
                check(model.budgetLocked(flexible), "Kategorie gesperrt (\(model.categoryName(flexible)))")
                model.setBudgetLocked(flexible, false)
                check(!model.budgetLocked(flexible) && model.settings.budgetLockOverrides[flexible] == nil, "Wieder flexibel, keine Überschreibung")
            }
        }

        // --- Depot bearbeiten wie ein Benutzer ---
        lines.append("")
        lines.append("--- Depot bearbeiten ---")
        if let saxo = model.accounts.first(where: { $0.type == .brokerage }) {
            func position(_ isin: String) -> PositionState? { model.portfolio(saxo).positions.first { $0.isin == isin } }
            if let vw = position("IE00BK5BQT80") {
                let costBefore = vw.costBasis
                model.setQuantity(saxo, position: vw, quantity: 125)
                let after = position("IE00BK5BQT80")
                check(after?.quantity == 125, "Anzahl in der Tabelle geändert: 120 → \(after?.quantity.quantityString ?? "-")")
                if let c = costBefore, let a = after?.costBasis { check(a == c.multiplied(by: Decimal(125) / 120), "Einstand proportional angepasst") }
                let depotValue = BalanceEngine.balance(of: saxo, at: model.today, snapshots: model.snapshots, transactions: model.transactions).balance
                check(depotValue == model.portfolio(saxo).total, "Depotwert/Nettovermögen nachgeführt (\(depotValue.formatted()))")
                if let sid = after?.securityID {
                    model.recordTrade(InvestmentTransaction(accountID: saxo.id, securityID: sid, date: model.today, type: .buy, quantity: 5,
                                                            pricePerUnit: 120, grossAmount: .chf(600), fee: .chf(5)), account: saxo)
                    check(position("IE00BK5BQT80")?.quantity == 130, "Kauf von 5 Stück eingerechnet → \(position("IE00BK5BQT80")?.quantity.quantityString ?? "-")")
                }
                // Erneute Bearbeitung nach dem Kauf: Kauf darf nicht doppelt zählen
                if let p = position("IE00BK5BQT80") {
                    model.setQuantity(saxo, position: p, quantity: 131)
                    check(position("IE00BK5BQT80")?.quantity == 131, "Bearbeitung nach Kauf: 131 (Kauf nicht doppelt gezählt)")
                }
            } else { check(false, "VWRL-Position gefunden") }
            let apple = Security(name: "Apple Inc.", isin: "US0378331005", symbol: "AAPL", currency: "USD", assetClass: .equity)
            model.addPosition(saxo, security: apple, quantity: 10, averagePrice: 180, currentPrice: 200)
            let ap = position("US0378331005")
            check(ap?.quantity == 10 && ap?.costBasis == Money(1800, currency: "USD"), "Position hinzugefügt: Apple 10 Stk., Einstand USD 1'800")
            if let ap { model.removePosition(saxo, position: ap) }
            check(position("US0378331005") == nil, "Position entfernt")
            model.setCash(saxo, amount: .chf(2500))
            check(model.portfolio(saxo).cash == .chf(Decimal(string: "2500")!), "Liquidität gesetzt: \(model.portfolio(saxo).cash.formatted())")
            for snap in model.positionSnapshots.filter({ $0.accountID == saxo.id && $0.editNote != nil }).suffix(6) {
                lines.append("    Verlauf: \(snap.date.swissFormatted) – \(snap.editNote ?? "")")
            }
        }

        repo.db.close()
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: dir)
        return (lines, failures)
    }

    /// Bild wie ein Bildschirmfoto einer Banking-App (Händler links, Betrag rechts, Datumsüberschriften fett).
    static func makeScreenshot(rows: [(String, String?, Bool)], to url: URL) {
        let width = 900, height = 140 + rows.count * 90
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = ctx
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        var y = CGFloat(height - 100)
        for row in rows {
            let font = row.2 ? NSFont.boldSystemFont(ofSize: 30) : NSFont.systemFont(ofSize: 30)
            NSAttributedString(string: row.0, attributes: [.font: font, .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 40, y: y))
            if let amount = row.1 {
                let a = NSAttributedString(string: amount, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .medium), .foregroundColor: NSColor.black])
                a.draw(at: NSPoint(x: CGFloat(width - 40) - a.size().width, y: y))
            }
            y -= 90
        }
        NSGraphicsContext.current = previous
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    struct PDFItem {
        let text: String
        let x: CGFloat
        let y: CGFloat
        var bold = false
        var right = false
        init(_ text: String, _ x: CGFloat, _ y: CGFloat, bold: Bool = false, right: Bool = false) {
            self.text = text; self.x = x; self.y = y; self.bold = bold; self.right = right
        }
    }

    /// Erzeugt eine echte PDF-Seite (A4) mit Text an festen Positionen – wie ein gedruckter Bankauszug.
    static func makePDF(_ items: [PDFItem], to url: URL) {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
        ctx.beginPDFPage(nil)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for item in items {
            let font = item.bold ? NSFont.boldSystemFont(ofSize: 9) : NSFont.systemFont(ofSize: 9)
            let str = NSAttributedString(string: item.text, attributes: [.font: font])
            let x = item.right ? item.x - str.size().width : item.x
            str.draw(at: NSPoint(x: x, y: item.y))
        }
        NSGraphicsContext.current = previous
        ctx.endPDFPage()
        ctx.closePDF()
    }

    /// Alternative Aufnahme über die Darstellungsebenen (erfasst auch Inhalte in Glas-/Materialflächen von macOS 26).
    static func captureLayers(_ window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView, let layer = view.layer else { return nil }
        let w = Int(view.bounds.width), h = Int(view.bounds.height)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        ctx.cgContext.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.cgContext.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if !layer.isGeometryFlipped {
            ctx.cgContext.translateBy(x: 0, y: CGFloat(h))
            ctx.cgContext.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx.cgContext)
        return rep.representation(using: .png, properties: [:])
    }

    static func captureWindow(_ window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func finish(_ lines: [String], path: String) {
        let text = lines.joined(separator: "\n")
        try? Data(text.utf8).write(to: URL(fileURLWithPath: path))
        print(text)
        NSApplication.shared.terminate(nil)
    }
}
