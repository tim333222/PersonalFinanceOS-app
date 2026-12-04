import Foundation

/// Kreditkartenzahlungen sauber zwischen Bankkonto und Karte zuordnen:
/// Die Abbuchung auf dem Bankkonto und die Gutschrift „Ihre Zahlung – danke“ auf der Karte sind dieselbe Zahlung.
/// Weder das eine noch das andere ist eine Ausgabe – die Einzelkäufe zählen auf der Karte.
public enum CardPayments {

    static let issuers = ["SWISSCARD", "VISECA", "CORNERCARD", "CORNER", "CEMBRA", "AMERICAN", "UBS", "POSTFINANCE", "CASHBACK"]

    /// Abbuchung einer Kartenrechnung auf einem Bank- oder Sparkonto.
    public static func isBankSidePayment(_ t: Transaction, cardIDs: Set<UUID>) -> Bool {
        t.kind == .creditCardSettlement && t.amount.isNegative && !cardIDs.contains(t.accountID)
    }

    /// Zahlungseingang auf der Karte.
    public static func isCardSideCredit(_ t: Transaction, cardIDs: Set<UUID>) -> Bool {
        cardIDs.contains(t.accountID) && t.amount.isPositive && (t.kind == .creditCardSettlement || t.kind == .internalTransfer)
    }

    /// Zu welcher Karte gehört eine Abbuchung? Verknüpfung → Herausgeber im Text → Kartenziffern → einzige Karte.
    public static func card(for payment: Transaction, accounts: [Account], institutions: [Institution]) -> Account? {
        let cards = accounts.filter { $0.type == .creditCard && !$0.isArchived }
        if let id = payment.linkedAccountID, let c = cards.first(where: { $0.id == id }) { return c }
        let tokens = TextNormalizer.tokens("\(payment.counterparty) \(payment.purpose)")
        func words(_ a: Account) -> Set<String> {
            var w = Set(TextNormalizer.tokens(a.name))
            if let inst = institutions.first(where: { $0.id == a.institutionID }) { w.formUnion(TextNormalizer.tokens(inst.name)) }
            for k in a.keywords ?? [] { w.formUnion(TextNormalizer.tokens(k)) }
            return w
        }
        if let issuer = issuers.first(where: { tokens.contains($0) }) {
            let matching = cards.filter { words($0).contains(issuer) }
            if matching.count == 1 { return matching[0] }
        }
        if let byDigits = cards.first(where: { a in a.cardLast4.map { !$0.isEmpty && tokens.contains($0) } ?? false }) { return byDigits }
        return cards.count == 1 ? cards.first : nil
    }

    public struct Pair: Hashable, Sendable {
        public let payment: Transaction
        public let card: Account?
        /// Gegenbuchung auf der Karte, sobald die Kartenrechnung die Zahlung zeigt.
        public let cardCredit: Transaction?
    }

    /// Jede Abbuchung höchstens einer Kartengutschrift zuordnen (gleicher Betrag, Karte bucht 5 Tage früher bis 25 Tage später).
    public static func pairs(transactions: [Transaction], accounts: [Account], institutions: [Institution]) -> [Pair] {
        let cardIDs = Set(accounts.filter { $0.type == .creditCard }.map(\.id))
        guard !cardIDs.isEmpty else { return [] }
        var credits = transactions.filter { isCardSideCredit($0, cardIDs: cardIDs) }
        var out: [Pair] = []
        for p in transactions.filter({ isBankSidePayment($0, cardIDs: cardIDs) }).sorted(by: { $0.bookingDate < $1.bookingDate }) {
            let card = card(for: p, accounts: accounts, institutions: institutions)
            let candidates = credits.enumerated().filter { _, c in
                (card == nil || c.accountID == card!.id) && c.amount.magnitude == p.amount.magnitude
                    && (-5...25).contains(p.bookingDate.days(until: c.bookingDate))
            }
            let best = candidates.min { abs(p.bookingDate.days(until: $0.element.bookingDate)) < abs(p.bookingDate.days(until: $1.element.bookingDate)) }
            if let best { credits.remove(at: best.offset) }
            out.append(Pair(payment: p, card: card ?? best.flatMap { b in accounts.first { $0.id == b.element.accountID } }, cardCredit: best?.element))
        }
        return out
    }

    /// Für Kontostände: Eine bezahlte, auf der Karte noch nicht sichtbare Zahlung senkt die Kartenschuld sofort.
    /// Erscheint die Zahlung auf der Kartenrechnung, entfällt die Spiegelung – nichts wird doppelt gezählt.
    public static func mirrors(transactions: [Transaction], accounts: [Account], institutions: [Institution]) -> [Transaction] {
        pairs(transactions: transactions, accounts: accounts, institutions: institutions).compactMap { pair in
            guard pair.cardCredit == nil, let card = pair.card else { return nil }
            return Transaction(accountID: card.id, bookingDate: pair.payment.bookingDate, amount: pair.payment.amount.magnitude,
                               counterparty: pair.payment.counterparty, purpose: "Zahlung vom Bankkonto (bis zur nächsten Kartenrechnung)",
                               kind: .creditCardSettlement, linkedAccountID: pair.payment.accountID, linkedTransactionID: pair.payment.id,
                               reviewStatus: .confirmed, confidence: .high)
        }
    }
}
