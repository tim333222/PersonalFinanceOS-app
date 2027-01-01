import Foundation

/// Zweite, unabhängige Lesung eines Auszugs durch die lokale KI, Position für Position mit der Lesung der Regeln verglichen.
///
/// Grundsatz: Die Regeln lesen, die KI liest gegen. Stimmen beide überein, gilt die Buchung als bestätigt.
/// Weichen sie ab, entscheidet – wo vorhanden – die Saldo-Abstimmung des Auszugs: Geht sie mit den Regeln auf,
/// sind deren Beträge rechnerisch belegt (die Abweichung wird nur vermerkt). Sonst kommt jede abweichende Buchung
/// mit Begründung in die Durchsicht. Nichts wird stillschweigend übernommen oder verworfen.
public enum ImportCrossCheck {

    /// Kennzeichnet Hinweise aus dem Abgleich in `ParsedRecord.issues` (der Import-Planer legt solche Buchungen zur Prüfung vor).
    public static let marker = "KI-Abgleich:"

    public enum Verdict: Hashable, Sendable {
        /// Datum, Betrag und Richtung stimmen überein.
        case confirmed
        /// Gleicher Betrag, aber die KI liest die Gegenrichtung (Belastung ↔ Gutschrift).
        case signDiffers
        /// Gleiche Buchung (Datum, Text), anderer Betrag.
        case amountDiffers(ai: Decimal)
        /// Gleicher Betrag und Text, Datum ausserhalb der Toleranz.
        case dateDiffers(ai: LocalDate)
        /// Die KI hat diese Buchung nicht gefunden.
        case notFound
        /// Ohne Datum oder Betrag – nicht verglichen.
        case skipped
    }

    public struct Result: Hashable, Sendable {
        /// Ein Urteil je Buchung der Regeln (gleiche Reihenfolge).
        public var verdicts: [Verdict]
        /// Buchungen, die nur die KI gefunden hat.
        public var aiOnly: [ParsedRecord]

        public var compared: Int { verdicts.filter { $0 != .skipped }.count }
        public var confirmed: Int { verdicts.filter { $0 == .confirmed }.count }
        public var notFound: Int { verdicts.filter { $0 == .notFound }.count }
        public var disagreements: Int { compared - confirmed - notFound }
        /// Anteil der Buchungen, die die KI wiedergefunden hat (Mass für die Verlässlichkeit der KI-Lesung).
        public var coverage: Double { compared == 0 ? 0 : Double(compared - notFound) / Double(compared) }
        public var isClean: Bool { compared > 0 && confirmed == compared && aiOnly.isEmpty }
    }

    // MARK: Vergleich

