import Foundation
import FinanceCore
import FinanceStore

/// Depotverwaltung: Bestand berechnen und bearbeiten.
extension AppModel {

    /// Frei verwaltete Depots (Investments). Vorsorge (Säule 3a, Freizügigkeit) gehört nicht dazu –
    /// dort bestimmst du die Anlage nicht selbst; sie erscheint im eigenen Bereich Säule 3a.
    var portfolioAccounts: [Account] {
        accounts.filter { !$0.isArchived && $0.type == .brokerage }
    }

    /// Alle Konten mit Wertschriftenpositionen (für die Bewertung mit aktuellen Kursen, inkl. Vorsorge).
    var valuedAccounts: [Account] {
        accounts.filter { a in
            guard !a.isArchived else { return false }
            if a.type == .brokerage { return true }
            guard a.type.isRetirement else { return false }
            return positionSnapshots.contains { $0.accountID == a.id } || investmentTransactions.contains { $0.accountID == a.id }
        }
    }

    /// Einmalig (0.31): Bis hier wurde jede importierte Wertschrift als ETF angelegt. Klassen aus Name/ISIN neu bestimmen –
    /// nur wo die Erkennung eindeutig etwas anderes als ETF ergibt.
    func repairAssetClassesOnce() {
        let key = "assetClass-0.31"
        guard let repo, !settings.completedMigrations.contains(key) else { return }
        var changed = 0
        for var s in securities where s.assetClass == .etf {
            let guess = AssetClassifier.classify(name: s.name, isin: s.isin, symbol: s.symbol)
            guard guess != .etf, guess != .other else { continue }
            s.assetClass = guess
            try? repo.save(s, reason: "Anlageklasse korrigiert: \(guess.label)", actor: "Update")
            changed += 1
        }
        var st = settings
        st.completedMigrations.append(key)
        try? repo.save(st, reason: "Datenkorrektur \(key)", actor: "Update")
        reload()
        if changed > 0 {
            infoMessage = [infoMessage, "\(changed) Wertschrift(en) waren fälschlich als ETF geführt und sind jetzt als Aktie, Fonds, Obligation o. Ä. eingeordnet. Ändern kannst du das je Position."].compactMap { $0 }.joined(separator: "\n\n")
        }
    }

    func portfolio(_ account: Account, asOf: LocalDate? = nil) -> PortfolioSummary {
        PortfolioCalculator.compute(accountID: account.id, accountCurrency: account.currency, snapshots: positionSnapshots,
                                    transactions: investmentTransactions, securities: securities, quotes: quotes,
                                    converter: converter, asOf: asOf ?? today)
    }

