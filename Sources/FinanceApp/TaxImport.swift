import Foundation
import FinanceCore
import FinanceStore
import FinanceImport

/// E-Steuerauszug (eCH-0196) übernehmen: Depot per 31.12. abgleichen (oder Stand anlegen), Kontostände per 31.12.,
/// Dividenden und Zinsen als Buchungen ohne Doppelte, Steuerübersicht speichern.
extension AppModel {

    func importTaxStatement(_ analysis: DocumentAnalysis, identity: DocumentIdentity, into record: inout ImportRecord) async throws {
        guard let repo else { return }
        let doc = try storeDocument(analysis, kind: "E-Steuerauszug")
        try repo.registerDocument(doc, extractedText: analysis.extractedText)
        record.documentID = doc.id
        guard let result = analysis.taxStatement else {
            record.notices.append("E-Steuerauszug erkannt, aber die maschinenlesbaren Daten liessen sich nicht lesen"
                                  + (analysis.taxStatementError.map { ": \($0)" } ?? "") + ". Das Dokument ist abgelegt.")
            record.confidence = .low
            return
        }
        let t = result.statement
        record.institutionName = t.institution
        if !t.id.isEmpty, let old = taxStatements.first(where: { $0.statementID == t.id }),
           importRecords.contains(where: { $0.taxStatementRecordID == old.id && !$0.undone }) {
            record.notices.append("Dieser E-Steuerauszug \(t.taxPeriod) ist schon importiert – nichts doppelt übernommen.")
            return
        }
        func n(_ s: String) -> String { TextNormalizer.normalize(s) }
        let known = identity.institution
            ?? KnownInstitution.all.first { n(t.institution).contains(n($0.name)) }
            ?? KnownInstitution(t.institution, .broker, [t.institution], default: .depotStatement)
        let date = t.periodTo ?? LocalDate(year: t.taxPeriod, month: 12, day: 31) ?? today

        // Konten der Bank per IBAN zuordnen
        var matchedBank: [(TaxStatement.BankAccount, Account)] = []
        var unmatchedBank: [TaxStatement.BankAccount] = []
        for a in t.bankAccounts {
            if let iban = a.iban, let acc = accounts.first(where: { $0.normalizedIBAN == iban && !$0.isArchived }) { matchedBank.append((a, acc)) }
            else { unmatchedBank.append(a) }
        }

        // Depot
        var depot: Account?
        var comparison: [String] = []
        if !t.allSecurities.isEmpty || !unmatchedBank.isEmpty {
            var depotIdentity = identity
            depotIdentity.kind = .depotStatement
            depotIdentity.institution = known
            let resolved = try resolveAccount(for: depotIdentity, text: analysis.extractedText)
            depot = resolved.0
            record.accountID = resolved.0.id
            record.accountCreated = resolved.created
        }
        if let depot, !t.allSecurities.isEmpty {
            let near = positionSnapshots.filter { $0.accountID == depot.id && abs($0.date.days(until: date)) <= 10 }
                .min { abs($0.date.days(until: date)) < abs($1.date.days(until: date)) }
            if let near {
                let c = TaxStatementImport.compare(t, app: near.positions.filter { $0.isin != nil || $0.securityID != nil }
                    .map { ($0.name, $0.isin, $0.quantity) })
                if c.isConsistent {
                    comparison.append("Depot per \(date.swissFormatted) stimmt: alle \(c.matching.count) Positionen gleich wie in der App (Stand \(near.date.swissFormatted)).")
                } else {
                    comparison.append("Depot per \(date.swissFormatted) weicht ab – bitte prüfen:")
                    comparison += c.differences.map { "• \($0)" }
                    comparison += c.onlyInStatement.map { "• nur im Steuerauszug: \($0)" }
                    comparison += c.onlyInApp.map { "• nur in der App: \($0)" }
                    record.confidence = .low
                }
            } else {
                // Kein Stand zum Jahresende: Stand gemäss Steuerauszug anlegen (Steuerwerte in CHF)
                var cash: Decimal = 0
                var foreign: [String: Decimal] = [:]
                for a in unmatchedBank {
                    guard let tv = a.taxValue, let bal = tv.balance else { continue }
                    let cur = tv.balanceCurrency ?? a.currency
                    if cur == depot.currency { cash += bal } else { foreign[cur, default: 0] += bal }
                }
                let saved = try savePositions(TaxStatementImport.positions(t), accountID: depot.id, currency: depot.currency, date: date,
                                              documentID: doc.id, sourceName: analysis.fileName, cash: cash == 0 ? nil : cash, foreignCash: foreign)
                record.positionSnapshotID = saved.snapshotID
                record.snapshotIDs.append(saved.balanceID)
                record.createdSecurityIDs = saved.newSecurities
                comparison.append("Kein Depotstand per \(date.swissFormatted) in der App – Stand gemäss Steuerauszug angelegt (\(t.allSecurities.count) Positionen, Steuerwerte).")
            }
        }
        // Kontostände per Stichtag
        for (a, acc) in matchedBank {
            guard let tv = a.taxValue, let bal = tv.balance, (tv.balanceCurrency ?? a.currency) == acc.currency else { continue }
            let day = tv.referenceDate ?? date
            if snapshots.contains(where: { $0.accountID == acc.id && $0.date == day }) { continue }
            let snap = BalanceSnapshot(accountID: acc.id, date: day, balance: Money(bal, currency: acc.currency), source: .statement,
                                       documentID: doc.id, note: "Stand per \(day.swissFormatted) gemäss E-Steuerauszug \(t.taxPeriod)")
            try repo.save(snap, reason: "Stand aus E-Steuerauszug", actor: "Import")
            record.snapshotIDs.append(snap.id)
            comparison.append("Kontostand \(acc.name) per \(day.swissFormatted): \(snap.balance.formatted()).")
        }

        // Dividenden und Zinsen
        let institutionAccounts = Set(accounts.filter { a in
            institutions.first { $0.id == a.institutionID }.map { n($0.name).hasPrefix(n(known.name)) } ?? false
        }.map(\.id)).union(matchedBank.map(\.1.id)).union(depot.map { [$0.id] } ?? [])
        let incomes = TaxStatementImport.incomes(t, existing: allTransactions, accountIDs: institutionAccounts)
        var imported = 0
        if let target = depot ?? matchedBank.first?.1, !incomes.incomes.isEmpty {
            let batch = UUID()
            var plan = ImportPlanner.plan(records: incomes.incomes.map(\.record), account: target, existing: allTransactions,
                                          context: classifierContext(), documentID: doc.id, batchID: batch,
                                          dateToleranceDays: settings.duplicateDateToleranceDays)
            for i in plan.candidates.indices {
                let isDividend = incomes.incomes.first { $0.record.reference == plan.candidates[i].record.reference }?.isDividend ?? true
                plan.candidates[i].transaction.kind = isDividend ? .dividendReceived : .income
                plan.candidates[i].transaction.categoryID = "zinsertrag"
                plan.candidates[i].transaction.reviewStatus = .autoMedium
                plan.candidates[i].transaction.confidence = .medium
                plan.candidates[i].transaction.openQuestions = []
                plan.candidates[i].transaction.reasons = ["Aus dem E-Steuerauszug \(t.taxPeriod): Nettobetrag = brutto − Verrechnungs-/Quellensteuer, umgerechnet mit dem Kurs der ESTV-Kursliste."]
            }
            let chosen = plan.candidates.filter(\.include).map { ($0.transaction, $0.record.raw) }
            if !chosen.isEmpty {
                try repo.commitImport(.init(document: nil, accountID: target.id, batchID: batch, transactions: chosen, snapshot: nil,
                                            existingUpdates: [], extractedText: nil, summary: "E-Steuerauszug: \(chosen.count) Erträge"))
                record.batchID = batch
                imported = chosen.count
            }
        }
        // Steuerauszug speichern
        let stored = TaxStatementRecord(statementID: t.id, taxYear: t.taxPeriod, institution: t.institution, canton: t.canton,
                                        documentID: doc.id, accountID: depot?.id, xml: String(decoding: result.xml, as: UTF8.self),
                                        source: result.source, comparison: comparison)
        try repo.save(stored, reason: "E-Steuerauszug \(t.taxPeriod) gespeichert", actor: "Import")
        record.taxStatementRecordID = stored.id
        record.imported = imported + t.allSecurities.count
        record.skippedDuplicates = incomes.duplicates
        record.notices.append(contentsOf: TaxStatementImport.summary(t))
        record.notices.append("Gelesen über \(result.source): \(t.allSecurities.count) Wertschriften, \(t.bankAccounts.count) Konten, \(t.securityPayments.count + t.bankPayments.count) Erträge.")
        if imported > 0 || incomes.duplicates > 0 {
            record.notices.append("Erträge: \(imported) als Buchung übernommen" + (incomes.duplicates > 0 ? ", \(incomes.duplicates) waren schon da (aus einem Kontoauszug)" : "") + ".")
        }
        record.notices.append(contentsOf: comparison)
        let warnings = result.findings.filter { $0.level == .warning }
        if !warnings.isEmpty {
            record.notices.append(contentsOf: warnings.map { "Prüfung: \($0.text)" })
            record.confidence = .low
        } else {
            record.notices.append("Prüfung bestanden: Summen, Bestände und Verrechnungssteuer stimmen in sich.")
            if record.confidence != .low { record.confidence = .high }
        }
        if let canton = t.canton, canton != settings.taxProfile.canton {
            record.notices.append("Hinweis: Der Steuerauszug nennt Kanton \(canton), dein Wohnort in den Einstellungen ist \(settings.taxProfile.municipality) (\(settings.taxProfile.canton)).")
        }
        reload()
    }

    /// Steuerauszug eines Imports entfernen (für „Import rückgängig“).
    func removeTaxStatement(of record: ImportRecord) {
        guard let repo, let id = record.taxStatementRecordID, let stored = taxStatements.first(where: { $0.id == id }) else { return }
        try? repo.delete(stored, reason: "Import rückgängig")
    }
}
