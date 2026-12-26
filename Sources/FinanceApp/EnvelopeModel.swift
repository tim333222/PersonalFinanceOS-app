import Foundation
import FinanceCore
import FinanceStore

/// Budget-Töpfe mit Übertrag und „Budget heilen“.
extension AppModel {

    /// Startmonat der Überträge: Einstellung oder erster Monat mit Buchungen.
    var envelopeStart: YearMonth {
        clampToStart(settings.envelopeStart ?? transactions.filter { $0.accountID.isPersonal(in: accounts) }.map(\.bookingDate).min()?.yearMonth ?? today.yearMonth)
    }

    func envelope(_ month: YearMonth) -> EnvelopeMonth {
        if let cached = envelopeCache[month] { return cached }
        let result = computeEnvelope(month)
        envelopeCache[month] = result
        return result
    }

    private func computeEnvelope(_ month: YearMonth) -> EnvelopeMonth {
        let rules = settings
        // Fixkosten (inkl. jährlicher Rechnungen, monatlich budgetiert) sparen immer an – sie wirken als Rückstellung
        let fixed = Set(categories.filter { $0.nature == .fixed }.map(\.id))
        return EnvelopeEngine.compute(target: month, start: envelopeStart, budgetLines: budgetLines, categories: categories,
                               allocations: budgetAllocations, accumulates: { id, m in
                                    if let off = rules.envelopeAccumulateOff[id], m >= off { return false }
                                    return fixed.contains(id) || rules.accumulates(id, in: m)
                               }, currency: base, specials: rules.budgetSpecials) { m in
            self.monthSummary(m).expensesByCategory
        }
    }

    /// Ausserordentliche Einnahmen (Geschenke usw.) der letzten Monate, die noch nicht vollständig verteilt sind.
    func giftsAvailableForBudget(upTo month: YearMonth) -> [(transaction: Transaction, remaining: Money)] {
        let extraordinary = Set(categories.filter(\.isExtraordinary).map(\.id))
        return transactions
            .filter { $0.amount.isPositive && extraordinary.contains($0.categoryID ?? "") && $0.bookingDate.yearMonth <= month
                && $0.bookingDate.yearMonth >= month.adding(-12) && $0.reviewStatus != .needsReview }
            .map { ($0, EnvelopeEngine.remaining(of: $0, allocations: budgetAllocations)) }
            .filter { $0.1.isPositive }
            .sorted { $0.0.bookingDate > $1.0.bookingDate }
    }

    func allocate(_ allocation: BudgetAllocation) {
        let source: String
        switch allocation.source {
        case .extraordinaryIncome: source = "aus ausserordentlicher Einnahme"
        case .reserve: source = "aus Reserve"
        case .category(let c): source = "von \(categoryName(c))"
        case .surplus(let m): source = "Rest aus \(m.displayName) übertragen"
        }
        save(allocation, reason: "Budget \(categoryName(allocation.categoryID)) \(allocation.month.displayName): \(allocation.amount.formatted()) \(source)")
    }

    func removeAllocation(_ allocation: BudgetAllocation) {
        delete(allocation, reason: "Zuteilung entfernt")
    }

    /// „Ansparen“ ein-/ausschalten – gilt ab dem gewählten Monat, nie rückwirkend.
    func setAccumulate(_ categoryID: String, _ on: Bool, from month: YearMonth? = nil) {
        var s = settings
        let m = month ?? today.yearMonth
        if on {
            s.envelopeAccumulateOff.removeValue(forKey: categoryID)
            if !s.envelopeAccumulate.contains(categoryID) { s.envelopeAccumulateFrom[categoryID] = m }
        } else {
            s.envelopeAccumulateOff[categoryID] = m
        }
        saveSettings(s)
    }

    // MARK: Monatsabschluss

    /// Einzeln abgeschlossene Monate.
    var closedMonthSet: Set<YearMonth> { Set(settings.closedMonths) }

