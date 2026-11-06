import Foundation
import FinanceCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Einlesen mit lokaler KI: liefert Rohdaten, die anschliessend streng gegen den Originaltext geprüft werden
/// (`AIExtractionValidator`). Die KI ist nur Zweitleserin – Regeln haben Vorrang, wenn sie aufgehen.
extension LocalAI {

    struct StatementResult {
        let records: [ParsedRecord]
        let rejected: Int
        let chunks: Int
    }

    /// Buchungen eines Auszugs abschnittsweise lesen.
    func extractStatement(lines: [String], creditCard: Bool, currency: String, screenshot: Bool = false, referenceYear: Int = 2026) async -> StatementResult? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), availability.isAvailable {
            let chunks = StatementChunker.chunks(lines: lines)
            guard !chunks.isEmpty, chunks.count <= 40 else { return nil }
            let shotRule = screenshot ? " Bildschirmfoto einer Banking-App: Datum steht oft als Überschrift (z. B. „Heute“, „4. November“) – jeder Buchung darunter dieses Datum geben, fehlendes Jahr = \(referenceYear). Ein Minus vor dem Betrag bedeutet Belastung." : ""
            let rule = creditCard
                ? "Kreditkartenabrechnung: Einkäufe und Gebühren sind Belastungen; Zahlungen, Gutschriften und Rückvergütungen sind Gutschriften. Bei zwei Daten das erste (Einkaufsdatum) nehmen. Bei Fremdwährung den Betrag in der Kartenwährung (letzte Zahl) nehmen."
                : "Kontoauszug: Beträge in der Spalte Belastung (Soll, Debit) sind Belastungen, in der Spalte Gutschrift (Haben, Credit) Gutschriften. Saldo ist der Kontostand nach der Buchung."
            var raw: [RawBooking] = []
            for chunk in chunks {
                let session = LanguageModelSession(instructions: """
                Du liest Buchungszeilen aus Schweizer Finanzdokumenten und gibst sie strukturiert zurück.
                Übernimm Daten und Beträge exakt so, wie sie im Text stehen. Erfinde nichts. Überspringe Saldovorträge, Totale und Überschriften.
                \(rule)\(shotRule)
                """)
                guard let response = try? await session.respond(to: "Text:\n\(chunk)", generating: AIStatementChunk.self) else { continue }
                raw += response.content.buchungen.map {
                    RawBooking(date: $0.datum, text: $0.text, amount: $0.betrag, isCredit: $0.richtung == .gutschrift, balance: $0.saldo)
                }
            }
            let validated = AIExtractionValidator.bookings(raw, source: lines.joined(separator: "\n"), currency: currency, lenientDates: screenshot)
            return StatementResult(records: validated.records, rejected: validated.rejected, chunks: chunks.count)
        }
        #endif
        return nil
    }

    /// Wertschriftenpositionen eines Depot-/Vermögensauszugs lesen.
    func extractPositions(lines: [String], currency: String) async -> (positions: [PositionRecord], rejected: Int)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), availability.isAvailable {
            let chunks = StatementChunker.chunks(lines: lines, maxCharacters: 2200)
            guard !chunks.isEmpty, chunks.count <= 20 else { return nil }
            var raw: [RawPosition] = []
            for chunk in chunks {
                let session = LanguageModelSession(instructions: """
                Du liest Wertschriftenpositionen (Aktien, ETF, Fonds, Obligationen, Krypto) aus Depotauszügen und gibst sie strukturiert zurück.
                Übernimm Zahlen exakt wie im Text. Erfinde nichts. Liquidität/Cash und Totale sind keine Positionen.
                """)
                guard let response = try? await session.respond(to: "Text:\n\(chunk)", generating: AIPortfolioChunk.self) else { continue }
                raw += response.content.positionen.map {
                    RawPosition(name: $0.name, isin: $0.isin, quantity: $0.anzahl, price: $0.kurs, value: $0.wert, currency: $0.waehrung)
                }
            }
            return AIExtractionValidator.positions(raw, source: lines.joined(separator: "\n"), defaultCurrency: currency)
        }
        #endif
        return nil
    }

    /// Institut und Dokumentart eines unbekannten Dokuments bestimmen (Institut muss im Text vorkommen).
    func identify(text: String) async -> (institution: String, kind: DocumentKind)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), availability.isAvailable {
            let head = String(text.prefix(2500))
            let session = LanguageModelSession(instructions: "Du bestimmst Absender und Art von Schweizer Finanzdokumenten.")
            guard let r = try? await session.respond(to: "Dokumentanfang:\n\(head)", generating: AIDocumentInfo.self).content else { return nil }
            let name = r.institut.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2, TextNormalizer.normalize(text).contains(TextNormalizer.normalize(name)) else { return nil }
            let kind: DocumentKind
            switch r.art {
            case .kontoauszug: kind = .bankStatement
            case .kreditkarte: kind = .creditCardStatement
            case .depot: kind = .depotStatement
            case .saeule3a: kind = .pillar3aStatement
            case .freizuegigkeit: kind = .vestedBenefitsStatement
            case .gmbhAbschluss: kind = .companyStatement
            case .darlehen: kind = .loanAgreement
            case .anderes: kind = .unknown
            }
            return (name, kind)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
enum AIDirection {
    case belastung
    case gutschrift
}

@available(macOS 26.0, *)
@Generable
struct AIBooking {
    @Guide(description: "Datum genau wie im Text, Format TT.MM.JJJJ")
    var datum: String
    @Guide(description: "Händler, Empfänger oder Buchungstext")
    var text: String
    @Guide(description: "Betrag genau wie im Text, ohne Vorzeichen, z. B. 1'250.40")
    var betrag: String
    @Guide(description: "belastung = Ausgabe/Abbuchung, gutschrift = Eingang")
    var richtung: AIDirection
    @Guide(description: "Saldo nach der Buchung genau wie im Text, falls vorhanden")
    var saldo: String?
}

@available(macOS 26.0, *)
@Generable
struct AIStatementChunk {
    @Guide(description: "Alle Buchungen in diesem Abschnitt in der Reihenfolge des Textes")
    var buchungen: [AIBooking]
}

@available(macOS 26.0, *)
@Generable
struct AIPosition {
    @Guide(description: "Name der Wertschrift, z. B. Vanguard FTSE All-World UCITS ETF")
    var name: String
    @Guide(description: "ISIN mit 12 Zeichen, falls vorhanden")
    var isin: String?
    @Guide(description: "Anzahl Stück genau wie im Text")
    var anzahl: String
    @Guide(description: "Kurs pro Stück genau wie im Text, falls vorhanden")
    var kurs: String?
    @Guide(description: "Marktwert der Position genau wie im Text")
    var wert: String
    @Guide(description: "Währung mit drei Buchstaben, z. B. CHF")
    var waehrung: String?
}

@available(macOS 26.0, *)
@Generable
struct AIPortfolioChunk {
    @Guide(description: "Alle Wertschriftenpositionen in diesem Abschnitt")
    var positionen: [AIPosition]
}

@available(macOS 26.0, *)
@Generable
enum AIDocumentKind {
    case kontoauszug, kreditkarte, depot, saeule3a, freizuegigkeit, gmbhAbschluss, darlehen, anderes
}

@available(macOS 26.0, *)
@Generable
struct AIDocumentInfo {
    @Guide(description: "Name der Bank, Kartenfirma, des Brokers oder der Vorsorgeeinrichtung, genau wie im Text")
    var institut: String
    @Guide(description: "Art des Dokuments")
    var art: AIDocumentKind
}
#endif
