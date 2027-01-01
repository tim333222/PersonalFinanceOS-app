import Foundation
import FinanceCore
#if canImport(PDFKit)
import PDFKit
import Vision
import AppKit
import CoreImage
import Compression
#endif

/// Liest einen E-Steuerauszug (eCH-0196) vollständig lokal: zuerst ein als PDF-Anhang eingebettetes XML,
/// sonst die PDF417-Barcodes der Barcode-Seiten (Vision erkennt die Symbole, die App setzt die Segmente zusammen,
/// entpackt zlib und liest das XML). Nichts verlässt den Mac.
public enum ETaxReader {

    public struct Result: Sendable {
        public let statement: TaxStatement
        public let xml: Data
        /// „PDF-Anhang“ oder „Barcodes (n Segmente)“.
        public let source: String
        public let findings: [TaxStatementCheck.Finding]
    }

    public enum ReadError: Error, LocalizedError {
        case unreadable, noBarcodes, incomplete(String), inflate, parse(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable: return "Das PDF konnte nicht geöffnet werden."
            case .noBarcodes: return "Keine E-Steuer-Barcodes gefunden. Ist es der E-Steuerauszug (mit Barcode-Seiten am Schluss)?"
            case .incomplete(let m): return "Barcodes unvollständig: \(m)"
            case .inflate: return "Die Barcode-Daten liessen sich nicht entpacken."
            case .parse(let m): return "Die Daten des E-Steuerauszugs sind nicht lesbar: \(m)"
            }
        }
    }

    /// Hinweise im Text, dass ein PDF ein E-Steuerauszug ist (dann lohnt sich die Barcode-Suche).
    public static func looksLikeTaxStatement(text: String) -> Bool {
        let n = TextNormalizer.normalize(text)
        let strong = ["STEUERAUSZUG", "E-STEUER", "ECH-0196", "ECH 0196", "TAX STATEMENT", "E-TAX", "RELEVE FISCAL", "ESTRATTO FISCALE", "STEUERVERZEICHNIS", "STEUERBERICHT", "STEUERREPORT"]
        if strong.contains(where: { n.contains($0) }) { return true }
        return n.contains("STEUERWERT") && n.contains("VERRECHNUNGSSTEUER")
    }

    // MARK: zlib

    /// zlib (RFC 1950) entpacken; Prüfsumme Adler-32 wird kontrolliert. Fällt auf rohes Deflate zurück.
    public static func inflate(_ bytes: [UInt8]) -> Data? {
        guard bytes.count > 2 else { return nil }
        let cmf = bytes[0], flg = bytes[1]
        let isZlib = (Int(cmf) << 8 | Int(flg)) % 31 == 0 && cmf & 0x0F == 8
        if isZlib, bytes.count > 6 {
            let start = flg & 0x20 != 0 ? 6 : 2
            let body = Array(bytes[start..<(bytes.count - 4)])
            if let out = rawInflate(body) {
                let expected = UInt32(bytes[bytes.count - 4]) << 24 | UInt32(bytes[bytes.count - 3]) << 16
                    | UInt32(bytes[bytes.count - 2]) << 8 | UInt32(bytes[bytes.count - 1])
                if adler32(out) == expected { return out }
            }
        }
        return rawInflate(bytes)
    }

    static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        return b << 16 | a
    }

    static func rawInflate(_ input: [UInt8]) -> Data? {
        #if canImport(Compression)
        var capacity = max(256 * 1024, input.count * 30)
        while capacity <= 128 * 1024 * 1024 {
            var out = [UInt8](repeating: 0, count: capacity)
            let n = input.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_decode_buffer(dst.baseAddress!, capacity, src.baseAddress!, input.count, nil, COMPRESSION_ZLIB)
                }
            }
            if n == 0 { return nil }
            if n < capacity { return Data(out[0..<n]) }
            capacity *= 4
        }
        #endif
        return nil
    }

    /// XML aus zusammengesetzten Barcode-Bytes.
    public static func statement(fromBarcodeBytes bytes: [UInt8]) throws -> (TaxStatement, Data) {
        guard let xml = inflate(bytes) else { throw ReadError.inflate }
        do { return (try TaxStatementParser.parse(xml), xml) } catch { throw ReadError.parse(error.localizedDescription) }
    }

    // MARK: PDF

    #if canImport(PDFKit)
    public static func read(_ url: URL) throws -> Result {
        // 1. Eingebettetes XML (signierte Fassung, falls die Bank sie mitgibt)
        for data in embeddedFiles(url) where TaxStatementParser.looksLikeTaxStatement(data) {
            if let t = try? TaxStatementParser.parse(data) {
                return Result(statement: t, xml: data, source: "PDF-Anhang", findings: TaxStatementCheck.check(t))
            }
        }
        // 2. Barcodes, von der letzten Seite rückwärts
        guard let document = PDFDocument(url: url) else { throw ReadError.unreadable }
        var segments: [PDF417Macro.Segment] = []
        var plain: [(page: Int, y: CGFloat, data: [UInt8])] = []
        var lastError: Error?
        for index in stride(from: document.pageCount - 1, through: 0, by: -1) {
            guard let page = document.page(at: index) else { continue }
            var found = scan(page, dpi: 300)
            if found.segments.isEmpty && found.plain.isEmpty && index >= document.pageCount - 3 { found = scan(page, dpi: 450) }
            segments += found.segments
            plain += found.plain.map { (index, $0.y, $0.data) }
            if !segments.isEmpty {
                do {
                    let bytes = try PDF417Macro.assemble(segments)
                    let (t, xml) = try statement(fromBarcodeBytes: bytes)
                    let count = Set(segments.compactMap(\.index)).count
                    return Result(statement: t, xml: xml, source: "Barcodes (\(count) Segment\(count == 1 ? "" : "e"))", findings: TaxStatementCheck.check(t))
                } catch {
                    lastError = error   // noch nicht vollständig – weitere Seiten lesen
                }
            }
        }
        // 3. Ohne Macro-Angaben (Vision lieferte nur Nutzdaten): Reihenfolgen probieren, zlib-Prüfsumme entscheidet
        if !plain.isEmpty {
            let forward = plain.sorted { ($0.page, -$0.y) < ($1.page, -$1.y) }.flatMap(\.data)
            let reversed = plain.sorted { ($0.page, -$0.y) > ($1.page, -$1.y) }.flatMap(\.data)
            for candidate in [forward, reversed] {
                if let (t, xml) = try? statement(fromBarcodeBytes: candidate) {
                    return Result(statement: t, xml: xml, source: "Barcodes (\(plain.count) Symbole)", findings: TaxStatementCheck.check(t))
                }
            }
        }
        if let assembly = lastError as? PDF417Macro.AssemblyError { throw ReadError.incomplete(assembly.localizedDescription) }
        if let lastError { throw lastError }
        throw ReadError.noBarcodes
    }

    /// Diagnose für Tests: was Vision je Seite erkennt.
    public static func diagnose(_ url: URL) -> [String] {
        guard let document = PDFDocument(url: url) else { return ["PDF nicht lesbar"] }
        var out = ["Anhänge: \(embeddedFiles(url).count)"]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for dpi in [CGFloat(300), 450] {
                let s = scan(page, dpi: dpi)
                let request = VNDetectBarcodesRequest()
                request.symbologies = [.pdf417, .code128]
                let bounds = page.bounds(for: .mediaBox)
                let img = page.thumbnail(of: NSSize(width: bounds.width * dpi / 72, height: bounds.height * dpi / 72), for: .mediaBox)
                var rect = CGRect(origin: .zero, size: img.size)
                var raw = "–"
                if let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                    try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
                    raw = (request.results ?? []).map { o in
                        let d = o.barcodeDescriptor as? CIPDF417CodeDescriptor
                        return "\(o.symbology.rawValue)(desc:\(d != nil) payload:\(d?.errorCorrectedPayload.count ?? -1) rows:\(d?.rowCount ?? -1) cols:\(d?.columnCount ?? -1) str:\(o.payloadStringValue?.prefix(12) ?? "-"))"
                    }.joined(separator: ", ")
                }
                out.append("Seite \(index + 1) @\(Int(dpi)) dpi: Macro \(s.segments.compactMap(\.index)), ohne Macro \(s.plain.count); Vision: \(raw)")
            }
        }
        return out
    }

    struct PageScan {
        var segments: [PDF417Macro.Segment] = []
        var plain: [(y: CGFloat, data: [UInt8])] = []
    }

    static func scan(_ page: PDFPage, dpi: CGFloat) -> PageScan {
        let bounds = page.bounds(for: .mediaBox)
        let scale = dpi / 72
        let image = page.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return PageScan() }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.pdf417]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? handler.perform([request])) != nil else { return PageScan() }
        var out = PageScan()
        for obs in request.results ?? [] {
            if let descriptor = obs.barcodeDescriptor as? CIPDF417CodeDescriptor,
               let cw = PDF417Macro.codewords(fromPayload: descriptor.errorCorrectedPayload),
               let segment = PDF417Macro.decode(codewords: cw) {
                if segment.index != nil { out.segments.append(segment) } else { out.plain.append((obs.boundingBox.midY, segment.data)) }
                continue
            }
            if #available(macOS 15.0, *), let data = obs.payloadData {
                out.plain.append((obs.boundingBox.midY, [UInt8](data)))
            }
        }
        return out
    }

    /// Eingebettete Dateien (Dokument-Anhänge und Datei-Anmerkungen) über CoreGraphics lesen.
    static func embeddedFiles(_ url: URL) -> [Data] {
        guard let doc = CGPDFDocument(url as CFURL), let catalog = doc.catalog else { return [] }
        var out: [Data] = []
        func fileData(_ spec: CGPDFDictionaryRef) {
            var ef: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(spec, "EF", &ef), let ef else { return }
            for key in ["F", "UF"] {
                var stream: CGPDFStreamRef?
                if CGPDFDictionaryGetStream(ef, key, &stream), let stream {
                    var format = CGPDFDataFormat.raw
                    if let data = CGPDFStreamCopyData(stream, &format) as Data? { out.append(data); return }
                }
            }
        }
        func walk(_ node: CGPDFDictionaryRef, depth: Int) {
            guard depth < 12 else { return }
            var names: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(node, "Names", &names), let names {
                var i = 1
                while i < CGPDFArrayGetCount(names) {
                    var spec: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(names, i, &spec), let spec { fileData(spec) }
                    i += 2
                }
            }
            var kids: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(node, "Kids", &kids), let kids {
                for k in 0..<CGPDFArrayGetCount(kids) {
                    var kid: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(kids, k, &kid), let kid { walk(kid, depth: depth + 1) }
                }
            }
        }
        var namesDict: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Names", &namesDict), let namesDict {
            var ef: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(namesDict, "EmbeddedFiles", &ef), let ef { walk(ef, depth: 0) }
        }
        // Datei-Anmerkungen auf den Seiten
        for p in 0..<doc.numberOfPages {
            guard let page = doc.page(at: p + 1), let dict = page.dictionary else { continue }
            var annots: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict, "Annots", &annots), let annots else { continue }
            for a in 0..<CGPDFArrayGetCount(annots) {
                var annot: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annots, a, &annot), let annot else { continue }
                var subtype: UnsafePointer<Int8>?
                guard CGPDFDictionaryGetName(annot, "Subtype", &subtype), let subtype, String(cString: subtype) == "FileAttachment" else { continue }
                var fs: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(annot, "FS", &fs), let fs { fileData(fs) }
            }
        }
        return out
    }
    #endif
}
