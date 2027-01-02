import Foundation
import FinanceCore
import FinanceStore
import FinanceImport
import FinanceMarket

/// Vollautomatischer Dokumentimport: Dokument erkennen, passendes Konto finden oder anlegen,
/// Buchungen/Positionen/Stände übernehmen. Unklare Buchungen gehen in die Durchsicht (zählen erst nach Bestätigung).
/// Jeder Import wird als `ImportRecord` protokolliert und kann rückgängig gemacht oder umgehängt werden.
extension AppModel {

    // MARK: Einstieg

    /// Dateien zur automatischen Verarbeitung einreihen. Sie werden strikt nacheinander verarbeitet,
    /// damit z. B. zwei Rechnungen derselben Karte nicht zwei Konten anlegen.
    func enqueueImport(_ urls: [URL]) {
        let fresh = urls.filter { u in !importQueue.contains(u) }
        importQueue.append(contentsOf: fresh)
        importInProgress.append(contentsOf: fresh.map(\.lastPathComponent))
        guard !isImporting else { return }
        isImporting = true
        Task { @MainActor in
            let started = Date()
            while !importQueue.isEmpty {
                let url = importQueue.removeFirst()
                let force = forceAIURLs.remove(url) != nil
                await autoImport([url], refreshMarket: false, forceAI: force)
                importInProgress.removeAll { $0 == url.lastPathComponent }
                importStage = nil
            }
            isImporting = false
            // Nach jedem Import: alle neuen Buchungen kurz durchgehen und bestätigen
            let fresh = importRecords.filter { $0.date >= started && !$0.undone && $0.batchID != nil && $0.imported > 0 }
            // Lokale KI ordnet unsichere Buchungen im Hintergrund vor und klärt unklare Wertschriften
            precomputeAISuggestions()
            classifyUnknownSecuritiesWithAI()
            if !fresh.isEmpty {
                openWalkthrough(batches: fresh.compactMap(\.batchID),
                                title: fresh.count == 1 ? fresh[0].fileName : "\(fresh.count) Dokumente")
            }
            if settings.marketDataEnabled { await autoAssignTickers() }
        }
    }

    func autoImport(_ urls: [URL], refreshMarket: Bool = true, forceAI: Bool = false) async {
        for url in urls {
            let record = await autoImportOne(url, forceAI: forceAI)
            if let record, let repo {
                try? repo.save(record, reason: "Automatischer Import", actor: "Import")
            }
            reload()
            if record?.accountCreated == true { reclassifyOpenAfterNewAccount() }
        }
        // Neue Wertschriften: Ticker suchen und Kurse laden
        if refreshMarket && settings.marketDataEnabled { await autoAssignTickers() }
    }

    /// Lokale KI zum Einlesen verfügbar: Qwen3-8B (aus der Mitschrift-App) zuerst, sonst Apple Intelligence.
    var aiImportActive: Bool { settings.aiImportEnabled && LocalAI.shared.availability.isAvailable }
    /// Jede Buchung und Position zusätzlich von der lokalen KI gegenlesen lassen (dauert länger, findet mehr).
    var thoroughCheckActive: Bool { aiImportActive && settings.thoroughImportCheck }