    public static func compare(rules: [ParsedRecord], ai: [ParsedRecord], dateToleranceDays: Int = 3) -> Result {
        var verdicts = Array(repeating: Verdict.notFound, count: rules.count)
        var used = Set<Int>()
        let usable = rules.indices.filter { rules[$0].amount != nil && rules[$0].bookingDate != nil }
        for i in rules.indices where !usable.contains(i) { verdicts[i] = .skipped }
        let aiUsable = ai.indices.filter { ai[$0].amount != nil && ai[$0].bookingDate != nil }

        func distance(_ r: ParsedRecord, _ a: ParsedRecord) -> Int {
            guard let ad = a.bookingDate else { return Int.max }
            return [r.bookingDate, r.transactionDate, r.valueDate].compactMap { $0 }.map { abs($0.days(until: ad)) }.min() ?? Int.max
        }
        /// Beste noch freie KI-Buchung, die `accept` erfüllt (nächstes Datum, dann ähnlichster Text).
        func best(for r: ParsedRecord, _ accept: (ParsedRecord) -> Bool) -> Int? {
            aiUsable.filter { !used.contains($0) && accept(ai[$0]) }
                .min { a, b in
                    let da = distance(r, ai[a]), db = distance(r, ai[b])
                    return da != db ? da < db : similarity(r, ai[a]) > similarity(r, ai[b])
                }
        }
        func pass(_ accept: (ParsedRecord, ParsedRecord) -> Bool, verdict: (ParsedRecord, ParsedRecord) -> Verdict) {
            for i in usable where verdicts[i] == .notFound {
                let r = rules[i]
                if let j = best(for: r, { accept(r, $0) }) {
                    used.insert(j)
                    verdicts[i] = verdict(r, ai[j])
                }
            }
        }
        // 1. Gleicher Betrag mit Vorzeichen, Datum in der Toleranz
        pass({ r, a in a.amount == r.amount && distance(r, a) <= dateToleranceDays }, verdict: { _, _ in .confirmed })
        // 2. Gleicher Betrag, andere Richtung – Datum in der Toleranz und ähnlicher Text
        pass({ r, a in a.amount == r.amount.map { -$0 } && distance(r, a) <= dateToleranceDays && similarity(r, a) >= 0.5 },
             verdict: { _, _ in .signDiffers })
        // 3. Gleiches Datum (±1 Tag) und ähnlicher Text, anderer Betrag
        pass({ r, a in distance(r, a) <= 1 && similarity(r, a) >= 0.6 }, verdict: { _, a in .amountDiffers(ai: a.amount ?? 0) })
        // 4. Gleicher Betrag und ähnlicher Text, Datum weiter weg (bis 40 Tage)
        pass({ r, a in a.amount == r.amount && distance(r, a) <= 40 && similarity(r, a) >= 0.6 },
             verdict: { _, a in a.bookingDate.map { Verdict.dateDiffers(ai: $0) } ?? .notFound })
        let extra = aiUsable.filter { !used.contains($0) }.map { ai[$0] }
        return Result(verdicts: verdicts, aiOnly: extra)
    }

    /// Textähnlichkeit 0…1: Anteil gemeinsamer Wörter (ab 3 Zeichen, ohne Zahlen) am kürzeren Text.
    public static func similarity(_ a: ParsedRecord, _ b: ParsedRecord) -> Double {
        similarity(a.counterparty + " " + a.purpose, b.counterparty + " " + b.purpose)
    }

