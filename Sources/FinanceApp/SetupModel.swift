import Foundation
import FinanceCore
import FinanceStore

/// Einrichtung und Neustart.
extension AppModel {

    /// Assistent zeigen: bei leerer Datenbank, solange die Einrichtung nicht abgeschlossen ist – oder auf Wunsch.
    var needsSetup: Bool {
        guard !forceSetup else { return true }
        guard !settings.onboardingCompleted else { return false }
        // Offen bleiben, solange der Assistent läuft – auch wenn beim Belege-Schritt schon Konten entstehen
        let inProgress = (settings.setupProfile?.step ?? 0) > 0
        return inProgress || (accounts.isEmpty && transactions.isEmpty)
    }

    /// Einrichtung erneut durchlaufen (Daten bleiben erhalten; das Budget wird ab diesem Monat neu gesetzt).
    func restartSetup() {
        var s = settings
        var p = s.setupProfile ?? SetupProfile()
        p.step = 1
        s.setupProfile = p
        s.onboardingCompleted = false
        saveSettings(s)
        forceSetup = true
    }

    var setupDraft: SetupProfile { settings.setupProfile ?? SetupProfile() }

    /// Zwischenstand des Assistenten speichern (überlebt einen Neustart der App).
    func saveSetupDraft(_ profile: SetupProfile) {
        var s = settings
        s.setupProfile = profile
        guard s != settings, let repo else { return }
        try? repo.save(s, reason: "Einrichtung: Zwischenstand", actor: "Einrichtung")
        settings = s
        invalidateCaches()
    }

