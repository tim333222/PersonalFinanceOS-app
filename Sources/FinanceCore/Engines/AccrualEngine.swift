import Foundation

/// Anteil einer Buchung an einem Monat (wirtschaftliche Sicht).
public struct MonthAllocation: Hashable, Sendable {
    public let transactionID: UUID
    public let month: YearMonth
    /// Vorzeichen wie die Buchung (Ausgaben negativ).
    public let amount: Money
    public let categoryID: String?
    public let kind: TransactionKind
}

/// Trennt sauber zwischen Cashflow (wann fliesst Geld?) und wirtschaftlicher Zuordnung
/// (zu welchem Monat gehört der Aufwand?).
public enum AccrualEngine {

    /// Cashflow-Monat: Monat, in dem das Geld das Konto verlassen bzw. erreicht hat.
    public static func cashMonth(of t: Transaction) -> YearMonth { t.cashDate.yearMonth }

    /// Wirtschaftliche Zuordnung:
    /// 1. Leistungszeitraum gesetzt → anteilig auf die abgedeckten Monate verteilt (exakt auf den Rappen).
    /// 2. Sonst manuell gesetzter Budgetmonat.
    /// 3. Sonst Monat des Transaktionsdatums (z. B. Kaufdatum bei Kreditkarten).
    public static func economicAllocations(for t: Transaction) -> [MonthAllocation] {
        if let period = t.servicePeriod {
            let weights = period.monthWeights()
            let parts = t.amount.allocate(weights: weights.map(\.weight))
            return zip(weights, parts).map { w, part in
                MonthAllocation(transactionID: t.id, month: w.month, amount: part, categoryID: t.categoryID, kind: t.kind)
            }
        }
        let month = t.budgetMonthOverride ?? t.economicDate.yearMonth
        return [MonthAllocation(transactionID: t.id, month: month, amount: t.amount, categoryID: t.categoryID, kind: t.kind)]
    }

    /// Alle wirtschaftlichen Anteile, die in `month` fallen.
    public static func allocations(in month: YearMonth, from transactions: [Transaction]) -> [MonthAllocation] {
        transactions.flatMap { t -> [MonthAllocation] in
            // Schnellfilter: nur Buchungen, deren Zeitraum den Monat berühren kann.
            if let p = t.servicePeriod {
                guard p.start.yearMonth <= month && month <= p.end.yearMonth else { return [] }
            } else {
                let m = t.budgetMonthOverride ?? t.economicDate.yearMonth
                guard m == month else { return [] }
            }
            return economicAllocations(for: t).filter { $0.month == month }
        }
    }

    /// Regel „Ausgaben zählen, wenn sie bezahlt werden“:
    /// Ein Leistungszeitraum verteilt eine Ausgabe nur, wenn es eine periodische Rechnung ist (Fixkosten wie Strom,
    /// Krankenkasse, Versicherung, Abo, Halbtax …) oder wenn der Benutzer es so festgelegt hat.
    /// Ferien, Ausgang, Einkäufe usw. zählen immer im Zahlungsmonat – auch wenn ein Reisedatum im Text steht.
    public static func periodApplies(_ t: Transaction, category: FinanceCategory?) -> Bool {
        guard t.servicePeriod != nil else { return false }
        if t.servicePeriodManual == true { return true }
        guard let c = category else { return true }
        return c.nature == .fixed || c.isTypicallyPeriodic
    }

    /// Buchung so, wie sie verrechnet wird (Leistungszeitraum entfernt, wenn er nicht gilt).
    public static func effective(_ t: Transaction, categories: [String: FinanceCategory]) -> Transaction {
        guard t.servicePeriod != nil, !periodApplies(t, category: t.categoryID.flatMap { categories[$0] }) else { return t }
        var c = t
        c.servicePeriod = nil
        return c
    }

    /// Budget nach tatsächlichem Datum: Die Buchung zählt im Monat, in dem sie stattfand (Kaufdatum, sonst Buchungsdatum).
    /// Ein Zeitraum oder ein anderer Budgetmonat gilt nur, wenn der Benutzer ihn selbst festgelegt hat.
    public static func actualDated(_ t: Transaction) -> Transaction {
        guard t.servicePeriodManual != true, t.servicePeriod != nil || t.budgetMonthOverride != nil else { return t }
        var c = t
        c.servicePeriod = nil
        c.budgetMonthOverride = nil
        return c
    }

    /// Vorausbezahlter, noch nicht verbrauchter Anteil per Stichtag (aktive Rechnungsabgrenzung).
    /// Beispiel: Jahresprämie CHF 1'200 im Januar bezahlt, Stichtag 31.03. → CHF 900 noch vorausbezahlt.
    public static func prepaidRemaining(of t: Transaction, asOf date: LocalDate) -> Money {
        guard t.servicePeriod != nil, t.cashDate <= date else { return .zero(t.amount.currency) }
        let future = economicAllocations(for: t).filter { $0.month > date.yearMonth }
        return Money.sum(future.map { -$0.amount }, currency: t.amount.currency)
    }
}
