import Foundation
import CryptoKit
import FinanceCore

// MARK: - Speicherbare Entitäten

public protocol StoredEntity: Codable {
    static var entityKind: String { get }
    var storageID: String { get }
}

extension Institution: StoredEntity { public static var entityKind: String { "institution" }; public var storageID: String { id.uuidString } }
extension Account: StoredEntity { public static var entityKind: String { "account" }; public var storageID: String { id.uuidString } }
extension FinanceCategory: StoredEntity { public static var entityKind: String { "category" }; public var storageID: String { id } }
extension BudgetLine: StoredEntity { public static var entityKind: String { "budget_line" }; public var storageID: String { id.uuidString } }
extension CategorizationRule: StoredEntity { public static var entityKind: String { "rule" }; public var storageID: String { id.uuidString } }
extension ImportProfile: StoredEntity { public static var entityKind: String { "import_profile" }; public var storageID: String { id.uuidString } }
extension Loan: StoredEntity { public static var entityKind: String { "loan" }; public var storageID: String { id.uuidString } }
extension LoanEvent: StoredEntity { public static var entityKind: String { "loan_event" }; public var storageID: String { id.uuidString } }
extension Security: StoredEntity { public static var entityKind: String { "security" }; public var storageID: String { id.uuidString } }
extension InvestmentTransaction: StoredEntity { public static var entityKind: String { "investment_tx" }; public var storageID: String { id.uuidString } }
extension PriceQuote: StoredEntity { public static var entityKind: String { "price_quote" }; public var storageID: String { id.uuidString } }
extension PositionSnapshot: StoredEntity { public static var entityKind: String { "position_snapshot" }; public var storageID: String { id.uuidString } }
extension BalanceSnapshot: StoredEntity { public static var entityKind: String { "balance_snapshot" }; public var storageID: String { id.uuidString } }
extension CompanyProfile: StoredEntity { public static var entityKind: String { "company" }; public var storageID: String { id.uuidString } }
extension CompanyStatement: StoredEntity { public static var entityKind: String { "company_statement" }; public var storageID: String { id.uuidString } }
extension CompanyValuation: StoredEntity { public static var entityKind: String { "company_valuation" }; public var storageID: String { id.uuidString } }
extension Reminder: StoredEntity { public static var entityKind: String { "reminder" }; public var storageID: String { id.uuidString } }
extension FXRate: StoredEntity { public static var entityKind: String { "fx_rate" }; public var storageID: String { currency } }
extension AccountLink: StoredEntity { public static var entityKind: String { "account_link" }; public var storageID: String { id.uuidString } }
extension ImportRecord: StoredEntity { public static var entityKind: String { "import_record" }; public var storageID: String { id.uuidString } }
extension YearClosing: StoredEntity { public static var entityKind: String { "year_closing" }; public var storageID: String { id.uuidString } }
extension BudgetAllocation: StoredEntity { public static var entityKind: String { "budget_allocation" }; public var storageID: String { id.uuidString } }
extension TaxStatementRecord: StoredEntity { public static var entityKind: String { "tax_statement" }; public var storageID: String { id.uuidString } }
extension AppSettings: StoredEntity { public static var entityKind: String { "settings" }; public var storageID: String { "app" } }

// MARK: - Hilfstypen

public struct StoredDocument: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var fileName: String
    public var sha256: String
    public var storedPath: String
    public var kind: String
    public var importedAt: Date
    public var pageCount: Int
    public var usedOCR: Bool
}

public struct AuditEntry: Identifiable, Hashable, Sendable {
    public var id: Int64 { seq }
    public let seq: Int64
    public let at: Date
    public let entityKind: String
    public let entityID: String
    public let action: String
    public let beforeJSON: String?
    public let afterJSON: String?
    public let reason: String?
    public let actor: String
    public let undoneBy: Int64?
}

public struct ExternalRequestRecord: Identifiable, Hashable, Sendable {
    public var id: Int64 { seq }
    public let seq: Int64
    public let at: Date
    public let host: String
    public let path: String
    public let purpose: String
    public let status: String
}

