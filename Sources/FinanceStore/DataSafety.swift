import Foundation

/// Schutz der Daten bei Updates.
///
/// - Die Daten liegen ausserhalb des App-Pakets (`~/Library/Application Support/PersonalFinanceOS`).
///   Das Ersetzen der App durch eine neue Version berührt sie nicht.
/// - Daten früherer Versionen aus dem Sandbox-Container werden einmalig übernommen (Original bleibt liegen).
/// - Vor dem ersten Start einer neuen Version und mindestens wöchentlich wird automatisch ein geprüftes Backup erstellt.
public enum DataSafety {

    /// Speicherort früherer Versionen (App-Sandbox).
    public static var legacySandboxRoot: URL {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return home.appendingPathComponent("Library/Containers/ch.local.personalfinanceos/Data/Library/Application Support/PersonalFinanceOS",
                                           isDirectory: true)
    }

    /// Übernimmt Daten aus dem früheren Sandbox-Speicherort, falls am neuen Ort noch keine Datenbank existiert.
    /// - Returns: `true`, wenn Daten übernommen wurden.
    @discardableResult
    public static func migrateLegacyDataIfNeeded(to root: URL = FinanceRepository.defaultRootDirectory(),
                                                 legacy: URL = DataSafety.legacySandboxRoot) throws -> Bool {
        let fm = FileManager.default
        let target = root.appendingPathComponent("finance.sqlite")
        let source = legacy.appendingPathComponent("finance.sqlite")
        guard !fm.fileExists(atPath: target.path), fm.fileExists(atPath: source.path) else { return false }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Konsistente Kopie über die SQLite-Backup-Schnittstelle (inkl. Inhalt der WAL-Datei)
        let old = try SQLiteDatabase(path: source.path)
        try old.backup(to: target.path)
        old.close()
        let docs = legacy.appendingPathComponent("Dokumente")
        let newDocs = root.appendingPathComponent("Dokumente")
        if fm.fileExists(atPath: docs.path) {
            if fm.fileExists(atPath: newDocs.path) { try fm.removeItem(at: newDocs) }
            try fm.copyItem(at: docs, to: newDocs)
        }
        return true
    }

    public static func backupsDirectory(root: URL) -> URL {
        root.appendingPathComponent("Automatische Backups", isDirectory: true)
    }

    /// Erstellt ein automatisches Backup bei Versionswechsel oder wenn das letzte älter als 7 Tage ist.
    /// Behält die 8 neuesten automatischen Backups.
    /// - Returns: Beschreibung, falls ein Backup erstellt wurde.
    @discardableResult
    public static func autoBackupIfNeeded(repository: FinanceRepository, appVersion: String) throws -> String? {
        let fm = FileManager.default
        let root = repository.rootDirectory
        let versionFile = root.appendingPathComponent("letzte-version.txt")
        let previousVersion = (try? String(contentsOf: versionFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = backupsDirectory(root: root)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let existing = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])
            .filter { $0.lastPathComponent.hasPrefix("PersonalFinanceOS-Backup-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        let lastDate = existing.first.flatMap { try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }
        let versionChanged = previousVersion != nil && previousVersion != appVersion
        let stale = lastDate.map { Date().timeIntervalSince($0) > 7 * 24 * 3600 } ?? true
        let transactionCount = (try? repository.db.query("SELECT COUNT(*) AS n FROM transactions").first?.int("n")) ?? nil
        let accountCount = (try? repository.db.query("SELECT COUNT(*) AS n FROM entities WHERE kind = 'account'").first?.int("n")) ?? nil
        let hasData = (transactionCount ?? 0) > 0 || (accountCount ?? 0) > 0
        var result: String?
        if hasData && (versionChanged || stale) {
            let folder = try BackupService.createBackup(repository: repository, into: dir)
            result = versionChanged
                ? "Vor dem Update von Version \(previousVersion ?? "?") auf \(appVersion) wurde automatisch ein Backup erstellt (\(folder.lastPathComponent))."
                : "Wöchentliches automatisches Backup erstellt (\(folder.lastPathComponent))."
            let all = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("PersonalFinanceOS-Backup-") }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in all.dropFirst(8) { try? fm.removeItem(at: old) }
        }
        try appVersion.write(to: versionFile, atomically: true, encoding: .utf8)
        return result
    }
}