    /// Welcher Monat steht an – und ist er schon vorbei (fällig) oder läuft er noch? Regeln: `MonthProgress.target`.
    var monthTarget: (month: YearMonth, phase: MonthProgress.Phase) {
        guard !transactions.isEmpty, settings.onboardingCompleted || !accounts.isEmpty else { return (today.yearMonth, .running) }
        return MonthProgress.target(today: today, trackingStart: settings.trackingStart, closedMonths: closedMonthSet)
    }


    /// Monat, für den ein Abschluss ansteht (Vormonat, wenn noch offen – ab dem 28. auch der laufende Monat).
    var checkInDueMonth: YearMonth? {
        let t = monthTarget
        return t.phase == .due ? t.month : nil
    }

    func completeCheckIn(_ month: YearMonth) {
        // Ein laufender Monat lässt sich erst ab dem 28. abschliessen (sonst fehlten die letzten Tage)
        guard month < today.yearMonth || (month == today.yearMonth && today.day >= 28) else { return }
        var s = settings
        if !s.closedMonths.contains(month) { s.closedMonths.append(month) }
        s.closedMonths.sort()
        s.lastCheckInMonth = max(s.lastCheckInMonth ?? month, month)
        saveSettings(s)
    }

    /// Abschluss eines Monats zurücknehmen (z. B. versehentlich zu früh abgeschlossen).
    func reopenMonth(_ month: YearMonth) {
        var s = settings
        s.closedMonths.removeAll { $0 == month }
        saveSettings(s)
    }

    /// Einmalig (0.52): Aus „letzter abgeschlossener Monat“ einzelne Monate machen – ein zu früh abgeschlossener
    /// laufender Monat zählt nicht als abgeschlossen.
    func migrateClosedMonthsOnce() {
        let key = "closedMonths-0.52"
        guard !settings.completedMigrations.contains(key) else { return }
        var s = settings
        let migrated = MonthProgress.migratedClosedMonths(lastCheckIn: s.lastCheckInMonth, trackingStart: s.trackingStart, today: today)
        s.closedMonths = Array(Set(s.closedMonths).union(migrated)).sorted()
        s.completedMigrations.append(key)
        saveSettings(s)
    }

    /// Bis wann liegen Daten je Konto vor? (für die Belege-Checkliste)
    func coverage(for month: YearMonth) -> [AccountCoverage] {
        let confirmed = Set(settings.coverageConfirmed)
        return accounts.filter { !$0.isArchived && $0.owner.isPerson && $0.type != .otherAsset && $0.type != .cash }.map { a in
            let last = (snapshots.filter { $0.accountID == a.id }.map(\.date) + allTransactions.filter { $0.accountID == a.id }.map(\.bookingDate)).max()
            let ends = importRecords.filter { $0.accountID == a.id && !$0.undone }.compactMap { $0.period?.end }
            return AccountCoverage(account: a, lastDate: last,
                                   state: StatementCoverage.state(for: a, month: month, lastDataDate: last, statementEnds: ends, confirmed: confirmed))
        }
    }

    /// Nur Konten, für die jeden Monat ein Auszug nötig ist (Depot/3a sind freiwillig, ausser ein Rhythmus ist gesetzt).
    func requiredCoverage(for month: YearMonth) -> [AccountCoverage] {
        coverage(for: month).filter { MonthProgress.requiresStatement($0.account) }
    }

    /// Konto für einen Monat als vollständig bestätigen (z. B. keine Bewegungen) – oder die Bestätigung zurücknehmen.
    func confirmCoverage(_ account: Account, month: YearMonth, _ on: Bool = true) {
        var s = settings
        let key = StatementCoverage.confirmationKey(account.id, month)
        s.coverageConfirmed.removeAll { $0 == key }
        if on { s.coverageConfirmed.append(key) }
        saveSettings(s)
    }

