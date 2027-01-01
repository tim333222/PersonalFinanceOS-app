import Foundation

public struct StatementMeta: Hashable, Sendable {
    public var iban: String?
    public var periodStart: LocalDate?
    public var periodEnd: LocalDate?
    public var openingBalance: Decimal?
    public var closingBalance: Decimal?
    public var currency: String?
}

public struct Reconciliation: Hashable, Sendable {
    public let expectedDelta: Decimal
    public let parsedDelta: Decimal
    public var difference: Decimal { expectedDelta - parsedDelta }
    public var isBalanced: Bool { difference == 0 }
}

public enum StatementMode: Sendable {
    /// Bank-/Sparkonto: Vorzeichen über Saldoveränderung.
    case account
    /// Kreditkarte: Einkäufe ohne Vorzeichen = Belastung; Zahlungen/Gutschriften = Eingang.
    case creditCard
}

public struct StatementParseResult: Hashable, Sendable {
    public var meta: StatementMeta
    public var records: [ParsedRecord]
    public var reconciliation: Reconciliation?
    public var warnings: [String]
}

/// Liest Buchungen aus dem Text eines PDF-Kontoauszugs (eingebetteter Text oder lokale OCR).
///
/// PDF-Layouts unterscheiden sich je Bank stark. Der Parser arbeitet daher heuristisch und
/// prüft sich selbst: Sind Anfangs- und Schlusssaldo erkennbar, muss die Summe aller erkannten
/// Buchungen exakt der Saldoveränderung entsprechen. Andernfalls wird der Import als unsicher markiert.
public enum StatementTextParser {

