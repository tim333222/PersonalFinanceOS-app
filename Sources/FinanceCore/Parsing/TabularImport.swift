import Foundation

// MARK: - CSV

public struct CSVTable: Hashable, Sendable {
    public var rows: [[String]]
    public var delimiter: Character

    public init(rows: [[String]], delimiter: Character) {
        self.rows = rows
        self.delimiter = delimiter
    }
}

public enum CSVParser {

    /// Dekodiert Bankexporte: UTF-8 (mit/ohne BOM), UTF-16 (BOM), sonst Windows-1252 / ISO-8859-1.
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE, let s = String(data: data, encoding: .utf16LittleEndian) {
            return String(s.drop(while: { $0 == "\u{FEFF}" }))
        }
        if bytes.count >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF, let s = String(data: data, encoding: .utf16BigEndian) {
            return String(s.drop(while: { $0 == "\u{FEFF}" }))
        }
        if let s = String(data: data, encoding: .utf8) {
            return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
        }
        if let s = String(data: data, encoding: .windowsCP1252) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    public static func detectDelimiter(_ text: String) -> Character {
        let lines = text.split(whereSeparator: \.isNewline).prefix(40).map(String.init).filter { !$0.isEmpty }
        let candidates: [Character] = [";", ",", "\t", "|"]
        var best: (Character, Double, Int) = (";", -1, 0)
        for c in candidates {
            let counts = lines.map { countOutsideQuotes($0, c) }.filter { $0 > 0 }
            guard !counts.isEmpty else { continue }
            let mode = Dictionary(grouping: counts, by: { $0 }).max { $0.value.count < $1.value.count }!.key
            let consistency = Double(counts.filter { $0 == mode }.count) / Double(lines.count)
            if consistency > best.1 || (consistency == best.1 && mode > best.2) { best = (c, consistency, mode) }
        }
        return best.0
    }

    static func countOutsideQuotes(_ line: String, _ c: Character) -> Int {
        var inQuotes = false
        var n = 0
        for ch in line {
            if ch == "\"" { inQuotes.toggle() } else if ch == c && !inQuotes { n += 1 }
        }
        return n
    }

