import Foundation

/// Macro-PDF417 (Structured Append) nach ISO/IEC 15438 – so trägt der E-Steuerauszug (eCH-0196) seine Daten:
/// Das XML wird mit zlib komprimiert, in Segmente geteilt und je Segment als PDF417-Symbol gedruckt.
/// Hier werden die Codewörter eines Symbols (nach der Fehlerkorrektur) in Bytes und Macro-Angaben übersetzt;
/// das Erkennen der Symbole im Bild übernimmt Vision (FinanceImport).
public enum PDF417Macro {

    public struct Segment: Hashable, Sendable {
        /// Nutzdaten dieses Segments (Bytes).
        public var data: [UInt8]
        /// Nummer des Segments (0-basiert); nil = kein Macro-Symbol.
        public var index: Int?
        /// Datei-Kennung (gleich für alle Segmente eines Dokuments).
        public var fileID: [Int]
        /// Dateiname (beim E-Steuerauszug die Dokument-ID), falls mitgegeben.
        public var fileName: String?
        /// Anzahl Segmente, falls mitgegeben.
        public var segmentCount: Int?
        /// Letztes Segment (Abschlusscodewort 922).
        public var isLast: Bool

        public init(data: [UInt8], index: Int?, fileID: [Int], fileName: String?, segmentCount: Int?, isLast: Bool) {
            self.data = data; self.index = index; self.fileID = fileID; self.fileName = fileName
            self.segmentCount = segmentCount; self.isLast = isLast
        }
    }

    public enum AssemblyError: Error, Equatable, LocalizedError {
        case empty, mixedFiles, duplicate(Int), missing(Int), noTerminator, countMismatch

        public var errorDescription: String? {
            switch self {
            case .empty: return "Keine Barcode-Segmente gefunden."
            case .mixedFiles: return "Die Barcodes stammen aus verschiedenen Dokumenten."
            case .duplicate(let i): return "Barcode-Segment \(i + 1) kommt doppelt vor."
            case .missing(let i): return "Barcode-Segment \(i + 1) fehlt (nicht lesbar?)."
            case .noTerminator: return "Das letzte Barcode-Segment fehlt."
            case .countMismatch: return "Die Anzahl der Barcode-Segmente stimmt nicht."
            }
        }
    }

    static let textLatch = 900, byteLatch = 901, numericLatch = 902, byteShift = 913, byteLatchSix = 924
    static let macroControl = 928, macroOption = 923, macroTerminator = 922
    static let gliCharset = 927, gliGeneral = 926, gliUser = 925

    // MARK: Codewörter aus Vision

