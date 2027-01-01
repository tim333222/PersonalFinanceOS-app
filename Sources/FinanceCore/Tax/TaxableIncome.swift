import Foundation

/// Vom Benutzer festgelegte Steuerpflicht einer Einnahme (nil = automatisch nach Kategorie und Text).
public enum TaxTreatment: String, Codable, CaseIterable, Sendable {
    case taxable
    case taxFree

    public var label: String { self == .taxable ? "steuerpflichtig" : "steuerfrei" }
}

/// Entscheidet, ob eine Einnahme Einkommen im Sinne der Einkommenssteuer ist.
///
/// Grundlage: Art. 16–24 DBG und §§ 25–32 StG AG. Steuerfrei sind u. a. Schenkungen und Erbschaften
/// (auch Geld von Eltern, Grosseltern oder Familie), Unterstützungen aus privaten oder öffentlichen Mitteln
/// (Sozialhilfe, Ergänzungsleistungen), Stipendien, Militär- und Zivilschutzsold, Gewinne aus privatem Vermögen
/// (Verkauf von Gegenständen, Kursgewinne), Rückzahlungen und Rückerstattungen. Steuerpflichtig sind Lohn,
/// Nebenerwerb, Ersatzeinkommen (Taggelder, Renten, Arbeitslosenentschädigung, Erwerbsersatz), Zinsen, Dividenden,
/// Mieteinnahmen und Alimente für die Ex-Partnerin/den Ex-Partner.
/// Im Zweifel wird die Einnahme als steuerpflichtig gezählt und zur Kontrolle markiert (lieber zu vorsichtig geschätzt).
public enum TaxableIncome {

    /// Wohin eine steuerpflichtige Einnahme in der Steuererklärung gehört.
    public enum Bucket: String, Hashable, Sendable {
        case salary        // Lohn (Lohnausweis)
        case sideIncome    // Nebenerwerb (Pauschalabzug 20 %)
        case other         // übrige Einkünfte (Renten, Taggelder, Alimente, Miete …)
        case capital       // Zinsen und Dividenden
    }

    public struct Decision: Hashable, Sendable {
        public var taxable: Bool
        public var bucket: Bucket
        public var reason: String
        /// Vom Benutzer festgelegt (nicht automatisch).
        public var manual: Bool
        /// Automatisch, aber nicht sicher – bitte bestätigen.
        public var uncertain: Bool
    }

    /// Rückzahlungen und Rückerstattungen: nie Einkommen (vor allen anderen Stichworten geprüft).
    static let refundWords = ["RUECKERSTATTUNG", "RUECKZAHLUNG", "ERSTATTUNG", "RETOURE", "STORNO", "RUECKVERGUETUNG", "ZURUECK"]

    /// Steuerfreie Einnahmen nach Stichworten im Buchungstext (normalisiert). `sure`: ohne Rückfrage.
    static let taxFreeWords: [(words: [String], reason: String, sure: Bool)] = [
        (["STIPENDIUM", "STIPENDIEN", "AUSBILDUNGSBEITRAG", "AUSBILDUNGSBEITRAEGE", "BOURSE"], "Stipendien und Ausbildungsbeiträge sind steuerfrei.", true),
        (["SOLD", "MILITAERSOLD", "ZIVILSCHUTZ", "ZIVILSCHUTZSOLD"], "Militär- und Zivilschutzsold ist steuerfrei.", true),
        (["ERGAENZUNGSLEISTUNG", "ERGAENZUNGSLEISTUNGEN", "SOZIALHILFE", "SOZIALDIENST", "SOZIALE DIENSTE"], "Unterstützungen aus öffentlichen Mitteln sind steuerfrei.", true),
        (["GESCHENK", "GEBURTSTAG", "WEIHNACHT", "SCHENKUNG", "ERBSCHAFT", "ERBTEIL", "NACHLASS", "ERBE"], "Geschenke, Schenkungen und Erbschaften sind kein Einkommen.", true),
        (["MAMA", "MAMI", "MUTTER", "MAMMA", "PAPA", "PAPI", "VATER", "ELTERN", "GROSSMUTTER", "GROSSVATER", "GROSSELTERN",
          "OMA", "OPA", "NONNA", "NONNO", "GOTTI", "GOETTI", "TANTE", "ONKEL", "TASCHENGELD", "UNTERSTUETZUNG"],
         "Geld von der Familie (Schenkung oder Unterstützung) ist kein Einkommen.", true),
        (["VERKAUF", "RICARDO", "TUTTI", "ANIBIS", "VINTED"], "Verkauf privater Gegenstände ist steuerfrei (privater Kapitalgewinn).", false)
    ]