    /// RFC-4180-kompatibles Parsing inkl. Anführungszeichen, doppelter Anführungszeichen und Zeilenumbrüchen in Feldern.
    public static func parse(_ text: String, delimiter: Character? = nil) -> CSVTable {
        let d = delimiter ?? detectDelimiter(text)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(text).makeIterator()
        var pending: Character? = nil
        func next() -> Character? {
            if let p = pending { pending = nil; return p }
            return iterator.next()
        }
        while let ch = next() {
            if inQuotes {
                if ch == "\"" {
                    if let n = next() {
                        if n == "\"" { field.append("\"") } else { inQuotes = false; pending = n }
                    } else { inQuotes = false }
                } else {
                    field.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == d {
                row.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                row.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(ch)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field.trimmingCharacters(in: .whitespaces))
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
        }
        return CSVTable(rows: rows, delimiter: d)
    }
}

// MARK: - Spaltenzuordnung

public enum ColumnRole: String, Codable, CaseIterable, Sendable {
    case bookingDate, transactionDate, valueDate, amount, debit, credit, currency, counterparty, purpose,
         balance, reference, counterpartyIBAN, ignore, state, fee

    public var label: String {
        switch self {
        case .bookingDate: return "Buchungsdatum"
        case .transactionDate: return "Transaktionsdatum"
        case .valueDate: return "Valuta"
        case .amount: return "Betrag (mit Vorzeichen)"
        case .debit: return "Belastung"
        case .credit: return "Gutschrift"
        case .currency: return "Währung"
        case .counterparty: return "Gegenpartei"
        case .purpose: return "Text / Verwendungszweck"
        case .balance: return "Saldo"
        case .reference: return "Transaktions-ID"
        case .counterpartyIBAN: return "IBAN Gegenpartei"
        case .ignore: return "Ignorieren"
        case .state: return "Status (storniert/abgelehnt wird übersprungen)"
        case .fee: return "Gebühr"
        }
    }

    static let synonyms: [ColumnRole: [String]] = [
        .bookingDate: ["BUCHUNGSDATUM", "BUCHUNGSTAG", "DATUM", "DATE", "BOOKING DATE", "DATE COMPTABLE", "ABSCHLUSSDATUM", "DATUM BUCHUNG", "BOOKED",
                       "COMPLETED DATE", "COMPLETED", "VERBUCHT AM", "BUCHUNG", "ECRITURE", "DATE D ECRITURE", "REGISTRAZIONE", "DATA DI REGISTRAZIONE",
                       "BOOKING", "DATA CONTABILE"],
        .transactionDate: ["TRANSAKTIONSDATUM", "EINKAUFSDATUM", "KAUFDATUM", "TRANSACTION DATE", "DATE DE TRANSACTION", "TRADE DATE", "HANDELSDATUM",
                           "STARTED DATE", "STARTDATUM", "STARTED", "EINKAUFS DATUM", "DATE D ACHAT", "PURCHASE DATE", "DATA TRANSAZIONE",
                           "DATA DI ACQUISTO", "DATA ACQUISTO", "TRANSAZIONE"],
        .state: ["STATE", "STATUS", "ZUSTAND", "STATETYPE", "STATO", "STATUT"],
        .fee: ["FEE", "FEES", "GEBUEHR", "GEBUEHREN"],
        .valueDate: ["VALUTA", "VALUTADATUM", "VALUE DATE", "DATE VALEUR", "WERTSTELLUNG", "VALUTADATE"],
        .amount: ["BETRAG", "AMOUNT", "MONTANT", "BETRAG CHF", "TRANSAKTIONSBETRAG", "BETRAG IN CHF", "UMSATZ", "BETRAG IN KONTOWAEHRUNG", "IMPORTO"],
        .debit: ["BELASTUNG", "LASTSCHRIFT", "SOLL", "DEBIT", "AUSGANG", "BELASTUNG CHF", "DEBIT CHF", "BELASTUNGEN", "LASTSCHRIFT IN CHF",
                 "DEBIT EN CHF", "ADDEBITO", "ADDEBITO CHF", "MONEY OUT"],
        .credit: ["GUTSCHRIFT", "HABEN", "CREDIT", "EINGANG", "GUTSCHRIFT CHF", "CREDIT CHF", "GUTSCHRIFTEN", "GUTSCHRIFT IN CHF",
                  "CREDIT EN CHF", "ACCREDITO", "ACCREDITO CHF", "MONEY IN"],
        .currency: ["WAEHRUNG", "CURRENCY", "DEVISE", "MONNAIE", "WHG"],
        .counterparty: ["EMPFAENGER", "AUFTRAGGEBER", "ZAHLUNGSEMPFAENGER", "BEGUENSTIGTER", "HAENDLER", "MERCHANT", "PAYEE", "GEGENPARTEI", "NAME", "BESCHREIBUNG 1", "ZAHLUNGSEMPFAENGER NAME",
                        "MERCHANTNAME", "COMMERCIANTE", "COMMERCANT"],
        .purpose: ["BUCHUNGSTEXT", "TEXT", "BESCHREIBUNG", "DESCRIPTION", "VERWENDUNGSZWECK", "MITTEILUNG", "AVIS", "DETAILS", "LIBELLE", "ZAHLUNGSZWECK", "BESCHREIBUNG 2", "BESCHREIBUNG 3", "BEMERKUNG",
                   "BUCHUNGSDETAILS", "TEXTE COMPTABLE", "DETAILS DE COMPTABILISATION", "DESCRIZIONE", "TESTO CONTABILE", "DETTAGLI DI CONTABILIZZAZIONE", "BOOKING TEXT", "BOOKING DETAILS"],
        .balance: ["SALDO", "BALANCE", "KONTOSTAND", "SOLDE"],
        .reference: ["REFERENZ", "TRANSAKTIONS ID", "TRANSAKTIONSNUMMER", "ID", "REFERENCE", "TRANSACTION ID", "BUCHUNGSNUMMER", "BELEGNUMMER", "TRANSACTIONID"],
        .counterpartyIBAN: ["IBAN", "IBAN EMPFAENGER", "KONTO EMPFAENGER", "IBAN GEGENPARTEI"]
    ]

    static func score(header: String, role: ColumnRole) -> Int {
        let h = TextNormalizer.normalize(header)
        guard !h.isEmpty, let list = synonyms[role] else { return 0 }
        if list.contains(h) { return 3 }
        let tokens = TextNormalizer.tokens(header)
        if list.contains(where: { TextNormalizer.contains(phrase: $0.split(separator: " ").map(String.init), in: tokens) }) { return 2 }
        return 0
    }
}

public enum SignConvention: String, Codable, CaseIterable, Sendable {
    case asIs
    /// Ausgaben positiv (typisch für Kreditkartenabrechnungen) → umkehren.
    case invert

    public var label: String { self == .asIs ? "Wie in Datei" : "Vorzeichen umkehren (Ausgaben positiv in Datei)" }
}

/// Gespeichertes Importprofil, damit wiederkehrende Exporte nicht neu konfiguriert werden müssen.
public struct ImportProfile: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// Normalisierte Kopfzeile zur Wiedererkennung.
    public var headerSignature: String
    public var delimiter: String
    public var headerRowIndex: Int
    public var mapping: [String: [Int]]
    public var dateFormat: DateFormatPattern?
    public var decimalStyle: DecimalStyle
    public var signConvention: SignConvention
    public var defaultAccountID: UUID?
    public var defaultCurrency: String

    public init(id: UUID = UUID(), name: String, headerSignature: String, delimiter: String, headerRowIndex: Int,
                mapping: [ColumnRole: [Int]], dateFormat: DateFormatPattern?, decimalStyle: DecimalStyle,
                signConvention: SignConvention, defaultAccountID: UUID?, defaultCurrency: String) {
        self.id = id
        self.name = name
        self.headerSignature = headerSignature
        self.delimiter = delimiter
        self.headerRowIndex = headerRowIndex
        self.mapping = Dictionary(uniqueKeysWithValues: mapping.map { ($0.key.rawValue, $0.value) })
        self.dateFormat = dateFormat
        self.decimalStyle = decimalStyle
        self.signConvention = signConvention
        self.defaultAccountID = defaultAccountID
        self.defaultCurrency = defaultCurrency
    }

    public var roleMapping: [ColumnRole: [Int]] {
        Dictionary(uniqueKeysWithValues: mapping.compactMap { k, v in ColumnRole(rawValue: k).map { ($0, v) } })
    }
}

public struct TableLayout: Hashable, Sendable {
    public var headerRowIndex: Int?
    public var headers: [String]
    public var mapping: [ColumnRole: [Int]]
    public var dateFormat: DateFormatPattern?
    public var decimalStyle: DecimalStyle
    public var signConvention: SignConvention
    public var defaultCurrency: String
    /// Spalte mit „Belastung/Gutschrift“ (falls vorhanden) – hat Vorrang vor dem Vorzeichen des Betrags.
    public var directionColumn: Int? = nil

