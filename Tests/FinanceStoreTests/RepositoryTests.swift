import XCTest
@testable import FinanceStore
@testable import FinanceCore

final class RepositoryTests: XCTestCase {
    var root: URL!
    var repo: FinanceRepository!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-test-\(UUID().uuidString)")
        repo = try FinanceRepository(rootDirectory: root)
    }

    override func tearDownWithError() throws {
        repo.db.close()
        try? FileManager.default.removeItem(at: root)
    }

    func sampleTransaction(_ account: Account) -> Transaction {
        Transaction(accountID: account.id, bookingDate: LocalDate(iso: "2026-11-03")!, amount: .chf(-183.5),
                    counterparty: "Migros Online", purpose: "Bestellung 991", kind: .expense, categoryID: "lebensmittel",
                    reviewStatus: .autoHigh, confidence: .high)
    }

    func testSeedCreatesBudgetAndCategories() throws {
        try repo.seedDefaultsIfNeeded(startMonth: YearMonth(2026, 11))
        XCTAssertEqual(try repo.all(BudgetLine.self).count, 18)
        XCTAssertFalse(try repo.all(FinanceCategory.self).isEmpty)
        XCTAssertEqual(try repo.all(Institution.self).count, 3)
        try repo.seedDefaultsIfNeeded()
        XCTAssertEqual(try repo.all(BudgetLine.self).count, 18, "Kein doppeltes Anlegen")
    }

    func testMissingDefaultCategoriesAreAddedToExistingDatabase() throws {
        try repo.save(FinanceCategory(id: "lebensmittel", name: "Meine Lebensmittel", group: .essen))
        try repo.seedDefaultsIfNeeded()
        let cats = try repo.all(FinanceCategory.self)
        XCTAssertEqual(cats.first { $0.id == "lebensmittel" }?.name, "Meine Lebensmittel", "Eigene Änderungen bleiben")
        XCTAssertNotNil(cats.first { $0.id == "geschenk_erhalten" }, "Neue Kategorie ergänzt")
    }

    func testImportStoresImmutableOriginals() throws {
        let account = Account(name: "Privat", type: .checking)
        try repo.save(account)
        let t = sampleTransaction(account)
        try repo.commitImport(.init(document: nil, accountID: account.id, batchID: UUID(), transactions: [(t, ["Text": "MIGROS ONLINE 991"])],
                                    snapshot: nil, existingUpdates: [], extractedText: nil, summary: "Test"))
        XCTAssertEqual(try repo.allTransactions().count, 1)
        let original = try repo.originalData(of: t.id)
        XCTAssertEqual(original?.raw["Text"], "MIGROS ONLINE 991")
        XCTAssertThrowsError(try repo.db.run("UPDATE transaction_originals SET raw_json = '{}'"), "Originaldaten sind per Trigger geschützt")
        XCTAssertThrowsError(try repo.db.run("DELETE FROM audit_log"), "Audit-Trail ist unveränderlich")
    }

    func testChangesAreAuditedAndUndoable() throws {
        let account = Account(name: "Privat", type: .checking)
        try repo.save(account)
        var t = sampleTransaction(account)
        try repo.commitImport(.init(document: nil, accountID: account.id, batchID: UUID(), transactions: [(t, [:])],
                                    snapshot: nil, existingUpdates: [], extractedText: nil, summary: "Test"))
        t.categoryID = "restaurants"
        t.reviewStatus = .confirmed
        try repo.updateTransaction(t, reason: "War ein Apéro")
        let trail = try repo.auditTrail(entityID: t.id.uuidString)
        XCTAssertEqual(trail.first?.action, "update")
        XCTAssertEqual(trail.first?.reason, "War ein Apéro")
        try repo.undo(trail.first!)
        XCTAssertEqual(try repo.allTransactions().first?.categoryID, "lebensmittel")
        XCTAssertNotNil(try repo.auditTrail(entityID: t.id.uuidString).first { $0.seq == trail.first!.seq }?.undoneBy)
    }

    func testFailedImportIsRolledBackCompletely() throws {
        let account = Account(name: "Privat", type: .checking)
        let t = sampleTransaction(account)
        let batch = UUID()
        try repo.commitImport(.init(document: nil, accountID: account.id, batchID: batch, transactions: [(t, [:])],
                                    snapshot: nil, existingUpdates: [], extractedText: nil, summary: "1"))
        // Zweiter Import mit gleicher Batch-ID verletzt den Primärschlüssel → alles zurückrollen.
        let t2 = Transaction(accountID: account.id, bookingDate: LocalDate(iso: "2026-11-04")!, amount: .chf(-5))
        XCTAssertThrowsError(try repo.commitImport(.init(document: nil, accountID: account.id, batchID: batch, transactions: [(t2, [:])],
                                                         snapshot: nil, existingUpdates: [], extractedText: nil, summary: "2")))
        XCTAssertEqual(try repo.allTransactions().count, 1, "Keine halben Importe")
    }

    func testFullTextSearch() throws {
        let account = Account(name: "Privat", type: .checking)
        try repo.commitImport(.init(document: nil, accountID: account.id, batchID: UUID(), transactions: [(sampleTransaction(account), [:])],
                                    snapshot: nil, existingUpdates: [], extractedText: nil, summary: "x"))
        XCTAssertEqual(try repo.search("migros").count, 1)
    }

    func testBackupIsVerifiable() throws {
        try repo.seedDefaultsIfNeeded()
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dest) }
        let folder = try BackupService.createBackup(repository: repo, into: dest)
        XCTAssertNoThrow(try BackupService.verify(folder))
    }

    // MARK: Updates

    func testSettingsOfOlderVersionStayIntact() throws {
        // Einstellungen wie von Version 0.9 gespeichert (ohne Marktdaten-Felder)
        let old = #"{"baseCurrency":"CHF","ownerName":"Tim","duplicateDateToleranceDays":5,"reminderLeadDays":30,"onboardingCompleted":true,"preferredValuationMethod":"manualEstimate"}"#
        try repo.db.run("INSERT INTO entities (kind, id, payload, updated_at) VALUES ('settings', 'app', ?, '2026-01-01')", [.text(old)])
        let s = repo.settings()
        XCTAssertEqual(s.ownerName, "Tim", "Eigene Einstellungen bleiben erhalten")
        XCTAssertEqual(s.duplicateDateToleranceDays, 5)
        XCTAssertEqual(s.preferredValuationMethod, .manualEstimate)
        XCTAssertTrue(s.marketDataEnabled, "Neue Felder erhalten Standardwerte")
    }

    func testUnreadableEntryDoesNotBlockOthers() throws {
        try repo.save(Account(name: "Gut", type: .checking))
        try repo.db.run("INSERT INTO entities (kind, id, payload, updated_at) VALUES ('account', 'kaputt', '{\"zukunft\":1}', '2030-01-01')")
        XCTAssertEqual(try repo.all(Account.self).count, 1)
        XCTAssertEqual(repo.unreadableEntries, ["account/kaputt"])
        XCTAssertEqual(try repo.db.query("SELECT COUNT(*) AS n FROM entities WHERE kind = 'account'").first?.int("n"), 2, "nichts gelöscht")
    }

    func testLegacySandboxDataIsMigratedOnce() throws {
        let legacy = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-legacy-\(UUID().uuidString)")
        let newRoot = FileManager.default.temporaryDirectory.appendingPathComponent("pfos-new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: legacy); try? FileManager.default.removeItem(at: newRoot) }
        let old = try FinanceRepository(rootDirectory: legacy)
        try old.save(Account(name: "Altes Konto", type: .checking))
        old.db.close()
        XCTAssertTrue(try DataSafety.migrateLegacyDataIfNeeded(to: newRoot, legacy: legacy))
        let migrated = try FinanceRepository(rootDirectory: newRoot)
        XCTAssertEqual(try migrated.all(Account.self).first?.name, "Altes Konto")
        XCTAssertFalse(try DataSafety.migrateLegacyDataIfNeeded(to: newRoot, legacy: legacy), "nur einmal, nie überschreiben")
        migrated.db.close()
    }

    func testAutoBackupOnVersionChange() throws {
        try repo.save(Account(name: "Privat", type: .checking))
        _ = try DataSafety.autoBackupIfNeeded(repository: repo, appVersion: "0.10")   // erstes Backup (keins vorhanden)
        let msg = try DataSafety.autoBackupIfNeeded(repository: repo, appVersion: "0.11")
        XCTAssertNotNil(msg, "Versionswechsel erzeugt Backup")
        XCTAssertNil(try DataSafety.autoBackupIfNeeded(repository: repo, appVersion: "0.11"), "gleiche Version, frisches Backup: keins")
        let backups = try FileManager.default.contentsOfDirectory(atPath: DataSafety.backupsDirectory(root: root).path)
        XCTAssertGreaterThanOrEqual(backups.count, 2)
    }
}
