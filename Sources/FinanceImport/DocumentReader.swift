import Foundation
import FinanceCore
#if canImport(PDFKit)
import PDFKit
import Vision
import AppKit
#endif

/// Ergebnis des lokalen Einlesens einer Datei.
public enum DocumentContent {
    /// Tabellarische Daten (CSV, XLSX, TXT mit Trennzeichen).
    case table(CSVTable)
    /// Textzeilen (PDF-Text oder OCR).
    case text(lines: [String], pageCount: Int, usedOCR: Bool, ocrPages: [Int])
}

public enum DocumentReadError: Error, LocalizedError {
    case unsupported(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported(let m): return m
        case .unreadable(let m): return "Datei konnte nicht gelesen werden: \(m)"
        }
    }
}

/// Liest Dokumente ausschliesslich lokal. Es findet keinerlei Netzwerkkommunikation statt –
/// dieses Modul importiert bewusst kein Netzwerk-Framework.
public enum DocumentReader {

    public static func read(_ url: URL, forceOCR: Bool = false) throws -> DocumentContent {
        switch url.pathExtension.lowercased() {
        case "csv":
            return .table(CSVParser.parse(CSVParser.decode(try Data(contentsOf: url))))
        case "txt", "tsv":
            let text = CSVParser.decode(try Data(contentsOf: url))
            let table = CSVParser.parse(text)
            // Tabellarisch, wenn die meisten Zeilen gleich viele Spalten (> 2) haben.
            let widths = table.rows.map(\.count)
            if let mode = Dictionary(grouping: widths, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key,
               mode > 2, Double(widths.filter { $0 == mode }.count) / Double(max(widths.count, 1)) > 0.6 {
                return .table(table)
            }
            return .text(lines: text.components(separatedBy: .newlines), pageCount: 1, usedOCR: false, ocrPages: [])
        case "xlsx", "xlsm":
            return .table(try XLSXReader.read(url))
        case "xls":
            throw DocumentReadError.unsupported("Das alte Excel-Format .xls (BIFF) kann nicht lokal und zuverlässig gelesen werden. Bitte die Datei in Excel oder Numbers als .xlsx oder .csv speichern – das ist verlustfrei.")
        case "pdf":
            #if canImport(PDFKit)
            return try PDFTextExtractor.extract(url, forceOCR: forceOCR)
            #else
            throw DocumentReadError.unsupported("PDF-Verarbeitung erfordert macOS.")
            #endif
        case "png", "jpg", "jpeg", "heic", "tiff":
            #if canImport(PDFKit)
            return try PDFTextExtractor.ocrImageFile(url)
            #else
            throw DocumentReadError.unsupported("OCR erfordert macOS.")
            #endif
        default:
            throw DocumentReadError.unsupported("Dateityp .\(url.pathExtension) wird nicht unterstützt. Unterstützt: PDF, CSV, XLSX, TXT sowie Bilder (OCR).")
        }
    }
}

#if canImport(PDFKit)
/// PDF-Text über PDFKit; Seiten ohne eingebetteten Text werden lokal per Vision-OCR erkannt.
public enum PDFTextExtractor {

