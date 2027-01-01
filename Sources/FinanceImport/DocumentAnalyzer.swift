import Foundation
import FinanceCore

/// Wofür ein Dokument verwendet wird. Die App schlägt einen Zweck vor; der Benutzer entscheidet.
public enum DocumentPurpose: String, CaseIterable, Codable, Sendable, Identifiable {
    case accountStatement, positions, valuation, companyStatement, archiveOnly

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .accountStatement: return "Konto-/Kreditkartenauszug (Buchungen)"
        case .positions: return "Depot-/Positionsauszug (Wertschriften)"
        case .valuation: return "Vermögens-/Vorsorgeauszug (Gesamtwert)"
        case .companyStatement: return "GmbH-Abschluss (Bilanz/Erfolgsrechnung)"
        case .archiveOnly: return "Nur ablegen (z. B. Schuldschein, Vertrag)"
        }
    }
}

public struct DocumentAnalysis: Sendable {
    public let url: URL
    public let fileName: String
    public let kind: String
    public let pageCount: Int
    public let usedOCR: Bool
    public let ocrPages: [Int]
    public let lines: [String]
    public let table: CSVTable?
    public var suggestedPurpose: DocumentPurpose
    public var detectedIBAN: String?
    public var matchedAccountID: UUID?
    public var matchedProfileID: UUID?
    public var layout: TableLayout?
    public var statement: StatementParseResult?
    public var records: [ParsedRecord]
    public var positions: [PositionRecord]
    public var valuations: [ValuationProposal]
    public var companyFigures: [ExtractedFigure]
    public var warnings: [String]
    /// Positionen aus dem Text eines Depot-/Vermögensauszugs (PDF/Scan) inkl. Kontrolle gegen den Gesamtwert.
    public var portfolio: PortfolioParseResult? = nil
    /// E-Steuerauszug (eCH-0196), aus PDF-Anhang oder Barcodes gelesen.
    public var taxStatement: ETaxReader.Result? = nil
    /// Sieht aus wie ein E-Steuerauszug, aber die Daten liessen sich nicht lesen.
    public var taxStatementError: String? = nil

    /// Text für Volltextsuche und Archiv.
    public var extractedText: String {
        if let table { return table.rows.map { $0.joined(separator: " ") }.joined(separator: "\n") }
        return lines.joined(separator: "\n")
    }
}

public enum DocumentAnalyzer {

    public static func analyze(_ url: URL, accounts: [Account], profiles: [ImportProfile], forceOCR: Bool = false) throws -> DocumentAnalysis {
        let content = try DocumentReader.read(url, forceOCR: forceOCR)
        let ext = url.pathExtension.lowercased()
        switch content {
        case .table(let table):
            return analyzeTable(table, url: url, kind: ext, accounts: accounts, profiles: profiles)
        case .text(let lines, let pages, let usedOCR, let ocrPages):
            var analysis = analyzeText(lines, url: url, kind: ext, pages: pages, usedOCR: usedOCR, ocrPages: ocrPages, accounts: accounts)
            #if canImport(PDFKit)
            // E-Steuerauszug: maschinenlesbare Daten (Barcodes/Anhang) haben Vorrang vor dem Text
            if ext == "pdf", ETaxReader.looksLikeTaxStatement(text: lines.joined(separator: "\n")) {
                do {
                    analysis.taxStatement = try ETaxReader.read(url)
                } catch {
                    analysis.taxStatementError = error.localizedDescription
                }
            }
            #endif
            return analysis
        }
    }

    static func analyzeTable(_ table: CSVTable, url: URL, kind: String, accounts: [Account], profiles: [ImportProfile]) -> DocumentAnalysis {
        var warnings: [String] = []
        let flat = table.rows.prefix(30).flatMap { $0 }.joined(separator: " ")
        let iban = findIBAN(flat)
        let account = matchAccount(iban: iban, accounts: accounts)
        let headerIndex = TabularImporter.detectHeaderRow(table.rows)
        let signature = headerIndex.map { TextNormalizer.normalize(table.rows[$0].joined(separator: " ")) }
        let profile = profiles.first { $0.headerSignature == signature }
            ?? profiles.first { p in account.map { p.defaultAccountID == $0.id } ?? false }
        let target = account ?? profile?.defaultAccountID.flatMap { id in accounts.first { $0.id == id } }

        var analysis = DocumentAnalysis(url: url, fileName: url.lastPathComponent, kind: kind, pageCount: 1, usedOCR: false,
                                        ocrPages: [], lines: [], table: table, suggestedPurpose: .archiveOnly,
                                        detectedIBAN: iban, matchedAccountID: target?.id, matchedProfileID: profile?.id,
                                        layout: nil, statement: nil, records: [], positions: [], valuations: [],
                                        companyFigures: [], warnings: [])
        if headerIndex != nil || profile != nil {
            let layout = TabularImporter.analyzeLayout(table, profile: profile, defaultCurrency: target?.currency ?? "CHF",
                                                       isCreditCard: target?.type == .creditCard)
            analysis.layout = layout
            analysis.records = TabularImporter.records(from: table, layout: layout)
            analysis.suggestedPurpose = .accountStatement
            if layout.dateFormat == nil { warnings.append("Datumsformat nicht erkannt – bitte Spaltenzuordnung prüfen.") }
            if layout.mapping[.amount] == nil && layout.mapping[.debit] == nil && layout.mapping[.credit] == nil {
                warnings.append("Keine Betragsspalte erkannt – bitte Spaltenzuordnung prüfen.")
            }
        }
        let positions = PositionImporter.parse(table, defaultCurrency: target?.currency ?? "CHF")
        if !positions.isEmpty {
            analysis.positions = positions
            if analysis.records.isEmpty { analysis.suggestedPurpose = .positions }
        }
        if analysis.records.isEmpty && positions.isEmpty {
            warnings.append("Weder Buchungen noch Positionen erkannt. Spaltenzuordnung manuell festlegen oder als Archivdokument ablegen.")
        }
        if target == nil && analysis.suggestedPurpose != .archiveOnly {
            warnings.append("Konto nicht automatisch erkannt – bitte Zielkonto wählen.")
        }
        analysis.warnings = warnings
        return analysis
    }

