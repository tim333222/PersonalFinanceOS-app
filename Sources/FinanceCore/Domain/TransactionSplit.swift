import Foundation

/// Teil einer aufgeteilten Buchung (z. B. eine E-Banking-Sammelzahlung: Miete + Krankenkasse + Steuern).
public struct TransactionSplit: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    /// Vorzeichen wie die Buchung (Ausgaben negativ).
    public var amount: Money
    public var kind: TransactionKind
    public var categoryID: String?
    public var note: String

    public init(id: UUID = UUID(), amount: Money, kind: TransactionKind, categoryID: String? = nil, note: String = "") {
        self.id = id
        self.amount = amount
        self.kind = kind
        self.categoryID = categoryID
        self.note = note
    }

    enum CodingKeys: String, CodingKey { case id, amount, kind, categoryID, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        amount = try c.decode(Money.self, forKey: .amount)
        kind = (try? c.decodeIfPresent(TransactionKind.self, forKey: .kind)) ?? nil ?? .expense
        categoryID = try c.decodeIfPresent(String.self, forKey: .categoryID)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

/// Aufgeteilte Buchungen für Auswertungen in ihre Teile zerlegen. Kontostände rechnen weiter mit der ganzen Buchung.
public enum TransactionSplitter {

    /// Arten, die ein Teil haben darf: alles, was im Budget oder beim Sparen zählt.
    public static let allowedKinds: [TransactionKind] = [.expense, .income, .refund, .pillar3aContribution, .investmentTransfer,
                                                        .internalTransfer, .tax, .personalAdvance, .personalAdvanceRepaid]

    /// Fehlender (positiv: noch zu verteilender) Betrag; Vorzeichen wie die Buchung.
    public static func remainder(of t: Transaction, splits: [TransactionSplit]) -> Money {
        let used = splits.reduce(Int64(0)) { $0 + ($1.amount.currency == t.amount.currency ? $1.amount.minorUnits : 0) }
        return Money(minorUnits: t.amount.minorUnits - used, currency: t.amount.currency)
    }

    /// Stimmen die Teile? Mindestens zwei, gleiche Währung und Richtung wie die Buchung, keine Nullbeträge, Summe exakt.
    public static func validate(_ t: Transaction, splits: [TransactionSplit]) -> String? {
        if splits.count < 2 { return "Mindestens zwei Teile nötig." }
        if splits.contains(where: { $0.amount.currency != t.amount.currency }) { return "Alle Teile in \(t.amount.currency)." }
        if splits.contains(where: { $0.amount.isZero }) { return "Ein Teil hat keinen Betrag." }
        if splits.contains(where: { $0.amount.isNegative != t.amount.isNegative }) { return "Alle Teile in derselben Richtung wie die Buchung." }
        let rest = remainder(of: t, splits: splits)
        if !rest.isZero { return "Es fehlen noch \(rest.magnitude.formatted()) – die Teile müssen zusammen \(t.amount.magnitude.formatted()) ergeben." }
        return nil
    }

    public static func isValid(_ t: Transaction) -> Bool {
        guard let s = t.splits else { return false }
        return validate(t, splits: s) == nil
    }

    /// Ganze Buchung → Teile (je eine Buchung mit eigener Kennung, Art und Kategorie). Ungültige Aufteilungen bleiben ganz.
    public static func expand(_ transactions: [Transaction]) -> [Transaction] {
        guard transactions.contains(where: { $0.splits?.isEmpty == false }) else { return transactions }
        return transactions.flatMap { t -> [Transaction] in
            guard isValid(t), let splits = t.splits else { return [t] }
            return splits.map { s in
                var part = t
                part.id = s.id
                part.amount = s.amount
                part.kind = s.kind
                part.categoryID = s.categoryID
                part.originalAmount = nil
                part.splits = nil
                if !s.note.isEmpty { part.purpose = s.note }
                // Verknüpfung zur Gegenbuchung nur für Umbuchungsarten behalten
                if !(s.kind == t.kind && [.pillar3aContribution, .investmentTransfer, .internalTransfer].contains(s.kind)) {
                    part.linkedTransactionID = nil
                }
                return part
            }
        }
    }

    /// Teil-Kennung → ursprüngliche Buchung.
    public static func parentIndex(_ transactions: [Transaction]) -> [UUID: UUID] {
        var map: [UUID: UUID] = [:]
        for t in transactions where isValid(t) { for s in t.splits ?? [] { map[s.id] = t.id } }
        return map
    }

    /// Gleichmässige Aufteilung in `count` Teile (Rappen-genau, Rest im ersten Teil) – Startpunkt im Editor.
    public static func evenParts(of t: Transaction, count: Int, kind: TransactionKind? = nil) -> [TransactionSplit] {
        let n = max(2, count)
        let parts = t.amount.allocate(weights: Array(repeating: Decimal(1), count: n))
        return parts.map { TransactionSplit(amount: $0, kind: kind ?? (t.kind == .unclassified ? .expense : t.kind), categoryID: nil) }
    }
}
