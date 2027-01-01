import Foundation

/// Was die App aus einem E-Steuerauszug übernimmt: Erträge als Buchungen (ohne Doppelte), Positionen per Stichtag
/// und den Abgleich mit dem Depot in der App.
public enum TaxStatementImport {

    public struct Income: Hashable, Sendable {
        public var record: ParsedRecord
        public var isDividend: Bool
        public var gross: Decimal
        public var net: Decimal
    }

    static func round2(_ v: Decimal) -> Decimal {
        var x = v
        var r = Decimal()
        NSDecimalRound(&r, &x, 2, .plain)
        return r
    }

    /// Dividenden, Ausschüttungen und Zinsen als Buchungen (Nettobetrag in CHF, Datum der Zahlung).
    /// Bereits vorhandene Buchungen (z. B. aus dem Kontoauszug der Bank) werden erkannt: ±7 Tage, Betrag ±3 % –
    /// der Steuerauszug rechnet mit dem Kurs der ESTV-Kursliste, die Bank mit ihrem eigenen.
    public static func incomes(_ t: TaxStatement, existing: [Transaction], accountIDs: Set<UUID>) -> (incomes: [Income], duplicates: Int) {
        var out: [Income] = []
        var duplicates = 0
        var row = 0
        func add(date: LocalDate?, name: String, payment p: TaxStatement.Payment, dividend: Bool, isin: String?) {
            guard let date, p.gross > 0 else { return }
            let net = round2(TaxStatement.netRevenue(p))
            guard net > 0 else { return }
            let tolerance = max(Decimal(string: "0.10")!, net * Decimal(string: "0.03")!)
            let match = existing.contains { e in
                accountIDs.contains(e.accountID) && e.amount.isPositive && abs(e.bookingDate.days(until: date)) <= 7
                    && abs((e.amount.decimalValue - net).doubleValue) <= tolerance.doubleValue
            }
            if match { duplicates += 1; return }
            row += 1
            var details = ["brutto CHF \(MoneyFormat.string(round2(p.gross)))"]
            if p.withHoldingTaxClaim > 0 { details.append("Verrechnungssteuer CHF \(MoneyFormat.string(round2(p.withHoldingTaxClaim))) (zurückforderbar)") }
            let foreign = p.lumpSumTaxCreditAmount > 0 ? p.lumpSumTaxCreditAmount : p.nonRecoverableTaxAmount
            if foreign > 0 { details.append("ausländische Quellensteuer CHF \(MoneyFormat.string(round2(foreign)))") }
            if p.additionalWithHoldingTaxUSA > 0 { details.append("US-Rückbehalt CHF \(MoneyFormat.string(round2(p.additionalWithHoldingTaxUSA)))") }
            let label = dividend ? "Dividende" : "Zins"
            let record = ParsedRecord(rowNumber: row, bookingDate: date, amount: net, currency: "CHF",
                                      counterparty: name, purpose: "\(label) \(name) – " + details.joined(separator: ", ") + " · gemäss E-Steuerauszug",
                                      reference: "etax:\(t.id):\(isin ?? name):\(date.iso):\(row)",
                                      raw: ["E-Steuerauszug": "\(t.id) \(date.iso) \(name) \(p.amount.map { MoneyFormat.string($0) } ?? "") \(p.amountCurrency ?? "")"])
            out.append(Income(record: record, isDividend: dividend, gross: p.gross, net: net))
        }
        for (s, p) in t.securityPayments { add(date: p.date ?? p.exDate, name: s.name, payment: p, dividend: true, isin: s.isin) }
        for (a, p) in t.bankPayments { add(date: p.date, name: p.name ?? a.name, payment: p, dividend: false, isin: a.iban ?? a.number) }
        return (out, duplicates)
    }

    /// Positionen per Stichtag (Steuerwert in CHF).
    public static func positions(_ t: TaxStatement) -> [PositionRecord] {
        t.allSecurities.compactMap { s in
            guard let tv = s.taxValue, let q = tv.quantity, q != 0 else { return nil }
            return PositionRecord(name: s.name, isin: s.isin, symbol: nil, quantity: q, price: tv.unitPrice, marketValue: tv.value,
                                  costBasis: nil, currency: tv.balanceCurrency ?? s.currency, valueCurrency: "CHF",
                                  assetClassHint: s.category == "FUND" ? .fund : (s.category == "BOND" ? .bond : nil))
        }
    }

