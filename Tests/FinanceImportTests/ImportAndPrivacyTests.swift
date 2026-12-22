import XCTest
@testable import FinanceImport
@testable import FinanceCore

/// Stellt sicher, dass Internetzugriff ausschliesslich im Modul FinanceMarket stattfindet
/// und dieses Modul keinen Zugriff auf persönliche Daten hat.
final class PrivacyGuardTests: XCTestCase {

    static let networkTokens = ["URLSession", "URLRequest", "import Network", "NWConnection", "NWPathMonitor", "CFNetwork",
                                "WKWebView", "import WebKit", "CFStream", "NSURLConnection", "Socket(", "http://", "https://"]
    static let allowedLineMarkers = ["schemas.openxmlformats.org", "www.apple.com/DTDs"]

    var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func swiftFiles(in folder: String) -> [URL] {
        let e = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
        var out: [URL] = []
        while let u = e?.nextObject() as? URL { if u.pathExtension == "swift" { out.append(u) } }
        return out
    }

    func testNetworkCodeOnlyInMarketModule() throws {
        var violations: [String] = []
        var checked = 0
        for url in swiftFiles(in: "Sources") where !url.path.contains("/Sources/FinanceMarket/") {
            checked += 1
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines)
            for (n, line) in lines.enumerated() where !Self.allowedLineMarkers.contains(where: line.contains) {
                for token in Self.networkTokens where line.contains(token) {
                    violations.append("\(url.lastPathComponent):\(n + 1): \(token)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 30)
        XCTAssertTrue(violations.isEmpty, "Netzwerkcode ausserhalb von FinanceMarket:\n" + violations.joined(separator: "\n"))
    }

    func testMarketModuleCannotSeePersonalData() throws {
        let files = swiftFiles(in: "Sources/FinanceMarket")
        XCTAssertFalse(files.isEmpty)
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            for forbidden in ["import FinanceCore", "import FinanceStore", "import FinanceImport", "import SQLite3", "FileManager", "import PDFKit"] {
                XCTAssertFalse(text.contains(forbidden), "\(url.lastPathComponent) darf \(forbidden) nicht verwenden")
            }
        }
    }

    /// Qwen wird nur aus einem Ordner auf diesem Mac geladen – nie über Hugging Face oder das Internet.
    func testLanguageModelLoadsOnlyFromLocalFolder() throws {
        let files = swiftFiles(in: "Sources/FinanceLLM")
        XCTAssertFalse(files.isEmpty)
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            for forbidden in ["HubApi(", "loadModelContainer(id", "loadModel(id", "downloadModel", "snapshot_download", "configuration: .init(id"] {
                XCTAssertFalse(text.contains(forbidden), "\(url.lastPathComponent) darf \(forbidden) nicht verwenden")
            }
            XCTAssertFalse(text.contains("import FinanceStore") || text.contains("import FinanceCore"), "Das Sprachmodell sieht nur den Text, den die App übergibt")
        }
    }

    func testEntitlementsAllowOnlyOutgoingConnections() throws {
        let ent = try String(contentsOf: root.appendingPathComponent("Support/PersonalFinanceOS.entitlements"), encoding: .utf8)
        XCTAssertFalse(ent.contains("network.server"), "Die App darf keine eingehenden Verbindungen annehmen")
    }
}

final class DocumentAnalyzerTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testCSVStatementIsMatchedToAccountByIBAN() throws {
        let account = Account(name: "Privatkonto", type: .checking, iban: "CH93 0076 2011 6238 5295 7")
        let csv = """
        Konto;CH93 0076 2011 6238 5295 7
        Buchungsdatum;Buchungstext;Betrag;Saldo
        01.11.2026;Migros Online;-183.50;1816.50
        02.11.2026;SBB AG;-60.00;1756.50
        """
        let url = tmp.appendingPathComponent("auszug.csv")
        // Bankexporte sind oft Windows-1252-kodiert
        try csv.data(using: .windowsCP1252)!.write(to: url)
        let a = try DocumentAnalyzer.analyze(url, accounts: [account], profiles: [])
        XCTAssertEqual(a.suggestedPurpose, .accountStatement)
        XCTAssertEqual(a.matchedAccountID, account.id)
        XCTAssertEqual(a.records.count, 2)
        XCTAssertEqual(a.records[0].amount, Decimal(string: "-183.50"))

        let plan = ImportPlanner.plan(records: a.records, account: account, existing: [],
                                      context: ClassifierContext(accounts: [account], categories: DefaultConfiguration.categories, rules: []),
                                      documentID: nil, batchID: UUID())
        XCTAssertEqual(plan.candidates.count, 2)
        XCTAssertEqual(plan.candidates[0].transaction.categoryID, "lebensmittel")
        XCTAssertEqual(plan.balanceSnapshot?.balance, .chf(Decimal(string: "1756.50")!))

        // Zweiter Import derselben Datei: alles sichere Duplikate
        let existing = plan.candidates.map(\.transaction)
        let again = ImportPlanner.plan(records: a.records, account: account, existing: existing,
                                       context: ClassifierContext(accounts: [account], categories: DefaultConfiguration.categories, rules: []),
                                       documentID: nil, batchID: UUID())
        XCTAssertEqual(again.newCount, 0)
        XCTAssertEqual(again.certainDuplicates, 2)
    }