    /// Codewörter aus `CIPDF417CodeDescriptor.errorCorrectedPayload` (je 16 Bit). Die Byte-Reihenfolge ist nicht
    /// dokumentiert – gewählt wird die, bei der das erste Codewort (Anzahl Datencodewörter) passt und alle Werte ≤ 928 sind.
    public static func codewords(fromPayload data: Data) -> [Int]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes.count % 2 == 0 else { return nil }
        for bigEndian in [true, false] {
            var out: [Int] = []
            out.reserveCapacity(bytes.count / 2)
            var i = 0
            while i + 1 < bytes.count {
                let v = bigEndian ? Int(bytes[i]) << 8 | Int(bytes[i + 1]) : Int(bytes[i + 1]) << 8 | Int(bytes[i])
                out.append(v)
                i += 2
            }
            guard let n = out.first, n >= 1, n <= out.count else { continue }
            if out.prefix(n).allSatisfy({ $0 <= 928 }) { return out }
        }
        return nil
    }

    // MARK: Dekodieren

    /// Übersetzt die Codewörter eines Symbols. `codewords[0]` = Anzahl Datencodewörter (inkl. sich selbst),
    /// danach folgen Daten; Fehlerkorrektur-Codewörter am Ende werden ignoriert.
    public static func decode(codewords cw: [Int]) -> Segment? {
        guard let count = cw.first, count >= 1, count <= cw.count else { return nil }
        let end = count
        var data: [UInt8] = []
        var segment = Segment(data: [], index: nil, fileID: [], fileName: nil, segmentCount: nil, isLast: false)
        var p = 1
        var textState = TextState()
        while p < end {
            var command = cw[p]
            p += 1
            if command < 900 {        // Am Anfang gilt Textmodus
                command = textLatch
                p -= 1
            }
            var segEnd = p
            while segEnd < end && cw[segEnd] < 900 { segEnd += 1 }
            let len = segEnd - p
            if len == 0 {
                if command == macroTerminator { segment.isLast = true }
                continue
            }
            switch command {
            case byteLatch, byteLatchSix:
                textState = TextState()
                data += bytes(cw, from: p, length: len, six: command == byteLatchSix)
                p = segEnd
            case byteShift:
                guard cw[p] < 256 else { return nil }
                data.append(UInt8(cw[p]))
                p += 1
            case textLatch:
                data += text(cw, from: p, length: len, state: &textState)
                p = segEnd
            case numericLatch:
                textState = TextState()
                data += Array(numeric(cw, from: p, length: len).utf8)
                p = segEnd
            case gliCharset, gliUser:
                p += 1
            case gliGeneral:
                p += 2
            case macroControl:
                guard len >= 2 else { return nil }
                guard let idx = Int(numeric(cw, from: p, length: 2)) else { return nil }
                segment.index = idx
                segment.fileID = Array(cw[(p + 2)..<segEnd])
                p = segEnd
            case macroOption:
                let field = cw[p]
                let body = p + 1
                let bodyLen = segEnd - body
                switch field {
                case 0:
                    var st = TextState()
                    segment.fileName = String(decoding: text(cw, from: body, length: bodyLen, state: &st), as: UTF8.self)
                case 1:
                    segment.segmentCount = Int(numeric(cw, from: body, length: bodyLen))
                default:
                    break   // Zeitstempel, Absender, Empfänger, Dateigrösse, Prüfsumme: nicht benötigt
                }
                p = segEnd
            default:
                // Unbekanntes Steuercodewort: Abschnitt überspringen
                p = segEnd
            }
        }
        segment.data = data
        return segment
    }

    /// Bytemodus: je 5 Codewörter = 6 Bytes (Basis 900); Rest je Codewort ein Byte.
    static func bytes(_ cw: [Int], from start: Int, length: Int, six: Bool) -> [UInt8] {
        var out: [UInt8] = []
        var blocks = length / 5
        // Modus 901: ein letzter Fünferblock ist Einzelbytes (901 heisst „Anzahl nicht durch 6 teilbar“)
        if length % 5 == 0 && blocks >= 1 && !six { blocks -= 1 }
        var p = start
        for _ in 0..<blocks {
            var v: UInt64 = 0
            for _ in 0..<5 { v = v * 900 + UInt64(cw[p]); p += 1 }
            for k in 0..<6 { out.append(UInt8((v >> UInt64(40 - 8 * k)) & 0xFF)) }
        }
        while p < start + length { out.append(UInt8(cw[p] & 0xFF)); p += 1 }
        return out
    }

    /// Zahlenmodus: bis 15 Codewörter ergeben eine Zahl zur Basis 900; die führende „1“ entfällt.
    static func numeric(_ cw: [Int], from start: Int, length: Int) -> String {
        var out = ""
        var p = start
        var remaining = length
        while remaining > 0 {
            let n = min(remaining, 15)
            var digits: [Int] = [0]          // Dezimalziffern, niedrigste zuerst (beliebig gross)
            for _ in 0..<n {
                // digits = digits * 900 + cw[p]
                var carry = cw[p]
                for i in 0..<digits.count {
                    let v = digits[i] * 900 + carry
                    digits[i] = v % 10
                    carry = v / 10
                }
                while carry > 0 { digits.append(carry % 10); carry /= 10 }
                p += 1
            }
            let s = digits.reversed().map(String.init).joined().drop { $0 == "0" }
            out += String(s.dropFirst())     // führende 1
            remaining -= n
        }
        return out
    }

    // MARK: Textmodus

    enum TextMode { case upper, lower, mixed, punct, shiftUpper, shiftPunct }
    struct TextState { var mode: TextMode = .upper; var saved: TextMode = .upper }

    static let mixedChars: [UInt8] = Array("0123456789&\r\t,:#-.$/+%*=^".utf8)
    static let punctChars: [UInt8] = Array(";<>@[\\]_`~!\r\t,:\n-.$/\"|*()?{}'".utf8)

    static func text(_ cw: [Int], from start: Int, length: Int, state: inout TextState) -> [UInt8] {
        var values: [Int] = []
        for i in start..<(start + length) { values.append(cw[i] / 30); values.append(cw[i] % 30) }
        var out: [UInt8] = []
        for (i, code) in values.enumerated() {
            if code == 29 && i == values.count - 1 { break }   // Auffüllung
            switch state.mode {
            case .upper:
                if code < 26 { out.append(UInt8(65 + code)) }
                else if code == 26 { out.append(32) }
                else if code == 27 { state.mode = .lower }
                else if code == 28 { state.mode = .mixed }
                else { state.saved = .upper; state.mode = .shiftPunct }
            case .shiftUpper:
                state.mode = .lower
                if code < 26 { out.append(UInt8(65 + code)) } else if code == 26 { out.append(32) }
            case .lower:
                if code < 26 { out.append(UInt8(97 + code)) }
                else if code == 26 { out.append(32) }
                else if code == 27 { state.mode = .shiftUpper }
                else if code == 28 { state.mode = .mixed }
                else { state.saved = .lower; state.mode = .shiftPunct }
            case .mixed:
                if code < 25 { out.append(mixedChars[code]) }
                else if code == 25 { state.mode = .punct }
                else if code == 26 { out.append(32) }
                else if code == 27 { state.mode = .lower }
                else if code == 28 { state.mode = .upper }
                else { state.saved = .mixed; state.mode = .shiftPunct }
            case .punct:
                if code < 29 { out.append(punctChars[code]) } else { state.mode = .upper }
            case .shiftPunct:
                if code < 29 { out.append(punctChars[code]) }
                state.mode = state.saved
            }
        }
        return out
    }

    // MARK: Zusammensetzen

    /// Segmente eines Dokuments in der richtigen Reihenfolge verbinden (Reihenfolge im PDF egal, Doppelte erlaubt,
    /// wenn identisch – z. B. ein zweites Mal gelesen).
    public static func assemble(_ segments: [Segment]) throws -> [UInt8] {
        guard !segments.isEmpty else { throw AssemblyError.empty }
        // Kein Macro: genau ein Symbol
        if segments.allSatisfy({ $0.index == nil }) {
            guard segments.count == 1 || Set(segments.map(\.data)).count == 1 else { throw AssemblyError.mixedFiles }
            return segments[0].data
        }
        let macro = segments.filter { $0.index != nil }
        let ids = Set(macro.map(\.fileID))
        guard ids.count == 1 else { throw AssemblyError.mixedFiles }
        var byIndex: [Int: Segment] = [:]
        for s in macro {
            let i = s.index!
            if let existing = byIndex[i] {
                guard existing.data == s.data else { throw AssemblyError.duplicate(i) }
                continue
            }
            byIndex[i] = s
        }
        let declared = macro.compactMap(\.segmentCount).first
        guard let last = macro.first(where: \.isLast)?.index ?? declared.map({ $0 - 1 }) else { throw AssemblyError.noTerminator }
        if let declared, declared != last + 1 { throw AssemblyError.countMismatch }
        var out: [UInt8] = []
        for i in 0...last {
            guard let s = byIndex[i] else { throw AssemblyError.missing(i) }
            out += s.data
        }
        return out
    }
}