    /// Wie oft kommt ein Auszug für dieses Konto (1, 3, 6 oder 12 Monate)?
    func setStatementInterval(_ account: Account, months: Int) {
        var a = account
        // Depot/Vorsorge: „monatlich“ ausdrücklich speichern – ohne Angabe ist ihr Auszug freiwillig
        a.statementIntervalMonths = months <= 1 && !a.type.isInvestment ? nil : max(1, months)
        save(a, reason: "Auszug für „\(a.name)“: \(months <= 1 ? "monatlich" : "alle \(months) Monate")")
    }

    /// Auszüge, die nicht mit den Buchungen seit dem vorherigen Auszug übereinstimmen (fehlende oder doppelte Buchungen).
    /// Gerechnet mit denselben Buchungen wie die Kontostände (inkl. Kartenzahlung, die auf der Karte noch fehlt);
    /// als erklärt markierte Differenzen zählen nicht.
    func balanceGaps(around month: YearMonth) -> [(account: Account, gap: BalanceGap)] {
        let start = month.firstDay.adding(days: -92)
        let accepted = Set(settings.acceptedBalanceGaps)
        let bookings = balanceTransactions
        return accounts.filter { !$0.isArchived }.flatMap { a in
            BalanceContinuity.unresolved(BalanceContinuity.gaps(for: a, snapshots: snapshots, transactions: bookings), accepted: accepted)
                .filter { $0.to >= start && $0.from <= month.lastDay }
                .map { (account: a, gap: $0) }
        }
    }

    /// Differenz bewusst als erklärt markieren (z. B. Rundung, Zins oder Gebühr, die auf keinem Auszug als Buchung steht).
    func acceptBalanceGap(_ gap: BalanceGap, account: Account) {
        var s = settings
        let key = BalanceContinuity.key(gap)
        guard !s.acceptedBalanceGaps.contains(key) else { return }
        s.acceptedBalanceGaps.append(key)
        save(s, reason: "Differenz \(gap.difference.formatted(signed: true)) auf „\(account.name)“ (\(gap.from.swissFormatted)–\(gap.to.swissFormatted)) als erklärt markiert")
    }

    /// Gibt es für den Monat überhaupt abstimmbare Auszüge?
    func hasCheckableStatements(around month: YearMonth) -> Bool {
        let start = month.firstDay.adding(days: -92)
        return snapshots.contains { s in
            s.source == .statement && s.date >= start && s.date <= month.lastDay.adding(days: 10)
                && (account(s.accountID).map { BalanceContinuity.isCheckable($0.type) } ?? false)
        }
    }

    /// Kategorien, die in mindestens zwei der letzten drei Monate überzogen wurden → Vorschlag für ein höheres Budget.
    func budgetSuggestions(for month: YearMonth) -> [(categoryID: String, current: Money, suggested: Money)] {
        let months = [month, month.previous, month.adding(-2)]
        let reports = months.map { budgetReport($0) }
        let active = BudgetEngine.activeLines(budgetLines, in: month.next)
        return active.compactMap { line in
            let overCount = reports.filter { r in r.lines.first { $0.categoryID == line.categoryID }?.isOver ?? false }.count
            guard overCount >= 2, !(category(line.categoryID)?.isSavings ?? false) else { return nil }
            let avg = averageSpending(categoryID: line.categoryID, before: month.next)
            let rounded = Money(minorUnits: ((avg.minorUnits + 999) / 1000) * 1000, currency: avg.currency)
            return rounded > line.monthlyAmount ? (line.categoryID, line.monthlyAmount, rounded) : nil
        }
    }

    /// Überträge ab diesem Monat neu beginnen (alte Defizite/Ersparnisse nicht mehr berücksichtigen).
    func restartEnvelopes(from month: YearMonth) {
        var s = settings
        s.envelopeStart = month
        saveSettings(s)
    }
}

private extension UUID {
    func isPersonal(in accounts: [Account]) -> Bool { accounts.first { $0.id == self }?.owner.isPerson ?? true }
}

// MARK: - Verständlich: Erklärungen und Hinweise