    /// Steuerpflichtige Ersatzeinkommen und Einkünfte nach Stichworten. `sure`: ohne Rückfrage.
    static let taxableWords: [(words: [String], reason: String, bucket: Bucket, sure: Bool)] = [
        (["ARBEITSLOSENKASSE", "ALV", "ARBEITSLOSENENTSCHAEDIGUNG", "TAGGELD", "KRANKENTAGGELD", "UNFALLTAGGELD",
          "ERWERBSERSATZ", "EO", "MUTTERSCHAFTSENTSCHAEDIGUNG", "VATERSCHAFTSENTSCHAEDIGUNG"],
         "Ersatzeinkommen (Taggelder, Erwerbsersatz, Arbeitslosenentschädigung) ist steuerpflichtig.", .other, true),
        (["AHV RENTE", "IV RENTE", "RENTE", "PENSIONSKASSE"], "Renten sind steuerpflichtig.", .other, true),
        (["UNTERMIETE", "MIETE", "MIETZINS"], "Mieteinnahmen sind steuerpflichtig (Untermiete nur, soweit sie die eigenen Kosten übersteigt).", .other, false),
        (["ALIMENTE", "UNTERHALTSBEITRAG"], "Alimente für dich als Ex-Partner sind steuerpflichtig; Unterhalt für dich als volljähriges Kind in Ausbildung nicht.", .other, false),
        (["HONORAR", "LOHN", "SALAER", "GEHALT", "SALAIRE", "SITZUNGSGELD", "ENTSCHAEDIGUNG", "TRINKGELD"], "Entgelt für Arbeit ist steuerpflichtig.", .sideIncome, false)
    ]

