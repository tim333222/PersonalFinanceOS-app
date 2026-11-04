import SwiftUI
import AppKit
import FinanceCore
import FinanceStore

/// Rendert Screenshots aller Bereiche für die Design-Kontrolle im CI.
///
/// Aufruf: `PersonalFinanceOS --render-snapshots <Ordner>`
/// Verwendet eine WEGWERF-Datenbank im temporären Ordner mit Darstellungs-Testdaten.
/// Die echte Datenbank des Benutzers wird nie geöffnet oder verändert.
@MainActor
enum SnapshotRenderer {

    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-snapshots"), i + 1 < args.count else { return false }
        let out = URL(fileURLWithPath: args[i + 1], isDirectory: true)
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
                let height: CGFloat = section == .dashboard ? 2300 : (section == .netWorth || section == .budget ? 1700 : 1000)
                let image = capture(RootView().environment(model), size: NSSize(width: 1440, height: height), appearance: appearance.1)
                try image?.write(to: out.appendingPathComponent("\(section.rawValue)-\(appearance.0).png"))
            }
        }
        // Klicktest der Seitenleiste: echte Mausereignisse, Prüfung ob der Bereich wechselt
        let report = verifySidebarClicks(model: model)
        try Data(report.utf8).write(to: out.appendingPathComponent("seitenleiste-klicktest.txt"))
        print(report)

        // Leerer Zustand (Willkommensseite)
        let emptyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-snapshot-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: emptyRoot) }
        let emptyRepo = try FinanceRepository(rootDirectory: emptyRoot)
        try emptyRepo.seedDefaultsIfNeeded()
        let emptyModel = AppModel(repository: emptyRepo)
        emptyModel.selection = .dashboard
        try capture(RootView().environment(emptyModel), size: NSSize(width: 1440, height: 900), appearance: .aqua)?
            .write(to: out.appendingPathComponent("willkommen-hell.png"))
        // Erfassen-Dialog
        model.selection = .dashboard
        try capture(QuickEntrySheet(initialKind: .gift).environment(model).environment(\.locale, Locale(identifier: "de_CH")), size: NSSize(width: 640, height: 640), appearance: .aqua)?
            .write(to: out.appendingPathComponent("erfassen-geschenk.png"))
    }

    /// Simuliert Mausklicks auf Einträge der Seitenleiste und prüft, ob `model.selection` wechselt.
    static func verifySidebarClicks(model: AppModel) -> String {
        model.selection = .dashboard
        let hosting = NSHostingView(rootView: RootView().environment(model))
        hosting.frame = NSRect(x: 0, y: 0, width: 1440, height: 1000)
        NSApplication.shared.setActivationPolicy(.regular)
        let window = KeyableWindow(contentRect: hosting.frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                   backing: .buffered, defer: false)
        window.contentView = hosting
        window.setFrameOrigin(.zero)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        RunLoop.main.run(until: Date().addingTimeInterval(2.0))

        guard let table = findView(NSTableView.self, in: hosting) else {
            window.orderOut(nil)
            return "FEHLER: Seitenleiste (NSTableView) nicht gefunden"
        }
        // Zeilen in der Reihenfolge der Seitenleiste: je Gruppe eine Überschrift, dann die Bereiche
        var rows: [AppSection?] = []
        for group in SidebarGroup.allCases {
            rows.append(nil)
            rows.append(contentsOf: group.sections.map { Optional($0) })
        }
        var lines = ["Zeilen in der Seitenleiste: \(table.numberOfRows) (erwartet \(rows.count))"]
        for target in [AppSection.budget, .accounts, .settings, .transactions, .pillar3a, .dashboard] {
            guard let row = rows.firstIndex(of: target), row < table.numberOfRows else {
                lines.append("FEHLER \(target.title): Zeile nicht vorhanden")
                continue
            }
            let rect = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            let time = ProcessInfo.processInfo.systemUptime
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: time,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
               let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: time + 0.05,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) {
                // Das Loslassen zuerst einreihen, damit die Klickverfolgung der Tabelle es findet.
                // Direkt an die Tabelle senden: In der CI kann das Fenster nicht aktiv werden, und ein Klick in ein
                // inaktives Fenster würde von macOS nur zur Aktivierung verwendet.
                NSApplication.shared.postEvent(up, atStart: false)
                table.mouseDown(with: down)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let ok = model.selection == target
            let hit = window.contentView?.hitTest(point).map { String(describing: type(of: $0)) } ?? "nichts"
            lines.append("\(ok ? "OK    " : "FEHLER") Klick auf „\(target.title)“ → Auswahl: \(model.selection?.title ?? "keine") | Tabelle selectedRow=\(table.selectedRow) erwartet=\(row) | Treffer: \(hit)")
        }
        // Gegenprobe: Zeile programmatisch auswählen (umgeht die Maus)
        if let row = rows.firstIndex(of: AppSection.netWorth) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            lines.append("Programmatisch Zeile \(row) (Vermögensübersicht) → Auswahl: \(model.selection?.title ?? "keine"), selectedRow=\(table.selectedRow)")
        }
        // Gegenprobe 2: Auswahl im Modell setzen → markiert die (ggf. neu aufgebaute) Tabelle die richtige Zeile?
        model.selection = .loans
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let current = findView(NSTableView.self, in: hosting)
        lines.append("Modell auf Darlehen gesetzt → Tabelle selectedRow=\(current?.selectedRow ?? -99) erwartet=\(rows.firstIndex(of: AppSection.loans) ?? -1) | dieselbe Tabelle: \(current === table)")
        lines.append("Fenster: key=\(window.isKeyWindow) visible=\(window.isVisible) appActive=\(NSApplication.shared.isActive)")
        window.orderOut(nil)
        return lines.joined(separator: "\n")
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
        add(bank, today.adding(days: -1), -450, "Atelier Lenz", .unclassified, nil, status: .needsReview, confidence: .low)
        add(bank, today.adding(days: -2), -890, "Swisscom (Schweiz) AG", .unclassified, nil, status: .needsReview, confidence: .low)
        try repo.updateTransactions(txs, reason: "Darstellungs-Testdaten")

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