struct Insight: Identifiable {
    let id = UUID()
    let icon: String
    let tint: Insight.Tone
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    enum Tone { case info, good, warning }
}

extension AppModel {

    /// Klartext, was mit einem Topf passiert.
    func explanation(_ line: EnvelopeLine, month: YearMonth) -> String? {
        if line.isOver {
            let deficit = line.rest.magnitude
            if line.accumulates && line.budget.isPositive {
                let months = Int((deficit.decimalValue / line.budget.decimalValue).doubleValue.rounded(.up))
                return "Defizit wird mit deinem Budget in ca. \(months) Monat\(months == 1 ? "" : "en") abgebaut – oder jetzt heilen"
            }
            return "Defizit zieht in den \(month.next.displayName) mit – heilen oder dort weniger ausgeben"
        }
        if line.carryIn.isNegative { return "\(line.carryIn.magnitude.formatted()) Defizit aus dem Vormonat bereits abgezogen" }
        if line.rest.isPositive && line.accumulates { return "Rest wird angespart – nächster Monat startet mit \(line.rest.formatted()) mehr" }
        return nil
    }

    /// Das Wichtigste auf einen Blick (regelbasiert, nachvollziehbar).
    func insights(for month: YearMonth) -> [Insight] {
        var out: [Insight] = []
        let env = envelope(month)
        // 1. Überzogene Töpfe mit Erklärung
        for l in env.lines.filter(\.isOver).sorted(by: { $0.rest < $1.rest }).prefix(3) {
            out.append(Insight(icon: "exclamationmark.triangle.fill", tint: .warning,
                               title: "\(categoryName(l.categoryID)): \(l.rest.magnitude.formatted()) über dem Topf",
                               detail: explanation(l, month: month) ?? "", actionTitle: "Zum Budget") { [weak self] in self?.selection = .budget })
        }
        let monthTx = transactions.filter { $0.bookingDate.yearMonth == month }
        // 2. Kreditkartenabrechnungen: beruhigen, dass nichts doppelt zählt
        let settlements = monthTx.filter { $0.kind == .creditCardSettlement && $0.amount.isNegative }
        if !settlements.isEmpty {
            out.append(Insight(icon: "checkmark.shield.fill", tint: .good,
                               title: "Kreditkartenabrechnung \(Money.sum(settlements.map(\.amount.magnitude)).formatted()) vom Bankkonto",
                               detail: "Als Ausgleich erkannt – die Einzelkäufe zählen auf der Karte, die Abbuchung nicht nochmals."))
        }
        // 3. Grosse Einzelausgaben (über dem Dreifachen des üblichen Monatswerts der Kategorie)
        for t in monthTx where t.amount.isNegative && t.kind.flowClass == .consumption && t.amount.magnitude > .chf(300) {
            guard let cat = t.categoryID else { continue }
            let avg = averageSpending(categoryID: cat, before: month)
            if avg.isZero || t.amount.magnitude > avg.multiplied(by: 3) {
                out.append(Insight(icon: "bolt.circle.fill", tint: .info,
                                   title: "Grosse Ausgabe: \(t.displayText) \(t.amount.magnitude.formatted())",
                                   detail: "\(categoryName(cat)) am \(t.bookingDate.swissFormatted)" + (avg.isZero ? "" : " – sonst rund \(avg.formatted()) pro Monat")))
            }
            if out.count >= 6 { break }
        }
        // 4. Vorausbezahlt: zählt in einem späteren Monat
        for t in monthTx where t.amount.isNegative {
            if let p = t.servicePeriod, p.start.yearMonth > month,
               AccrualEngine.periodApplies(t, category: category(t.categoryID ?? "")) {
                out.append(Insight(icon: "calendar.badge.clock", tint: .info,
                                   title: "Vorausbezahlt: \(t.displayText) \(t.amount.magnitude.formatted())",
                                   detail: "Zählt im Budget ab \(p.start.yearMonth.displayName) (Leistungszeitraum), nicht im \(month.displayName)."))
            }
        }
        // 4b. Fixkosten-Rechnung deutlich höher als üblich, ohne Zeitraum → deckt sie mehrere Monate ab?
        for t in monthTx where t.amount.isNegative && t.servicePeriod == nil && t.servicePeriodManual != true {
            guard let cat = t.categoryID, category(cat)?.nature == .fixed else { continue }
            let avg = averageSpending(categoryID: cat, before: month)
            let budgetLine = BudgetEngine.activeLines(budgetLines, in: month).first { $0.categoryID == cat }?.monthlyAmount
            let usual = avg.isPositive ? avg : (budgetLine ?? .zero(base))
            guard usual.isPositive, t.amount.magnitude >= usual.multiplied(by: Decimal(string: "2.5")!) else { continue }
            let months = Int((t.amount.magnitude.decimalValue / usual.decimalValue).doubleValue.rounded())
            out.append(Insight(icon: "calendar.badge.questionmark", tint: .warning,
                               title: "\(t.displayText) \(t.amount.magnitude.formatted()) – deckt das mehrere Monate ab?",
                               detail: "Rund \(months)× so hoch wie sonst bei \(categoryName(cat)). Bei einer Rechnung für mehrere Monate (z. B. Strom quartalsweise) auf die Monate verteilen.",
                               actionTitle: "Zeitraum festlegen") { [weak self] in self?.timingRequest = t })
        }
        // 5. Konten ohne aktuelle Daten
        for c in coverage(for: month) where !c.complete && (c.lastDate.map({ $0.days(until: today) > 35 }) ?? false) {
            out.append(Insight(icon: "doc.badge.clock", tint: .warning, title: "\(c.account.name): Daten nur bis \(c.lastDate!.swissFormatted)",
                               detail: "Neuen Auszug oder ein Bildschirmfoto hochladen, sonst fehlen Ausgaben im Budget.",
                               actionTitle: "Importieren") { [weak self] in self?.selection = .importDocs })
        }
        return Array(out.prefix(7))
    }
}