    public static func similarity(_ a: String, _ b: String) -> Double {
        func words(_ s: String) -> Set<String> {
            Set(TextNormalizer.normalize(s).split(separator: " ").map(String.init).filter { $0.count >= 3 && !$0.allSatisfy(\.isNumber) })
        }
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return 0 }
        // Wortanfänge zählen mit (KI kürzt gern: „MIGROS ZUERICH“ ↔ „MIGROS ZUERICH LIMMATPLATZ“)
        let common = wa.filter { w in wb.contains(w) || wb.contains { $0.hasPrefix(w) || w.hasPrefix($0) } }.count
        return min(1, Double(common) / Double(min(wa.count, wb.count)))
    }

    // MARK: Auswirkung auf den Import

    public struct Outcome: Hashable, Sendable {
        /// Buchungen der Regeln, ergänzt um Hinweise (abweichende mit `marker` → Durchsicht).
        public var records: [ParsedRecord]
        /// Nur von der KI gefundene Buchungen, die zur Prüfung zusätzlich übernommen werden.
        public var added: Int
        /// Buchungen, die zur Prüfung vorgelegt werden.
        public var flagged: Int
        /// Zusammenfassung für den Import-Bericht.
        public var summary: String
    }

    /// Ergebnis des Abgleichs auf die Buchungen anwenden.
    /// - Parameter reconciled: Saldo-Abstimmung des Auszugs mit den Regeln: `true` = geht auf, `false` = geht nicht auf, `nil` = keine Salden im Dokument.
    public static func apply(_ result: Result, to rules: [ParsedRecord], reconciled: Bool?) -> Outcome {
        var records = rules
        var flagged = 0
        var noted = 0
        let proven = reconciled == true
        // Fehlt die Bestätigung durch die KI nur, weil sie wenig gefunden hat, ist das kein Befund über die Buchung.
        let aiReliable = result.coverage >= 0.6
        func fmt(_ d: Decimal) -> String { MoneyFormat.string(d) }
        for (i, verdict) in result.verdicts.enumerated() {
            let amount = records[i].amount ?? 0
            let message: String?
            var review = !proven
            switch verdict {
            case .confirmed, .skipped:
                message = nil
            case .signDiffers:
                message = "Die KI liest diese Buchung als \(amount < 0 ? "Gutschrift" : "Belastung") (Regeln: \(amount < 0 ? "Belastung" : "Gutschrift"))."
            case .amountDiffers(let a):
                message = "Die KI liest den Betrag \(fmt(a < 0 ? -a : a)) statt \(fmt(amount < 0 ? -amount : amount))."
            case .dateDiffers(let d):
                message = "Die KI liest das Datum \(d.swissFormatted) statt \(records[i].bookingDate?.swissFormatted ?? "–")."
                // Nur relevant, wenn die Buchung dadurch in einen anderen Monat fällt
                review = review && records[i].bookingDate?.yearMonth != d.yearMonth
            case .notFound:
                message = aiReliable ? "Die KI hat diese Buchung im Dokument nicht gefunden." : nil
                review = review && aiReliable
            }
            guard let message else { continue }
            if review {
                records[i].issues.append("\(marker) \(message) Bitte mit dem Beleg vergleichen.")
                flagged += 1
            } else {
                records[i].issues.append("Gegengelesen: \(message)" + (proven ? " Die Saldo-Abstimmung bestätigt die Regeln." : ""))
                noted += 1
            }
        }
        // Nur von der KI gefunden: zur Prüfung übernehmen, wenn die Regeln nicht belegt sind und die KI-Lesung plausibel ist
        var added = 0
        let addExtra = !proven && !result.aiOnly.isEmpty && (reconciled == false || result.aiOnly.count <= max(3, result.compared / 4))
        if addExtra {
            let nextRow = (records.map(\.rowNumber).max() ?? 0) + 1
            for (k, var r) in result.aiOnly.enumerated() {
                r.rowNumber = nextRow + k
                r.issues.append("\(marker) Nur die KI hat diese Buchung gefunden – die Regeln nicht. Bitte mit dem Beleg vergleichen.")
                records.append(r)
                added += 1
            }
        }
        var parts: [String] = []
        if result.compared == 0 {
            parts.append("Gegenlesen mit lokaler KI: keine vergleichbaren Buchungen.")
        } else if result.isClean {
            parts.append("Gegengelesen mit lokaler KI: alle \(result.compared) Buchungen bestätigt.")
        } else {
            parts.append("Gegengelesen mit lokaler KI: \(result.confirmed) von \(result.compared) Buchungen bestätigt")
            var details: [String] = []
            if result.disagreements > 0 { details.append("\(result.disagreements) abweichend") }
            if result.notFound > 0 { details.append("\(result.notFound) von der KI nicht gefunden") }
            if !result.aiOnly.isEmpty { details.append("\(result.aiOnly.count) nur von der KI gefunden") }
            parts[0] += details.isEmpty ? "." : " (" + details.joined(separator: ", ") + ")."
            if flagged + added > 0 { parts.append("\(flagged + added) Buchung\(flagged + added == 1 ? "" : "en") zur Prüfung vorgelegt.") }
            if proven && noted > 0 { parts.append("Die Saldo-Abstimmung geht mit den Regeln auf – deren Beträge sind rechnerisch belegt.") }
            if !aiReliable { parts.append("Die KI hat nur einen Teil gefunden; fehlende Bestätigungen gelten deshalb nicht als Befund.") }
            if !result.aiOnly.isEmpty && added == 0 && !proven { parts.append("Die zusätzlichen Funde der KI wurden nicht übernommen (zu viele, um verlässlich zu sein).") }
        }
        return Outcome(records: records, added: added, flagged: flagged, summary: parts.joined(separator: " "))
    }

    // MARK: Depotpositionen

    public struct PositionFinding: Hashable, Sendable {
        public var text: String
        /// Stückzahl abweichend oder Position fehlt → Depot-Stand prüfen.
        public var serious: Bool
    }

    /// Positionen der Regeln mit denen der KI vergleichen (Zuordnung über ISIN, sonst Name).
    public static func comparePositions(rules: [PositionRecord], ai: [PositionRecord]) -> (confirmed: Int, findings: [PositionFinding]) {
        var used = Set<Int>()
        var confirmed = 0
        var findings: [PositionFinding] = []
        func q(_ d: Decimal) -> String { d.formattedQuantity }
        for r in rules {
            let match = ai.indices.first { !used.contains($0) && r.isin != nil && ai[$0].isin == r.isin }
                ?? ai.indices.filter { !used.contains($0) && similarity(r.name, ai[$0].name) >= 0.6 }
                    .min { abs((ai[$0].quantity - r.quantity).doubleValue) < abs((ai[$1].quantity - r.quantity).doubleValue) }
            guard let j = match else {
                findings.append(.init(text: "„\(r.name)“ hat die KI nicht gefunden.", serious: false))
                continue
            }
            used.insert(j)
            let a = ai[j]
            var ok = true
            if a.quantity != r.quantity {
                findings.append(.init(text: "„\(r.name)“: Stückzahl \(q(r.quantity)), die KI liest \(q(a.quantity)).", serious: true))
                ok = false
            }
            if let rv = r.marketValue, let av = a.marketValue, rv > 0,
               abs((rv - av).doubleValue) > max(rv.doubleValue * 0.02, 1) {
                findings.append(.init(text: "„\(r.name)“: Wert \(MoneyFormat.string(rv)), die KI liest \(MoneyFormat.string(av)).", serious: false))
                ok = false
            }
            if ok { confirmed += 1 }
        }
        for j in ai.indices where !used.contains(j) {
            findings.append(.init(text: "Nur die KI fand „\(ai[j].name)“ (\(q(ai[j].quantity)) Stück) – bitte im Auszug prüfen.", serious: true))
        }
        return (confirmed, findings)
    }
}

