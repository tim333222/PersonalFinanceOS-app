import Foundation
import FinanceCore
import FinanceLLM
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

    /// Buchungen eines Auszugs abschnittsweise lesen – mit Qwen (falls vorhanden), sonst mit Apple Intelligence.
    /// `progress(erledigt, total)` meldet den Fortschritt je Abschnitt.
    func extractStatement(lines: [String], creditCard: Bool, currency: String, screenshot: Bool = false, referenceYear: Int = 2026,
                          progress: ((Int, Int) -> Void)? = nil) async -> StatementResult? {
        let shotRule = screenshot ? " Bildschirmfoto einer Banking-App: Datum steht oft als Überschrift (z. B. „Heute“, „4. November“) – jeder Buchung darunter dieses Datum geben, fehlendes Jahr = \(referenceYear). Ein Minus vor dem Betrag bedeutet Belastung." : ""
        let rule = creditCard
            ? "Kreditkartenabrechnung: Einkäufe und Gebühren sind Belastungen; Zahlungen, Gutschriften und Rückvergütungen sind Gutschriften. Bei zwei Daten das erste (Einkaufsdatum) nehmen. Bei Fremdwährung den Betrag in der Kartenwährung (letzte Zahl) nehmen."
            : "Kontoauszug: Beträge in der Spalte Belastung (Soll, Debit, Lastschrift) sind Belastungen, in der Spalte Gutschrift (Haben, Credit) Gutschriften. Saldo ist der Kontostand nach der Buchung."
        if qwenUsable {
            let chunks = StatementChunker.chunks(lines: lines, maxCharacters: 1400)
            guard !chunks.isEmpty, chunks.count <= 80 else { return nil }
            let system = """
            Du liest Buchungszeilen aus Schweizer Finanzdokumenten (Kontoauszüge, Kreditkartenabrechnungen) und gibst sie als JSON zurück.
            Übernimm Daten und Beträge exakt so, wie sie im Text stehen (Datum TT.MM.JJJJ, Betrag ohne Vorzeichen, z. B. 1'250.40). Erfinde nichts.
            Überspringe Saldovorträge, Zwischen- und Endtotale, Überschriften und Zinsinformationen. Jede Buchung genau einmal.
            \(rule)\(shotRule)
            Antworte nur mit JSON in dieser Form:
            {"buchungen":[{"datum":"TT.MM.JJJJ","text":"Händler oder Buchungstext","betrag":"123.45","richtung":"belastung","saldo":null}]}
            richtung ist "belastung" (Ausgabe, Abbuchung) oder "gutschrift" (Eingang, Zahlung an die Karte). saldo nur, wenn er in der Zeile steht.
            """
            var raw: [RawBooking] = []
            var answered = 0
            for (i, chunk) in chunks.enumerated() {
                progress?(i, chunks.count)
                guard let answer = await QwenEngine.shared.respond(system: system, prompt: "Text:\n\(chunk)", maxTokens: 2400, temperature: 0.1,
                                                                   override: qwenOverride, interactive: false) else { continue }
                answered += 1
                raw += AIJSONReader.bookings(from: answer)
            }
            progress?(chunks.count, chunks.count)
            if answered > 0 {
                let validated = AIExtractionValidator.bookings(raw, source: lines.joined(separator: "\n"), currency: currency, lenientDates: screenshot)
                return StatementResult(records: validated.records, rejected: validated.rejected, chunks: chunks.count)
            }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            let chunks = StatementChunker.chunks(lines: lines)
            guard !chunks.isEmpty, chunks.count <= 40 else { return nil }
            var raw: [RawBooking] = []
            for (i, chunk) in chunks.enumerated() {
                progress?(i, chunks.count)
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
            progress?(chunks.count, chunks.count)
            let validated = AIExtractionValidator.bookings(raw, source: lines.joined(separator: "\n"), currency: currency, lenientDates: screenshot)
            return StatementResult(records: validated.records, rejected: validated.rejected, chunks: chunks.count)
        }
        #endif
        return nil
    }

    /// Wertschriftenpositionen eines Depot-/Vermögensauszugs lesen – Qwen zuerst, sonst Apple Intelligence.
    func extractPositions(lines: [String], currency: String, progress: ((Int, Int) -> Void)? = nil) async -> (positions: [PositionRecord], rejected: Int)? {
        let rule = "Übernimm Zahlen exakt wie im Text. Erfinde nichts. Liquidität/Cash, Kontoguthaben und Totale sind keine Positionen. Anzahl = Stückzahl (Menge), Wert = Marktwert der Position."
        if qwenUsable {
            let chunks = StatementChunker.chunks(lines: lines, maxCharacters: 1600)
            guard !chunks.isEmpty, chunks.count <= 40 else { return nil }
            let system = """
            Du liest Wertschriftenpositionen (Aktien, ETF, Fonds, Obligationen, Krypto) aus Schweizer Depot- und Portfolioauszügen und gibst sie als JSON zurück.
            \(rule)
            Antworte nur mit JSON in dieser Form:
            {"positionen":[{"name":"Nestle SA","isin":"CH0038863350","anzahl":"2","kurs":"86.96","wert":"173.92","waehrung":"CHF"}]}
            isin, kurs und waehrung nur, wenn sie im Text stehen (sonst null).
            """
            var raw: [RawPosition] = []
            var answered = 0
            for (i, chunk) in chunks.enumerated() {
                progress?(i, chunks.count)
                guard let answer = await QwenEngine.shared.respond(system: system, prompt: "Text:\n\(chunk)", maxTokens: 2000, temperature: 0.1,
                                                                   override: qwenOverride, interactive: false) else { continue }
                answered += 1
                raw += AIJSONReader.positions(from: answer)
            }
            progress?(chunks.count, chunks.count)
            if answered > 0 {
                return AIExtractionValidator.positions(raw, source: lines.joined(separator: "\n"), defaultCurrency: currency)
            }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            let chunks = StatementChunker.chunks(lines: lines, maxCharacters: 2200)
            guard !chunks.isEmpty, chunks.count <= 20 else { return nil }
            var raw: [RawPosition] = []
            for (i, chunk) in chunks.enumerated() {
                progress?(i, chunks.count)
                let session = LanguageModelSession(instructions: """
                Du liest Wertschriftenpositionen (Aktien, ETF, Fonds, Obligationen, Krypto) aus Depotauszügen und gibst sie strukturiert zurück.
                \(rule)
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
        if qwenUsable {
            let head = String(text.prefix(2500))
            let system = """
            Du bestimmst Absender und Art von Schweizer Finanzdokumenten. Antworte nur mit JSON:
            {"institut":"Name genau wie im Text","art":"kontoauszug|kreditkarte|depot|saeule3a|freizuegigkeit|gmbhAbschluss|darlehen|anderes"}
            """
            if let answer = await QwenEngine.shared.respond(system: system, prompt: "Dokumentanfang:\n\(head)", maxTokens: 200, temperature: 0.1,
                                                           override: qwenOverride, interactive: false),
               let o = AIJSONReader.json(in: answer) as? [String: Any],
               let name = (o["institut"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               name.count >= 2, TextNormalizer.normalize(text).contains(TextNormalizer.normalize(name)) {
                let kinds: [String: DocumentKind] = ["kontoauszug": .bankStatement, "kreditkarte": .creditCardStatement, "depot": .depotStatement,
                                                     "saeule3a": .pillar3aStatement, "freizuegigkeit": .vestedBenefitsStatement,
                                                     "gmbhabschluss": .companyStatement, "darlehen": .loanAgreement]
                return (name, kinds[((o["art"] as? String) ?? "").lowercased()] ?? .unknown)
            }
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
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

// MARK: - Vorschlag je Buchung (Import-Durchsicht)

struct AITransactionSuggestion: Hashable {
    let kind: TransactionKind
    let categoryID: String?
    let reason: String
}

extension LocalAI {
    /// Schlägt Art und Kategorie einer Buchung vor – optional mit der Notiz des Benutzers („Was war das?“).
    /// Nur Kategorien aus der erlaubten Liste werden akzeptiert.
    func suggestTransaction(text: String, amount: Money, note: String?, person: String?, categories: [FinanceCategory],
                            ownAccounts: String = "") async -> AITransactionSuggestion? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), appleAvailability.isAvailable {
            let usable = categories.filter { !$0.isArchived && !$0.isSavings }
            let list = usable.map { "\($0.id) = \($0.name)" }.joined(separator: "\n")
            let session = LanguageModelSession(instructions: """
            Du ordnest Buchungen einer Schweizer Privatperson ein. Wähle die Art und – nur bei Ausgabe, Einnahme oder Rückerstattung – genau eine Kategorie-ID aus der Liste.
            Arten: ausgabe (Konsum), einnahme, rueckerstattung (Geld zurück für eine Ausgabe, z. B. Anteil an geteiltem Essen),
            ausgelegt (Geld an eine Person, das zurückkommt), rueckzahlungPerson (Person zahlt Ausgelegtes zurück),
            eigeneUmbuchung (zwischen eigenen Konten), kreditkarteBezahlt, saeule3a, depot.
            Gutscheine/Guthaben: Kategorie nach dem Verwendungszweck (z. B. Lebensmittelgutschein → lebensmittel).
            Die Notiz des Benutzers hat Vorrang vor dem Buchungstext. Begründung: ein kurzer Satz auf Deutsch.
            """)
            let prompt = """
            Buchungstext: \(text)
            Betrag: \(amount.formatted()) (\(amount.isNegative ? "Belastung" : "Gutschrift"))
            \(person.map { "Gegenpartei ist eine Person: \($0)" } ?? "")
            \(note.map { "Notiz des Benutzers: \($0)" } ?? "")
            \(ownAccounts.isEmpty ? "" : "Eigene Konten des Benutzers (Geld zwischen diesen ist eigeneUmbuchung, kreditkarteBezahlt, saeule3a oder depot):\n\(ownAccounts)")
            Kategorien:
            \(list)
            """
            guard let r = try? await session.respond(to: prompt, generating: AIBookingGuess.self).content else { return nil }
            let kind: TransactionKind
            switch r.art {
            case .ausgabe: kind = amount.isNegative ? .expense : .refund
            case .einnahme: kind = amount.isNegative ? .expense : .income
            case .rueckerstattung: kind = .refund
            case .ausgelegt: kind = amount.isNegative ? .personalAdvance : .personalAdvanceRepaid
            case .rueckzahlungPerson: kind = .personalAdvanceRepaid
            case .eigeneUmbuchung: kind = .internalTransfer
            case .kreditkarteBezahlt: kind = .creditCardSettlement
            case .saeule3a: kind = .pillar3aContribution
            case .depot: kind = .investmentTransfer
            }
            let needsCategory = [TransactionKind.expense, .income, .refund].contains(kind)
            let id = r.kategorie?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let category = needsCategory ? usable.first { $0.id == id && $0.isIncome == (kind == .income) }?.id : nil
            if needsCategory && category == nil { return nil }
            return AITransactionSuggestion(kind: kind, categoryID: category, reason: r.begruendung)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
enum AIBookingKind {
    case ausgabe, einnahme, rueckerstattung, ausgelegt, rueckzahlungPerson, eigeneUmbuchung, kreditkarteBezahlt, saeule3a, depot
}

@available(macOS 26.0, *)
@Generable
struct AIBookingGuess {
    @Guide(description: "Art der Buchung")
    var art: AIBookingKind
    @Guide(description: "Kategorie-ID aus der Liste, nur bei ausgabe, einnahme oder rueckerstattung")
    var kategorie: String?
    @Guide(description: "Kurze Begründung auf Deutsch, ein Satz")
    var begruendung: String
}
#endif
