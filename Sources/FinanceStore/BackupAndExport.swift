import Foundation
import CryptoKit
import FinanceCore

// MARK: - Backup

public struct BackupManifest: Codable, Sendable {
    public var createdAt: Date
    public var appSchemaVersion: Int
    public var files: [String: String] // relativer Pfad → SHA-256
}

public enum BackupError: Error, LocalizedError {
    case invalidBackup(String)
    case hashMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .invalidBackup(let m): return "Ungültiges Backup: \(m)"
        case .hashMismatch(let f): return "Backup beschädigt: Prüfsumme von \(f) stimmt nicht."
        }
    }
}

/// Lokale Backups: Datenbank (konsistente Online-Kopie) + Originaldokumente + Manifest mit Prüfsummen.
/// Es wird nichts hochgeladen; das Zielverzeichnis wählt der Benutzer (z. B. externe SSD).
public enum BackupService {

    public static func createBackup(repository: FinanceRepository, into directory: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let fm = FileManager.default
        let stamp = formatter.string(from: Date())
        var folder = directory.appendingPathComponent("PersonalFinanceOS-Backup-\(stamp)", isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: folder.path) {
            folder = directory.appendingPathComponent("PersonalFinanceOS-Backup-\(stamp)-\(counter)", isDirectory: true)
            counter += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dbCopy = folder.appendingPathComponent("finance.sqlite")
        try repository.db.backup(to: dbCopy.path)
        let docsTarget = folder.appendingPathComponent("Dokumente", isDirectory: true)
        if fm.fileExists(atPath: repository.documentsDirectory.path) {
            try fm.copyItem(at: repository.documentsDirectory, to: docsTarget)
        }
        var files: [String: String] = [:]
        // Symlinks auflösen (z. B. /var → /private/var), sonst entstehen absolute statt relative Pfade.
        let base = folder.resolvingSymlinksInPath().path + "/"
        for url in try allFiles(in: folder) {
            let full = url.resolvingSymlinksInPath().path
            guard full.hasPrefix(base) else { throw BackupError.invalidBackup("Unerwarteter Pfad \(full)") }
            files[String(full.dropFirst(base.count))] = try sha256(of: url)
        }
        let manifest = BackupManifest(createdAt: Date(), appSchemaVersion: FinanceRepository.schemaVersion, files: files)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        // Backup selbst prüfen
        try verify(folder)
        return folder
    }

    public static func verify(_ folder: URL) throws {
        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL) else { throw BackupError.invalidBackup("manifest.json fehlt") }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let manifest = try dec.decode(BackupManifest.self, from: data)
        guard manifest.files["finance.sqlite"] != nil else { throw BackupError.invalidBackup("Datenbank fehlt") }
        for (rel, hash) in manifest.files {
            let url = folder.appendingPathComponent(rel)
            guard try sha256(of: url) == hash else { throw BackupError.hashMismatch(rel) }
        }
        let check = try SQLiteDatabase(path: folder.appendingPathComponent("finance.sqlite").path, readOnly: true)
        defer { check.close() }
        try check.integrityCheck()
    }

    /// Stellt ein Backup wieder her. Die aktuellen Daten werden vorher als Sicherheitskopie beiseitegelegt.
    /// Danach muss das Repository neu geöffnet werden (die App startet die Datenebene neu).
    public static func restore(backupFolder: URL, rootDirectory: URL) throws -> URL {
        try verify(backupFolder)
        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let safety = rootDirectory.deletingLastPathComponent()
            .appendingPathComponent("PersonalFinanceOS-vor-Wiederherstellung-\(formatter.string(from: Date()))", isDirectory: true)
        if fm.fileExists(atPath: rootDirectory.path) { try fm.moveItem(at: rootDirectory, to: safety) }
        try fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try fm.copyItem(at: backupFolder.appendingPathComponent("finance.sqlite"), to: rootDirectory.appendingPathComponent("finance.sqlite"))
        let docs = backupFolder.appendingPathComponent("Dokumente")
        if fm.fileExists(atPath: docs.path) {
            try fm.copyItem(at: docs, to: rootDirectory.appendingPathComponent("Dokumente"))
        }
        return safety
    }