    public var signature: String { TextNormalizer.normalize(headers.joined(separator: " ")) }
}

/// Eine aus einer Datei gelesene, noch nicht interpretierte Buchungszeile.
public struct ParsedRecord: Hashable, Sendable {
    public var rowNumber: Int
    public var bookingDate: LocalDate?
    public var transactionDate: LocalDate?
    public var valueDate: LocalDate?
    public var amount: Decimal?
    public var currency: String
    public var counterparty: String
    public var purpose: String
    public var balance: Decimal?
    public var reference: String?
    public var counterpartyIBAN: String?
    /// Unveränderte Originalwerte (für Audit-Trail).
    public var raw: [String: String]
    public var issues: [String]

    public init(rowNumber: Int, bookingDate: LocalDate? = nil, transactionDate: LocalDate? = nil, valueDate: LocalDate? = nil,
                amount: Decimal? = nil, currency: String = "CHF", counterparty: String = "", purpose: String = "",
                balance: Decimal? = nil, reference: String? = nil, counterpartyIBAN: String? = nil,
                raw: [String: String] = [:], issues: [String] = []) {
        self.rowNumber = rowNumber
        self.bookingDate = bookingDate
        self.transactionDate = transactionDate
        self.valueDate = valueDate
        self.amount = amount
        self.currency = currency
        self.counterparty = counterparty
        self.purpose = purpose
        self.balance = balance
        self.reference = reference
        self.counterpartyIBAN = counterpartyIBAN
        self.raw = raw
        self.issues = issues
    }

