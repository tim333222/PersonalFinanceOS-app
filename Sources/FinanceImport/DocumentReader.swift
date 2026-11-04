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
                let layout = layoutLines(page: page, text: embedded)
                lines.append(contentsOf: layout.isEmpty ? embedded.components(separatedBy: .newlines) : layout)
            } else {
                lines.append(contentsOf: try ocr(page: page))
                ocrPages.append(index + 1)
            }
        }
        return .text(lines: lines, pageCount: document.pageCount, usedOCR: !ocrPages.isEmpty, ocrPages: ocrPages)
    }

    /// Liest die Wörter des PDF-Textes mit ihrer Position und baut daraus Zeilen im Spaltenraster.
    /// Die Worttrennung stammt aus dem PDF selbst (Leerzeichen/Zeilenumbrüche im Text) – zuverlässiger als
    /// Zeichenabstände, die PDFKit nicht immer korrekt liefert. Ein Wort endet zusätzlich bei einem Zeilen-
    /// oder Spaltensprung (andere Höhe bzw. Rücksprung nach links).
    static func layoutLines(page: PDFPage, text: String) -> [String] {
        // Wichtig: Zeichen und Position über DIESELBE Zählung von PDFKit abfragen.
        // `page.string` zählt Zeilenumbrüche anders als `characterBounds(at:)` – sonst verschiebt sich
        // pro Zeile ein Zeichen in die nächste.
        let count = page.numberOfCharacters
        var words: [Glyph] = []
        var current = ""
        var minX = 0.0, maxX = 0.0, sumY = 0.0, maxH = 0.0, glyphCount = 0
        var lastRect: CGRect?
        var visible = 0
        var positioned = 0

        func flush() {
            if !current.isEmpty && glyphCount > 0 {
                words.append(Glyph(text: current, minX: minX, maxX: maxX, midY: sumY / Double(glyphCount), height: max(maxH, 1)))
            }
            current = ""; glyphCount = 0; sumY = 0; maxH = 0; lastRect = nil
        }

        for i in 0..<count {
            guard let sel = page.selection(for: NSRange(location: i, length: 1)), let str = sel.string, let ch = str.first else { continue }
            if ch.isWhitespace || ch.isNewline { flush(); continue }
            visible += 1
            let r = page.characterBounds(at: i)
            guard r.height > 0 || r.width > 0 else { continue }
            positioned += 1
            if let last = lastRect {
                let newLine = abs(r.midY - last.midY) > max(last.height, r.height) * 0.5
                let jumpBack = r.minX < last.minX - 1
                let bigGap = r.minX - last.maxX > max(last.height, r.height) * 1.2
                if newLine || jumpBack || bigGap { flush() }
            }
            if current.isEmpty { minX = Double(r.minX) }
            current.append(ch)
            maxX = max(Double(r.maxX), Double(r.minX))
            sumY += Double(r.midY)
            maxH = max(maxH, Double(r.height))
            glyphCount += 1
            lastRect = r
        }
        flush()
        guard visible > 0, Double(positioned) / Double(visible) > 0.9 else { return [] }
        return LayoutRenderer.lines(from: words, glyphsAreWords: true)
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
