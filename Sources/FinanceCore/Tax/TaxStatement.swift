import Foundation

/// E-Steuerauszug nach eCH-0196 (Versionen 1.x und 2.x). Alle Steuerwerte und Erträge in CHF,
/// Beträge (`amount`, `balance`) in der angegebenen Währung. Dezimalwerte bleiben ungerundet wie im Dokument.
public struct TaxStatement: Hashable, Sendable {
    public var id: String
    public var taxPeriod: Int
    public var periodFrom: LocalDate?
    public var periodTo: LocalDate?
    public var creationDate: String
    public var canton: String?
    public var country: String?
    public var majorVersion: Int
    public var minorVersion: Int?
    public var institution: String
    public var clients: [Client]
    public var totalTaxValue: Decimal
    public var totalGrossRevenueA: Decimal
    public var totalGrossRevenueB: Decimal
    public var totalWithHoldingTaxClaim: Decimal
    public var bankAccounts: [BankAccount]
    public var bankTotals: Totals?
    public var liabilities: [BankAccount]
    public var liabilityTotals: Totals?
    public var expenses: [Expense]
    public var totalExpenses: Decimal?
    public var depots: [Depot]
    public var securityTotals: SecurityTotals?

    public struct Client: Hashable, Sendable {
        public var number: String
        public var firstName: String?
        public var lastName: String?
        public var name: String { [firstName, lastName].compactMap { $0 }.joined(separator: " ") }
    }

    public struct Totals: Hashable, Sendable {
        public var taxValue: Decimal
        public var grossRevenueA: Decimal
        public var grossRevenueB: Decimal
        public var withHoldingTaxClaim: Decimal
    }

    public struct SecurityTotals: Hashable, Sendable {
        public var base: Totals
        public var lumpSumTaxCredit: Decimal
        public var nonRecoverableTax: Decimal
        public var additionalWithHoldingTaxUSA: Decimal
    }

    public struct TaxValue: Hashable, Sendable {
        public var referenceDate: LocalDate?
        public var quantity: Decimal?
        public var unitPrice: Decimal?
        public var balanceCurrency: String?
        public var balance: Decimal?
        public var exchangeRate: Decimal?
        /// Steuerwert in CHF; nil = im Dokument als „nicht bestimmbar“ markiert.
        public var value: Decimal?
        public var undefined: Bool
    }

    public struct Payment: Hashable, Sendable {
        public var date: LocalDate?
        public var exDate: LocalDate?
        public var name: String?
        public var quantity: Decimal?
        public var amountCurrency: String?
        public var amountPerUnit: Decimal?
        public var amount: Decimal?
        public var exchangeRate: Decimal?
        /// Bruttoertrag mit Verrechnungssteuer (CHF).
        public var grossRevenueA: Decimal
        /// Bruttoertrag ohne Verrechnungssteuer (CHF).
        public var grossRevenueB: Decimal
        /// Verrechnungssteuer, die zurückgefordert werden kann (CHF).
        public var withHoldingTaxClaim: Decimal
        public var lumpSumTaxCredit: Bool
        public var lumpSumTaxCreditAmount: Decimal
        /// Nicht rückforderbare ausländische Quellensteuer (anrechenbar mit DA-1).
        public var nonRecoverableTaxAmount: Decimal
        public var additionalWithHoldingTaxUSA: Decimal
        public var gross: Decimal { grossRevenueA + grossRevenueB }
    }

    public struct BankAccount: Hashable, Sendable {
        public var iban: String?
        public var number: String?
        public var name: String
        public var currency: String
        public var taxValue: TaxValue?
        public var payments: [Payment]
        public var totals: Totals
    }

    public struct Expense: Hashable, Sendable {
        public var name: String
        public var referenceDate: LocalDate?
        public var amountCurrency: String?
        public var amount: Decimal?
        public var expenses: Decimal
        public var expenseType: Int?
    }

    public struct StockEntry: Hashable, Sendable {
        public var referenceDate: LocalDate?
        public var mutation: Bool
        public var name: String?
        public var quantity: Decimal
        public var unitPrice: Decimal?
        public var balanceCurrency: String?
    }

    public struct Security: Hashable, Sendable {
        public var positionID: String?
        public var valorNumber: String?
        public var isin: String?
        public var name: String
        public var currency: String
        public var country: String?
        public var category: String?
        public var type: String?
        public var quotationType: String?
        public var taxValue: TaxValue?
        public var payments: [Payment]
        public var stock: [StockEntry]
    }

    public struct Depot: Hashable, Sendable {
        public var number: String
        public var securities: [Security]
    }

    // MARK: Auswertungen

    public var allSecurities: [Security] { depots.flatMap(\.securities) }
    public var securityPayments: [(security: Security, payment: Payment)] {
        allSecurities.flatMap { s in s.payments.map { (s, $0) } }
    }
    public var bankPayments: [(account: BankAccount, payment: Payment)] {
        bankAccounts.flatMap { a in a.payments.map { (a, $0) } }
    }
    public var totalLumpSumTaxCredit: Decimal { securityTotals?.lumpSumTaxCredit ?? securityPayments.reduce(0) { $0 + $1.payment.lumpSumTaxCreditAmount } }
    public var totalNonRecoverableTax: Decimal { securityTotals?.nonRecoverableTax ?? securityPayments.reduce(0) { $0 + $1.payment.nonRecoverableTaxAmount } }
    public var totalAdditionalWithHoldingTaxUSA: Decimal { securityTotals?.additionalWithHoldingTaxUSA ?? securityPayments.reduce(0) { $0 + $1.payment.additionalWithHoldingTaxUSA } }
    public var totalLiabilities: Decimal { liabilityTotals?.taxValue ?? liabilities.reduce(0) { $0 + ($1.taxValue?.value ?? 0) } }
    public var totalDebtInterest: Decimal { liabilityTotals?.grossRevenueB ?? liabilities.reduce(0) { $0 + $1.totals.grossRevenueB } }
    public var clientName: String { clients.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ") }

    /// Netto gutgeschriebener Ertrag in CHF (ungefähr): brutto − Verrechnungssteuer − gesamte ausländische
    /// Quellensteuer (rückforderbar + anrechenbar) − zusätzlicher US-Rückbehalt.
    public static func netRevenue(_ p: Payment) -> Decimal {
        let foreign = p.lumpSumTaxCreditAmount > 0 ? p.lumpSumTaxCreditAmount : p.nonRecoverableTaxAmount
        return p.gross - p.withHoldingTaxClaim - foreign - p.additionalWithHoldingTaxUSA
    }
}