    static func analyzeText(_ lines: [String], url: URL, kind: String, pages: Int, usedOCR: Bool, ocrPages: [Int],
                            accounts: [Account]) -> DocumentAnalysis {
        let text = lines.joined(separator: "\n")
        let normalized = TextNormalizer.normalize(text)
        let statement = StatementTextParser.parse(lines: lines)
        let figures = CompanyStatementExtractor.extract(lines: lines)
        let valuations = ValuationExtractor.proposals(lines: lines)
        let portfolio = PortfolioTextParser.parse(lines: lines)
        let iban = statement.meta.iban ?? findIBAN(text)
        let account = matchAccount(iban: iban, accounts: accounts)

        let looksLikeCompany = ["BILANZ", "ERFOLGSRECHNUNG", "JAHRESRECHNUNG", "AKTIVEN", "PASSIVEN"].filter { normalized.contains($0) }.count >= 2
        let looksLikeDepot = ["DEPOTAUSZUG", "VERMOEGENSAUSZUG", "PORTFOLIO", "VORSORGEGUTHABEN", "SAEULE 3A", "VERMOEGENSUEBERSICHT"].contains { normalized.contains($0) }
        var purpose: DocumentPurpose = .archiveOnly
        if looksLikeCompany && figures.count >= 3 { purpose = .companyStatement }
        else if statement.records.count >= 1 && !looksLikeDepot { purpose = .accountStatement }
        else if !valuations.isEmpty { purpose = .valuation }
        else if statement.records.count >= 1 { purpose = .accountStatement }

        var warnings = statement.warnings
        if usedOCR {
            warnings.insert("Seite(n) \(ocrPages.map(String.init).joined(separator: ", ")) per lokaler Texterkennung (OCR) gelesen – Beträge bitte besonders sorgfältig prüfen.", at: 0)
        }
        if purpose == .accountStatement && account == nil { warnings.append("Konto nicht automatisch erkannt – bitte Zielkonto wählen.") }
        var result = DocumentAnalysis(url: url, fileName: url.lastPathComponent, kind: kind, pageCount: pages, usedOCR: usedOCR,
                                      ocrPages: ocrPages, lines: lines, table: nil, suggestedPurpose: purpose, detectedIBAN: iban,
                                      matchedAccountID: account?.id, matchedProfileID: nil, layout: nil, statement: statement,
                                      records: statement.records, positions: portfolio.positions, valuations: valuations, companyFigures: figures,
                                      warnings: warnings)
        result.portfolio = portfolio.positions.isEmpty ? nil : portfolio
        if portfolio.positions.count >= 2 && looksLikeDepot { result.suggestedPurpose = .positions }
        return result
    }

    /// Buchungen für eine bestimmte Dokumentart lesen (Kreditkarten haben andere Vorzeichenregeln).
    public static func records(of analysis: DocumentAnalysis, creditCard: Bool, currency: String) -> (records: [ParsedRecord], statement: StatementParseResult?) {
        if let table = analysis.table {
            let layout = TabularImporter.analyzeLayout(table, defaultCurrency: currency, isCreditCard: creditCard)
            return (TabularImporter.records(from: table, layout: layout), nil)
        }
        let parsed = StatementTextParser.parse(lines: analysis.lines, defaultCurrency: currency, mode: creditCard ? .creditCard : .account)
        return (parsed.records, parsed)
    }

    /// Nach manueller Änderung der Spaltenzuordnung neu einlesen.
    public static func reparse(_ analysis: DocumentAnalysis, layout: TableLayout) -> DocumentAnalysis {
        var a = analysis
        a.layout = layout
        if let table = analysis.table { a.records = TabularImporter.records(from: table, layout: layout) }
        return a
    }

    public static func profile(from layout: TableLayout, name: String, accountID: UUID?, delimiter: Character) -> ImportProfile? {
        guard let header = layout.headerRowIndex else { return nil }
        return ImportProfile(name: name, headerSignature: layout.signature, delimiter: String(delimiter), headerRowIndex: header,
                             mapping: layout.mapping, dateFormat: layout.dateFormat, decimalStyle: layout.decimalStyle,
                             signConvention: layout.signConvention, defaultAccountID: accountID, defaultCurrency: layout.defaultCurrency)
    }

    static func findIBAN(_ text: String) -> String? {
        let compact = text.uppercased()
        guard let range = compact.range(of: #"(?:CH|LI)\d{2}(?:[ \t]{0,8}[0-9A-Z]{4}){4}[ \t]{0,8}[0-9A-Z]"#, options: .regularExpression) else { return nil }
        return IBANUtil.normalize(String(compact[range]))
    }

    static func matchAccount(iban: String?, accounts: [Account]) -> Account? {
        guard let iban else { return nil }
        return accounts.first { $0.normalizedIBAN == iban }
    }
}