    public var isUsable: Bool { bookingDate != nil && amount != nil }
}

public enum TabularImporter {

    /// Sucht die Kopfzeile (viele Banken setzen Kontoinfos über die eigentliche Tabelle).
    public static func detectHeaderRow(_ rows: [[String]]) -> Int? {
        var best: (index: Int, score: Int)?
        for (i, row) in rows.prefix(25).enumerated() {
            var roles = Set<ColumnRole>()
            for cell in row {
                for role in ColumnRole.allCases where role != .ignore && ColumnRole.score(header: cell, role: role) >= 2 {
                    roles.insert(role)
                }
            }
            let hasDate = roles.contains(.bookingDate) || roles.contains(.transactionDate) || roles.contains(.valueDate)
            let hasAmount = roles.contains(.amount) || roles.contains(.debit) || roles.contains(.credit)
            let score = roles.count + (hasDate ? 2 : 0) + (hasAmount ? 2 : 0)
            if hasDate && hasAmount && score > (best?.score ?? 0) { best = (i, score) }
        }
        return best?.index
    }

    public static func mapColumns(headers: [String]) -> [ColumnRole: [Int]] {
        var mapping: [ColumnRole: [Int]] = [:]
        var used = Set<Int>()
        // Spezifische Rollen zuerst, damit „Datum“ nicht die Valuta-Spalte belegt.
        let order: [ColumnRole] = [.valueDate, .transactionDate, .bookingDate, .debit, .credit, .amount, .balance, .state, .fee,
                                   .currency, .reference, .counterpartyIBAN, .counterparty, .purpose]
        for role in order {
            let scored = headers.enumerated()
                .filter { !used.contains($0.offset) }
                .map { ($0.offset, ColumnRole.score(header: $0.element, role: role)) }
                .filter { $0.1 > 0 }
            if role == .purpose {
                let cols = scored.map(\.0)
                if !cols.isEmpty { mapping[.purpose] = cols; used.formUnion(cols) }
            } else if let best = scored.max(by: { $0.1 < $1.1 }) {
                mapping[role] = [best.0]
                used.insert(best.0)
            }
        }
        return mapping
    }