// MARK: - Kreditkartenzahlungen spiegeln

extension AppModel {
    /// Buchungen für die Saldoberechnung: Eine Kartenabbuchung vom Bankkonto reduziert die Kartenschuld sofort,
    /// auch wenn die Zahlung erst auf der nächsten Kartenrechnung erscheint. Sobald die Karte die Zahlung selbst
    /// ausweist (±10 Tage, gleicher Betrag), entfällt die Spiegelung – nichts wird doppelt gezählt.
    var balanceTransactions: [Transaction] {
        let mirrors = CardPayments.mirrors(transactions: allTransactions, accounts: accounts, institutions: institutions)
        return mirrors.isEmpty ? allTransactions : allTransactions + mirrors
    }

    /// Kartenzahlungen vom Bankkonto mit ihrer Karte (für Hinweise und den Monatsabschluss).
    var cardPaymentPairs: [CardPayments.Pair] {
        CardPayments.pairs(transactions: allTransactions, accounts: accounts, institutions: institutions)
    }
}

/// Stand eines Kontos für die Belege-Checkliste.
struct AccountCoverage {
    let account: Account
    let lastDate: LocalDate?
    let state: StatementCoverage.State
    var complete: Bool { state.isComplete }

    /// Kurze Erklärung für Hinweis und Menü.
    var note: String {
        switch state {
        case .complete: return lastDate.map { "Daten bis \($0.swissFormatted)" } ?? "vollständig"
        case .cycleClosed(let d): return "Abgerechnet bis \(d.swissFormatted) – der Rest kommt mit der nächsten Rechnung"
        case .notDue(let n): return n == 12 ? "Auszug nur jährlich – diesen Monat nicht nötig" : "Auszug alle \(n) Monate – diesen Monat nicht nötig"
        case .confirmed: return "Von dir als vollständig bestätigt"
        case .missing(let d): return d.map { "Daten bis \($0.swissFormatted) – Auszug fehlt" } ?? "Noch kein Auszug"
        }
    }
}
