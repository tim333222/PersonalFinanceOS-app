import Foundation

/// Vorschlag für eine zu importierende Buchung – wird erst nach Prüfung durch den Benutzer übernommen.
public struct ImportCandidate: Identifiable, Hashable, Sendable {
    public var id: UUID { transaction.id }
    public var transaction: Transaction
    public var record: ParsedRecord
    public var duplicate: DuplicateMatch?
    /// Soll übernommen werden? Standard: ja, ausser sichere Duplikate und unbrauchbare Zeilen.
    public var include: Bool
}

public struct ImportPlan: Sendable {
    public var accountID: UUID
    public var candidates: [ImportCandidate]
    public var balanceSnapshot: BalanceSnapshot?
    public var warnings: [String]
    public var reconciliation: Reconciliation?
    /// Bestandsbuchungen, die als Gegenseite eines Transfers erkannt wurden (werden mit Audit-Eintrag aktualisiert).
    public var existingUpdates: [Transaction] = []

    public var newCount: Int { candidates.filter(\.include).count }
    public var certainDuplicates: Int { candidates.filter { $0.duplicate?.level == .certain }.count }
    public var probableDuplicates: Int { candidates.filter { $0.duplicate?.level == .probable }.count }
    public var needsReviewCount: Int { candidates.filter { $0.include && $0.transaction.reviewStatus == .needsReview }.count }
}

public enum ImportPlanner {