    /// Import rückgängig machen und das Dokument mit Hilfe der lokalen KI erneut einlesen.
    func reimportWithAI(_ record: ImportRecord) {
        guard let doc = document(record.documentID), let url = documentURL(doc) else {
            errorMessage = "Das Originaldokument ist nicht mehr vorhanden."
            return
        }
        undoImport(record)
        // Kopie mit dem ursprünglichen Dateinamen, damit Verlauf und Erkennung den Namen behalten
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent(record.fileName)
        try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: url, to: copy)
        forceAIURLs.insert(copy)
        enqueueImport([copy])
    }

    private func autoImportOne(_ url: URL, forceAI: Bool = false) async -> ImportRecord? {
        guard let repo else { return nil }
        let analysis: DocumentAnalysis
        do {
            analysis = try await analyze(url)
        } catch {
            return ImportRecord(fileName: url.lastPathComponent, kind: .unknown,
                                notices: ["Datei konnte nicht gelesen werden: \(error.localizedDescription)"], confidence: .low)
        }
        // Positionen zählen nur als Depot-Hinweis, wenn sie aus einer Positionstabelle stammen oder mehrere sind
        // (ein einzelner Wertschriftenkauf im Bankauszug macht diesen nicht zum Depotauszug).
        let positionsSignal = analysis.table != nil ? !analysis.positions.isEmpty : analysis.positions.count >= 2
        var identity = DocumentIdentifier.identify(text: analysis.extractedText, fileName: analysis.fileName,
                                                   hasTransactions: !analysis.records.isEmpty, hasPositions: positionsSignal,
                                                   companyNames: companies.flatMap { [$0.name] + $0.matchKeywords })
        // Bildschirmfoto einer Banking-App: Buchungsliste mit Datumsüberschriften → Kontobewegungen
        let isImageFile = ["png", "jpg", "jpeg", "heic", "tiff"].contains(analysis.kind.lowercased())
        if isImageFile && identity.kind == .unknown {
            let shot = ScreenshotStatementParser.parse(lines: analysis.lines, reference: today)
            if shot.contains(where: { !BalanceLineDetector.isBalanceLine($0.counterparty) }) {
                let n = TextNormalizer.normalize(analysis.extractedText)
                identity.kind = ["KARTE", "KREDITKARTE", "CARD", "VISA", "MASTERCARD"].contains { n.contains($0) } ? .creditCardStatement : .bankStatement
                identity.confidence = .medium
                identity.reasons.append("Bildschirmfoto einer Buchungsliste erkannt (\(shot.count) Zeilen mit Betrag).")
            }
        }
        // E-Steuerauszug: maschinenlesbare Daten gefunden → eigener Importweg
        if analysis.taxStatement != nil || (analysis.taxStatementError != nil && identity.kind == .unknown) {
            identity.kind = .taxStatement
            identity.reasons.append(analysis.taxStatement != nil ? "E-Steuerauszug (eCH-0196) mit maschinenlesbaren Daten erkannt." : "Sieht aus wie ein E-Steuerauszug.")
            identity.confidence = analysis.taxStatement != nil ? .high : .low
        }
        // Unklares Dokument: lokale KI nach Institut und Art fragen (Institut muss im Text vorkommen)
        var aiIdentified = false
        if aiImportActive && identity.kind != .taxStatement && (identity.kind == .unknown || identity.confidence == .low || (identity.institution == nil && identity.kind != .companyStatement && identity.kind != .loanAgreement)),
           let ai = await LocalAI.shared.identify(text: analysis.extractedText), ai.kind != .unknown || identity.kind == .unknown {
            if identity.kind == .unknown || identity.confidence == .low { identity.kind = ai.kind }
            if identity.institution == nil {
                identity.institution = KnownInstitution.all.first { TextNormalizer.normalize($0.name) == TextNormalizer.normalize(ai.institution) }
                    ?? KnownInstitution(ai.institution, ai.kind == .creditCardStatement ? .creditCardIssuer : (ai.kind == .depotStatement ? .broker : (ai.kind == .pillar3aStatement ? .pension : .bank)),
                                        [ai.institution], default: ai.kind)
            }
            identity.reasons.append("Lokale KI: \(ai.institution), \(ai.kind.label).")
            if identity.confidence == .low { identity.confidence = .medium }
            aiIdentified = true
        }
        var record = ImportRecord(fileName: analysis.fileName, kind: identity.kind, institutionName: identity.institution?.name,
                                  reasons: identity.reasons, confidence: identity.confidence)
        if aiIdentified { record.aiAssisted = true }
        if analysis.usedOCR { record.notices.append("Per Texterkennung gelesen – Beträge stichprobenartig prüfen.") }

        do {
            if !forceAI && isAlreadyImported(analysis) {
                record.notices.append("Diese Datei wurde bereits importiert – nichts doppelt übernommen.")
                return record
            }
            switch identity.kind {
            case .bankStatement, .creditCardStatement:
                try await importStatement(analysis, identity: identity, into: &record, forceAI: forceAI)
            case .depotStatement, .pillar3aStatement, .vestedBenefitsStatement:
                try await importWealthStatement(analysis, identity: identity, into: &record, forceAI: forceAI)
            case .companyStatement:
                try importCompanyStatement(analysis, identity: identity, into: &record)
            case .loanAgreement:
                try importLoan(analysis, identity: identity, into: &record)
            case .taxStatement:
                try await importTaxStatement(analysis, identity: identity, into: &record)
            case .unknown:
                let doc = try storeDocument(analysis, kind: "Archiv")
                try repo.registerDocument(doc, extractedText: analysis.extractedText)
                record.documentID = doc.id
                record.notices.append("Dokumentart nicht erkannt – im Archiv abgelegt. Bei Bedarf über „Manuell zuordnen“ importieren.")
            }
            if let year = identity.yearEndYear, identity.kind.accountType != nil { closeYear(year, record: &record) }
        } catch {
            record.notices.append("Import abgebrochen, es wurde nichts übernommen: \(error.localizedDescription)")
        }
        return record
    }

    /// Rechnungsdatum einer Kreditkartenabrechnung („Monatsrechnung vom 20.11.2026“).
    static func invoiceDate(in text: String) -> LocalDate? {
        let pattern = #"(?:RECHNUNG|ABRECHNUNG|RECHNUNGSDATUM|STATEMENT DATE)[^0-9]{0,24}(\d{1,2}\.\d{1,2}\.\d{4})"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return DateParser.parse(String(text[r]), format: .dmyDot)
    }

    /// Jahresbescheinigung: Konto für das Jahr abschliessen (Stand per 31.12. festhalten und mit der Berechnung abgleichen).
    private func closeYear(_ year: Int, record: inout ImportRecord) {
        guard let repo, let id = record.accountID, let account = account(id), let end = LocalDate(year: year, month: 12, day: 31) else { return }
        reload()
        let fromDoc = snapshots.filter { record.snapshotIDs.contains($0.id) }.min { abs($0.date.days(until: end)) < abs($1.date.days(until: end)) }
        guard let snap = fromDoc else {
            record.notices.append("Jahresbescheinigung \(year) erkannt, aber kein Stand per 31.12. gefunden – bitte Stand unter Konten erfassen.")
            record.confidence = .low
            return
        }
        // Berechneter Stand ohne die Werte dieser Bescheinigung
        let others = snapshots.filter { !record.snapshotIDs.contains($0.id) }
        // Vergleich nur, wenn die App für dieses Konto Daten bis zum Jahresende hat (sonst ist es der Startwert)
        let hasHistory = others.contains { $0.accountID == id && $0.date <= end } || allTransactions.contains { $0.accountID == id && $0.bookingDate <= end }
        let computed = hasHistory ? BalanceEngine.balance(of: account, at: end, snapshots: others, transactions: transactions).balance : nil
        var dated = snap
        if dated.date != end {
            dated.date = end
            try? repo.save(dated, reason: "Stand per 31.12. gemäss Jahresbescheinigung", actor: "Import")
        }
        let existing = yearClosings.first { $0.accountID == id && $0.year == year }
        let closing = YearClosing(id: existing?.id ?? UUID(), accountID: id, year: year, statementBalance: dated.balance,
                                  computedBalance: computed, documentID: record.documentID)
        try? repo.save(closing, reason: "Jahresabschluss \(year)", actor: "Import")
        reload()
        if closing.isReconciled {
            record.notices.insert("Jahr \(year) abgeschlossen: Stand per 31.12. \(dated.balance.formatted()) – stimmt mit der Berechnung überein.", at: 0)
        } else if let diff = closing.difference {
            record.notices.insert("Jahr \(year) abgeschlossen: Stand gemäss Bescheinigung \(dated.balance.formatted()), berechnet \(computed!.formatted()) – Differenz \(diff.formatted(signed: true)). Fehlende Auszüge oder Buchungen prüfen.", at: 0)
            record.confidence = .low
        } else {
            record.notices.insert("Jahr \(year) abgeschlossen: Stand per 31.12. \(dated.balance.formatted()) als Startwert gespeichert.", at: 0)
        }
    }

    // MARK: Konto finden oder anlegen

    private func owner(for identity: DocumentIdentity) -> EntityRef {
        guard let holder = identity.companyHolder else { return .person }
        let n = TextNormalizer.normalize(holder)
        if let company = companies.first(where: { c in
            ([c.name] + c.matchKeywords).contains { TextNormalizer.normalize($0) == n || n.contains(TextNormalizer.normalize($0)) }
        }) { return .company(company.id) }
        return .person
    }

    /// Sucht das Konto zu den Kennungen des Dokuments; legt es bei Bedarf an und merkt sich die Kennungen.
    func resolveAccount(for identity: DocumentIdentity, text: String = "") throws -> (Account, created: Bool) {
        guard let repo, let type = identity.kind.accountType else { throw DatabaseError.notFound }
        let links = try repo.all(AccountLink.self)
        let keys = identity.identifiers
        let owner = owner(for: identity)

        // 1. Eindeutige Kennung bereits bekannt (stärkste zuerst)
        let strongMatch = links.filter { keys.contains($0.key) && $0.strength >= 2 }.max { $0.strength < $1.strength }
        var account = strongMatch.flatMap { link in accounts.first { $0.id == link.accountID && !$0.isArchived } }
        // 2. Manuell angelegtes Konto mit gleicher IBAN
        if account == nil, let iban = identity.iban {
            account = accounts.first { $0.normalizedIBAN == iban && !$0.isArchived }
        }
        // 2b. Konten aus der Einrichtung: Kartenziffern, eigene Stichwörter, Kontoname, Bank + Kontoart
        if account == nil, let match = OwnAccountRecognizer.matchDocument(identity, text: text, accounts: accounts.filter { $0.owner == owner || identity.companyHolder == nil },
                                                                           institutions: institutions) {
            account = match.account
        }
        // 3. Gleiches Institut + Kontotyp, und das Dokument hat keine abweichende eindeutige Kennung
        if account == nil, let inst = identity.institution {
            let candidates = accounts.filter { a in
                !a.isArchived && a.type == type && a.owner == owner
                    && institutions.first(where: { $0.id == a.institutionID }).map { TextNormalizer.normalize($0.name).hasPrefix(TextNormalizer.normalize(inst.name)) } == true
            }
            // Nur übernehmen, wenn dieses Konto noch keine andere eindeutige Kennung derselben Art hat
            let usable = candidates.filter { a in
                let own = links.filter { $0.accountID == a.id && $0.strength >= 2 }.map(\.key)
                return own.isEmpty || !keys.contains(where: { k in own.contains { $0.split(separator: ":").first == k.split(separator: ":").first } })
            }
            if usable.count == 1 { account = usable[0] }
        }
        var created = false
        if account == nil {
            let institution = try findOrCreateInstitution(identity.institution)
            var newAccount = Account(name: identity.suggestedAccountName, institutionID: institution?.id, owner: owner, type: type,
                                     currency: identity.currency ?? base, iban: identity.iban)
            if case .company = owner, !newAccount.name.contains("GmbH") { newAccount.name += " (GmbH)" }
            try repo.save(newAccount, reason: "Automatisch angelegt aus Dokument", actor: "Import")
            account = newAccount
            created = true
        }
        guard let resolved = account else { throw DatabaseError.notFound }
        // Kennungen merken (nur neue)
        let known = Set(links.filter { $0.accountID == resolved.id }.map(\.key))
        let takenStrongKeys = Set(links.filter { $0.strength >= 2 }.map(\.key))
        let newLinks = keys.filter { key in !known.contains(key) && !takenStrongKeys.contains(key) }
            .map { key in AccountLink(accountID: resolved.id, key: key) }
        if !newLinks.isEmpty { try repo.saveAll(newLinks, reason: "Kennung gelernt", actor: "Import") }
        reload()
        return (accounts.first { $0.id == resolved.id } ?? resolved, created)
    }

    private func findOrCreateInstitution(_ known: KnownInstitution?) throws -> Institution? {
        guard let known, let repo else { return nil }
        let n = TextNormalizer.normalize(known.name)
        if let existing = institutions.first(where: { TextNormalizer.normalize($0.name).hasPrefix(n) }) { return existing }
        let inst = Institution(name: known.name, kind: known.kind, integrationNote: "Automatisch erkannt aus importierten Dokumenten.")
        try repo.save(inst, reason: "Institut automatisch angelegt", actor: "Import")
        reload()
        return inst
    }

    // MARK: Je Dokumentart

    private func importStatement(_ analysis: DocumentAnalysis, identity: DocumentIdentity, into record: inout ImportRecord, forceAI: Bool) async throws {
        guard let repo else { return }
        let isImage = ["png", "jpg", "jpeg", "heic", "tiff"].contains(analysis.kind.lowercased())
        let account: Account
        let created: Bool
        // Bildschirmfoto ohne Bank/IBAN: zuletzt verwendetes Konto dieser Art annehmen (Korrektur über „Anderem Konto zuordnen“)
        if isImage && identity.institution == nil && identity.identifiers.isEmpty,
           let type = identity.kind.accountType,
           let guess = importRecords.first(where: { r in !r.undone && r.accountID.flatMap { id in self.account(id) }?.type == type }).flatMap({ $0.accountID.flatMap { self.account($0) } })
                ?? accounts.first(where: { $0.type == type && $0.owner.isPerson && !$0.isArchived }) {
            account = guess
            created = false
            record.notices.append("Auf dem Bildschirmfoto ist keine Bank/IBAN zu sehen – dem Konto „\(guess.name)“ zugeordnet. Falls falsch: Menü › Anderem Konto zuordnen.")
            record.confidence = .medium
        } else {
            let resolved = try resolveAccount(for: identity, text: analysis.extractedText)
            account = resolved.0
            created = resolved.created
        }
        record.accountID = account.id
        record.accountCreated = created
        let isCard = identity.kind == .creditCardStatement
        let read = DocumentAnalyzer.records(of: analysis, creditCard: isCard, currency: account.currency)
        var records = read.records
        // Bildschirmfoto aus Banking-App: eigener Leser (Datumsüberschriften, Vorzeichen, fehlendes Jahr)
        let isScreenshot = ["png", "jpg", "jpeg", "heic", "tiff"].contains(analysis.kind.lowercased())
        if isScreenshot {
            let reference = (try? analysis.url.resourceValues(forKeys: [.creationDateKey]).creationDate).map { LocalDate(date: $0) } ?? today
            let shot = ScreenshotStatementParser.parse(lines: analysis.lines, reference: min(reference, today), currency: account.currency)
            if shot.count > records.count {
                records = shot
                record.notices.append("Bildschirmfoto gelesen: \(shot.count) Buchungen" + (shot.contains { !$0.issues.isEmpty } ? " (bei fehlendem Vorzeichen bitte in der Durchsicht prüfen)" : "") + ".")
            }
        }
        var reconciliation = read.statement?.reconciliation
        var warnings = read.statement?.warnings ?? []
        // Lokale KI lesen lassen, wenn die Regeln nicht aufgehen (oder auf Wunsch)
        let signDoubts = records.filter { r in r.issues.contains { $0.contains("Vorzeichen") } }.count
        let rulesFailed = records.isEmpty || reconciliation.map { !$0.isBalanced } ?? false || signDoubts > max(records.count / 3, 1)
        // Gründlich (Einstellung): jede Buchung von der lokalen KI gegenlesen lassen, auch wenn die Regeln aufgehen
        let thorough = thoroughCheckActive && analysis.table == nil && !records.isEmpty
        if aiImportActive && analysis.table == nil && (rulesFailed || forceAI || thorough) {
            let stage: (Int, Int) -> Void = { done, total in
                self.importStage = done >= total ? "Lokale KI vergleicht die Buchungen …" : "Lokale KI liest gegen: Abschnitt \(done + 1) von \(total)"
            }
            if let ai = await LocalAI.shared.extractStatement(lines: analysis.lines, creditCard: isCard, currency: account.currency,
                                                              screenshot: isScreenshot, referenceYear: today.year, progress: stage), !ai.records.isEmpty {
                let aiRecon = AIExtractionValidator.reconciliation(records: ai.records, meta: read.statement?.meta, creditCard: isCard)
                let better: Bool
                if !(rulesFailed || forceAI) { better = false }   // Regeln gehen auf: die KI liest nur gegen
                else if let a = aiRecon, a.isBalanced { better = true }
                else if let a = aiRecon, let r = reconciliation { better = abs(a.difference.doubleValue) < abs(r.difference.doubleValue) }
                else { better = records.isEmpty || forceAI }
                if better {
                    records = ai.records
                    reconciliation = aiRecon
                    warnings.removeAll { $0.hasPrefix("Abstimmung fehlgeschlagen") }
                    record.aiAssisted = true
                    record.notices.append("Mit lokaler KI gelesen: \(ai.records.count) Buchungen" + (aiRecon?.isBalanced == true ? ", Saldo-Abstimmung bestanden" : "")
                                          + (ai.rejected > 0 ? " (\(ai.rejected) unbelegte Angaben verworfen)" : "") + ".")
                } else {
                    // Buchung für Buchung vergleichen; Abweichungen kommen mit Begründung in die Durchsicht
                    let result = ImportCrossCheck.compare(rules: records, ai: ai.records, dateToleranceDays: isCard ? 5 : 3)
                    let outcome = ImportCrossCheck.apply(result, to: records, reconciled: reconciliation.map(\.isBalanced))
                    records = outcome.records
                    record.crossCheck = outcome.summary
                    record.aiAssisted = true
                    record.notices.append(outcome.summary + (ai.rejected > 0 ? " \(ai.rejected) nicht belegbare KI-Angaben verworfen." : ""))
                    if outcome.flagged + outcome.added > 0 && record.confidence == .high { record.confidence = .medium }
                }
            } else if thorough {
                record.notices.append("Gegenlesen mit lokaler KI war nicht möglich – nach den Regeln übernommen.")
            }
            importStage = nil
        }
        let doc = try storeDocument(analysis, kind: identity.kind.label)
        record.documentID = doc.id
        let batch = UUID()
        record.batchID = batch
        var plan = ImportPlanner.plan(records: records, account: account, existing: allTransactions, context: classifierContext(),
                                      documentID: doc.id, batchID: batch, meta: read.statement?.meta,
                                      reconciliation: reconciliation, warnings: warnings,
                                      dateToleranceDays: settings.duplicateDateToleranceDays)
        // Mögliche Duplikate nie stillschweigend zählen: übernehmen, aber zur Prüfung vorlegen
        for i in plan.candidates.indices where plan.candidates[i].duplicate?.level == .probable {
            plan.candidates[i].transaction.reviewStatus = .needsReview
            plan.candidates[i].transaction.kind = .unclassified
        }
        let chosen = plan.candidates.filter(\.include).map { ($0.transaction, $0.record.raw) }
        var snapshot = plan.balanceSnapshot
        // Kreditkarte: Saldo gilt per Rechnungsdatum („Monatsrechnung vom 20.11.2026“), nicht per letztem Einkauf
        if isCard, var snap = snapshot, let issued = Self.invoiceDate(in: analysis.extractedText),
           issued > snap.date, issued <= snap.date.adding(days: 45) {
            snap.date = issued
            snapshot = snap
        }
        // Jahresbescheinigung ohne Buchungen: Stand per 31.12. aus dem Dokument
        if snapshot == nil, let y = identity.yearEndYear, let end = LocalDate(year: y, month: 12, day: 31),
           let value = read.statement?.meta.closingBalance ?? DocumentIdentifier.totalValue(lines: analysis.lines)?.value {
            let magnitude = value < 0 ? -value : value
            snapshot = BalanceSnapshot(accountID: account.id, date: end, balance: Money(isCard ? -magnitude : magnitude, currency: account.currency),
                                       source: .statement, note: "Stand per 31.12.\(y) gemäss Jahresbescheinigung")
        }
        snapshot?.documentID = doc.id
        try repo.commitImport(.init(document: doc, accountID: account.id, batchID: batch, transactions: chosen, snapshot: snapshot,
                                    existingUpdates: plan.existingUpdates, extractedText: analysis.extractedText,
                                    summary: "Automatisch: \(chosen.count) übernommen"))
        if let snapshot { record.snapshotIDs.append(snapshot.id) }
        // Anfangswert und Fortsetzung: Wie schliesst dieser Auszug an die bisherigen an?
        if var period = StatementPeriod.derive(meta: read.statement?.meta, records: records, currency: account.currency) {
            if isCard {   // Kartensaldi sind Schulden
                period.opening = period.opening.map { -$0.magnitude }
                period.closing = period.closing.map { -$0.magnitude }
            }
            let previous = importRecords.filter { $0.accountID == account.id && !$0.undone && $0.period != nil && $0.id != record.id }
                .compactMap(\.period)
            let explicitPeriod = read.statement?.meta.periodStart != nil && read.statement?.meta.periodEnd != nil
            let tolerance = isCard ? 35 : (explicitPeriod ? 4 : 20)
            let result = StatementContinuity.evaluate(period, previous: previous, toleranceDays: tolerance)
            record.period = period
            record.continuity = result.status
            record.notices.insert(result.message, at: 0)
            if result.status.isProblem { record.confidence = .low }
            if result.setsStartingValue, let opening = period.opening {
                let start = BalanceSnapshot(accountID: account.id, date: period.start.adding(days: -1), balance: opening,
                                            source: .statement, documentID: doc.id, note: "Anfangswert gemäss Auszug \(analysis.fileName)")
                try repo.save(start, reason: "Anfangswert aus erstem Auszug", actor: "Import")
                record.snapshotIDs.append(start.id)
            }
        }
        record.imported = chosen.count
        record.skippedDuplicates = plan.candidates.count - chosen.count
        record.toReview = chosen.filter { $0.0.reviewStatus == .needsReview }.count
        record.notices.append(contentsOf: taxNotices(for: chosen.map(\.0)))
        if records.isEmpty && identity.yearEndYear == nil {
            record.notices.append(aiImportActive ? "Keine Buchungszeilen erkannt – auch die lokale KI fand keine belegbaren Buchungen."
                                                 : "Keine Buchungszeilen erkannt. Tipp: Apple Intelligence einschalten, dann liest die lokale KI mit.")
        }
        if let rec = reconciliation, !rec.isBalanced {
            record.notices.append("Abstimmung mit dem Saldo des Auszugs fehlgeschlagen (Differenz \(rec.difference)). Bitte Buchungen dieses Imports prüfen.")
            record.confidence = .low
        }
    }

    private func importWealthStatement(_ analysis: DocumentAnalysis, identity: DocumentIdentity, into record: inout ImportRecord, forceAI: Bool) async throws {
        guard let repo else { return }
        let (account, created) = try resolveAccount(for: identity, text: analysis.extractedText)
        record.accountID = account.id
        record.accountCreated = created
        let doc = try storeDocument(analysis, kind: identity.kind.label)
        try repo.registerDocument(doc, extractedText: analysis.extractedText)
        record.documentID = doc.id
        // Stichtag: aus dem Dokument, sonst aus dem Dateinamen (Positionsexporte), sonst heute
        let date = identity.statementDate ?? DocumentIdentifier.date(inFileName: analysis.fileName).flatMap { $0 <= today ? $0 : nil } ?? today

        let previousValue: BalanceSnapshot? = snapshots.filter { $0.accountID == account.id && $0.date <= date }.max { $0.date < $1.date }
        var positions = analysis.positions
        var cash = analysis.portfolio?.cash
        var portfolioNotes = analysis.portfolio?.notes ?? []
        var portfolioConfidence = analysis.portfolio?.confidence ?? .medium
        let rulesFailed = positions.isEmpty || analysis.portfolio.map { !$0.isConsistent } ?? false
        if aiImportActive && analysis.table == nil && (rulesFailed || forceAI),
           let ai = await LocalAI.shared.extractPositions(lines: analysis.lines, currency: account.currency), !ai.positions.isEmpty {
            let total = DocumentIdentifier.totalValue(lines: analysis.lines)?.value
            let sum = ai.positions.compactMap(\.marketValue).reduce(Decimal(0), +)
            let aiCash: Decimal? = cash ?? total.flatMap { $0 > sum && sum > 0 ? $0 - sum : nil }
            let diff = total.map { sum + (aiCash ?? 0) - $0 }
            let aiConsistent = diff.map { abs($0.doubleValue) <= max((total?.doubleValue ?? 0) * 0.01, 1) } ?? false
            if positions.isEmpty || aiConsistent || forceAI {
                positions = ai.positions
                cash = aiCash
                record.aiAssisted = true
                portfolioNotes = ["Mit lokaler KI gelesen: \(ai.positions.count) Positionen" + (aiConsistent ? ", Summe stimmt mit dem Gesamtwert überein" : "")
                                  + (ai.rejected > 0 ? " (\(ai.rejected) unbelegte Angaben verworfen)" : "") + "."]
                portfolioConfidence = aiConsistent ? .high : .medium
            }
        } else if thoroughCheckActive && analysis.table == nil && !positions.isEmpty && !rulesFailed && !forceAI,
                  let ai = await LocalAI.shared.extractPositions(lines: analysis.lines, currency: account.currency, progress: { done, total in
                      self.importStage = done >= total ? "Lokale KI vergleicht die Positionen …" : "Lokale KI liest gegen: Abschnitt \(done + 1) von \(total)"
                  }), !ai.positions.isEmpty {
            // Jede Position von der KI gegenlesen lassen (Stückzahl und Wert)
            let check = ImportCrossCheck.comparePositions(rules: positions, ai: ai.positions)
            let summary = check.findings.isEmpty ? "Gegengelesen mit lokaler KI: alle \(positions.count) Positionen bestätigt."
                : "Gegengelesen mit lokaler KI: \(check.confirmed) von \(positions.count) Positionen bestätigt."
            portfolioNotes.append(summary)
            portfolioNotes += check.findings.map { "• " + $0.text }
            record.crossCheck = ([summary] + check.findings.map(\.text)).joined(separator: "\n")
            record.aiAssisted = true
            if check.findings.contains(where: \.serious) {
                portfolioConfidence = .low
                portfolioNotes.append("Bitte die markierten Positionen mit dem Auszug vergleichen (Konten › Depot).")
            }
        }
        importStage = nil
        if !positions.isEmpty {
            let result = try savePositions(positions, accountID: account.id, currency: account.currency, date: date,
                                           documentID: doc.id, sourceName: analysis.fileName, cash: cash,
                                           foreignCash: analysis.portfolio?.foreignCash ?? [:])
            record.positionSnapshotID = result.snapshotID
            record.snapshotIDs.append(result.balanceID)
            record.createdSecurityIDs = result.newSecurities
            record.imported = positions.count
            let names = positions.prefix(6).map { "\($0.name) (\($0.quantity.quantityString) Stk.)" }
            record.notices.append("Positionen: " + names.joined(separator: ", ") + (positions.count > 6 ? " …" : ""))
            record.notices.append(contentsOf: portfolioNotes)
            if portfolioConfidence == .low { record.confidence = .low }
            if let newBalance = snapshots.first(where: { $0.id == result.balanceID })?.balance {
                if let prev = previousValue, prev.balance.currency == newBalance.currency {
                    record.notices.insert("Update: Stand per \(prev.date.swissFormatted) \(prev.balance.formatted()) → per \(date.swissFormatted) \(newBalance.formatted()) (\((newBalance - prev.balance).formatted(signed: true))).", at: 0)
                } else {
                    record.notices.insert("Erster Stand dieses Depots: \(newBalance.formatted()) per \(date.swissFormatted).", at: 0)
                }
            }
            return
        }
        // Buchungen in Depot/3a-Auszügen (z. B. Einzahlungen) zusätzlich übernehmen
        if !analysis.records.isEmpty {
            let batch = UUID()
            record.batchID = batch
            let plan = ImportPlanner.plan(records: analysis.records, account: account, existing: allTransactions, context: classifierContext(),
                                          documentID: doc.id, batchID: batch, dateToleranceDays: settings.duplicateDateToleranceDays)
            let chosen = plan.candidates.filter(\.include).map { ($0.transaction, $0.record.raw) }
            if !chosen.isEmpty {
                try repo.commitImport(.init(document: nil, accountID: account.id, batchID: batch, transactions: chosen, snapshot: nil,
                                            existingUpdates: plan.existingUpdates, extractedText: nil, summary: "Automatisch (Vermögensauszug)"))
                record.imported = chosen.count
                record.toReview = chosen.filter { $0.0.reviewStatus == .needsReview }.count
            }
        }
        if let total = DocumentIdentifier.totalValue(lines: analysis.lines.isEmpty ? analysis.extractedText.components(separatedBy: .newlines) : analysis.lines) {
            let snap = BalanceSnapshot(accountID: account.id, date: total.date ?? date, balance: Money(total.value, currency: account.currency),
                                       source: .valuation, documentID: doc.id, note: "Automatisch aus \(analysis.fileName): „\(total.sourceLine.prefix(60))“")
            try repo.save(snap, reason: "Stand aus Vermögensauszug", actor: "Import")
            record.snapshotIDs.append(snap.id)
            record.imported += 1
            record.notices.append("Stand \(snap.balance.formatted()) per \(snap.date.swissFormatted) übernommen.")
        } else {
            record.notices.append("Gesamtwert im Dokument nicht gefunden – Konto ist angelegt, den Stand bitte unter Konten erfassen.")
            record.confidence = .low
        }
    }

    private func importCompanyStatement(_ analysis: DocumentAnalysis, identity: DocumentIdentity, into record: inout ImportRecord) throws {
        guard let repo else { return }
        var company = primaryCompany
        if let holder = identity.companyHolder {
            let n = TextNormalizer.normalize(holder)
            company = companies.first { TextNormalizer.normalize($0.name) == n } ?? company
        }
        if company == nil {
            let new = CompanyProfile(name: identity.companyHolder ?? "Meine GmbH", matchKeywords: identity.companyHolder.map { [$0] } ?? [])
            try repo.save(new, reason: "GmbH automatisch aus Abschluss angelegt", actor: "Import")
            company = new
            record.notices.append("GmbH „\(new.name)“ automatisch angelegt.")
        }
        guard let company else { return }
        let doc = try storeDocument(analysis, kind: "GmbH-Abschluss")
        try repo.registerDocument(doc, extractedText: analysis.extractedText)
        record.documentID = doc.id
        let figures = Dictionary(uniqueKeysWithValues: analysis.companyFigures.map { ($0.figure, $0.value) })
        let before = personalNetWorth(at: today).participationValue
        var statement = Self.statement(from: figures, companyID: company.id, periodEnd: identity.statementDate)
        statement.documentID = doc.id
        try repo.save(statement, reason: "GmbH-Abschluss automatisch übernommen", actor: "Import")
        record.statementID = statement.id
        record.imported = figures.count
        reload()
        if let after = personalNetWorth(at: today).participationValue {
            let text = settings.includeCompanyInNetWorth ? "im Privatvermögen" : "(separat ausgewiesen)"
            record.notices.insert("Wert deiner Anteile an \(company.name) per \(statement.periodEnd.swissFormatted): \(after.formatted()) \(text)"
                                  + (before.map { " – vorher \($0.formatted()), Veränderung \((after - $0).formatted(signed: true))" } ?? "") + ".", at: 0)
        }
        record.notices.append("\(figures.count) Kennzahlen übernommen (Bilanz per \(statement.periodEnd.swissFormatted)). Im Bereich GmbH prüfen.")
        if figures.count < 4 { record.confidence = .low }
        if let diff = statement.equityDifference, !diff.isZero {
            record.notices.append("Eigenkapital gemäss Abschluss weicht um \(diff.formatted()) vom rechnerischen Wert ab.")
            record.confidence = .low
        }
    }

    static func statement(from figures: [CompanyFigure: Decimal], companyID: UUID, periodEnd: LocalDate?) -> CompanyStatement {
        func m(_ f: CompanyFigure) -> Money { .chf(figures[f] ?? 0) }
        let end = periodEnd ?? LocalDate(year: LocalDate.today().year - 1, month: 12, day: 31)!
        var st = CompanyStatement(companyID: companyID, periodStart: LocalDate(year: end.year, month: 1, day: 1)!, periodEnd: end,
                                  cash: m(.cash), receivables: m(.receivables), inventory: m(.inventory), fixedAssets: m(.fixedAssets),
                                  shareholderLoans: m(.shareholderLoans), reportedEquity: figures[.equity].map { .chf($0) },
                                  revenue: m(.revenue), operatingResult: m(.operatingResult), netIncome: m(.netIncome))
        if let total = figures[.liabilitiesThirdParty] {
            let third = total - (figures[.shareholderLoans] ?? 0)
            st.liabilitiesThirdParty = .chf(third > 0 ? third : total)
        }
        if let totalAssets = figures[.totalAssets] {
            let rest = Money.chf(totalAssets) - (st.cash + st.receivables + st.inventory + st.fixedAssets)
            if rest.isPositive { st.otherAssets = rest }
        }
        return st
    }

    private func importLoan(_ analysis: DocumentAnalysis, identity: DocumentIdentity, into record: inout ImportRecord) throws {
        guard let repo else { return }
        let doc = try storeDocument(analysis, kind: "Darlehen / Schuldschein")
        try repo.registerDocument(doc, extractedText: analysis.extractedText)
        record.documentID = doc.id
        let terms = DocumentIdentifier.loanTerms(text: analysis.extractedText)
        guard let principal = terms.principal, principal > 0 else {
            record.notices.append("Darlehensbetrag nicht erkannt – Dokument abgelegt. Darlehen bitte unter „Darlehen & Schuldscheine“ erfassen.")
            record.confidence = .low
            return
        }
        let debtor: EntityRef = owner(for: identity) == .person ? (primaryCompany.map { .company($0.id) } ?? .person) : owner(for: identity)
        let loan = Loan(name: "Schuldschein \(terms.date.map { String($0.year) } ?? "")".trimmingCharacters(in: .whitespaces),
                        creditor: .person, debtor: debtor, externalPartyName: debtor == .person ? (identity.companyHolder ?? "Gegenpartei") : "",
                        principal: .chf(principal), disbursementDate: terms.date ?? today, interestRatePercent: terms.ratePercent ?? 0,
                        documentID: doc.id, notes: "Automatisch aus \(analysis.fileName) erkannt – bitte prüfen.")
        try repo.save(loan, reason: "Darlehen automatisch aus Dokument", actor: "Import")
        record.loanID = loan.id
        record.imported = 1
        record.notices.append("Darlehen \(loan.principal.formatted()) zu \(MoneyFormat.string(loan.interestRatePercent)) % erfasst – Gläubiger: du, Schuldner: \(debtor == .person ? loan.externalPartyName : (primaryCompany?.name ?? "GmbH")).")
    }

    // MARK: Positionen

    struct PositionResult { let snapshotID: UUID; let balanceID: UUID; let newSecurities: [UUID] }

    func savePositions(_ positions: [PositionRecord], accountID: UUID, currency: String, date: LocalDate, documentID: UUID?,
                       sourceName: String, cash: Decimal? = nil, foreignCash: [String: Decimal] = [:]) throws -> PositionResult {
        guard let repo else { throw DatabaseError.notFound }
        var known = securities
        var created: [UUID] = []
        var items: [PositionSnapshot.Position] = []
        var newQuotes: [PriceQuote] = []
        for p in positions {
            var security = known.first { s in (p.isin != nil && s.isin == p.isin) || (p.symbol != nil && s.symbol == p.symbol) || s.name == p.name }
            if var existing = security {
                var changed = false
                if (existing.symbol ?? "").isEmpty, let sym = p.symbol { existing.symbol = sym; changed = true }
                if existing.isin == nil, let isin = p.isin { existing.isin = isin; changed = true }
                if changed {
                    try repo.save(existing, reason: "Ticker/ISIN aus Auszug ergänzt", actor: "Import")
                    if let idx = known.firstIndex(where: { $0.id == existing.id }) { known[idx] = existing }
                    security = existing
                }
            }
            if security == nil {
                let s = Security(name: p.name, isin: p.isin, symbol: p.symbol, currency: p.currency,
                                     assetClass: AssetClassifier.classify(name: p.name, isin: p.isin, symbol: p.symbol, section: p.assetClassHint))
                try repo.save(s, reason: "Aus Positionsauszug angelegt", actor: "Import")
                known.append(s)
                created.append(s.id)
                security = s
            }
            let value = p.marketValue ?? (p.price.map { $0 * p.quantity } ?? 0)
            items.append(.init(securityID: security?.id, name: p.name, isin: p.isin, quantity: p.quantity, price: p.price,
                               marketValue: Money(value, currency: p.marketValueCurrency), costBasis: p.costBasis.map { Money($0, currency: p.marketValueCurrency) }))
            if let price = p.price, let sid = security?.id {
                newQuotes.append(PriceQuote(securityID: sid, date: date, price: price, currency: p.currency, source: "Auszug \(sourceName)"))
            }
        }
        if let cash, cash != 0 {
            items.append(.init(securityID: nil, name: "Liquidität", isin: nil, quantity: 1, price: nil,
                               marketValue: Money(cash, currency: currency), costBasis: nil))
        }
        // Fremdwährungs-Liquidität als eigene Positionen in Originalwährung (Umrechnung über den CurrencyConverter)
        for (cur, amount) in foreignCash.sorted(by: { $0.key < $1.key }) where amount != 0 && cur != currency {
            items.append(.init(securityID: nil, name: "Liquidität \(cur)", isin: nil, quantity: 1, price: nil,
                               marketValue: Money(amount, currency: cur), costBasis: nil))
        }
        var snapshot = PositionSnapshot(accountID: accountID, date: date, positions: items, documentID: documentID)
        // Zweiter Auszug mit demselben Stichtag (z. B. CSV-Export und PDF per 31.10.): der neuere gilt, der ältere bleibt erhalten
        if positionSnapshots.contains(where: { $0.accountID == accountID && $0.date == date }) {
            snapshot.editSequence = PortfolioCalculator.nextSequence(for: accountID, in: positionSnapshots)
        }
        try repo.save(snapshot, reason: "Positionsimport", actor: "Import")
        try repo.saveAll(newQuotes, reason: "Kurse aus Auszug", actor: "Import")
        var acc = MoneyAccumulator(converter: converter)
        for i in items { acc.add(i.marketValue) }
        let total = currency == base ? acc.total : Money.sum(items.filter { $0.marketValue.currency == currency }.map(\.marketValue), currency: currency)
        var balance = BalanceSnapshot(accountID: accountID, date: date, balance: total, source: .positions, documentID: documentID,
                                      note: "Summe der Positionen")
        // Gleicher Stichtag: Stand ersetzen statt einen zweiten, widersprüchlichen Stand anzulegen
        if let same = snapshots.first(where: { $0.accountID == accountID && $0.date == date && $0.source == .positions }) { balance.id = same.id }
        try repo.save(balance, reason: "Positionsimport", actor: "Import")
        reload()
        return PositionResult(snapshotID: snapshot.id, balanceID: balance.id, newSecurities: created)
    }

    /// Sucht für Wertschriften ohne Ticker anhand der ISIN automatisch ein Symbol (bevorzugt Schweizer Börse bei CHF).
    /// Name wirkt wie ein Platzhalter (ISIN, Kürzel, sehr kurz) → aus der Wertschriftensuche ersetzen.
    static func nameNeedsFix(_ s: Security) -> Bool {
        let n = s.name.trimmingCharacters(in: .whitespaces)
        if n.count < 4 { return true }
        if let isin = s.isin, n.uppercased().contains(isin) { return true }
        if PortfolioTextParser.isValidISIN(n.uppercased()) { return true }
        if let sym = s.symbol, n.uppercased() == sym.uppercased() { return true }
        return n.filter(\.isLetter).count < n.count / 2
    }

    func autoAssignTickers() async {
        let missing = securities.filter { (($0.symbol ?? "").isEmpty && $0.isin != nil) || Self.nameNeedsFix($0) }
        guard !missing.isEmpty else { await refreshMarketData(); return }
        let repository = repo
        let client = MarketDataClient(log: { host, path, purpose, status in
            repository?.logExternalRequest(host: host, path: path, purpose: purpose, status: status)
        })
        var updated: [Security] = []
        for sec in missing {
            guard let term = sec.isin ?? sec.symbol, let matches = try? await client.searchSymbol(term), !matches.isEmpty else { continue }
            let preferred = matches.first { $0.symbol == sec.symbol }
                ?? matches.first { sec.currency == "CHF" && $0.symbol.hasSuffix(".SW") }
                ?? matches.first { ["ETF", "EQUITY", "MUTUALFUND"].contains($0.type.uppercased()) }
                ?? matches.first
            if let pick = preferred {
                var s = sec
                if (s.symbol ?? "").isEmpty { s.symbol = pick.symbol }
                if Self.nameNeedsFix(sec), pick.name.count >= 3 { s.name = pick.name }
                if s != sec { updated.append(s) }
            }
        }
        if let repo, !updated.isEmpty {
            try? repo.saveAll(updated, reason: "Ticker automatisch per ISIN zugeordnet", actor: "Kursaktualisierung")
            reload()
        }
        await refreshMarketData()
    }

    // MARK: Korrigieren

    /// Macht einen automatischen Import vollständig rückgängig.
    func undoImport(_ record: ImportRecord) {
        guard let repo else { return }
        do {
            if let batch = record.batchID { _ = try repo.deleteBatch(batch, reason: "Import „\(record.fileName)“ rückgängig") }
            for id in record.snapshotIDs { if let s = snapshots.first(where: { $0.id == id }) { try repo.delete(s, reason: "Import rückgängig") } }
            if let id = record.positionSnapshotID, let p = positionSnapshots.first(where: { $0.id == id }) { try repo.delete(p, reason: "Import rückgängig") }
            if let id = record.statementID, let st = statements.first(where: { $0.id == id }) { try repo.delete(st, reason: "Import rückgängig") }
            if let id = record.loanID, let loan = loans.first(where: { $0.id == id }) { try repo.delete(loan, reason: "Import rückgängig") }
            removeTaxStatement(of: record)
            reload()
            if record.accountCreated, let id = record.accountID, let account = accounts.first(where: { $0.id == id }),
               !allTransactions.contains(where: { $0.accountID == id }), !snapshots.contains(where: { $0.accountID == id }) {
                for link in try repo.all(AccountLink.self) where link.accountID == id { try repo.delete(link, reason: "Import rückgängig") }
                try repo.delete(account, reason: "Automatisch angelegtes Konto entfernt (Import rückgängig)")
            }
            var r = record
            r.undone = true
            try repo.save(r, reason: "Import rückgängig", actor: "Benutzer")
            reload()
            infoMessage = "Import „\(record.fileName)“ wurde rückgängig gemacht."
        } catch { errorMessage = error.localizedDescription }
    }

    /// Hängt einen Import an ein anderes Konto (falls die Erkennung danebenlag). Die App merkt sich die Korrektur.
    func reassignImport(_ record: ImportRecord, to accountID: UUID) {
        guard let repo, let oldID = record.accountID, oldID != accountID else { return }
        do {
            if let batch = record.batchID {
                let moved = allTransactions.filter { $0.importBatchID == batch }.map { t -> Transaction in var x = t; x.accountID = accountID; return x }
                try repo.updateTransactions(moved, reason: "Import einem anderen Konto zugeordnet")
            }
            for id in record.snapshotIDs {
                if var s = snapshots.first(where: { $0.id == id }) { s.accountID = accountID; try repo.save(s, reason: "Anderem Konto zugeordnet") }
            }
            if let id = record.positionSnapshotID, var p = positionSnapshots.first(where: { $0.id == id }) {
                p.accountID = accountID
                try repo.save(p, reason: "Anderem Konto zugeordnet")
            }
            // Gelernte Kennungen umhängen, damit künftige Dokumente richtig landen
            for var link in try repo.all(AccountLink.self) where link.accountID == oldID {
                link.accountID = accountID
                try repo.save(link, reason: "Zuordnung korrigiert", actor: "Benutzer")
            }
            reload()
            if record.accountCreated, let old = accounts.first(where: { $0.id == oldID }),
               !allTransactions.contains(where: { $0.accountID == oldID }), !snapshots.contains(where: { $0.accountID == oldID }) {
                try repo.delete(old, reason: "Leeres, automatisch angelegtes Konto entfernt")
            }
            var r = record
            r.accountID = accountID
            r.accountCreated = false
            r.notices.append("Manuell dem Konto „\(account(accountID)?.name ?? "")“ zugeordnet.")
            try repo.save(r, reason: "Import umgehängt", actor: "Benutzer")
            reload()
        } catch { errorMessage = error.localizedDescription }
    }
}