    public static func extract(_ url: URL, forceOCR: Bool = false) throws -> DocumentContent {
        guard let document = PDFDocument(url: url) else { throw DocumentReadError.unreadable(url.lastPathComponent) }
        if document.isEncrypted && document.isLocked {
            throw DocumentReadError.unreadable("Das PDF ist passwortgeschützt. Bitte entsperrt speichern und erneut importieren.")
        }
        var lines: [String] = []
        var ocrPages: [Int] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let embedded = page.string ?? ""
            if !forceOCR && embedded.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                // Zeilen aus Zeichenpositionen rekonstruieren (Tabellen bleiben zeilen- und spaltentreu);
                // Rückfall auf den Rohtext, falls die Positionen fehlen.
                if let result = layout(page: page), result.wordMatch >= 0.9 {
                    lines.append(contentsOf: result.lines)
                } else {
                    lines.append(contentsOf: embedded.components(separatedBy: .newlines))
                }
            } else {
                lines.append(contentsOf: try ocr(page: page))
                ocrPages.append(index + 1)
            }
        }
        return .text(lines: lines, pageCount: document.pageCount, usedOCR: !ocrPages.isEmpty, ocrPages: ocrPages)
    }

    /// Ergebnis einer Layout-Rekonstruktion mit Qualitätskennzahl.
    public struct LayoutResult {
        public let lines: [String]
        public let method: String
        /// Anteil der rekonstruierten Wörter, die exakt so im PDF-Text vorkommen (1.0 = perfekt).
        public let wordMatch: Double
    }

    /// Rekonstruiert die Zeilen einer PDF-Seite spaltengetreu.
    ///
    /// Zwei Verfahren werden gerechnet und gegen den Originaltext geprüft:
    /// A) Zeichenweise: Text UND Position jedes Zeichens stammen aus derselben PDFKit-Auswahl
    ///    (`page.string` und `characterBounds(at:)` zählen Zeilenumbrüche unterschiedlich).
    ///    Liefert exakte Spaltenpositionen.
    /// B) Zeilenweise über `selectionsByLine()` als Rückfall.
    /// Verwendet wird A, wenn praktisch alle Wörter stimmen, sonst das Verfahren mit der besseren Übereinstimmung.
    public static func layout(page: PDFPage) -> LayoutResult? {
        let text = page.string ?? ""
        let reference = Set(text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init))
        guard !reference.isEmpty else { return nil }
        func score(_ lines: [String]) -> Double {
            let tokens = lines.flatMap { $0.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
            guard !tokens.isEmpty else { return 0 }
            return Double(tokens.filter { reference.contains($0) }.count) / Double(tokens.count)
        }
        let a = characterLayout(page: page, text: text)
        let scoreA = score(a)
        if scoreA >= 0.98 { return LayoutResult(lines: a, method: "zeichenweise", wordMatch: scoreA) }
        let b = lineLayout(page: page)
        let scoreB = score(b)
        if scoreA >= scoreB && !a.isEmpty { return LayoutResult(lines: a, method: "zeichenweise", wordMatch: scoreA) }
        if !b.isEmpty { return LayoutResult(lines: b, method: "zeilenweise", wordMatch: scoreB) }
        return nil
    }

    /// Verfahren A: Wörter aus dem PDF-Text, Position je Zeichen aus der Auswahl dieses Zeichens.
    static func characterLayout(page: PDFPage, text: String) -> [String] {
        let ns = text as NSString
        var words: [Glyph] = []
        var current = ""
        var minX = 0.0, maxX = 0.0, sumY = 0.0, maxH = 0.0, glyphCount = 0
        var lastRect: CGRect?

        func flush() {
            if !current.isEmpty && glyphCount > 0 {
                words.append(Glyph(text: current, minX: minX, maxX: maxX, midY: sumY / Double(glyphCount), height: max(maxH, 1)))
            }
            current = ""; glyphCount = 0; sumY = 0; maxH = 0; lastRect = nil
        }

        var i = 0
        while i < ns.length {
            let range = ns.rangeOfComposedCharacterSequence(at: i)
            i = range.location + range.length
            let piece = ns.substring(with: range)
            guard let ch = piece.first else { continue }
            if ch.isWhitespace || ch.isNewline { flush(); continue }
            guard let sel = page.selection(for: range) else { continue }
            let r = sel.bounds(for: page)
            guard r.width > 0 || r.height > 0 else { continue }
            if let last = lastRect {
                let newLine = abs(r.midY - last.midY) > max(last.height, r.height) * 0.5
                let jumpBack = r.minX < last.minX - 1
                let bigGap = r.minX - last.maxX > max(last.height, r.height) * 1.2
                if newLine || jumpBack || bigGap { flush() }
            }
            if current.isEmpty { minX = Double(r.minX) }
            current += piece
            maxX = max(Double(r.maxX), Double(r.minX))
            sumY += Double(r.midY)
            maxH = max(maxH, Double(r.height))
            glyphCount += 1
            lastRect = r
        }
        flush()
        return LayoutRenderer.lines(from: words, glyphsAreWords: true)
    }

    /// Verfahren B: PDFKit-Zeilen mit ihrem Rahmen; innerhalb der Zeile bleiben die Textabstände erhalten.
    static func lineLayout(page: PDFPage) -> [String] {
        guard let all = page.selection(for: page.bounds(for: .mediaBox)) else { return [] }
        let glyphs: [Glyph] = all.selectionsByLine().compactMap { line in
            guard let s = line.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            let r = line.bounds(for: page)
            guard r.height > 0 else { return nil }
            return Glyph(text: s.replacingOccurrences(of: "\t", with: "    "), minX: Double(r.minX), maxX: Double(r.maxX),
                         midY: Double(r.midY), height: Double(r.height))
        }
        return LayoutRenderer.lines(from: glyphs, glyphsAreWords: true)
    }

    /// Diagnose für Tests: Verfahren und Übereinstimmung je Seite.
    public static func diagnose(_ url: URL) -> [String] {
        guard let document = PDFDocument(url: url) else { return ["nicht lesbar"] }
        return (0..<document.pageCount).compactMap { i in
            guard let page = document.page(at: i), let r = layout(page: page) else { return "Seite \(i + 1): kein Text" }
            return "Seite \(i + 1): \(r.method), Wortübereinstimmung \(Int((r.wordMatch * 100).rounded())) %"
        }
    }

    static func ocr(page: PDFPage) throws -> [String] {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 300.0 / 72.0 // 300 dpi für gute Zahlenerkennung
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return [] }
        return try recognize(cgImage)
    }

    public static func ocrImageFile(_ url: URL) throws -> DocumentContent {
        guard let image = NSImage(contentsOf: url) else { throw DocumentReadError.unreadable(url.lastPathComponent) }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { throw DocumentReadError.unreadable(url.lastPathComponent) }
        return .text(lines: try recognize(cg), pageCount: 1, usedOCR: true, ocrPages: [1])
    }

    /// Lokale Texterkennung mit dem Vision-Framework. Sprachkorrektur ist deaktiviert,
    /// damit Beträge und IBANs nicht „korrigiert“ werden.
    static func recognize(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["de-DE", "fr-FR", "it-IT", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        let observations = request.results ?? []
        // Erkannte Textstücke mit Position (in Punkt bei angenommener A4-Breite) ins Spaltenraster setzen
        let pageWidth = 595.0
        let pageHeight = pageWidth * Double(image.height) / Double(max(image.width, 1))
        let glyphs: [Glyph] = observations.compactMap { obs in
            guard let candidate = obs.topCandidates(1).first else { return nil }
            let box = obs.boundingBox
            return Glyph(text: candidate.string, minX: Double(box.minX) * pageWidth, maxX: Double(box.maxX) * pageWidth,
                         midY: Double(box.midY) * pageHeight, height: Double(box.height) * pageHeight)
        }
        return LayoutRenderer.lines(from: glyphs, glyphsAreWords: true)
    }
}
#endif