    static func allFiles(in folder: URL) throws -> [URL] {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return e.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    static func sha256(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Export

public enum ExportService {

    public static let transactionHeader = ["Buchungsdatum", "Transaktionsdatum", "Valuta", "Konto", "Gegenpartei", "Text", "Betrag",
                                           "Währung", "Art", "Kategorie", "Privat/GmbH", "Leistungszeitraum", "Wiederkehrend",
                                           "Status", "Sicherheit", "Dokument-ID", "Notizen"]

    public static func transactionRows(_ txs: [Transaction], accounts: [Account], categories: [FinanceCategory]) -> [[String]] {
        let acc = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        let cat = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        return txs.map { t in
            [t.bookingDate.iso, t.transactionDate?.iso ?? "", t.valueDate?.iso ?? "", acc[t.accountID] ?? "", t.counterparty, t.purpose,
             MoneyFormat.string(t.amount.decimalValue).replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "−", with: "-"),
             t.amount.currency, t.kind.label, t.categoryID.flatMap { cat[$0] } ?? "",
             t.scope.isPerson ? "Privat" : "GmbH", t.servicePeriod?.displayText ?? "", t.recurrence.label,
             t.reviewStatus.label, t.confidence.label, t.sourceDocumentID?.uuidString ?? "", t.notes]
        }
    }

    /// CSV (Semikolon, UTF-8 mit BOM – öffnet in Excel und Numbers korrekt).
    public static func csv(header: [String], rows: [[String]]) -> Data {
        func esc(_ s: String) -> String {
            if s.contains(";") || s.contains("\"") || s.contains("\n") { return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            return s
        }
        let body = ([header] + rows).map { $0.map(esc).joined(separator: ";") }.joined(separator: "\r\n")
        return Data([0xEF, 0xBB, 0xBF]) + Data(body.utf8)
    }

    /// Minimaler, standardkonformer XLSX-Export (Office Open XML), lokal mit /usr/bin/zip erzeugt.
    public static func xlsx(sheetName: String, header: [String], rows: [[String]], to destination: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("pfos-xlsx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp.appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)
        func x(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func column(_ i: Int) -> String {
            var n = i + 1
            var s = ""
            while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
            return s
        }
        var sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (r, row) in ([header] + rows).enumerated() {
            sheet += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() {
                let ref = "\(column(c))\(r + 1)"
                if r > 0, let n = Double(value), !value.isEmpty, value.first != "0" || value.count == 1 || value.contains(".") {
                    sheet += "<c r=\"\(ref)\"><v>\(n)</v></c>"
                } else {
                    sheet += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(x(value))</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        let files: [String: String] = [
            "[Content_Types].xml": "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>",
            "_rels/.rels": "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
            "xl/workbook.xml": "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"\(x(String(sheetName.prefix(31))))\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>",
            "xl/_rels/workbook.xml.rels": "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>",
            "xl/worksheets/sheet1.xml": sheet
        ]
        for (path, content) in files {
            try Data(content.utf8).write(to: tmp.appendingPathComponent(path))
        }
        // Zuerst im temporären Ordner zippen, dann durch die App selbst kopieren
        // (funktioniert auch in der App-Sandbox mit vom Benutzer gewähltem Ziel).
        let archive = fm.temporaryDirectory.appendingPathComponent("pfos-\(UUID().uuidString).xlsx")
        defer { try? fm.removeItem(at: archive) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = tmp
        process.arguments = ["-q", "-X", "-r", archive.path, "[Content_Types].xml", "_rels", "xl"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BackupError.invalidBackup("XLSX konnte nicht erstellt werden (zip-Code \(process.terminationStatus))") }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: archive, to: destination)
    }

    /// Vollständiger Datenexport als JSON (alle Entitäten, Buchungen, Audit-Trail).
    public static func fullJSONExport(repository: FinanceRepository, to destination: URL) throws {
        var root: [String: Any] = [:]
        for kind in ["institution", "account", "category", "budget_line", "rule", "import_profile", "loan", "loan_event", "security",
                     "investment_tx", "price_quote", "position_snapshot", "balance_snapshot", "company", "company_statement",
                     "company_valuation", "reminder", "fx_rate", "settings"] {
            let rows = try repository.db.query("SELECT payload FROM entities WHERE kind = ?", [.text(kind)])
            root[kind] = rows.compactMap { $0.string("payload").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } }
        }
        root["transactions"] = try repository.db.query("SELECT payload, deleted FROM transactions").compactMap { r -> Any? in
            guard let p = r.string("payload"), var obj = try? JSONSerialization.jsonObject(with: Data(p.utf8)) as? [String: Any] else { return nil }
            obj["_deleted"] = (r.int("deleted") ?? 0) == 1
            return obj
        }
        root["transaction_originals"] = try repository.db.query("SELECT transaction_id, raw_json, imported_at FROM transaction_originals").map { r in
            ["transaction_id": r.string("transaction_id") ?? "", "imported_at": r.string("imported_at") ?? "",
             "raw": r.string("raw_json").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? [:]] as [String: Any]
        }
        root["audit_log"] = try repository.db.query("SELECT seq, at, entity_kind, entity_id, action, reason, actor FROM audit_log ORDER BY seq").map { r in
            ["seq": r.int("seq") ?? 0, "at": r.string("at") ?? "", "kind": r.string("entity_kind") ?? "", "id": r.string("entity_id") ?? "",
             "action": r.string("action") ?? "", "reason": r.string("reason") ?? "", "actor": r.string("actor") ?? ""] as [String: Any]
        }
        root["documents"] = try repository.documents().map { ["id": $0.id.uuidString, "file": $0.fileName, "sha256": $0.sha256, "path": $0.storedPath] }
        root["exported_at"] = ISO8601DateFormatter().string(from: Date())
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: destination, options: .atomic)
    }
}