    /// Ermittelt Spaltenzuordnung, Datumsformat, Dezimaltrennzeichen und Vorzeichenkonvention.
    public static func analyzeLayout(_ table: CSVTable, profile: ImportProfile? = nil, defaultCurrency: String = "CHF",
                                     isCreditCard: Bool = false) -> TableLayout {
        if let profile, profile.headerRowIndex < table.rows.count {
            return TableLayout(headerRowIndex: profile.headerRowIndex, headers: table.rows[profile.headerRowIndex],
                               mapping: profile.roleMapping, dateFormat: profile.dateFormat, decimalStyle: profile.decimalStyle,
                               signConvention: profile.signConvention, defaultCurrency: profile.defaultCurrency,
                               directionColumn: directionColumn(table.rows, header: profile.headerRowIndex))
        }
        let headerIndex = detectHeaderRow(table.rows)
        let headers = headerIndex.map { table.rows[$0] } ?? []
        var mapping = mapColumns(headers: headers)
        let dataRows = Array(table.rows.dropFirst((headerIndex ?? -1) + 1))
        // Italienisch „Valuta“ = Währung (Swisscard): enthält die Spalte Währungscodes statt Daten, ist sie die Währung
        if let v = mapping[.valueDate]?.first {
            let values = dataRows.compactMap { $0.indices.contains(v) ? $0[v].trimmingCharacters(in: .whitespaces) : nil }.filter { !$0.isEmpty }
            let codes = values.filter { $0.count == 3 && $0.allSatisfy(\.isLetter) }.count
            if !values.isEmpty && Double(codes) / Double(values.count) > 0.8 {
                mapping[.valueDate] = nil
                if mapping[.currency] == nil { mapping[.currency] = [v] }
            }
        }
        let direction = directionColumn(table.rows, header: headerIndex)
        func column(_ role: ColumnRole) -> [String] {
            guard let idx = mapping[role]?.first else { return [] }
            return dataRows.compactMap { $0.indices.contains(idx) ? $0[idx] : nil }
        }
        let dateSamples = column(.bookingDate) + column(.transactionDate)
        let numberSamples = column(.amount) + column(.debit) + column(.credit) + column(.balance)
        let style = NumberParser.detectStyle(numberSamples.filter { !$0.isEmpty })
        var sign = SignConvention.asIs
        if isCreditCard, mapping[.amount] != nil {
            let values = column(.amount).compactMap { NumberParser.parse($0, style: style) }
            let positives = values.filter { $0 > 0 }.count
            if values.count > 2 && Double(positives) / Double(values.count) > 0.7 { sign = .invert }
        }
        return TableLayout(headerRowIndex: headerIndex, headers: headers, mapping: mapping,
                           dateFormat: DateParser.detect(Array(dateSamples.prefix(50))), decimalStyle: style,
                           signConvention: sign, defaultCurrency: defaultCurrency, directionColumn: direction)
    }

    /// Ausstehende (noch nicht verbuchte) und stornierte Zeilen: kommen verbucht im nächsten Export oder gar nicht.
    static let skippedStates: Set<String> = ["REVERTED", "DECLINED", "FAILED", "CANCELLED", "CANCELED", "PENDING",
                                             "STORNIERT", "ABGELEHNT", "FEHLGESCHLAGEN", "RUECKGAENGIG", "AUSSTEHEND", "ANNULLIERT",
                                             "AUTHORIZED", "AUTORISIERT", "IN SOSPESO", "EN ATTENTE", "VORGEMERKT", "OFFEN"]

    /// Wörter einer „Belastung/Gutschrift“-Spalte (Swisscard „Debit/Credit“, IT „Addebito/Accredito“).
    static let debitWords: Set<String> = ["BELASTUNG", "DEBIT", "ADDEBITO", "DEBITO", "LASTSCHRIFT", "SOLL"]
    static let creditWords: Set<String> = ["GUTSCHRIFT", "CREDIT", "KREDIT", "ACCREDITO", "CREDITO", "HABEN"]

    /// Spalte, deren Werte nur „Belastung“/„Gutschrift“ (o. ä.) sind – bestimmt das Vorzeichen eindeutig.
    public static func directionColumn(_ rows: [[String]], header: Int?) -> Int? {
        let data = Array(rows.dropFirst((header ?? -1) + 1).prefix(200))
        guard let width = data.map(\.count).max(), width > 0 else { return nil }
        for c in 0..<width {
            let values = data.compactMap { $0.indices.contains(c) ? TextNormalizer.normalize($0[c]) : nil }.filter { !$0.isEmpty }
            guard values.count >= 2 else { continue }
            let known = values.filter { debitWords.contains($0) || creditWords.contains($0) }.count
            if Double(known) / Double(values.count) >= 0.9 { return c }
        }
        return nil
    }