/// Liest .xlsx-Dateien lokal: Entpacken mit dem macOS-eigenen `unzip`, Parsen der XML-Teile mit `XMLParser`.
public enum XLSXReader {

    public static func read(_ url: URL, sheetIndex: Int = 1) throws -> CSVTable {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("pfos-xlsx-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        // Datei zuerst in den temporären Ordner kopieren (Sandbox-kompatibel), dann lokal entpacken.
        let localCopy = tmp.appendingPathComponent("input.xlsx")
        try fm.copyItem(at: url, to: localCopy)
        let extracted = tmp.appendingPathComponent("x", isDirectory: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", localCopy.path, "-d", extracted.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw DocumentReadError.unreadable("XLSX-Archiv beschädigt") }

        var shared: [String] = []
        let sharedURL = extracted.appendingPathComponent("xl/sharedStrings.xml")
        if let data = try? Data(contentsOf: sharedURL) {
            let p = SharedStringsParser()
            let parser = XMLParser(data: data)
            parser.delegate = p
            parser.parse()
            shared = p.strings
        }
        var sheetURL = extracted.appendingPathComponent("xl/worksheets/sheet\(sheetIndex).xml")
        if !fm.fileExists(atPath: sheetURL.path) {
            let dir = extracted.appendingPathComponent("xl/worksheets")
            let candidates = (try? fm.contentsOfDirectory(atPath: dir.path))?.filter { $0.hasSuffix(".xml") }.sorted() ?? []
            guard let first = candidates.first else { throw DocumentReadError.unreadable("Kein Tabellenblatt gefunden") }
            sheetURL = dir.appendingPathComponent(first)
        }
        let sheetParser = SheetParser(shared: shared)
        let parser = XMLParser(data: try Data(contentsOf: sheetURL))
        parser.delegate = sheetParser
        guard parser.parse() else { throw DocumentReadError.unreadable("Tabellenblatt nicht lesbar") }
        return CSVTable(rows: sheetParser.rows, delimiter: ";")
    }

    final class SharedStringsParser: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inSI = false
        private var inT = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "si" { inSI = true; current = "" }
            if name == "t" && inSI { inT = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inT { current += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "t" { inT = false }
            if name == "si" { strings.append(current); inSI = false }
        }
    }

    final class SheetParser: NSObject, XMLParserDelegate {
        let shared: [String]
        var rows: [[String]] = []
        private var row: [Int: String] = [:]
        private var cellRef = ""
        private var cellType = ""
        private var value = ""
        private var capturing = false

        init(shared: [String]) { self.shared = shared }

        static func columnIndex(_ ref: String) -> Int {
            var n = 0
            for ch in ref.uppercased() {
                guard let a = ch.asciiValue, a >= 65, a <= 90 else { break }
                n = n * 26 + Int(a - 64)
            }
            return max(n - 1, 0)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "row": row = [:]
            case "c":
                cellRef = attributes["r"] ?? ""
                cellType = attributes["t"] ?? "n"
                value = ""
            case "v", "t": capturing = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if capturing { value += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "v", "t": capturing = false
            case "c":
                var text = value
                if cellType == "s", let i = Int(value), shared.indices.contains(i) { text = shared[i] }
                if cellType == "b" { text = value == "1" ? "WAHR" : "FALSCH" }
                row[SheetParser.columnIndex(cellRef)] = text
            case "row":
                let width = (row.keys.max() ?? -1) + 1
                rows.append((0..<width).map { row[$0] ?? "" })
            default: break
            }
        }
    }
}
