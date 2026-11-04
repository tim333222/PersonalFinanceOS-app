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

        let vwrl = Security(name: "Vanguard FTSE All-World", isin: "IE00BK5BQT80", symbol: "VWRL.SW", currency: "CHF", assetClass: .etf)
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
            rows.append(contentsOf: group.sections.map { Optional($0) })
        }
        lines.append("Zeilen: \(table.numberOfRows) (erwartet \(rows.count))")
        var failures = 0

        // 1) Mausklick → Bereich wechselt
        for target in [AppSection.budget, .accounts, .settings, .transactions, .pillar3a, .review, .dashboard] {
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
        lines.append("Protokoll der Internetzugriffe:")
        for r in model.externalRequests().prefix(20) { lines.append("  \(r.host)\(r.path) – \(r.purpose) – \(r.status)") }

        // 4) Bildschirmfotos der laufenden App (inkl. Werkzeugleiste)
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        window.setContentSize(NSSize(width: 1440, height: 960))
        for section in AppSection.allCases {
            model.selection = section
            try? await Task.sleep(for: .milliseconds(900))
            if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-\(section.rawValue).png")) }
        }
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        for section in [AppSection.dashboard, .budget] {
            model.selection = section
            try? await Task.sleep(for: .milliseconds(900))
            if let png = captureWindow(window) { try? png.write(to: folder.appendingPathComponent("app-\(section.rawValue)-dunkel.png")) }
        }
        finish(lines, path: path)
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