    public static func records(from table: CSVTable, layout: TableLayout) -> [ParsedRecord] {
        let start = (layout.headerRowIndex ?? -1) + 1
        guard start < table.rows.count else { return [] }
        let m = layout.mapping
        var result: [ParsedRecord] = []
        for (offset, row) in table.rows[start...].enumerated() {
            let rowNumber = start + offset + 1
            func cell(_ role: ColumnRole) -> String? {
                guard let idx = m[role]?.first, row.indices.contains(idx) else { return nil }
                let v = row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
            // Leere oder Summenzeilen überspringen
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            // Stornierte, abgelehnte oder fehlgeschlagene Zeilen (z. B. Revolut „REVERTED“) sind keine Buchungen
            if let state = cell(.state), TabularImporter.skippedStates.contains(TextNormalizer.normalize(state)) { continue }
            var raw: [String: String] = [:]
            for (i, value) in row.enumerated() {
                let key = layout.headers.indices.contains(i) && !layout.headers[i].isEmpty ? layout.headers[i] : "Spalte \(i + 1)"
                raw[key] = value
            }
            var r = ParsedRecord(rowNumber: rowNumber, currency: cell(.currency)?.uppercased() ?? layout.defaultCurrency, raw: raw)
            if let f = layout.dateFormat {
                r.bookingDate = cell(.bookingDate).flatMap { DateParser.parse($0, format: f) }
                r.transactionDate = cell(.transactionDate).flatMap { DateParser.parse($0, format: f) }
                r.valueDate = cell(.valueDate).flatMap { DateParser.parse($0, format: f) }
            }
            if r.bookingDate == nil { r.bookingDate = r.transactionDate ?? r.valueDate }
            // Getrennte Spalten Belastung/Gutschrift haben Vorrang (UBS: „Montant“ ist der Originalbetrag in Fremdwährung)
            let hasSignColumns = m[.debit] != nil && m[.credit] != nil && (cell(.debit) != nil || cell(.credit) != nil)
            var fromAmountColumn = false
            if let a = cell(.amount), !hasSignColumns {
                fromAmountColumn = true
                r.amount = NumberParser.parse(a, style: layout.decimalStyle)
                if r.amount == nil { r.issues.append("Betrag „\(a)“ nicht lesbar.") }
                // Separate Gebühr (z. B. Revolut): belastet zusätzlich zum Betrag
                if let feeText = cell(.fee), let fee = NumberParser.parse(feeText, style: layout.decimalStyle), fee != 0, let amt = r.amount {
                    r.amount = amt - (fee < 0 ? -fee : fee)
                }
            } else {
                let debit = cell(.debit).flatMap { NumberParser.parse($0, style: layout.decimalStyle) }
                let credit = cell(.credit).flatMap { NumberParser.parse($0, style: layout.decimalStyle) }
                if debit != nil || credit != nil {
                    let d = debit.map { $0 < 0 ? -$0 : $0 } ?? 0
                    let c = credit.map { $0 < 0 ? -$0 : $0 } ?? 0
                    r.amount = c - d
                }
            }
            if let dc = layout.directionColumn, row.indices.contains(dc), let a = r.amount {
                let word = TextNormalizer.normalize(row[dc])
                let magnitude = a < 0 ? -a : a
                if debitWords.contains(word) { r.amount = -magnitude }
                else if creditWords.contains(word) { r.amount = magnitude }
                else if layout.signConvention == .invert && fromAmountColumn { r.amount = -a }
            } else if let a = r.amount, layout.signConvention == .invert && fromAmountColumn { r.amount = -a }
            r.balance = cell(.balance).flatMap { NumberParser.parse($0, style: layout.decimalStyle) }
            r.reference = cell(.reference)
            r.counterpartyIBAN = cell(.counterpartyIBAN)
            r.counterparty = cell(.counterparty) ?? ""
            let purposeParts = (m[.purpose] ?? []).compactMap { idx -> String? in
                guard row.indices.contains(idx) else { return nil }
                let v = row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
            r.purpose = purposeParts.joined(separator: " · ")
            if r.counterparty.isEmpty, let first = purposeParts.first {
                // Häufig steht der Empfänger am Anfang des Buchungstexts („Migros Online, Zürich …“).
                r.counterparty = String(first.split(separator: ",").first ?? Substring(first)).trimmingCharacters(in: .whitespaces)
            }
            if r.bookingDate == nil { r.issues.append("Kein gültiges Datum erkannt.") }
            if r.amount == nil && r.bookingDate != nil { r.issues.append("Kein Betrag erkannt.") }
            if r.bookingDate == nil && r.amount == nil { continue } // z. B. Fusszeile
            result.append(r)
        }
        return result
    }
}