extension Decimal {
    /// Stückzahl ohne überflüssige Nullen (120 → „120“, 0.5 → „0.5“).
    var formattedQuantity: String {
        var t = MoneyFormat.string(self, fractionDigits: 6)
        guard t.contains(".") else { return t }
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }
}

// MARK: - KI-Antworten im JSON-Format (Qwen)

/// Liest die JSON-Antwort des lokalen Sprachmodells in Rohbuchungen/-positionen.
/// Das Modell setzt gern Text oder ```json drumherum und liefert Zahlen mal als Text, mal als Zahl – beides wird toleriert.
/// Die Ergebnisse gehen danach immer durch `AIExtractionValidator` (jede Zahl muss so im Dokument stehen).
public enum AIJSONReader {

    // MARK: Anweisungen an das Modell (eine Stelle für App und CI-Selbsttest)

    public static let creditCardRule = "Kreditkartenabrechnung: Einkäufe und Gebühren sind Belastungen; Zahlungen, Gutschriften und Rückvergütungen sind Gutschriften. Bei zwei Daten das erste (Einkaufsdatum) nehmen. Bei Fremdwährung den Betrag in der Kartenwährung (letzte Zahl) nehmen."
    public static let accountRule = "Kontoauszug: Beträge in der Spalte Belastung (Soll, Debit, Lastschrift) sind Belastungen, in der Spalte Gutschrift (Haben, Credit) Gutschriften. Saldo ist der Kontostand nach der Buchung."

    public static func statementInstructions(rule: String) -> String {
        """
        Du liest Buchungszeilen aus Schweizer Finanzdokumenten (Kontoauszüge, Kreditkartenabrechnungen) und gibst sie als JSON zurück.
        Übernimm Daten und Beträge exakt so, wie sie im Text stehen (Datum TT.MM.JJJJ, Betrag ohne Vorzeichen, z. B. 1'250.40). Erfinde nichts.
        Überspringe Saldovorträge, Zwischen- und Endtotale, Überschriften und Zinsinformationen. Jede Buchung genau einmal.
        \(rule)
        Antworte nur mit JSON in dieser Form:
        {"buchungen":[{"datum":"TT.MM.JJJJ","text":"Händler oder Buchungstext","betrag":"123.45","richtung":"belastung","saldo":null}]}
        richtung ist "belastung" (Ausgabe, Abbuchung) oder "gutschrift" (Eingang, Zahlung an die Karte). saldo nur, wenn er in der Zeile steht.
        """
    }