    /// Übernimmt Einkommen, Sparziele und das berechnete Budget.
    /// Ohne bestehende Buchungen wird das Budget ab Jahresbeginn neu aufgesetzt, sonst ab dem laufenden Monat (versioniert).
    func applySetup(_ profile: SetupProfile, proposal: BudgetProposal) {
        guard let repo else { return }
        let month = today.yearMonth
        let freshStart = transactions.isEmpty
        // Budget gilt ab dem gewählten ersten Monat (z. B. November, wenn am 1. Dezember die November-Auszüge da sind)
        let validFrom = settings.trackingStart ?? (freshStart ? YearMonth(month.year, 1) : month)
        do {
            if freshStart {
                for line in budgetLines { try repo.delete(line, reason: "Einrichtung: neues Budget") }
            } else {
                // Bestehende Positionen ab diesem Monat beenden
                var ended: [BudgetLine] = []
                for line in BudgetEngine.activeLines(budgetLines, in: validFrom) + budgetLines.filter({ $0.validFrom > validFrom }) {
                    if line.validFrom >= validFrom { try repo.delete(line, reason: "Einrichtung: neues Budget") }
                    else { var l = line; l.validTo = validFrom.previous; ended.append(l) }
                }
                try repo.saveAll(ended, reason: "Einrichtung: neues Budget")
            }
            let lines = proposal.lines.enumerated().map { i, l in
                BudgetLine(categoryID: l.categoryID, monthlyAmount: l.amount, validFrom: validFrom, sortOrder: i)
            }
            try repo.saveAll(lines, reason: "Einrichtung: berechnetes Budget")
            var s = settings
            s.incomePlan = profile.incomePlan
            s.savingsGoals = SavingsGoals(freeSavingMonthly: proposal.freeSaving, pillar3aMonthly: proposal.pillar3a, bufferMonthly: proposal.buffer)
            s.statedBudgetTotal = nil
            s.setupProfile = profile
            // Überträge (Reste/Defizite) beginnen im ersten Monat
            s.envelopeStart = validFrom
            try repo.save(s, reason: "Einrichtung: Einkommen und Sparziele", actor: "Einrichtung")
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    func finishSetup() {
        var s = settings
        s.onboardingCompleted = true
        if var p = s.setupProfile { p.step = 0; s.setupProfile = p }
        saveSettings(s)
        forceSetup = false
        selection = reviewQueue.isEmpty ? .dashboard : .review
    }

    /// Bei null beginnen: Vorher wird ein geprüftes Backup erstellt, danach der gesamte Datenordner
    /// beiseitegelegt (nicht gelöscht). Anschliessend startet der Einrichtungsassistent mit leerer Datenbank.
    func startOver() {
        guard let repo else { return }
        let root = repo.rootDirectory
        let fm = FileManager.default
        do {
            let backupDir = root.deletingLastPathComponent().appendingPathComponent("PersonalFinanceOS Backups vor Neustart", isDirectory: true)
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            let backup = try BackupService.createBackup(repository: repo, into: backupDir)
            repo.db.close()
            self.repo = nil
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HHmmss"
            let parked = root.deletingLastPathComponent().appendingPathComponent("PersonalFinanceOS (vor Neustart \(formatter.string(from: Date())))", isDirectory: true)
            try fm.moveItem(at: root, to: parked)
            clearInMemoryState()
            open()
            forceSetup = true
            infoMessage = "Neustart: Alle Daten wurden gesichert (\(backup.lastPathComponent)) und beiseitegelegt. Du beginnst jetzt bei null."
        } catch {
            if repo == nil { open() }
            errorMessage = "Neustart nicht möglich: \(error.localizedDescription). Es wurde nichts gelöscht."
        }
    }

    private func clearInMemoryState() {
        accounts = []; transactions = []; allTransactions = []; snapshots = []; budgetLines = []; rules = []; profiles = []; loans = []; loanEvents = []
        securities = []; investmentTransactions = []; quotes = []; positionSnapshots = []; companies = []; statements = []
        valuations = []; reminders = []; fxRates = []; documents = []; importRecords = []; institutions = []; categories = []
        invalidateCaches()
        selection = .dashboard
    }
}


// MARK: - Kontostände

extension AppModel {

    /// Manuell erfassten Stand speichern (ersetzt einen manuellen Stand desselben Tages).
    func setBalance(_ account: Account, date: LocalDate, balance: Money, note: String = "") {
        guard let repo else { return }
        let existing = snapshots.first { $0.accountID == account.id && $0.date == date && $0.source == .manual }
        let snap = BalanceSnapshot(id: existing?.id ?? UUID(), accountID: account.id, date: date, balance: balance, source: .manual,
                                   note: note.isEmpty ? "Manuell erfasster Kontostand" : note)
        do {
            try repo.save(snap, reason: "Kontostand \(account.name) per \(date.swissFormatted): \(balance.formatted())", actor: "Benutzer")
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Eine fälschlich als Buchung eingelesene Kontostand-Zeile in einen Stand umwandeln.
    func convertToBalance(_ t: Transaction, reason: String = "Als Kontostand erkannt – keine Einnahme/Ausgabe") {
        guard let repo, let account = account(t.accountID) else { return }
        let magnitude = t.amount.magnitude
        let value = account.type == .creditCard ? -magnitude : magnitude
        do {
            if !snapshots.contains(where: { $0.accountID == account.id && $0.date == t.bookingDate && $0.balance == value }) {
                let snap = BalanceSnapshot(accountID: account.id, date: t.bookingDate, balance: value, source: .statement,
                                           documentID: t.sourceDocumentID, note: "Kontostand: \(t.displayText)")
                try repo.save(snap, reason: reason, actor: "Benutzer")
            }
            try repo.deleteTransaction(t.id, reason: reason)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    /// Einmalig beim Start: importierte, noch nicht bestätigte „Buchungen“, die eigentlich Kontostände sind, korrigieren.
    func repairBalanceLinesImportedAsTransactions() {
        let wrong = transactions.filter { t in
            t.importBatchID != nil && t.reviewStatus != .confirmed && BalanceLineDetector.isBalanceLine(t.counterparty + " " + t.purpose)
        }
        guard !wrong.isEmpty else { return }
        for t in wrong { convertToBalance(t, reason: "Automatisch korrigiert: Kontostand-Zeile war als Buchung eingelesen") }
        let note = "\(wrong.count) Kontostand-Zeile(n) waren als Einnahme/Ausgabe eingelesen und wurden automatisch in Kontostände umgewandelt."
        infoMessage = [infoMessage, note].compactMap { $0 }.joined(separator: "\n\n")
    }
}


extension AppModel {
    /// Laufender Monat, in dem der Lohn noch nicht eingegangen ist (weniger als die Hälfte des geplanten Einkommens).
    /// Dann wären Sparquote und „Gespart“ irreführend negativ.
    func salaryPending(_ summary: MonthSummary) -> Bool {
        guard summary.month == today.yearMonth else { return false }
        let planned = settings.incomePlan.budgetableMonthlyIncome
        guard planned.isPositive else { return false }
        return summary.regularIncomeEconomic < planned.multiplied(by: Decimal(string: "0.5")!)
    }
}


extension AppModel {
    /// Einmalig: Kreditkartensaldi aus Auszügen, die als Guthaben (positiv) gespeichert wurden, sind Schulden → negativ.
    func repairCardSnapshotSigns() {
        guard let repo else { return }
        let cards = Set(accounts.filter { $0.type == .creditCard }.map(\.id))
        let wrong = snapshots.filter { cards.contains($0.accountID) && $0.source == .statement && $0.balance.isPositive }
        guard !wrong.isEmpty else { return }
        for var snap in wrong {
            snap.balance = -snap.balance
            try? repo.save(snap, reason: "Korrektur: Kreditkartensaldo ist eine Schuld", actor: "Korrektur")
        }
        reload()
        let note = "\(wrong.count) Kreditkartensaldo/-saldi waren als Guthaben gespeichert und wurden als Schuld korrigiert – dein Nettovermögen stimmt jetzt."
        infoMessage = [infoMessage, note].compactMap { $0 }.joined(separator: "\n\n")
    }
}