public struct SearchHit: Hashable, Sendable {
    public let kind: String
    public let id: String
    public let snippet: String
}

// MARK: - Repository

/// Zentrale, ausschliesslich lokale Datenhaltung.
///
/// Grundsätze:
/// - Jede Änderung erzeugt einen Audit-Eintrag mit Vorher/Nachher (rückgängig machbar).
/// - Extrahierte Originaldaten einer Buchung werden einmalig gespeichert und sind per Trigger unveränderlich.
/// - Importe laufen in einer einzigen Datenbanktransaktion (alles oder nichts).
public final class FinanceRepository {
    public let db: SQLiteDatabase
    public let rootDirectory: URL
    public let documentsDirectory: URL
    public private(set) var fullTextSearchAvailable = false
    /// Einträge, die nicht gelesen werden konnten (bleiben unverändert gespeichert, werden nie gelöscht).
    public private(set) var unreadableEntries: [String] = []
    public static let schemaVersion = 2

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    private let iso = ISO8601DateFormatter()

    public static func defaultRootDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("PersonalFinanceOS", isDirectory: true)
    }

    public init(rootDirectory: URL = FinanceRepository.defaultRootDirectory()) throws {
        self.rootDirectory = rootDirectory
        self.documentsDirectory = rootDirectory.appendingPathComponent("Dokumente", isDirectory: true)
        try FileManager.default.createDirectory(at: documentsDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootDirectory.path)
        db = try SQLiteDatabase(path: rootDirectory.appendingPathComponent("finance.sqlite").path)
        try migrate()
    }

    // MARK: Schema

    private func migrate() throws {
        if db.userVersion < 1 {
            try db.transaction {
                try db.execute("""
                CREATE TABLE IF NOT EXISTS entities (
                    kind TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, updated_at TEXT NOT NULL,
                    PRIMARY KEY (kind, id));
                CREATE TABLE IF NOT EXISTS transactions (
                    id TEXT PRIMARY KEY, account_id TEXT NOT NULL, booking_date TEXT NOT NULL,
                    amount_minor INTEGER NOT NULL, currency TEXT NOT NULL, kind TEXT NOT NULL, category_id TEXT,
                    review_status TEXT NOT NULL, source_document_id TEXT, import_batch_id TEXT,
                    payload TEXT NOT NULL, updated_at TEXT NOT NULL, deleted INTEGER NOT NULL DEFAULT 0);
                CREATE INDEX IF NOT EXISTS idx_tx_account ON transactions(account_id, booking_date);
                CREATE INDEX IF NOT EXISTS idx_tx_status ON transactions(review_status);
                CREATE TABLE IF NOT EXISTS transaction_originals (
                    transaction_id TEXT PRIMARY KEY, document_id TEXT, imported_at TEXT NOT NULL,
                    raw_json TEXT NOT NULL, initial_payload TEXT NOT NULL);
                CREATE TRIGGER IF NOT EXISTS originals_immutable_update BEFORE UPDATE ON transaction_originals
                    BEGIN SELECT RAISE(ABORT, 'Originaldaten sind unveränderlich'); END;
                CREATE TRIGGER IF NOT EXISTS originals_immutable_delete BEFORE DELETE ON transaction_originals
                    BEGIN SELECT RAISE(ABORT, 'Originaldaten sind unveränderlich'); END;
                CREATE TABLE IF NOT EXISTS documents (
                    id TEXT PRIMARY KEY, file_name TEXT NOT NULL, sha256 TEXT NOT NULL UNIQUE, stored_path TEXT NOT NULL,
                    kind TEXT NOT NULL, imported_at TEXT NOT NULL, page_count INTEGER NOT NULL DEFAULT 0,
                    used_ocr INTEGER NOT NULL DEFAULT 0, extracted_text TEXT);
                CREATE TABLE IF NOT EXISTS import_batches (
                    id TEXT PRIMARY KEY, document_id TEXT, account_id TEXT, created_at TEXT NOT NULL, summary TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS audit_log (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, entity_kind TEXT NOT NULL, entity_id TEXT NOT NULL,
                    action TEXT NOT NULL, before_json TEXT, after_json TEXT, reason TEXT, actor TEXT NOT NULL, undone_by INTEGER);
                CREATE INDEX IF NOT EXISTS idx_audit_entity ON audit_log(entity_id);
                CREATE TRIGGER IF NOT EXISTS audit_append_only BEFORE UPDATE OF at, entity_kind, entity_id, action, before_json, after_json, reason, actor ON audit_log
                    BEGIN SELECT RAISE(ABORT, 'Audit-Trail ist unveränderlich'); END;
                CREATE TRIGGER IF NOT EXISTS audit_no_delete BEFORE DELETE ON audit_log
                    BEGIN SELECT RAISE(ABORT, 'Audit-Trail ist unveränderlich'); END;
                PRAGMA user_version = 1;
                """)
            }
        }
        if db.userVersion < 2 {
            try db.transaction {
                try db.execute("""
                CREATE TABLE IF NOT EXISTS external_requests (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, host TEXT NOT NULL, path TEXT NOT NULL,
                    purpose TEXT NOT NULL, status TEXT NOT NULL);
                PRAGMA user_version = 2;
                """)
            }
        }
        do {
            try db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(ref_kind UNINDEXED, ref_id UNINDEXED, content, tokenize='unicode61 remove_diacritics 2')")
            fullTextSearchAvailable = true
        } catch {
            fullTextSearchAvailable = false // Fallback: LIKE-Suche
        }
    }

    // MARK: Generische Entitäten

    /// Liest alle Einträge eines Typs. Ein einzelner unlesbarer Eintrag (z. B. aus einer künftigen Version)
    /// blockiert nie den Rest; er bleibt unverändert in der Datenbank und wird gemeldet.
    public func all<T: StoredEntity>(_ type: T.Type) throws -> [T] {
        try db.query("SELECT id, payload FROM entities WHERE kind = ?", [.text(T.entityKind)]).compactMap { row in
            guard let json = row.string("payload") else { return nil }
            do {
                return try decoder.decode(T.self, from: Data(json.utf8))
            } catch {
                let note = "\(T.entityKind)/\(row.string("id") ?? "?")"
                if !unreadableEntries.contains(note) { unreadableEntries.append(note) }
                return nil
            }
        }
    }

    public func save<T: StoredEntity>(_ entity: T, reason: String? = nil, actor: String = "Benutzer") throws {
        try db.transaction { try saveInternal(entity, reason: reason, actor: actor) }
    }

    public func saveAll<T: StoredEntity>(_ entities: [T], reason: String? = nil, actor: String = "Benutzer") throws {
        try db.transaction { for e in entities { try saveInternal(e, reason: reason, actor: actor) } }
    }

    private func saveInternal<T: StoredEntity>(_ entity: T, reason: String?, actor: String) throws {
        let json = try encodeString(entity)
        let before = try db.query("SELECT payload FROM entities WHERE kind = ? AND id = ?",
                                  [.text(T.entityKind), .text(entity.storageID)]).first?.string("payload")
        if before == json { return }
        try db.run("INSERT INTO entities (kind, id, payload, updated_at) VALUES (?, ?, ?, ?) ON CONFLICT(kind, id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at",
                   [.text(T.entityKind), .text(entity.storageID), .text(json), .text(iso.string(from: Date()))])
        try audit(kind: T.entityKind, id: entity.storageID, action: before == nil ? "create" : "update", before: before, after: json, reason: reason, actor: actor)
    }

    public func delete<T: StoredEntity>(_ entity: T, reason: String? = nil) throws {
        try db.transaction {
            let before = try db.query("SELECT payload FROM entities WHERE kind = ? AND id = ?",
                                      [.text(T.entityKind), .text(entity.storageID)]).first?.string("payload")
            try db.run("DELETE FROM entities WHERE kind = ? AND id = ?", [.text(T.entityKind), .text(entity.storageID)])
            try audit(kind: T.entityKind, id: entity.storageID, action: "delete", before: before, after: nil, reason: reason, actor: "Benutzer")
        }
    }

    public func settings() -> AppSettings {
        (try? all(AppSettings.self).first) ?? AppSettings()
    }

    // MARK: Transaktionen

    public func allTransactions(includeDeleted: Bool = false) throws -> [Transaction] {
        try db.query("SELECT id, payload FROM transactions \(includeDeleted ? "" : "WHERE deleted = 0") ORDER BY booking_date").compactMap { row in
            guard let json = row.string("payload") else { return nil }
            do {
                return try decoder.decode(Transaction.self, from: Data(json.utf8))
            } catch {
                let note = "transaction/\(row.string("id") ?? "?")"
                if !unreadableEntries.contains(note) { unreadableEntries.append(note) }
                return nil
            }
        }
    }

    private func upsertTransaction(_ t: Transaction) throws -> String {
        let json = try encodeString(t)
        try db.run("""
            INSERT INTO transactions (id, account_id, booking_date, amount_minor, currency, kind, category_id, review_status,
                                      source_document_id, import_batch_id, payload, updated_at, deleted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
            ON CONFLICT(id) DO UPDATE SET account_id = excluded.account_id, booking_date = excluded.booking_date,
                amount_minor = excluded.amount_minor, currency = excluded.currency, kind = excluded.kind,
                category_id = excluded.category_id, review_status = excluded.review_status, payload = excluded.payload,
                updated_at = excluded.updated_at, deleted = 0
            """, [.text(t.id.uuidString), .text(t.accountID.uuidString), .text(t.bookingDate.iso), .int(t.amount.minorUnits),
                  .text(t.amount.currency), .text(t.kind.rawValue), t.categoryID.map { .text($0) } ?? .null,
                  .text(t.reviewStatus.rawValue), t.sourceDocumentID.map { .text($0.uuidString) } ?? .null,
                  t.importBatchID.map { .text($0.uuidString) } ?? .null, .text(json), .text(iso.string(from: Date()))])
        try index(kind: "transaction", id: t.id.uuidString, content: "\(t.counterparty) \(t.purpose) \(t.notes)")
        return json
    }

    private func currentPayload(transactionID: UUID) throws -> String? {
        try db.query("SELECT payload FROM transactions WHERE id = ? AND deleted = 0", [.text(transactionID.uuidString)]).first?.string("payload")
    }

    /// Ändert eine Buchung. Vorher-Zustand bleibt im Audit-Trail erhalten.
    public func updateTransaction(_ t: Transaction, reason: String? = nil, actor: String = "Benutzer") throws {
        try db.transaction {
            let before = try currentPayload(transactionID: t.id)
            let after = try upsertTransaction(t)
            if before != after {
                try audit(kind: "transaction", id: t.id.uuidString, action: before == nil ? "create" : "update",
                          before: before, after: after, reason: reason, actor: actor)
            }
        }
    }

    public func updateTransactions(_ ts: [Transaction], reason: String?, actor: String = "Benutzer") throws {
        try db.transaction {
            for t in ts {
                let before = try currentPayload(transactionID: t.id)
                let after = try upsertTransaction(t)
                if before != after {
                    try audit(kind: "transaction", id: t.id.uuidString, action: "update", before: before, after: after, reason: reason, actor: actor)
                }
            }
        }
    }

    /// Weiches Löschen: Buchung verschwindet aus Auswertungen, bleibt aber wiederherstellbar.
    public func deleteTransaction(_ id: UUID, reason: String?) throws {
        try db.transaction {
            let before = try currentPayload(transactionID: id)
            try db.run("UPDATE transactions SET deleted = 1, updated_at = ? WHERE id = ?", [.text(iso.string(from: Date())), .text(id.uuidString)])
            try audit(kind: "transaction", id: id.uuidString, action: "delete", before: before, after: nil, reason: reason, actor: "Benutzer")
        }
    }

    /// Macht einen Import rückgängig: alle Buchungen des Importstapels werden weich gelöscht (wiederherstellbar).
    public func deleteBatch(_ batchID: UUID, reason: String) throws -> Int {
        try db.transaction {
            let rows = try db.query("SELECT id, payload FROM transactions WHERE import_batch_id = ? AND deleted = 0", [.text(batchID.uuidString)])
            for row in rows {
                guard let id = row.string("id") else { continue }
                try db.run("UPDATE transactions SET deleted = 1, updated_at = ? WHERE id = ?", [.text(iso.string(from: Date())), .text(id)])
                try audit(kind: "transaction", id: id, action: "delete", before: row.string("payload"), after: nil, reason: reason, actor: "Import")
            }
            return rows.count
        }
    }

    public func originalData(of transactionID: UUID) throws -> (raw: [String: String], initial: Transaction?, importedAt: String)? {
        guard let row = try db.query("SELECT raw_json, initial_payload, imported_at FROM transaction_originals WHERE transaction_id = ?",
                                     [.text(transactionID.uuidString)]).first else { return nil }
        let raw = (row.string("raw_json")).flatMap { try? decoder.decode([String: String].self, from: Data($0.utf8)) } ?? [:]
        let initial = row.string("initial_payload").flatMap { try? decoder.decode(Transaction.self, from: Data($0.utf8)) }
        return (raw, initial, row.string("imported_at") ?? "")
    }

    // MARK: Import (atomar)

    public struct ImportCommit {
        public var document: StoredDocument?
        public var accountID: UUID
        public var batchID: UUID
        public var transactions: [(Transaction, [String: String])]
        public var snapshot: BalanceSnapshot?
        public var existingUpdates: [Transaction]
        public var extractedText: String?
        public var summary: String

        public init(document: StoredDocument?, accountID: UUID, batchID: UUID, transactions: [(Transaction, [String: String])],
                    snapshot: BalanceSnapshot?, existingUpdates: [Transaction], extractedText: String?, summary: String) {
            self.document = document
            self.accountID = accountID
            self.batchID = batchID
            self.transactions = transactions
            self.snapshot = snapshot
            self.existingUpdates = existingUpdates
            self.extractedText = extractedText
            self.summary = summary
        }
    }

    public func commitImport(_ commit: ImportCommit) throws {
        try db.transaction {
            let now = iso.string(from: Date())
            if let doc = commit.document {
                let exists = try !db.query("SELECT id FROM documents WHERE id = ?", [.text(doc.id.uuidString)]).isEmpty
                if !exists { try insertDocument(doc, extractedText: commit.extractedText) }
            }
            try db.run("INSERT INTO import_batches (id, document_id, account_id, created_at, summary) VALUES (?, ?, ?, ?, ?)",
                       [.text(commit.batchID.uuidString), commit.document.map { .text($0.id.uuidString) } ?? .null,
                        .text(commit.accountID.uuidString), .text(now), .text(commit.summary)])
            for (t, raw) in commit.transactions {
                let json = try upsertTransaction(t)
                try db.run("INSERT INTO transaction_originals (transaction_id, document_id, imported_at, raw_json, initial_payload) VALUES (?, ?, ?, ?, ?)",
                           [.text(t.id.uuidString), t.sourceDocumentID.map { .text($0.uuidString) } ?? .null, .text(now),
                            .text(try encodeString(raw)), .text(json)])
                try audit(kind: "transaction", id: t.id.uuidString, action: "import", before: nil, after: json,
                          reason: "Import \(commit.document?.fileName ?? "")", actor: "Import")
            }
            for t in commit.existingUpdates {
                let before = try currentPayload(transactionID: t.id)
                let after = try upsertTransaction(t)
                try audit(kind: "transaction", id: t.id.uuidString, action: "update", before: before, after: after,
                          reason: "Gegenbuchung eines Transfers beim Import erkannt", actor: "Import")
            }
            if let snap = commit.snapshot { try saveInternal(snap, reason: "Saldo aus Import", actor: "Import") }
        }
    }

    // MARK: Dokumente

    /// Kopiert ein Originaldokument in den lokalen, geschützten Dokumentenordner (Ablage nach SHA-256).
    public func storeDocument(from url: URL, kind: String, pageCount: Int = 0, usedOCR: Bool = false) throws -> (StoredDocument, alreadyImported: Bool) {
        let data = try Data(contentsOf: url)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let existing = try document(sha256: hash) { return (existing, true) }
        let folder = documentsDirectory.appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(hash.prefix(16))-\(url.lastPathComponent)")
        if !FileManager.default.fileExists(atPath: target.path) {
            try data.write(to: target, options: [.atomic])
        }
        let relative = target.path.replacingOccurrences(of: rootDirectory.path + "/", with: "")
        return (StoredDocument(id: UUID(), fileName: url.lastPathComponent, sha256: hash, storedPath: relative, kind: kind,
                               importedAt: Date(), pageCount: pageCount, usedOCR: usedOCR), false)
    }

    /// Registriert ein Dokument ohne Buchungsimport (z. B. GmbH-Abschluss, Schuldschein).
    public func registerDocument(_ doc: StoredDocument, extractedText: String?) throws {
        try db.transaction {
            if try db.query("SELECT id FROM documents WHERE id = ?", [.text(doc.id.uuidString)]).isEmpty {
                try insertDocument(doc, extractedText: extractedText)
            }
        }
    }

    private func insertDocument(_ doc: StoredDocument, extractedText: String?) throws {
        try db.run("INSERT INTO documents (id, file_name, sha256, stored_path, kind, imported_at, page_count, used_ocr, extracted_text) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                   [.text(doc.id.uuidString), .text(doc.fileName), .text(doc.sha256), .text(doc.storedPath), .text(doc.kind),
                    .text(iso.string(from: doc.importedAt)), .int(Int64(doc.pageCount)), .int(doc.usedOCR ? 1 : 0),
                    extractedText.map { .text($0) } ?? .null])
        try audit(kind: "document", id: doc.id.uuidString, action: "create", before: nil, after: try encodeString(doc), reason: nil, actor: "Import")
        if let text = extractedText { try index(kind: "document", id: doc.id.uuidString, content: "\(doc.fileName) \(text)") }
    }

    public func documents() throws -> [StoredDocument] {
        try db.query("SELECT * FROM documents ORDER BY imported_at DESC").compactMap(documentFromRow)
    }

    public func document(id: UUID) throws -> StoredDocument? {
        try db.query("SELECT * FROM documents WHERE id = ?", [.text(id.uuidString)]).compactMap(documentFromRow).first
    }

    private func document(sha256: String) throws -> StoredDocument? {
        try db.query("SELECT * FROM documents WHERE sha256 = ?", [.text(sha256)]).compactMap(documentFromRow).first
    }

    public func url(of document: StoredDocument) -> URL { rootDirectory.appendingPathComponent(document.storedPath) }

    private func documentFromRow(_ row: [String: SQLValue]) -> StoredDocument? {
        guard let id = row.string("id").flatMap(UUID.init(uuidString:)), let name = row.string("file_name"),
              let sha = row.string("sha256"), let path = row.string("stored_path"), let kind = row.string("kind") else { return nil }
        return StoredDocument(id: id, fileName: name, sha256: sha, storedPath: path, kind: kind,
                              importedAt: row.string("imported_at").flatMap(iso.date(from:)) ?? Date(),
                              pageCount: Int(row.int("page_count") ?? 0), usedOCR: (row.int("used_ocr") ?? 0) == 1)
    }

    // MARK: Volltextsuche

    private func index(kind: String, id: String, content: String) throws {
        guard fullTextSearchAvailable else { return }
        try db.run("DELETE FROM search_index WHERE ref_kind = ? AND ref_id = ?", [.text(kind), .text(id)])
        try db.run("INSERT INTO search_index (ref_kind, ref_id, content) VALUES (?, ?, ?)", [.text(kind), .text(id), .text(content)])
    }

    /// Volltextsuche über Verwendungszwecke, Notizen und extrahierten Dokumenttext.
    public func search(_ text: String, limit: Int = 200) throws -> [SearchHit] {
        let terms = text.split(separator: " ").map { $0.replacingOccurrences(of: "\"", with: "") }.filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }
        if fullTextSearchAvailable {
            let query = terms.map { "\"\($0)\"*" }.joined(separator: " AND ")
            return try db.query("SELECT ref_kind, ref_id, snippet(search_index, 2, '«', '»', '…', 12) AS snip FROM search_index WHERE search_index MATCH ? LIMIT ?",
                                [.text(query), .int(Int64(limit))]).compactMap { row in
                guard let k = row.string("ref_kind"), let id = row.string("ref_id") else { return nil }
                return SearchHit(kind: k, id: id, snippet: row.string("snip") ?? "")
            }
        }
        let like = "%\(terms.joined(separator: "%"))%"
        let tx = try db.query("SELECT id FROM transactions WHERE deleted = 0 AND payload LIKE ? LIMIT ?", [.text(like), .int(Int64(limit))])
            .compactMap { $0.string("id").map { SearchHit(kind: "transaction", id: $0, snippet: "") } }
        let docs = try db.query("SELECT id, file_name FROM documents WHERE extracted_text LIKE ? OR file_name LIKE ? LIMIT ?", [.text(like), .text(like), .int(Int64(limit))])
            .compactMap { r in r.string("id").map { SearchHit(kind: "document", id: $0, snippet: r.string("file_name") ?? "") } }
        return tx + docs
    }

    // MARK: Audit-Trail und Rückgängig

    private func audit(kind: String, id: String, action: String, before: String?, after: String?, reason: String?, actor: String) throws {
        try db.run("INSERT INTO audit_log (at, entity_kind, entity_id, action, before_json, after_json, reason, actor) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                   [.text(iso.string(from: Date())), .text(kind), .text(id), .text(action), before.map { .text($0) } ?? .null,
                    after.map { .text($0) } ?? .null, reason.map { .text($0) } ?? .null, .text(actor)])
    }

    public func auditTrail(entityID: String) throws -> [AuditEntry] {
        try db.query("SELECT * FROM audit_log WHERE entity_id = ? ORDER BY seq DESC", [.text(entityID)]).compactMap(auditFromRow)
    }

    public func recentAudit(limit: Int = 300) throws -> [AuditEntry] {
        try db.query("SELECT * FROM audit_log ORDER BY seq DESC LIMIT ?", [.int(Int64(limit))]).compactMap(auditFromRow)
    }

    private func auditFromRow(_ row: [String: SQLValue]) -> AuditEntry? {
        guard let seq = row.int("seq"), let kind = row.string("entity_kind"), let id = row.string("entity_id"),
              let action = row.string("action"), let actor = row.string("actor") else { return nil }
        return AuditEntry(seq: seq, at: row.string("at").flatMap(iso.date(from:)) ?? Date(), entityKind: kind, entityID: id,
                          action: action, beforeJSON: row.string("before_json"), afterJSON: row.string("after_json"),
                          reason: row.string("reason"), actor: actor, undoneBy: row.int("undone_by"))
    }

    /// Macht eine Änderung rückgängig, indem der Vorher-Zustand wiederhergestellt wird.
    /// Das Rückgängigmachen ist selbst wieder ein Audit-Eintrag (nichts wird gelöscht).
    public func undo(_ entry: AuditEntry) throws {
        guard entry.undoneBy == nil else { return }
        try db.transaction {
            if entry.entityKind == "transaction" {
                let current = try db.query("SELECT payload FROM transactions WHERE id = ?", [.text(entry.entityID)]).first?.string("payload")
                if let before = entry.beforeJSON {
                    let t = try decoder.decode(Transaction.self, from: Data(before.utf8))
                    _ = try upsertTransaction(t)
                } else {
                    try db.run("UPDATE transactions SET deleted = 1 WHERE id = ?", [.text(entry.entityID)])
                }
                try audit(kind: "transaction", id: entry.entityID, action: "undo", before: current, after: entry.beforeJSON,
                          reason: "Rückgängig: Eintrag #\(entry.seq)", actor: "Benutzer")
            } else if entry.entityKind == "document" {
                throw DatabaseError.step("Dokumentimporte werden über die zugehörigen Buchungen rückgängig gemacht.")
            } else {
                let current = try db.query("SELECT payload FROM entities WHERE kind = ? AND id = ?", [.text(entry.entityKind), .text(entry.entityID)]).first?.string("payload")
                if let before = entry.beforeJSON {
                    try db.run("INSERT INTO entities (kind, id, payload, updated_at) VALUES (?, ?, ?, ?) ON CONFLICT(kind, id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at",
                               [.text(entry.entityKind), .text(entry.entityID), .text(before), .text(iso.string(from: Date()))])
                } else {
                    try db.run("DELETE FROM entities WHERE kind = ? AND id = ?", [.text(entry.entityKind), .text(entry.entityID)])
                }
                try audit(kind: entry.entityKind, id: entry.entityID, action: "undo", before: current, after: entry.beforeJSON,
                          reason: "Rückgängig: Eintrag #\(entry.seq)", actor: "Benutzer")
            }
            let undoSeq = try db.query("SELECT MAX(seq) AS s FROM audit_log").first?.int("s") ?? 0
            try db.run("UPDATE audit_log SET undone_by = ? WHERE seq = ?", [.int(undoSeq), .int(entry.seq)])
        }
    }

    // MARK: Protokoll der Internetzugriffe (nur Marktdaten)

    public func logExternalRequest(host: String, path: String, purpose: String, status: String) {
        _ = try? db.run("INSERT INTO external_requests (at, host, path, purpose, status) VALUES (?, ?, ?, ?, ?)",
                        [.text(iso.string(from: Date())), .text(host), .text(path), .text(purpose), .text(status)])
    }

    public func externalRequests(limit: Int = 300) throws -> [ExternalRequestRecord] {
        try db.query("SELECT * FROM external_requests ORDER BY seq DESC LIMIT ?", [.int(Int64(limit))]).compactMap { r in
            guard let seq = r.int("seq") else { return nil }
            return ExternalRequestRecord(seq: seq, at: r.string("at").flatMap(iso.date(from:)) ?? Date(), host: r.string("host") ?? "",
                                         path: r.string("path") ?? "", purpose: r.string("purpose") ?? "", status: r.string("status") ?? "")
        }
    }

    // MARK: Erststart

    /// Legt die Startkonfiguration an (nur wenn noch keine Kategorien existieren).
    public func seedDefaultsIfNeeded(startMonth: YearMonth = YearMonth.current()) throws {
        let existing = try all(FinanceCategory.self)
        guard existing.isEmpty else {
            // Neue Standardkategorien späterer Versionen ergänzen, ohne Bestehendes zu verändern.
            let known = Set(existing.map(\.id))
            let missing = DefaultConfiguration.categories.filter { !known.contains($0.id) }
            if !missing.isEmpty {
                try db.transaction { for c in missing { try saveInternal(c, reason: "Neue Standardkategorie", actor: "System") } }
            }
            return
        }
        try db.transaction {
            for c in DefaultConfiguration.categories { try saveInternal(c, reason: "Startkonfiguration", actor: "System") }
            for b in DefaultConfiguration.budgetLines(from: YearMonth(startMonth.year, 1)) { try saveInternal(b, reason: "Startkonfiguration", actor: "System") }
            for i in DefaultConfiguration.institutions { try saveInternal(i, reason: "Startkonfiguration", actor: "System") }
            try saveInternal(AppSettings(), reason: "Startkonfiguration", actor: "System")
        }
    }

    // MARK: Hilfsfunktionen

    func encodeString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