    /// Entscheid für eine Buchung; nil = keine Einnahme (Ausgabe, Umbuchung, Rückerstattung …).
    public static func decide(_ t: Transaction, category: FinanceCategory?) -> Decision? {
        guard t.amount.isPositive, t.scope.isPerson,
              [TransactionKind.income, .dividendReceived, .loanInterestReceived].contains(t.kind) else { return nil }
        let text = " " + TextNormalizer.normalize(t.counterparty + " " + t.purpose + " " + (t.person ?? "") + " " + t.notes) + " "
        /// Kurze Wörter (bis 4 Zeichen) nur als ganzes Wort, längere auch als Wortanfang („Geburtstagsgeld“).
        func has(_ words: [String]) -> Bool { words.contains { w in w.count <= 4 ? text.contains(" \(w) ") : text.contains(" \(w)") } }

        // Art der Einnahme
        let bucket: Bucket
        if t.kind == .dividendReceived || t.kind == .loanInterestReceived || t.categoryID == "zinsertrag" { bucket = .capital }
        else if t.categoryID == "lohn" || t.isThirteenthSalary { bucket = .salary }
        else if t.categoryID == "nebenverdienst" { bucket = .sideIncome }
        else { bucket = .other }

        // 1. Entscheid des Benutzers hat immer Vorrang
        if let manual = t.taxTreatment {
            return Decision(taxable: manual == .taxable, bucket: bucket,
                            reason: manual == .taxable ? "Von dir als steuerpflichtig markiert." : "Von dir als steuerfrei markiert.",
                            manual: true, uncertain: false)
        }
        // 2. Eindeutige Arten
        switch bucket {
        case .salary: return Decision(taxable: true, bucket: .salary, reason: "Lohn ist steuerpflichtig.", manual: false, uncertain: false)
        case .sideIncome: return Decision(taxable: true, bucket: .sideIncome, reason: "Nebenerwerb ist steuerpflichtig (Pauschalabzug 20 %).", manual: false, uncertain: false)
        case .capital: return Decision(taxable: true, bucket: .capital, reason: "Zinsen und Dividenden sind steuerpflichtig.", manual: false, uncertain: false)
        case .other: break
        }
        switch t.categoryID {
        case "geschenk_erhalten", "erbschaft":
            return Decision(taxable: false, bucket: .other, reason: "Geschenke, Schenkungen und Erbschaften sind kein Einkommen (Art. 24 DBG).", manual: false, uncertain: false)
        case "verkauf_privat":
            return Decision(taxable: false, bucket: .other, reason: "Verkauf privater Gegenstände ist steuerfrei (privater Kapitalgewinn).", manual: false, uncertain: false)
        case "rueckzahlung_privat":
            return Decision(taxable: false, bucket: .other, reason: "Rückzahlungen sind kein Einkommen.", manual: false, uncertain: false)
        default: break
        }
        // 3. Stichworte: Rückzahlungen, dann steuerpflichtige Ersatzeinkommen (z. B. „Taggeld“ ist nie ein Geschenk), dann steuerfreie
        if has(refundWords) {
            return Decision(taxable: false, bucket: .other, reason: "Rückzahlungen und Rückerstattungen sind kein Einkommen.", manual: false, uncertain: false)
        }
        // Sichere steuerpflichtige (Taggeld, Rente) vor steuerfreien, unsichere (Miete, Honorar) danach –
        // „Mama: für die Miete“ ist Unterstützung, kein Mietertrag.
        if let hit = taxableWords.first(where: { $0.sure && has($0.words) }) {
            return Decision(taxable: true, bucket: hit.bucket, reason: hit.reason, manual: false, uncertain: false)
        }
        if let hit = taxFreeWords.first(where: { has($0.words) }) {
            return Decision(taxable: false, bucket: .other, reason: hit.reason, manual: false, uncertain: !hit.sure)
        }
        if let hit = taxableWords.first(where: { !$0.sure && has($0.words) }) {
            return Decision(taxable: true, bucket: hit.bucket, reason: hit.reason, manual: false, uncertain: true)
        }
        // 4. Geld von einer Privatperson (z. B. TWINT): meist Schenkung, Unterstützung oder Rückzahlung → steuerfrei, bitte bestätigen
        if t.person != nil {
            return Decision(taxable: false, bucket: .other,
                            reason: "Geld von einer Privatperson gilt als Schenkung oder Unterstützung (steuerfrei). Falls es ein Entgelt war: als steuerpflichtig markieren.",
                            manual: false, uncertain: true)
        }
        // 5. Einmalige Gewinne: Lotterie/Casino in der Schweiz meist steuerfrei, Boni vom Arbeitgeber steuerpflichtig
        if t.categoryID == "gewinn" {
            return Decision(taxable: true, bucket: .other,
                            reason: "Bonus oder Prämie ist steuerpflichtig; Lotterie- und Casinogewinne in der Schweiz sind bis CHF 1 Mio. steuerfrei – bitte festlegen.",
                            manual: false, uncertain: true)
        }
        // 6. Übrige Einnahmen: vorsichtig als steuerpflichtig zählen und zur Kontrolle markieren
        let extraordinary = category?.isExtraordinary == true
        return Decision(taxable: true, bucket: .other,
                        reason: extraordinary ? "Ausserordentliche Einnahme – bitte festlegen, ob sie steuerpflichtig ist."
                                              : "Übrige Einnahme – als steuerpflichtig gezählt. Falls Geschenk, Unterstützung oder Rückzahlung: als steuerfrei markieren.",
                        manual: false, uncertain: true)
    }
}