    public static let positionRule = "Übernimm Zahlen exakt wie im Text. Erfinde nichts. Liquidität/Cash, Kontoguthaben und Totale sind keine Positionen. Anzahl = Stückzahl (Menge), Wert = Marktwert der Position."

    public static let positionInstructions = """
        Du liest Wertschriftenpositionen (Aktien, ETF, Fonds, Obligationen, Krypto) aus Schweizer Depot- und Portfolioauszügen und gibst sie als JSON zurück.
        \(positionRule)
        Antworte nur mit JSON in dieser Form:
        {"positionen":[{"name":"Muster Holding AG","isin":"CH0012345678","anzahl":"10","kurs":"85.00","wert":"850.00","waehrung":"CHF"}]}
        isin, kurs und waehrung nur, wenn sie im Text stehen (sonst null).
        """

    /// Erstes JSON-Objekt oder -Array in einer Antwort.
    public static func json(in text: String) -> Any? {
        var t = text
        while let start = t.range(of: "<think>") {   // Denkblöcke entfernen
            if let end = t.range(of: "</think>", range: start.upperBound..<t.endIndex) { t.removeSubrange(start.lowerBound..<end.upperBound) }
            else { t.removeSubrange(start.lowerBound..<t.endIndex) }
        }
        let object = t.firstIndex(of: "{"), array = t.firstIndex(of: "[")
        let useArray: Bool
        switch (object, array) {
        case (nil, nil): return nil
        case (nil, _): useArray = true
        case (_, nil): useArray = false
        case (let o?, let a?): useArray = a < o
        }
        guard let start = useArray ? array : object, let end = t.lastIndex(of: useArray ? "]" : "}"), start < end else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(String(t[start...end]).utf8))
    }

    static func list(_ any: Any?, key: String) -> [[String: Any]] {
        if let array = any as? [[String: Any]] { return array }
        if let dict = any as? [String: Any] {
            if let array = dict[key] as? [[String: Any]] { return array }
            // Einzelnes Objekt oder anderer Schlüssel
            if let array = dict.values.first(where: { $0 is [[String: Any]] }) as? [[String: Any]] { return array }
        }
        return []
    }

    static func string(_ any: Any?, amount: Bool = false) -> String? {
        switch any {
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.lowercased() == "null" ? nil : t
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return amount ? String(format: "%.2f", n.doubleValue) : n.stringValue
        default:
            return nil
        }
    }

    public static func bookings(from text: String) -> [RawBooking] {
        list(json(in: text), key: "buchungen").compactMap { o in
            guard let date = string(o["datum"]), let amount = string(o["betrag"], amount: true) else { return nil }
            let direction = (string(o["richtung"]) ?? "").lowercased()
            var credit = direction.hasPrefix("gut") || direction.hasPrefix("cred") || direction.hasPrefix("ein")
            // Vorzeichen im Betrag: „-45.00“ ist eine Belastung (nur, wenn keine Richtung angegeben ist)
            if direction.isEmpty { credit = !amount.hasPrefix("-") && !amount.hasPrefix("−") }
            let cleanAmount = amount.trimmingCharacters(in: CharacterSet(charactersIn: "+-− "))
            return RawBooking(date: date, text: string(o["text"]) ?? "", amount: cleanAmount, isCredit: credit,
                              balance: string(o["saldo"], amount: true))
        }
    }

    public static func positions(from text: String) -> [RawPosition] {
        list(json(in: text), key: "positionen").compactMap { o in
            guard let name = string(o["name"]), let quantity = string(o["anzahl"]), let value = string(o["wert"], amount: true) else { return nil }
            return RawPosition(name: name, isin: string(o["isin"]), quantity: quantity, price: string(o["kurs"]), value: value,
                               currency: string(o["waehrung"]))
        }
    }
}
