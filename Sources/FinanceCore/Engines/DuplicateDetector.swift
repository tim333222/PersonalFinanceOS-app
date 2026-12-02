import Foundation

public enum DuplicateLevel: String, Codable, Sendable {
    /// Gleiche Bank-ID oder identischer Inhalt – wird beim Import standardmässig nicht übernommen.
    case certain
    /// Sehr ähnlich (Datum ±Tage, ähnlicher Text) – wird angezeigt, Entscheid beim Benutzer.
    case probable
}

public struct DuplicateMatch: Hashable, Sendable {
    public let incomingIndex: Int
    public let existingID: UUID
    public let level: DuplicateLevel
    public let reason: String
}

/// Erkennt Duplikate, auch bei überlappenden Auszugsperioden.
///
/// Wichtig: Zwei echte, identische Buchungen am selben Tag (z. B. zweimal Kaffee CHF 4.50) sind
/// keine Duplikate voneinander. Deshalb wird mit *Mehrfachmengen* gezählt: Enthält der Bestand
/// 2 identische Buchungen und der neue Auszug 3, sind 2 davon Duplikate und 1 ist neu.
public enum DuplicateDetector {

    public static func contentKey(_ t: Transaction) -> String {
        [t.accountID.uuidString, t.bookingDate.iso, String(t.amount.minorUnits), t.amount.currency,
         TextNormalizer.normalize(t.counterparty), TextNormalizer.normalize(t.purpose)].joined(separator: "|")
    }

    public static func externalKey(_ t: Transaction) -> String? {
        guard let ext = t.externalID?.trimmingCharacters(in: .whitespaces), !ext.isEmpty else { return nil }
        return "\(t.accountID.uuidString)|\(ext)"
    }

    public static func detect(incoming: [Transaction], existing: [Transaction], dateToleranceDays: Int = 3,
                              textSimilarityThreshold: Double = 0.5) -> [DuplicateMatch] {
        var matches: [DuplicateMatch] = []
        var consumed = Set<UUID>()

        // 1. Bank-Transaktions-ID
        var byExternal: [String: UUID] = [:]
        for t in existing { if let k = externalKey(t) { byExternal[k] = t.id } }
        var handled = Set<Int>()
        for (i, t) in incoming.enumerated() {
            if let k = externalKey(t), let existingID = byExternal[k], !consumed.contains(existingID) {
                matches.append(DuplicateMatch(incomingIndex: i, existingID: existingID, level: .certain,
                                              reason: "Gleiche Transaktions-ID der Bank (\(t.externalID ?? ""))."))
                consumed.insert(existingID)
                handled.insert(i)
            }
        }

        // 2. Identischer Inhalt (Mehrfachmengen-Logik)
        var byContent: [String: [UUID]] = [:]
        for t in existing where !consumed.contains(t.id) {
            byContent[contentKey(t), default: []].append(t.id)
        }
        for (i, t) in incoming.enumerated() where !handled.contains(i) {
            let key = contentKey(t)
            if var pool = byContent[key], !pool.isEmpty {
                let existingID = pool.removeFirst()
                byContent[key] = pool
                consumed.insert(existingID)
                handled.insert(i)
                matches.append(DuplicateMatch(incomingIndex: i, existingID: existingID, level: .certain,
                                              reason: "Konto, Buchungsdatum, Betrag, Währung, Gegenpartei und Text identisch."))
            }
        }

        // 3. Unscharf: gleicher Betrag und Konto, Datum nahe, Text ähnlich → nur Hinweis
        let remainingExisting = existing.filter { !consumed.contains($0.id) }
        let byAccountAmount = Dictionary(grouping: remainingExisting) { "\($0.accountID.uuidString)|\($0.amount.minorUnits)|\($0.amount.currency)" }
        for (i, t) in incoming.enumerated() where !handled.contains(i) {
            let key = "\(t.accountID.uuidString)|\(t.amount.minorUnits)|\(t.amount.currency)"
            guard let candidates = byAccountAmount[key] else { continue }
            let best = candidates
                .filter { !consumed.contains($0.id) && abs($0.bookingDate.days(until: t.bookingDate)) <= dateToleranceDays }
                .map { ($0, TextNormalizer.similarity($0.displayText, t.displayText)) }
                .filter { $0.1 >= textSimilarityThreshold }
                .max { $0.1 < $1.1 }
            if let best {
                let candidate = best.0
                let similarity = best.1
                consumed.insert(candidate.id)
                matches.append(DuplicateMatch(incomingIndex: i, existingID: candidate.id, level: .probable,
                    reason: "Gleicher Betrag, Datum \(candidate.bookingDate.swissFormatted) vs. \(t.bookingDate.swissFormatted), Textähnlichkeit \(Int(similarity * 100)) %."))
            }
        }
        return matches.sorted { $0.incomingIndex < $1.incomingIndex }
    }
}