extension AppModel {
    /// Steuer-Hinweis je Import: Wie viel der neuen Einnahmen geht ungefähr an Steuern (Grenzsteuersatz)?
    func taxNotices(for imported: [Transaction]) -> [String] {
        // Nur steuerpflichtige Einkünfte (Geschenke, Geld von der Familie, Rückzahlungen u. ä. nicht)
        let decided = imported.filter { $0.reviewStatus != .needsReview }
            .compactMap { t in TaxableIncome.decide(t, category: category(t.categoryID)).map { (t, $0) } }
        let incomes = decided.filter { $0.1.taxable }.map(\.0)
        let free = decided.filter { !$0.1.taxable }
        var notes: [String] = []
        for year in Set(incomes.map(\.bookingDate.year)).sorted() where year >= today.year - 1 && year <= today.year {
            var acc = MoneyAccumulator(converter: converter)
            for t in incomes where t.bookingDate.year == year { acc.add(t.amount) }
            guard acc.total.isPositive else { continue }
            let rate = SwissTax.marginalRate(taxBasis(year: year).input)
            guard rate > 0 else { continue }
            let tax = Money(acc.total.decimalValue * rate, currency: base)
            notes.append("Steuern \(year): Von diesen Einnahmen (\(acc.total.formatted(fractionDigits: 0))) gehen rund \(tax.formatted(fractionDigits: 0)) an Steuern "
                         + "(Grenzsteuersatz \(MoneyFormat.string(rate * 100, fractionDigits: 1)) %). Die Prognose unter Steuern ist nachgeführt.")
        }
        if !free.isEmpty {
            notes.append("\(free.count) Einnahme\(free.count == 1 ? "" : "n") als steuerfrei erkannt (z. B. Geschenk, Familie, Rückzahlung) – zählt nicht für die Steuern. Ändern unter Steuern.")
        }
        return notes
    }
}