    public struct DepotComparison: Hashable, Sendable {
        public var matching: [String] = []
        public var differences: [String] = []
        public var onlyInStatement: [String] = []
        public var onlyInApp: [String] = []
        public var isConsistent: Bool { differences.isEmpty && onlyInStatement.isEmpty && onlyInApp.isEmpty }
    }

    /// Stückzahlen je Wertschrift: Steuerauszug gegen den Bestand in der App (per ISIN, sonst Name).
    public static func compare(_ t: TaxStatement, app: [(name: String, isin: String?, quantity: Decimal)]) -> DepotComparison {
        var result = DepotComparison()
        func key(_ isin: String?, _ name: String) -> String { isin?.uppercased() ?? TextNormalizer.normalize(name) }
        var appByKey: [String: (name: String, quantity: Decimal)] = [:]
        for p in app where p.quantity != 0 { appByKey[key(p.isin, p.name), default: (p.name, 0)].quantity += p.quantity }
        var seen = Set<String>()
        for s in t.allSecurities {
            guard let q = s.taxValue?.quantity, q != 0 else { continue }
            let k = key(s.isin, s.name)
            seen.insert(k)
            if let a = appByKey[k] {
                if a.quantity == q { result.matching.append("\(s.name) \(MoneyFormat.string(q, fractionDigits: 0))") }
                else { result.differences.append("\(s.name): Steuerauszug \(quantity(q)), App \(quantity(a.quantity))") }
            } else {
                result.onlyInStatement.append("\(s.name) (\(quantity(q)) Stk.)")
            }
        }
        for (k, a) in appByKey where !seen.contains(k) { result.onlyInApp.append("\(a.name) (\(quantity(a.quantity)) Stk.)") }
        result.onlyInApp.sort()
        return result
    }

    static func quantity(_ q: Decimal) -> String {
        let s = MoneyFormat.string(q, fractionDigits: 4)
        var t = s
        while t.contains(".") && (t.hasSuffix("0") || t.hasSuffix(".")) { t.removeLast() }
        return t
    }

    /// Kurze Zusammenfassung für den Importbericht.
    public static func summary(_ t: TaxStatement) -> [String] {
        var out = ["E-Steuerauszug \(t.taxPeriod) von \(t.institution): Steuerwert CHF \(MoneyFormat.string(t.totalTaxValue))"
                   + (t.canton.map { " (Kanton \($0))" } ?? "") + "."]
        let gross = t.totalGrossRevenueA + t.totalGrossRevenueB
        if gross > 0 {
            out.append("Erträge brutto CHF \(MoneyFormat.string(gross)) – davon mit Verrechnungssteuer CHF \(MoneyFormat.string(t.totalGrossRevenueA)); zurückfordern: CHF \(MoneyFormat.string(t.totalWithHoldingTaxClaim)).")
        }
        if t.totalNonRecoverableTax > 0 {
            out.append("Ausländische Quellensteuer anrechenbar (DA-1): CHF \(MoneyFormat.string(t.totalNonRecoverableTax))" + (t.totalNonRecoverableTax <= 100 ? " – unter CHF 100, Anrechnung erst darüber möglich." : "."))
        }
        if t.totalAdditionalWithHoldingTaxUSA > 0 { out.append("Zusätzlicher Steuerrückbehalt USA: CHF \(MoneyFormat.string(t.totalAdditionalWithHoldingTaxUSA)).") }
        let expenses = t.totalExpenses ?? t.expenses.reduce(0) { $0 + $1.expenses }
        if expenses > 0 { out.append("Spesen (z. B. Depotgebühren): CHF \(MoneyFormat.string(expenses)).") }
        if t.totalLiabilities > 0 { out.append("Schulden CHF \(MoneyFormat.string(t.totalLiabilities)), Schuldzinsen CHF \(MoneyFormat.string(t.totalDebtInterest)).") }
        return out
    }
}