// MARK: - Interne Transfers

public struct TransferPair: Hashable, Sendable {
    public let outgoingID: UUID
    public let incomingID: UUID
    public let suggestedKind: TransactionKind
    public let reason: String
}

/// Findet zusammengehörige Abgänge und Eingänge zwischen eigenen Konten, damit beide Seiten
/// als Transfer markiert und nie als Ausgabe oder Einkommen gezählt werden.
public enum TransferMatcher {

    public static func findPairs(in transactions: [Transaction], accounts: [Account], toleranceDays: Int = 4) -> [TransferPair] {
        let accountByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        // Sicher erkannte Händler-Buchungen (Einkauf, Lohn, Rückerstattung) sind keine Umbuchung – auch wenn auf einem
        // anderen eigenen Konto zufällig derselbe Betrag eingeht (z. B. Coop CHF 50 und TWINT von einem Freund CHF 50).
        let unlinked = transactions.filter { $0.linkedTransactionID == nil && accountByID[$0.accountID] != nil && !isMerchantBooking($0) }
        let outgoing = unlinked.filter { $0.amount.isNegative }.sorted { $0.bookingDate < $1.bookingDate }
        var incomingPool = unlinked.filter { $0.amount.isPositive }
        var pairs: [TransferPair] = []

        for out in outgoing {
            guard let sourceAccount = accountByID[out.accountID] else { continue }
            let candidates = incomingPool.enumerated().filter { _, inc in
                inc.accountID != out.accountID
                    && inc.amount.minorUnits == -out.amount.minorUnits
                    && inc.amount.currency == out.amount.currency
                    && abs(out.bookingDate.days(until: inc.bookingDate)) <= toleranceDays
            }
            // Bevorzugt: explizit verknüpftes Zielkonto, sonst zeitlich nächster Kandidat.
            let preferred = candidates.first { _, inc in out.linkedAccountID == inc.accountID }
                ?? candidates.min { abs(out.bookingDate.days(until: $0.element.bookingDate)) < abs(out.bookingDate.days(until: $1.element.bookingDate)) }
            guard let pick = preferred, let targetAccount = accountByID[pick.element.accountID] else { continue }
            let index = pick.offset
            let incoming = pick.element

            let kind: TransactionKind
            if sourceAccount.owner != targetAccount.owner {
                kind = .unclassified // Privat ↔ GmbH: Art muss vom Benutzer bestimmt werden.
            } else {
                switch targetAccount.type {
                case .creditCard: kind = .creditCardSettlement
                case .pillar3a: kind = .pillar3aContribution
                case .brokerage, .vestedBenefits: kind = .investmentTransfer
                default:
                    kind = sourceAccount.type == .brokerage ? .investmentTransfer : .internalTransfer
                }
            }
            pairs.append(TransferPair(outgoingID: out.id, incomingID: incoming.id, suggestedKind: kind,
                reason: "\(out.amount.magnitude.formatted()) von „\(sourceAccount.name)“ nach „\(targetAccount.name)“ (\(out.bookingDate.swissFormatted))."))
            incomingPool.remove(at: index)
        }
        return pairs
    }

    static func isMerchantBooking(_ t: Transaction) -> Bool {
        [TransactionKind.expense, .income, .refund].contains(t.kind) && t.confidence != .low
    }

    /// Markiert beide Seiten eines Paares. Bei Privat↔GmbH bleibt die Buchung im Review.
    public static func apply(_ pair: TransferPair, to transactions: inout [Transaction]) {
        guard let o = transactions.firstIndex(where: { $0.id == pair.outgoingID }),
              let i = transactions.firstIndex(where: { $0.id == pair.incomingID }) else { return }
        transactions[o].linkedTransactionID = pair.incomingID
        transactions[i].linkedTransactionID = pair.outgoingID
        transactions[o].linkedAccountID = transactions[i].accountID
        transactions[i].linkedAccountID = transactions[o].accountID
        for idx in [o, i] {
            transactions[idx].kind = pair.suggestedKind
            transactions[idx].reasons.append("Gegenbuchung gefunden: \(pair.reason)")
            if pair.suggestedKind == .unclassified {
                transactions[idx].reviewStatus = .needsReview
                transactions[idx].confidence = .low
                transactions[idx].openQuestions.append(ReviewQuestion(type: .companyFlow,
                    prompt: "Geldfluss zwischen Privatperson und GmbH: Darlehen, Rückzahlung, Zins, Lohn, Dividende oder Einlage?"))
            } else {
                transactions[idx].reviewStatus = .autoHigh
                transactions[idx].confidence = .high
                transactions[idx].categoryID = pair.suggestedKind == .pillar3aContribution ? "saeule3a" : nil
            }
        }
    }
}