    public static func plan(records: [ParsedRecord], account: Account, existing: [Transaction], context: ClassifierContext,
                            documentID: UUID?, batchID: UUID, meta: StatementMeta? = nil,
                            reconciliation: Reconciliation? = nil, warnings: [String] = [],
                            dateToleranceDays: Int = 3) -> ImportPlan {
        var transactions: [Transaction] = []
        var unusable: [ParsedRecord] = []
        var usableRecords: [ParsedRecord] = []
        let now = Date()
        // Kontostand-Zeilen („Kontostand per …“, „Saldo per …“) sind keine Buchungen, sondern Stände
        var balanceLines: [(record: ParsedRecord, date: LocalDate, value: Decimal, opening: Bool)] = []
        var pendingCashbackLines = 0
        for r in records {
            let text = r.counterparty + " " + r.purpose
            // Angesammelter oder angekündigter Cashback ist (noch) kein Geld – ignorieren
            if CashbackDetector.isPendingInfoLine(text) { pendingCashbackLines += 1; continue }
            guard let date = r.bookingDate, let amount = r.amount else { unusable.append(r); continue }
            if BalanceLineDetector.isSummaryLine(text, accountType: account.type) { continue }
            if BalanceLineDetector.isBalanceLine(text) {
                if let value = BalanceLineDetector.balanceValue(from: r, accountType: account.type) {
                    balanceLines.append((r, date, value, BalanceLineDetector.isOpening(text)))
                }
                _ = amount
                continue
            }
            var t = Transaction(accountID: account.id, externalID: r.reference, transactionDate: r.transactionDate,
                                bookingDate: date, valueDate: r.valueDate,
                                amount: Money(amount, currency: r.currency.isEmpty ? account.currency : r.currency),
                                counterparty: r.counterparty, counterpartyIBAN: r.counterpartyIBAN, purpose: r.purpose,
                                scope: account.owner, sourceDocumentID: documentID, importBatchID: batchID, importedAt: now)
            let result = TransactionClassifier.classify(t, context: context)
            TransactionClassifier.apply(result, to: &t)
            if !r.issues.isEmpty {
                t.reasons.append(contentsOf: r.issues)
                if r.issues.contains(where: { $0.contains("Vorzeichen") }) {
                    t.reviewStatus = .needsReview
                    t.confidence = .low
                    t.kind = .unclassified
                    t.openQuestions.append(ReviewQuestion(type: .signUncertain, prompt: "Ist dies eine Belastung oder eine Gutschrift?"))
                }
                // Regeln und lokale KI lesen diese Buchung verschieden → nie stillschweigend zählen
                let doubts = r.issues.filter { $0.hasPrefix(ImportCrossCheck.marker) }
                if !doubts.isEmpty {
                    if t.kind != .unclassified { t.suggestedKind = t.suggestedKind ?? t.kind }
                    if t.categoryID != nil { t.suggestedCategoryID = t.suggestedCategoryID ?? t.categoryID }
                    t.reviewStatus = .needsReview
                    t.confidence = .low
                    t.kind = .unclassified
                    t.categoryID = nil
                    for d in doubts {
                        let prompt = d.dropFirst(ImportCrossCheck.marker.count).trimmingCharacters(in: .whitespaces)
                        let type: ReviewQuestionType = d.contains("Gutschrift") || d.contains("Belastung") ? .signUncertain : .amountAnomaly
                        if !t.openQuestions.contains(where: { $0.prompt == prompt }) { t.openQuestions.append(ReviewQuestion(type: type, prompt: prompt)) }
                    }
                }
            }
            if !account.allCurrencies.contains(t.amount.currency) {
                t.reasons.append("Währung \(t.amount.currency) weicht von Kontowährung \(account.currency) ab.")
            }
            transactions.append(t)
            usableRecords.append(r)
        }

        let duplicates = DuplicateDetector.detect(incoming: transactions, existing: existing, dateToleranceDays: dateToleranceDays)
        let dupByIndex = Dictionary(uniqueKeysWithValues: duplicates.map { ($0.incomingIndex, $0) })

        // Transfers innerhalb des Imports und gegen den Bestand verknüpfen.
        // Sichere Duplikate nehmen nicht an der Transfer-Erkennung teil (die Gegenseite ist bereits verknüpft).
        var all = existing + transactions.enumerated().filter { dupByIndex[$0.offset]?.level != .certain }.map(\.element)
        let pairs = TransferMatcher.findPairs(in: all, accounts: context.accounts)
        let newIDs = Set(transactions.map(\.id))
        let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var touchedExisting = Set<UUID>()
        for pair in pairs where newIDs.contains(pair.outgoingID) || newIDs.contains(pair.incomingID) {
            // Vom Benutzer bestätigte Bestandsbuchungen werden nie automatisch umgedeutet.
            let otherID = newIDs.contains(pair.outgoingID) ? pair.incomingID : pair.outgoingID
            if let other = existingByID[otherID] {
                if other.reviewStatus == .confirmed { continue }
                touchedExisting.insert(otherID)
            }
            TransferMatcher.apply(pair, to: &all)
        }
        let updated = Dictionary(uniqueKeysWithValues: all.filter { newIDs.contains($0.id) }.map { ($0.id, $0) })
        let existingUpdates = all.filter { touchedExisting.contains($0.id) }

        var candidates: [ImportCandidate] = []
        for (i, t) in transactions.enumerated() {
            let dup = dupByIndex[i]
            var final = updated[t.id] ?? t
            if let dup, dup.level == .probable {
                final.openQuestions.append(ReviewQuestion(type: .possibleDuplicate, prompt: "Mögliches Duplikat: \(dup.reason)"))
            }
            candidates.append(ImportCandidate(transaction: final, record: usableRecords[i], duplicate: dup,
                                              include: dup?.level != .certain))
        }

        var allWarnings = warnings
        if pendingCashbackLines > 0 {
            allWarnings.append("\(pendingCashbackLines == 1 ? "Ein Cashback-Hinweis" : "\(pendingCashbackLines) Cashback-Hinweise") ignoriert – noch nicht gutgeschrieben. Sobald der Cashback auf einer Abrechnung erscheint, macht er jeden Kauf dieser Abrechnung anteilig günstiger.")
        }
        if !unusable.isEmpty {
            allWarnings.append("\(unusable.count) Zeile(n) ohne gültiges Datum oder Betrag wurden nicht übernommen (Zeilen \(unusable.map { String($0.rowNumber) }.joined(separator: ", "))).")
        }
        var snapshot: BalanceSnapshot?
        if !balanceLines.isEmpty {
            allWarnings.append("\(balanceLines.count) Kontostand-Zeile(n) erkannt und als Stand übernommen – nicht als Einnahme/Ausgabe gezählt.")
        }
        // Spätester ausgewiesener Stand (Anfangsstände gelten für das Ende des Vortags)
        let latestLine = balanceLines.map { line in (date: line.opening ? line.date.adding(days: -1) : line.date, value: line.value) }
            .max { $0.date < $1.date }
        if let meta, let closing = meta.closingBalance, let end = meta.periodEnd ?? transactions.map(\.bookingDate).max(),
           latestLine.map({ $0.date <= end }) ?? true {
            // Kreditkarte: ausgewiesener Saldo ist eine Schuld
            let value = account.type == .creditCard ? -(closing < 0 ? -closing : closing) : closing
            snapshot = BalanceSnapshot(accountID: account.id, date: end, balance: Money(value, currency: account.currency),
                                       source: .statement, documentID: documentID, note: "Schlusssaldo aus Auszug")
        } else if let line = latestLine {
            snapshot = BalanceSnapshot(accountID: account.id, date: line.date, balance: Money(line.value, currency: account.currency),
                                       source: .statement, documentID: documentID, note: "Kontostand aus Auszug")
        } else if let lastWithBalance = usableRecords.filter({ $0.balance != nil && $0.bookingDate != nil }).max(by: { $0.bookingDate! < $1.bookingDate! }),
                  let bal = lastWithBalance.balance, let date = lastWithBalance.bookingDate {
            snapshot = BalanceSnapshot(accountID: account.id, date: date, balance: Money(bal, currency: account.currency),
                                       source: .statement, documentID: documentID, note: "Saldo der letzten Buchung im Export")
        }
        return ImportPlan(accountID: account.id, candidates: candidates, balanceSnapshot: snapshot,
                          warnings: allWarnings, reconciliation: reconciliation, existingUpdates: existingUpdates)
    }
}