    func testSavedProfileIsReused() throws {
        let account = Account(name: "Karte", type: .creditCard)
        let csv = "Datum,Beschreibung,Betrag\n2026-11-02,COOP,23.40\n2026-11-05,SBB,8.80\n2026-11-08,NETFLIX,18.90\n"
        let url = tmp.appendingPathComponent("karte.csv")
        try csv.write(to: url, atomically: true, encoding: .utf8)
        let first = try DocumentAnalyzer.analyze(url, accounts: [account], profiles: [])
        var layout = first.layout!
        layout.signConvention = .invert
        let profile = DocumentAnalyzer.profile(from: layout, name: "Visa", accountID: account.id, delimiter: ",")!
        let second = try DocumentAnalyzer.analyze(url, accounts: [account], profiles: [profile])
        XCTAssertEqual(second.matchedProfileID, profile.id)
        XCTAssertEqual(second.matchedAccountID, account.id)
        XCTAssertEqual(second.records.first?.amount, Decimal(string: "-23.40"))
    }

    func testTextStatement() throws {
        let text = """
        Kontoauszug 01.11.2026 - 30.11.2026
        Saldovortrag 1'000.00
        03.11.2026 Swisscom (Schweiz) AG 70.00 930.00
        Schlusssaldo 930.00
        """
        let url = tmp.appendingPathComponent("auszug.txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let a = try DocumentAnalyzer.analyze(url, accounts: [], profiles: [])
        XCTAssertEqual(a.suggestedPurpose, .accountStatement)
        XCTAssertEqual(a.records.first?.amount, Decimal(string: "-70.00"))
        XCTAssertEqual(a.statement?.reconciliation?.isBalanced, true)
    }

    func testXLSXPositionsExport() throws {
        // Minimales XLSX mit Positionsliste (wie ein Saxo-Export) erzeugen
        let dir = tmp.appendingPathComponent("x")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)
        let sheet = """
        <?xml version="1.0" encoding="UTF-8"?><worksheet><sheetData>
        <row r="1"><c r="A1" t="inlineStr"><is><t>Instrument</t></is></c><c r="B1" t="inlineStr"><is><t>ISIN</t></is></c><c r="C1" t="inlineStr"><is><t>Anzahl</t></is></c><c r="D1" t="inlineStr"><is><t>Kurs</t></is></c><c r="E1" t="inlineStr"><is><t>Marktwert</t></is></c></row>
        <row r="2"><c r="A2" t="inlineStr"><is><t>Vanguard FTSE All-World</t></is></c><c r="B2" t="inlineStr"><is><t>IE00BK5BQT80</t></is></c><c r="C2"><v>100</v></c><c r="D2"><v>120.5</v></c><c r="E2"><v>12050</v></c></row>
        </sheetData></worksheet>
        """
        try sheet.write(to: dir.appendingPathComponent("xl/worksheets/sheet1.xml"), atomically: true, encoding: .utf8)
        let xlsx = tmp.appendingPathComponent("positionen.xlsx")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = dir
        zip.arguments = ["-q", "-r", xlsx.path, "xl"]
        try zip.run()
        zip.waitUntilExit()
        let a = try DocumentAnalyzer.analyze(xlsx, accounts: [], profiles: [])
        XCTAssertEqual(a.suggestedPurpose, .positions)
        XCTAssertEqual(a.positions.first?.isin, "IE00BK5BQT80")
        XCTAssertEqual(a.positions.first?.quantity, 100)
        XCTAssertEqual(a.positions.first?.marketValue, 12050)
    }

    func testLegacyXLSIsRejectedWithClearMessage() throws {
        let url = tmp.appendingPathComponent("alt.xls")
        try Data([0xD0, 0xCF]).write(to: url)
        XCTAssertThrowsError(try DocumentAnalyzer.analyze(url, accounts: [], profiles: [])) { error in
            XCTAssertTrue(error.localizedDescription.contains(".xlsx"))
        }
    }
}

final class SettingsTests: XCTestCase {
    func testPillar3aLimitIsEditableAndNeverInvented() {
        var s = AppSettings()
        XCTAssertNil(s.pillar3aLimit(for: 2030), "Unbekannte Jahre haben keinen erfundenen Wert")
        s.setPillar3aLimit(.chf(7500), for: 2030)
        XCTAssertEqual(s.pillar3aLimit(for: 2030), .chf(7500))
        let years = Pillar3aEngine.contributionsByYear(
            transactions: [Transaction(accountID: UUID(), bookingDate: LocalDate(iso: "2030-03-01")!, amount: .chf(-8000),
                                       kind: .pillar3aContribution, reviewStatus: .confirmed)],
            limits: s.pillar3aLimits)
        XCTAssertTrue(years[0].exceedsLimit)
        s.setPillar3aLimit(nil, for: 2030)
        XCTAssertNil(s.pillar3aLimit(for: 2030))
    }

    func testSettingsRoundTripKeepsIntYearKeys() throws {
        var s = AppSettings()
        s.setPillar3aLimit(.chf(7258), for: 2027)
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(back.pillar3aLimit(for: 2027), .chf(7258))
    }
}