    /// Neuer, heute datierter Stand auf Basis des aktuellen Bestands mit einer Änderung.
    private func commitEdit(_ account: Account, note: String, modify: (inout PositionSnapshot) -> Void) {
        guard let repo else { return }
        let summary = portfolio(account)
        let applied = investmentTransactions.filter { $0.accountID == account.id }.map(\.id)
        var snap = PortfolioCalculator.snapshot(from: summary, accountID: account.id, date: today, appliedTransactionIDs: applied, note: note,
                                                sequence: PortfolioCalculator.nextSequence(for: account.id, in: positionSnapshots))
        modify(&snap)
        do {
            try repo.save(snap, reason: note, actor: "Benutzer")
            reload()
            try updateDepotValue(account)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func positionIndex(_ snap: PositionSnapshot, _ id: String) -> Int? {
        snap.positions.firstIndex { PortfolioCalculator.key(securityID: $0.securityID, name: $0.name) == id }
    }

    func setQuantity(_ account: Account, position: PositionState, quantity: Decimal) {
        guard quantity >= 0, quantity != position.quantity else { return }
        commitEdit(account, note: "Anzahl \(position.name): \(fmt(position.quantity)) → \(fmt(quantity))") { snap in
            guard let i = positionIndex(snap, position.id) else { return }
            if quantity == 0 { snap.positions.remove(at: i); return }
            // Einstand proportional anpassen, wenn bekannt (Durchschnittskosten bleiben gleich)
            if let cost = snap.positions[i].costBasis, position.quantity > 0 {
                snap.positions[i].costBasis = cost.multiplied(by: quantity / position.quantity)
            }
            snap.positions[i].quantity = quantity
            if let p = snap.positions[i].price { snap.positions[i].marketValue = Money(quantity * p, currency: snap.positions[i].marketValue.currency) }
        }
    }

    func setCostBasis(_ account: Account, position: PositionState, total: Money?) {
        commitEdit(account, note: "Einstandswert \(position.name) angepasst") { snap in
            guard let i = positionIndex(snap, position.id) else { return }
            snap.positions[i].costBasis = total.map { Money(minorUnits: $0.minorUnits, currency: snap.positions[i].marketValue.currency) }
        }
    }

    func setCash(_ account: Account, amount: Money) {
        commitEdit(account, note: "Liquidität auf \(amount.formatted()) gesetzt") { snap in
            snap.positions.removeAll { PortfolioCalculator.key(securityID: $0.securityID, name: $0.name) == "cash" }
            if !amount.isZero {
                snap.positions.append(.init(securityID: nil, name: "Liquidität", isin: nil, quantity: 1, price: nil, marketValue: amount, costBasis: nil))
            }
        }
    }

    func removePosition(_ account: Account, position: PositionState) {
        commitEdit(account, note: "Position \(position.name) entfernt") { snap in
            snap.positions.removeAll { PortfolioCalculator.key(securityID: $0.securityID, name: $0.name) == position.id }
        }
    }

    /// Position hinzufügen (neue oder bestehende Wertschrift).
    func addPosition(_ account: Account, security: Security, quantity: Decimal, averagePrice: Decimal?, currentPrice: Decimal?) {
        guard let repo else { return }
        do {
            var sec = security
            if let existing = securities.first(where: { ($0.isin != nil && $0.isin == sec.isin) || ($0.symbol != nil && $0.symbol == sec.symbol) }) {
                sec = existing
            } else {
                try repo.save(sec, reason: "Wertschrift angelegt", actor: "Benutzer")
                reload()
            }
            let price = currentPrice ?? averagePrice ?? 0
            if let currentPrice {
                try repo.save(PriceQuote(securityID: sec.id, date: today, price: currentPrice, currency: sec.currency, source: "Manuell"),
                              reason: "Kurs erfasst", actor: "Benutzer")
                reload()
            }
            let id = sec.id
            commitEdit(account, note: "Position \(sec.name) (\(fmt(quantity)) Stk.) hinzugefügt") { snap in
                snap.positions.removeAll { $0.securityID == id }
                snap.positions.append(.init(securityID: id, name: sec.name, isin: sec.isin, quantity: quantity, price: price,
                                            marketValue: Money(quantity * price, currency: sec.currency),
                                            costBasis: averagePrice.map { Money(quantity * $0, currency: sec.currency) }))
            }
        } catch { errorMessage = error.localizedDescription }
    }

    /// Kauf, Verkauf, Dividende usw. erfassen – der Bestand wird automatisch nachgeführt.
    func recordTrade(_ t: InvestmentTransaction, account: Account) {
        guard let repo else { return }
        do {
            try repo.save(t, reason: "\(t.type.label) erfasst", actor: "Benutzer")
            if let p = t.pricePerUnit, let sid = t.securityID {
                try repo.save(PriceQuote(securityID: sid, date: t.date, price: p, currency: t.grossAmount.currency, source: t.type.label),
                              reason: "Kurs aus Transaktion", actor: "Benutzer")
            }
            reload()
            try updateDepotValue(account)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteTrade(_ t: InvestmentTransaction, account: Account) {
        delete(t, reason: "\(t.type.label) gelöscht")
        try? updateDepotValue(account)
        reload()
    }

    func updateSecurity(_ s: Security) {
        save(s, reason: "Wertschrift bearbeitet")
    }

    /// Depotwert heute = Summe aller Positionen (ersetzt den Tageswert, damit das Nettovermögen stimmt).
    func updateDepotValue(_ account: Account) throws {
        guard let repo, account.currency == base else { return }
        let summary = portfolio(account)
        guard summary.baseSnapshot != nil || !summary.positions.isEmpty, summary.unconvertible.isEmpty else { return }
        // Genau ein automatisch berechneter Tageswert: andere Werte desselben Tages aus Positionen/Bewertung werden ersetzt
        let sameDay = snapshots.filter { $0.accountID == account.id && $0.date == today && ($0.source == .valuation || $0.source == .positions) }
        let priced = summary.positions.filter { !$0.isCash && $0.priceDate == today }.count
        let snap = BalanceSnapshot(id: sameDay.first?.id ?? UUID(), accountID: account.id, date: today, balance: summary.total, source: .valuation,
                                   documentID: sameDay.first?.documentID,
                                   note: "Depotwert aus \(summary.positions.count) Positionen (\(priced) mit heutigem Kurs)")
        try repo.save(snap, reason: "Depotwert nachgeführt", actor: "Depot")
        for extra in sameDay.dropFirst() { try repo.delete(extra, reason: "Durch nachgeführten Depotwert ersetzt") }
    }

    private func fmt(_ d: Decimal) -> String { d.quantityString }
}


extension PositionState {
    /// Anzeigename: nie eine ISIN oder ein Kürzel als Überschrift.
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        let looksLikeCode = n.count < 4 || PortfolioTextParser.isValidISIN(n.uppercased()) || (isin.map { n.uppercased().contains($0) } ?? false)
            || (symbol.map { n.uppercased() == $0.uppercased() } ?? false)
        if !looksLikeCode { return n }
        return symbol.map { "Wertschrift \($0)" } ?? "Wertschrift"
    }
}