    static let leadingDate = RX(#"^\s*(\d{1,2}\.\d{1,2}\.(?:\d{4}|\d{2}))(?!\d)"#)
    static let anyDate = RX(#"(?<![\d.])(\d{1,2}\.\d{1,2}\.(?:\d{4}|\d{2}))(?![\d.])"#)
    static let amount = RX(#"(?<![\d.,'’])[-+]?\d{1,3}(?:['’]\d{3})*[.,]\d{2}-?(?![.,]?\d)|(?<![\d.,'’])[-+]?\d+[.,]\d{2}-?(?![.,]?\d)"#)
    static let iban = RX(#"\b((?:CH|LI)\d{2}(?:[ \t]{0,8}[0-9A-Z]{4}){4}[ \t]{0,8}[0-9A-Z])\b"#)
    static let periodRange = RX(#"(\d{1,2}\.\d{1,2}\.(?:\d{4}|\d{2}))(?!\d)\s*(?:-|–|—|bis)\s*(\d{1,2}\.\d{1,2}\.(?:\d{4}|\d{2}))(?!\d)"#)
    static let currencyCode = RX(#"\b(CHF|EUR|USD|GBP)\b"#)

    static let openingKeywords = ["SALDOVORTRAG", "ANFANGSSALDO", "ALTER SALDO", "OPENING BALANCE", "SALDO VORTRAG", "UEBERTRAG",
                                  "SALDO LETZTE RECHNUNG", "SALDO VORHERIGE RECHNUNG", "SALDO LETZTER AUSZUG", "PREVIOUS BALANCE"]
    static let cardCreditKeywords = ["IHRE ZAHLUNG", "ZAHLUNG", "GUTSCHRIFT", "RUECKVERGUETUNG", "CASHBACK", "RUECKERSTATTUNG",
                                     "EINZAHLUNG", "LSV", "PAYMENT", "CREDIT", "DANKE", "RABATT", "UMSATZBONUS", "REFUND", "REMBOURSEMENT",
                                     "RIMBORSO", "VOTRE PAIEMENT", "IL SUO PAGAMENTO", "ACCREDITO", "STORNO", "ERSTATTUNG"]
    static let closingKeywords = ["KONTOSTAND PER", "KONTOSTAND AM", "SALDO PER", "ENDSALDO", "SCHLUSSSALDO", "ENDSALDO", "NEUER SALDO", "CLOSING BALANCE"]
    static let genericBalanceKeywords = ["SALDO PER", "KONTOSTAND PER", "SALDO AM", "BALANCE AS OF"]
    static let creditKeywords = ["GUTSCHRIFT", "EINGANG", "LOHN", "SALAER", "ZINS", "RUECKERSTATTUNG", "CREDIT", "EINZAHLUNG", "UEBERWEISUNG VON",
                                 "TOP UP", "TOPUP", "MONEY ADDED", "REFUND", "SALARY", "INTEREST", "PAYMENT FROM", "AUFLADUNG"]
    static let skipKeywords = ["SEITE", "TOTAL", "SUMME", "KONTOAUSZUG", "DATUM TEXT", "BELASTUNG GUTSCHRIFT"]

    /// Kopf der Übersicht einer Kartenrechnung („Saldo letzte Rechnung | Ihre Zahlungen | Total neue Transaktionen | Neuer Saldo“).
    static let summaryOpeningLabels = ["SALDO LETZTE", "SALDO VORHERIGE", "SALDO DER LETZTEN", "VORHERIGER SALDO", "SALDO VORMONAT", "ALTER SALDO"]
    static let summaryClosingLabels = ["NEUER SALDO", "NEUER RECHNUNGSSALDO", "TOTAL ZU UNSEREN GUNSTEN", "RECHNUNGSBETRAG"]
    /// Kartenrechnung: Zeilen, nach denen keine Fortsetzung mehr an die letzte Buchung gehängt wird.
    static let cardSectionWords = ["TOTAL", "ZWISCHENTOTAL", "BITTE WENDEN", "NEUE TRANSAKTIONEN", "IHRE ZAHLUNGEN", "UEBERSICHT",
                                   "INFORMATIONEN", "SEITE", "STAND IHRES", "NAECHSTE GUTSCHRIFT", "DATUM TRANSAKTION"]
    /// Zusatzzeile zu einem Kauf in Fremdwährung („CHF 85.00, +2.5% Bearbeitungszuschlag (Auslandstransaktion)“).
    static let cardDetailWords = ["BEARBEITUNGSZUSCHLAG", "AUSLANDSTRANSAKTION", "UMRECHNUNGSKURS", "WECHSELKURS", "KURS ", "FREMDWAEHRUNG"]
    static let maskedCardLineRX = RX(#"\d{2,4}[ ]?[Xx*•·]{2,}|[Xx*•·]{4}[ ]?\d{4}\b"#)
    /// Fremdwährungszeile unter einem Kauf (Cembra: „55.00 EUR FX 1.10“).
    static let fxLineRX = RX(#"^\s*[\d'’.,]+\s+[A-Z]{3}\s+FX\s+[\d.,]+\s*$"#, caseInsensitive: false)

    /// Spalte (Zeichenposition, Mitte) einer Beschriftung in einer Zeile.
    static func labelCenter(_ labels: [String], in line: String) -> Int? {
        let folded = TextNormalizer.foldUmlauts(line)
        for label in labels {
            let r = (folded as NSString).range(of: label, options: .caseInsensitive)
            if r.location != NSNotFound { return r.location + r.length / 2 }
        }
        return nil
    }

    static let carryOverWords: Set<String> = ["UEBERTRAG", "SALDOUEBERTRAG", "SALDO", "VON", "AUS", "SEITE", "VORSEITE", "VORHERIGER",
                                              "CHF", "EUR", "USD", "GBP", "PER", "AM", "TOTAL", "AUF", "NAECHSTE", "NAECHSTER",
                                              "FOLGESEITE", "ZWISCHENTOTAL", "VORTRAG", "NEUE", "BIS", "HIER"]

    /// Zeile ist ein Saldoübertrag: enthält „Übertrag“ und ausser Zahlen nur Übertragswörter („Übertrag von Seite 1   12'345.00“).
    static func isCarryOverLine(_ normalized: String) -> Bool {
        let words = normalized.split(separator: " ").map(String.init).filter { !$0.allSatisfy(\.isNumber) }
        guard words.contains(where: { $0 == "UEBERTRAG" || $0 == "SALDOUEBERTRAG" }) else { return false }
        return words.allSatisfy { carryOverWords.contains($0) }
    }

    // MARK: Internationale Formate (Revolut, Wise, N26 …)

    static let monthNumbers: [String: Int] = [
        "JAN": 1, "JANUAR": 1, "JANUARY": 1, "FEB": 2, "FEBRUAR": 2, "FEBRUARY": 2, "MAR": 3, "MAER": 3, "MAERZ": 3, "MARCH": 3, "MRZ": 3,
        "APR": 4, "APRIL": 4, "MAY": 5, "MAI": 5, "JUN": 6, "JUNI": 6, "JUNE": 6, "JUL": 7, "JULI": 7, "JULY": 7, "AUG": 8, "AUGUST": 8,
        "SEP": 9, "SEPT": 9, "SEPTEMBER": 9, "OCT": 10, "OKT": 10, "OKTOBER": 10, "OCTOBER": 10, "NOV": 11, "NOVEMBER": 11,
        "DEC": 12, "DEZ": 12, "DEZEMBER": 12, "DECEMBER": 12
    ]
    static let monthNameDateRX = RX(#"\b([A-Za-zÄäÖöÜü]{3,9})\.?\s+(\d{1,2}),?\s+(\d{4})\b"#)
    static let dayMonthNameDateRX = RX(#"\b(\d{1,2})\.?\s+([A-Za-zÄäÖöÜü]{3,9})\.?,?\s+(\d{4})\b"#)
    static let englishThousandsRX = RX(#"(?<![\d'’.,])(\d{1,3}(?:,\d{3})+)(\.\d{2})(?![\d])"#)
    static let currencyOnlyLineRX = RX(#"^\s*((CHF|EUR|USD|GBP)\s*)+$"#, caseInsensitive: false)

    /// Bringt internationale Auszüge in die gewohnte Form: „Nov 1, 2026“ / „1 Nov 2026“ → „01.11.2026“,
    /// „1,234.56“ → „1'234.56“; Zeilen nur mit Währungscodes (umbrochene Spalten) entfallen.
    public static func normalizeInternationalFormats(_ line: String) -> String {
        if currencyOnlyLineRX.first(line) != nil { return "" }
        var out = line
        func replaceDates(_ rx: RX, day: Int, month: Int, year: Int) {
            for m in rx.matches(out).reversed() {
                guard let dText = m.groups[day], let mText = m.groups[month], let yText = m.groups[year],
                      let d = Int(dText), let y = Int(yText), (1...31).contains(d),
                      let mo = monthNumbers[TextNormalizer.normalize(mText)] else { continue }
                let replacement = String(format: "%02d.%02d.%04d", d, mo, y)
                out = (out as NSString).replacingCharacters(in: m.range, with: replacement)
            }
        }
        replaceDates(monthNameDateRX, day: 2, month: 1, year: 3)
        replaceDates(dayMonthNameDateRX, day: 1, month: 2, year: 3)
        for m in englishThousandsRX.matches(out).reversed() {
            guard let intPart = m.groups[1], let dec = m.groups[2] else { continue }
            out = (out as NSString).replacingCharacters(in: m.range, with: intPart.replacingOccurrences(of: ",", with: "'") + dec)
        }
        return out
    }

    static func continueBudgetStop(_ budget: inout Int) { budget = 0 }

    /// Abschnitt mit ausstehenden oder stornierten Buchungen (Revolut: „Ausstehend vom … bis …“, „Rückgängig gemacht vom …“,
    /// englisch „Pending from …“, „Reverted from …“). Diese Zeilen verändern den Kontostand (noch) nicht – keine Buchungen.
    static func isIgnoredSectionHeading(_ normalized: String) -> Bool {
        let words = normalized.split(separator: " ").map(String.init)
        guard let first = words.first else { return false }
        let starts: Set<String> = ["AUSSTEHEND", "AUSSTEHENDE", "PENDING", "REVERTED", "STORNIERT", "STORNIERTE", "ZURUECKGEBUCHT", "ABGELEHNT", "DECLINED"]
        var rest = Array(words.dropFirst())
        if first == "RUECKGAENGIG", rest.first == "GEMACHT" { rest.removeFirst() }
        else if !starts.contains(first) { return false }
        // Nur echte Überschriften: Wort allein oder gefolgt von „vom/from/Transaktionen …“ – nicht ein umbrochener Buchungstext
        guard let next = rest.first else { return true }
        return ["VOM", "FROM", "TRANSAKTIONEN", "TRANSACTIONS", "BUCHUNGEN", "ZAHLUNGEN"].contains(next)
    }

    /// Beginn eines regulären Buchungsabschnitts (beendet einen ignorierten Abschnitt).
    static func isRegularSectionHeading(_ normalized: String) -> Bool {
        ["KONTOTRANSAKTIONEN", "ACCOUNT TRANSACTIONS", "TRANSAKTIONEN VOM", "TRANSACTIONS FROM", "BUCHUNGEN VOM", "KONTOBEWEGUNGEN"]
            .contains { normalized.hasPrefix($0) }
    }

    public static func parse(lines rawLines: [String], defaultCurrency: String = "CHF", mode: StatementMode = .account) -> StatementParseResult {
        let rawLines = rawLines.map(normalizeInternationalFormats)
        var meta = StatementMeta()
        var records: [ParsedRecord] = []
        var warnings: [String] = []
        // Führende Leerzeichen bleiben erhalten: Sie tragen die Spaltenposition (Layout-Raster)
        let lines = rawLines.map { $0.replacingOccurrences(of: "\t", with: "    ").replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let fullText = lines.joined(separator: "\n")

        if let g = iban.first(fullText.uppercased()) { meta.iban = g[1].map(IBANUtil.normalize) }
        if let g = periodRange.first(fullText) {
            meta.periodStart = g[1].flatMap { DateParser.parse($0, format: .dmyDot) }
            meta.periodEnd = g[2].flatMap { DateParser.parse($0, format: .dmyDot) }
        }
        meta.currency = currencyCode.first(fullText)?[1] ?? defaultCurrency
        let currency = meta.currency ?? defaultCurrency

        var previousBalance: Decimal?
        var header: ColumnHeader?
        var cardTableHeader: ColumnHeader?
        // Schreibt der Auszug Belastungen mit Minus (Revolut, Wise), ist ein Betrag ohne Vorzeichen sicher eine Gutschrift
        var explicitMinusSeen = false
        var estimatedSignIndices: [Int] = []
        // Übersicht der Kartenrechnung: Spalten der Beschriftungen, bis die Zeile mit den Beträgen kommt
        var summaryColumns: (opening: Int?, closing: Int?, until: Int)?
        // Kartenrechnung: wie viele Fortsetzungszeilen die letzte Buchung noch aufnehmen darf
        var continuationBudget = Int.max
        // Ausstehende/stornierte Buchungen (Revolut) überspringen
        var inIgnoredSection = false
        var ignoredRows = 0
        for (lineIndex, line) in lines.enumerated() {
            let normalized = TextNormalizer.normalize(line)
            if leadingDate.first(line) == nil {
                if isIgnoredSectionHeading(normalized) { inIgnoredSection = true; continueBudgetStop(&continuationBudget); continue }
                if isRegularSectionHeading(normalized) { inIgnoredSection = false; continuationBudget = Int.max; continue }
            }
            if inIgnoredSection {
                if leadingDate.first(line) != nil { ignoredRows += 1 }
                continue
            }
            let amounts = amount.matches(line)

            // Übersicht „Saldo letzte Rechnung … Neuer Saldo“ (Beschriftungen über einer Zeile mit Beträgen)
            if amounts.isEmpty, leadingDate.first(line) == nil {
                let open = labelCenter(summaryOpeningLabels, in: line)
                let close = labelCenter(summaryClosingLabels, in: line)
                if open != nil || close != nil, summaryOpeningLabels.contains(where: { normalized.contains($0) }) || summaryColumns != nil
                    || summaryClosingLabels.contains(where: { normalized.contains($0) }) && normalized.contains("SALDO") {
                    summaryColumns = (open ?? summaryColumns?.opening, close ?? summaryColumns?.closing, lineIndex + 4)
                    continue
                }
            }
            if let cols = summaryColumns {
                if lineIndex > cols.until { summaryColumns = nil }
                else if amounts.count >= 2, leadingDate.first(line) == nil {
                    func nearest(_ col: Int?) -> Decimal? {
                        guard let col else { return nil }
                        let m = amounts.min { abs($0.range.location + $0.range.length / 2 - col) < abs($1.range.location + $1.range.length / 2 - col) }
                        return m.flatMap { NumberParser.parse($0.groups[0] ?? "") }
                    }
                    if meta.openingBalance == nil, let v = nearest(cols.opening) { meta.openingBalance = v; previousBalance = v }
                    if meta.closingBalance == nil, let v = nearest(cols.closing) { meta.closingBalance = v }
                    summaryColumns = nil
                    continue
                }
            }

            if mode == .creditCard {
                // Seitenübertrag und Zwischentotal sind Summen der Käufe – kein Anfangssaldo, keine Buchung
                if isCarryOverLine(normalized) || normalized.hasPrefix("ZWISCHENTOTAL") || normalized.hasPrefix("ZWISCHENSUMME") {
                    continueBudgetStop(&continuationBudget); continue
                }
                if leadingDate.first(line) == nil {
                    // Kartenkopf („5100 21XX XXXX 1411 Name Mastercard“) und Abschnitte beenden die letzte Buchung
                    if maskedCardLineRX.first(line) != nil && amounts.isEmpty
                        || cardSectionWords.contains(where: { normalized.hasPrefix($0) }) {
                        continueBudgetStop(&continuationBudget); continue
                    }
                    // Fremdwährungszusatz gehört zum Kauf davor
                    if (cardDetailWords.contains(where: { normalized.contains($0.trimmingCharacters(in: .whitespaces)) }) || fxLineRX.first(line) != nil),
                       !records.isEmpty, continuationBudget > 0 {
                        let idx = records.count - 1
                        let trimmed = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                        records[idx].purpose += " " + trimmed
                        records[idx].raw["Zeile \(lineIndex + 1)"] = line
                        continuationBudget -= 1
                        continue
                    }
                    if !amounts.isEmpty { continueBudgetStop(&continuationBudget) }
                }
            }

            // Spaltenkopf merken (z. B. „Datum  Text  Belastung  Gutschrift  Valuta  Saldo“)
            if amounts.isEmpty, let h = ColumnHeader.detect(in: line), h.hasSignColumns || h.balance != nil {
                header = h
                // Nur ein echter Tabellenkopf (mit Datum/Beschreibung) bestimmt bei Kartenabrechnungen die Richtung –
                // nicht die Beschriftung der Übersicht („Neue Belastungen | Ihre Zahlung/neue Gutschriften“)
                if h.hasSignColumns, ["DATUM", "DATE", "BESCHREIBUNG", "VERBUCHT", "TEXT", "DESCRIPTION", "DESCRIZIONE", "TRANSAZIONE"].contains(where: { normalized.contains($0) }) {
                    cardTableHeader = h
                }
                continue
            }

            // Salden: explizite Stichworte, sonst „Saldo per …“ vor der ersten Buchung = Anfang, danach = Schluss.
            // „Übertrag“ allein (Saldoübertrag von der Vorseite) ist ein Stand – „Kontoübertrag auf Sparkonto“ ist eine Buchung.
            let isOpening = openingKeywords.contains { $0 != "UEBERTRAG" && normalized.contains($0) } || isCarryOverLine(normalized)
            let isClosing = closingKeywords.contains { normalized.contains($0) }
            let isGeneric = genericBalanceKeywords.contains { normalized.contains($0) }
            if isOpening || isClosing || isGeneric, let last = amounts.last, let v = NumberParser.parse(last.groups[0] ?? "") {
                if isOpening || (isGeneric && !isClosing && records.isEmpty && meta.openingBalance == nil) {
                    if meta.openingBalance == nil { meta.openingBalance = v; previousBalance = v }
                } else {
                    meta.closingBalance = v
                }
                continue
            }

            guard let dateGroups = leadingDate.first(line), let dateText = dateGroups[1],
                  let bookingDate = DateParser.parse(dateText, format: .dmyDot) else {
                // Fortsetzungszeile → an letzte Buchung anhängen
                if !records.isEmpty, amounts.isEmpty, continuationBudget > 0, !normalized.hasPrefix("BITTE WENDEN"),
                   !skipKeywords.contains(where: { normalized.hasPrefix($0) }) {
                    continuationBudget -= 1
                    let idx = records.count - 1
                    let trimmedLine = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                    if records[idx].counterparty.isEmpty { records[idx].counterparty = trimmedLine }
                    records[idx].purpose += " " + trimmedLine
                    records[idx].raw["Zeile \(lineIndex + 1)"] = line
                }
                continue
            }
            guard !amounts.isEmpty else { continue }

            // Text zwischen Datum und erstem Betrag
            let ns = line as NSString
            let dateRange = ns.range(of: dateText)
            let dateEnd = dateRange.location + dateRange.length
            let firstAmountStart = amounts[0].range.location
            var text = firstAmountStart > dateEnd ? ns.substring(with: NSRange(location: dateEnd, length: firstAmountStart - dateEnd)) : ""
            // Valutadatum im Text oder am Zeilenende?
            var valueDate: LocalDate?
            let otherDates = anyDate.matches(line).compactMap { $0.groups[1] }.filter { $0 != dateText }
            if let v = otherDates.first { valueDate = DateParser.parse(v, format: .dmyDot) }
            // Alle Datumsangaben aus dem Buchungstext entfernen (auch ein zweites, identisches Datum)
            text = anyDate.replacingMatches(in: text, with: " ")
            text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)

            var values = amounts.compactMap { NumberParser.parse($0.groups[0] ?? "") }
            // Leere Zusatzspalten am Zeilenende (Revolut: Gebühren „0.00 CHF 0.00 CHF 0.00 CHF“) sind kein Saldo
            while values.count > 2, values.last == 0 { values.removeLast() }
            guard let first = values.first else { continue }
            var record = ParsedRecord(rowNumber: lineIndex + 1, bookingDate: bookingDate, valueDate: valueDate,
                                      currency: currency, counterparty: text, purpose: text, raw: ["Zeile \(lineIndex + 1)": line])
            if mode == .creditCard {
                // Zwei Daten am Zeilenanfang: Einkaufsdatum, dann Buchungsdatum
                if let second = valueDate {
                    record.transactionDate = bookingDate
                    record.bookingDate = second
                    record.valueDate = nil
                }
                // Letzter Betrag = Betrag in Kartenwährung (davor ggf. Originalbetrag und Kurs)
                let lastToken = amounts.last?.groups[0] ?? ""
                guard let last = values.last, let lastMatch = amounts.last else { continue }
                let magnitude = last < 0 ? -last : last
                var isCredit = last < 0 || lastToken.hasSuffix("-") || cardCreditKeywords.contains { normalized.contains($0) }
                // Spalten „Gutschrift | Belastung“ (Cembra): die Spalte entscheidet, nicht das Stichwort
                if let h = cardTableHeader, let debitCol = h.debit, let creditCol = h.credit {
                    let center = lastMatch.range.location + lastMatch.range.length / 2
                    isCredit = abs(center - creditCol) < abs(center - debitCol)
                }
                record.amount = isCredit ? magnitude : -magnitude
                records.append(record)
                continuationBudget = 2
                continue
            }
            // 1. Spaltenposition: Betrag unter „Belastung“ oder „Gutschrift“, Saldo unter „Saldo“
            if let h = header, let debitCol = h.debit, let creditCol = h.credit {
                var debitValue: Decimal?
                var creditValue: Decimal?
                var balanceValue: Decimal?
                for m in amounts {
                    guard let v = NumberParser.parse(m.groups[0] ?? "") else { continue }
                    let center = m.range.location + m.range.length / 2
                    var columns: [(role: Int, offset: Int)] = [(0, debitCol), (1, creditCol)]
                    if let b = h.balance { columns.append((2, b)) }
                    let role = columns.min { abs($0.offset - center) < abs($1.offset - center) }!.role
                    switch role {
                    case 0: debitValue = v < 0 ? -v : v
                    case 1: creditValue = v < 0 ? -v : v
                    default: balanceValue = v
                    }
                }
                if let mag = debitValue ?? creditValue {
                    record.amount = debitValue != nil ? -mag : mag
                    if let b = balanceValue {
                        if let prev = previousBalance, let a = record.amount, b - prev != a {
                            record.issues.append("Saldo passt nicht zur Spaltenzuordnung (Differenz \(b - prev - a)) – Vorzeichen bitte prüfen.")
                        }
                        record.balance = b
                        previousBalance = b
                    }
                    records.append(record)
                    continue
                }
            }
            var magnitude = first < 0 ? -first : first
            var balance: Decimal?
            if values.count >= 2 {
                balance = values.last
                if values.count >= 3 { magnitude = values[values.count - 2] < 0 ? -values[values.count - 2] : values[values.count - 2] }
            }
            if first < 0 { explicitMinusSeen = true }
            // Vorzeichen bestimmen: 1. über Saldoveränderung (zuverlässig), 2. explizites Minus, 3. Stichworte (unsicher)
            if let balance, let prev = previousBalance {
                let delta = balance - prev
                if delta == magnitude { record.amount = magnitude }
                else if delta == -magnitude { record.amount = -magnitude }
                else {
                    record.amount = -magnitude
                    record.issues.append("Saldoveränderung (\(delta)) passt nicht zum Betrag – Vorzeichen unsicher.")
                }
            } else if first < 0 {
                record.amount = first
            } else {
                let isCredit = creditKeywords.contains { normalized.contains($0) }
                record.amount = isCredit ? magnitude : -magnitude
                record.issues.append("Vorzeichen aus Buchungstext geschätzt (\(isCredit ? "Gutschrift" : "Belastung")).")
                estimatedSignIndices.append(records.count)
            }
            if let balance { previousBalance = balance; record.balance = balance }
            records.append(record)
        }

        if explicitMinusSeen {
            for i in estimatedSignIndices where i < records.count {
                if let a = records[i].amount { records[i].amount = a < 0 ? -a : a }
                records[i].issues.removeAll { $0.hasPrefix("Vorzeichen aus Buchungstext") }
            }
        }

        // Selbstprüfung
        var reconciliation: Reconciliation?
        if let open = meta.openingBalance, let close = meta.closingBalance {
            let parsed = records.compactMap(\.amount).reduce(Decimal(0), +)
            // Kreditkarte: Saldo ist eine Schuld (positiv), Einkäufe erhöhen sie → Vorzeichen umgekehrt
            let expected = mode == .creditCard ? open - close : close - open
            reconciliation = Reconciliation(expectedDelta: expected, parsedDelta: parsed)
            if !(reconciliation!.isBalanced) {
                warnings.append("Abstimmung fehlgeschlagen: Saldoveränderung \(expected), Summe erkannter Buchungen \(parsed). Bitte alle Buchungen prüfen.")
            }
        } else if mode == .account {
            warnings.append("Anfangs- oder Schlusssaldo nicht erkannt – keine automatische Abstimmung möglich.")
        }
        if ignoredRows > 0 {
            warnings.append("\(ignoredRows) ausstehende oder stornierte Buchung\(ignoredRows == 1 ? "" : "en") nicht übernommen – sie verändern den Kontostand (noch) nicht. Gebucht erscheinen sie auf dem nächsten Auszug.")
        }
        if records.isEmpty { warnings.append("Keine Buchungszeilen erkannt. Bitte prüfen, ob das Dokument ein Kontoauszug ist, oder CSV-Export verwenden.") }
        return StatementParseResult(meta: meta, records: records, reconciliation: reconciliation, warnings: warnings)
    }
}

// MARK: - GmbH-Abschluss

public enum CompanyFigure: String, CaseIterable, Codable, Sendable {
    case cash, receivables, inventory, fixedAssets, totalAssets, liabilitiesThirdParty, shareholderLoans, equity,
         revenue, operatingResult, netIncome

    public var label: String {
        switch self {
        case .cash: return "Flüssige Mittel"
        case .receivables: return "Forderungen"
        case .inventory: return "Vorräte"
        case .fixedAssets: return "Anlagevermögen"
        case .totalAssets: return "Total Aktiven"
        case .liabilitiesThirdParty: return "Fremdkapital (ohne Gesellschafter)"
        case .shareholderLoans: return "Verbindlichkeiten gegenüber Gesellschafter"
        case .equity: return "Eigenkapital"
        case .revenue: return "Umsatz"
        case .operatingResult: return "Betriebsergebnis"
        case .netIncome: return "Jahresgewinn / -verlust"
        }
    }

    var keywords: [String] {
        switch self {
        case .cash: return ["FLUESSIGE MITTEL", "KASSE BANK", "BANKGUTHABEN"]
        case .receivables: return ["FORDERUNGEN AUS LIEFERUNGEN", "FORDERUNGEN"]
        case .inventory: return ["VORRAETE", "WARENLAGER"]
        case .fixedAssets: return ["TOTAL ANLAGEVERMOEGEN", "ANLAGEVERMOEGEN"]
        case .totalAssets: return ["TOTAL AKTIVEN", "BILANZSUMME"]
        case .liabilitiesThirdParty: return ["TOTAL FREMDKAPITAL", "FREMDKAPITAL"]
        case .shareholderLoans: return ["DARLEHEN GESELLSCHAFTER", "GESELLSCHAFTERDARLEHEN", "VERBINDLICHKEITEN GEGENUEBER GESELLSCHAFTER", "KONTOKORRENT GESELLSCHAFTER", "AKTIONAERSDARLEHEN"]
        case .equity: return ["TOTAL EIGENKAPITAL", "EIGENKAPITAL"]
        case .revenue: return ["NETTOERLOESE", "NETTOERLOES", "UMSATZ", "BETRIEBSERTRAG", "ERLOESE AUS LIEFERUNGEN"]
        case .operatingResult: return ["BETRIEBSERGEBNIS", "EBIT", "BETRIEBLICHES ERGEBNIS"]
        case .netIncome: return ["JAHRESGEWINN", "JAHRESVERLUST", "JAHRESERGEBNIS", "REINGEWINN"]
        }
    }
}

public struct ExtractedFigure: Hashable, Sendable {
    public let figure: CompanyFigure
    public let value: Decimal
    public let sourceLine: String
}

/// Schlägt Kennzahlen aus einem GmbH-Abschluss vor. Die Werte werden dem Benutzer zur Bestätigung
/// vorgelegt und nie ungeprüft übernommen (die erste Zahlenspalte ist meist das aktuelle Jahr).
public enum CompanyStatementExtractor {
    public static func extract(lines: [String]) -> [ExtractedFigure] {
        var found: [CompanyFigure: ExtractedFigure] = [:]
        let amountRX = RX(#"[-–]?\s?\d{1,3}(?:['’ .]\d{3})*(?:[.,]\d{1,2})?|[-–]?\d+(?:[.,]\d{1,2})?"#)
        for originalLine in lines {
            // Datumsangaben entfernen, damit „31.12.2025“ nicht als Betrag gelesen wird.
            let line = StatementTextParser.anyDate.replacingMatches(in: originalLine, with: " ")
            let normalized = TextNormalizer.normalize(line)
            for figure in CompanyFigure.allCases where found[figure] == nil {
                guard figure.keywords.contains(where: { normalized.hasPrefix($0) || normalized.contains(" " + $0) || normalized == $0 }) else { continue }
                // Gesellschafter-Zeilen nicht als allgemeines Fremdkapital werten
                if figure == .liabilitiesThirdParty && normalized.contains("GESELLSCHAFTER") { continue }
                if figure == .receivables && normalized.contains("GESELLSCHAFTER") { continue }
                let numbers = amountRX.matches(line).compactMap { m -> Decimal? in
                    guard let s = m.groups[0]?.replacingOccurrences(of: "–", with: "-"),
                          s.filter(\.isNumber).count >= 3 else { return nil }
                    return NumberParser.parse(s.replacingOccurrences(of: " ", with: "'"))
                }
                if let value = numbers.first {
                    found[figure] = ExtractedFigure(figure: figure, value: value, sourceLine: originalLine)
                }
            }
        }
        return CompanyFigure.allCases.compactMap { found[$0] }
    }
}

// MARK: - Vermögens-/Depotauszug

public struct ValuationProposal: Hashable, Sendable {
    public let value: Decimal
    public let date: LocalDate?
    public let sourceLine: String
}

/// Findet Gesamtwerte in Depot-, Vorsorge- oder Vermögensauszügen (z. B. „Total Vermögen per 31.10.2026  CHF 22'000.00“).
public enum ValuationExtractor {
    static let keywords = ["TOTAL VERMOEGEN", "GESAMTVERMOEGEN", "DEPOTWERT", "PORTFOLIOWERT", "VORSORGEGUTHABEN",
                           "GESAMTWERT", "TOTAL PORTFOLIO", "KONTOSTAND", "GUTHABEN", "TOTAL VALUE", "MARKTWERT TOTAL", "TOTAL"]

    public static func proposals(lines: [String]) -> [ValuationProposal] {
        var result: [ValuationProposal] = []
        for line in lines {
            let normalized = TextNormalizer.normalize(line)
            guard keywords.contains(where: { normalized.contains($0) }) else { continue }
            let amounts = StatementTextParser.amount.matches(line).compactMap { NumberParser.parse($0.groups[0] ?? "") }
            guard let value = amounts.last, value > 0 else { continue }
            let date = StatementTextParser.anyDate.first(line)?[1].flatMap { DateParser.parse($0, format: .dmyDot) }
            result.append(ValuationProposal(value: value, date: date, sourceLine: line))
        }
        return result.sorted { $0.value > $1.value }
    }
}

// MARK: - Positionsimport (CSV/XLSX aus Depot)

public struct PositionRecord: Hashable, Sendable {
    public var name: String
    public var isin: String?
    public var symbol: String?
    public var quantity: Decimal
    public var price: Decimal?
    public var marketValue: Decimal?
    public var costBasis: Decimal?
    /// Währung von Kurs und Instrument (z. B. USD bei NVIDIA).
    public var currency: String
    /// Währung, in der `marketValue` ausgewiesen ist, falls abweichend (Saxo: Marktwert in CHF umgerechnet).
    public var valueCurrency: String? = nil
    /// Anlageklasse laut Abschnitt des Auszugs („Aktien“, „ETFs“ …), falls vorhanden.
    public var assetClassHint: AssetClass? = nil

    /// Währung des Marktwerts.
    public var marketValueCurrency: String { valueCurrency ?? currency }
}

public enum PositionImporter {
    static let roles: [String: [String]] = [
        "name": ["INSTRUMENT", "BEZEICHNUNG", "NAME", "WERTSCHRIFT", "TITEL", "DESCRIPTION", "PRODUKT"],
        "isin": ["ISIN"],
        "symbol": ["SYMBOL", "TICKER"],
        "quantity": ["ANZAHL", "STUECK", "MENGE", "QUANTITY", "NOMINAL", "BESTAND", "ANTEILE", "AMOUNT"],
        "price": ["KURS", "PREIS", "PRICE", "AKTUELLER KURS", "CURRENT PRICE", "MARKTPREIS"],
        "marketValue": ["MARKTWERT", "MARKET VALUE", "WERT", "BEWERTUNG", "VALUE", "POSITIONSWERT", "WERT CHF", "MARKTWERT CHF"],
        "costBasis": ["EINSTANDSWERT", "EINSTANDSPREIS TOTAL", "COST BASIS", "KAUFWERT", "ANSCHAFFUNGSWERT"],
        "currency": ["WAEHRUNG", "CURRENCY", "WHG"]
    ]

    public static func parse(_ table: CSVTable, defaultCurrency: String = "CHF") -> [PositionRecord] {
        // Kopfzeile = erste Zeile mit Name und Menge oder Wert
        var headerIndex: Int?
        var mapping: [String: Int] = [:]
        for (i, row) in table.rows.prefix(25).enumerated() {
            var m: [String: Int] = [:]
            for (c, cell) in row.enumerated() {
                let h = TextNormalizer.normalize(cell)
                for (role, syns) in roles where m[role] == nil && syns.contains(h) { m[role] = c }
            }
            if m["name"] != nil || m["isin"] != nil, m["quantity"] != nil || m["marketValue"] != nil {
                headerIndex = i
                mapping = m
                break
            }
        }
        guard let headerIndex else { return [] }
        let numberCells = table.rows.dropFirst(headerIndex + 1).flatMap { row in
            ["quantity", "price", "marketValue", "costBasis"].compactMap { mapping[$0] }.compactMap { row.indices.contains($0) ? row[$0] : nil }
        }
        let style = NumberParser.detectStyle(numberCells)
        return table.rows.dropFirst(headerIndex + 1).compactMap { row -> PositionRecord? in
            func cell(_ role: String) -> String? {
                guard let idx = mapping[role], row.indices.contains(idx) else { return nil }
                let v = row[idx].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            let name = cell("name") ?? cell("isin") ?? ""
            guard !name.isEmpty, !TextNormalizer.normalize(name).hasPrefix("TOTAL") else { return nil }
            let qty = cell("quantity").flatMap { NumberParser.parse($0, style: style) } ?? 0
            let mv = cell("marketValue").flatMap { NumberParser.parse($0, style: style) }
            guard qty != 0 || mv != nil else { return nil }
            return PositionRecord(name: name, isin: cell("isin"), symbol: cell("symbol"), quantity: qty,
                                  price: cell("price").flatMap { NumberParser.parse($0, style: style) }, marketValue: mv,
                                  costBasis: cell("costBasis").flatMap { NumberParser.parse($0, style: style) },
                                  currency: cell("currency")?.uppercased() ?? defaultCurrency)
        }
    }
}
