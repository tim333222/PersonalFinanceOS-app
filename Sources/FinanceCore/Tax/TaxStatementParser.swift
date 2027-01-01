import Foundation

/// Liest das XML eines E-Steuerauszugs (eCH-0196). Tolerant: unbekannte Elemente/Attribute werden übergangen,
/// fehlende Pflichtwerte gelten als 0 – die Prüfung (`TaxStatementCheck`) meldet Unstimmigkeiten.
public enum TaxStatementParser {

    public enum ParseError: Error, LocalizedError {
        case notXML, notTaxStatement

        public var errorDescription: String? {
            switch self {
            case .notXML: return "Die Daten sind kein lesbares XML."
            case .notTaxStatement: return "Das XML ist kein E-Steuerauszug nach eCH-0196."
            }
        }
    }

    /// Einfacher Elementbaum (Namensraum-Präfixe entfernt).
    final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        let namespace: String?
        init(name: String, attributes: [String: String], namespace: String?) {
            self.name = name; self.attributes = attributes; self.namespace = namespace
        }
        func all(_ n: String) -> [Node] { children.filter { $0.name == n } }
        func first(_ n: String) -> Node? { children.first { $0.name == n } }
        subscript(_ key: String) -> String? {
            attributes[key].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    final class TreeBuilder: NSObject, XMLParserDelegate {
        var stack: [Node] = []
        var root: Node?
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            var attrs: [String: String] = [:]
            for (k, v) in attributeDict { attrs[k.split(separator: ":").last.map(String.init) ?? k] = v }
            let node = Node(name: local, attributes: attrs, namespace: namespaceURI)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }
    }

    static let posix = Locale(identifier: "en_US_POSIX")

    static func dec(_ s: String?) -> Decimal? {
        guard let s, !s.isEmpty else { return nil }
        return Decimal(string: s, locale: posix)
    }
    static func dec0(_ s: String?) -> Decimal { dec(s) ?? 0 }
    static func date(_ s: String?) -> LocalDate? {
        guard let s else { return nil }
        return LocalDate(iso: String(s.prefix(10)))
    }
    static func bool(_ s: String?) -> Bool { s == "1" || s?.lowercased() == "true" }

    /// Ist das ein E-Steuerauszug? Schnelle Prüfung ohne vollständiges Lesen.
    public static func looksLikeTaxStatement(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(4000), as: UTF8.self)
        return head.contains("taxStatement") && head.lowercased().contains("ech-0196")
    }

    public static func parse(_ data: Data) throws -> TaxStatement {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        let builder = TreeBuilder()
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else { throw ParseError.notXML }
        guard root.name == "taxStatement" else { throw ParseError.notTaxStatement }
        var major = 2
        if let ns = root.namespace?.lowercased(), let r = ns.range(of: #"ech-0196/(\d+)"#, options: .regularExpression) {
            major = Int(ns[r].split(separator: "/").last ?? "2") ?? 2
        } else if let ns = root.namespace, !ns.lowercased().contains("ech-0196") {
            throw ParseError.notTaxStatement
        }

        func totals(_ n: Node?) -> TaxStatement.Totals? {
            guard let n else { return nil }
            return .init(taxValue: dec0(n["totalTaxValue"]), grossRevenueA: dec0(n["totalGrossRevenueA"]),
                         grossRevenueB: dec0(n["totalGrossRevenueB"]), withHoldingTaxClaim: dec0(n["totalWithHoldingTaxClaim"]))
        }
        func taxValue(_ n: Node?) -> TaxStatement.TaxValue? {
            guard let n else { return nil }
            return .init(referenceDate: date(n["referenceDate"]), quantity: dec(n["quantity"]), unitPrice: dec(n["unitPrice"]),
                         balanceCurrency: n["balanceCurrency"], balance: dec(n["balance"]), exchangeRate: dec(n["exchangeRate"]),
                         value: bool(n["undefined"]) ? nil : dec(n["value"]), undefined: bool(n["undefined"]))
        }
        func payment(_ n: Node) -> TaxStatement.Payment {
            .init(date: date(n["paymentDate"]), exDate: date(n["exDate"]), name: n["name"], quantity: dec(n["quantity"]),
                  amountCurrency: n["amountCurrency"] ?? n["currency"], amountPerUnit: dec(n["amountPerUnit"]), amount: dec(n["amount"]),
                  exchangeRate: dec(n["exchangeRate"]), grossRevenueA: dec0(n["grossRevenueA"]), grossRevenueB: dec0(n["grossRevenueB"]),
                  withHoldingTaxClaim: dec0(n["withHoldingTaxClaim"]), lumpSumTaxCredit: bool(n["lumpSumTaxCredit"]),
                  lumpSumTaxCreditAmount: dec0(n["lumpSumTaxCreditAmount"]), nonRecoverableTaxAmount: dec0(n["nonRecoverableTaxAmount"]),
                  additionalWithHoldingTaxUSA: dec0(n["additionalWithHoldingTaxUSA"]))
        }
        func account(_ n: Node) -> TaxStatement.BankAccount {
            .init(iban: n["iban"].map(IBANUtil.normalize), number: n["bankAccountNumber"], name: n["bankAccountName"] ?? n["bankAccountNumber"] ?? "Konto",
                  currency: n["bankAccountCurrency"] ?? n["currency"] ?? "CHF", taxValue: taxValue(n.first("taxValue")),
                  payments: n.all("payment").map(payment), totals: totals(n) ?? .init(taxValue: 0, grossRevenueA: 0, grossRevenueB: 0, withHoldingTaxClaim: 0))
        }

        let bankList = root.first("listOfBankAccounts")
        let liabilityList = root.first("listOfLiabilities")
        let expenseList = root.first("listOfExpenses")
        let securityList = root.first("listOfSecurities")
        var securityTotals: TaxStatement.SecurityTotals?
        if let s = securityList, let base = totals(s) {
            let lump = root.first("listOfLumpSumTaxCredit")      // Version 1.x/2.0
            securityTotals = .init(base: base,
                                   lumpSumTaxCredit: dec(s["totalLumpSumTaxCredit"]) ?? dec0(lump?["totalLumpSumTaxCredit"]),
                                   nonRecoverableTax: dec(s["totalNonRecoverableTax"]) ?? dec0(lump?["totalNonRecoverableTax"]),
                                   additionalWithHoldingTaxUSA: dec(s["totalAdditionalWithHoldingTaxUSA"]) ?? dec0(lump?["totalAdditionalWithHoldingTaxUSA"]))
        }
        let depots: [TaxStatement.Depot] = (securityList?.all("depot") ?? []).map { d in
            .init(number: d["depotNumber"] ?? "Depot", securities: d.all("security").map { s in
                .init(positionID: s["positionId"], valorNumber: s["valorNumber"], isin: s["isin"]?.uppercased(),
                      name: s["securityName"] ?? s["isin"] ?? "Wertschrift", currency: s["currency"] ?? "CHF", country: s["country"],
                      category: s["securityCategory"], type: s["securityType"], quotationType: s["quotationType"],
                      taxValue: taxValue(s.first("taxValue")), payments: s.all("payment").map(payment),
                      stock: s.all("stock").map { st in
                          .init(referenceDate: date(st["referenceDate"]), mutation: bool(st["mutation"]), name: st["name"],
                                quantity: dec0(st["quantity"]), unitPrice: dec(st["unitPrice"]), balanceCurrency: st["balanceCurrency"])
                      })
            })
        }
        let expenses: [TaxStatement.Expense] = (expenseList?.all("expense") ?? []).map { e in
            .init(name: e["name"] ?? "Spesen", referenceDate: date(e["referenceDate"]), amountCurrency: e["amountCurrency"],
                  amount: dec(e["amount"]), expenses: dec0(e["expenses"]), expenseType: e["expenseType"].flatMap { Int($0) })
        }
        let institution = root.first("institution")
        return TaxStatement(
            id: root["id"] ?? "", taxPeriod: root["taxPeriod"].flatMap { Int($0.prefix(4)) } ?? (date(root["periodTo"])?.year ?? 0),
            periodFrom: date(root["periodFrom"]), periodTo: date(root["periodTo"]), creationDate: root["creationDate"] ?? "",
            canton: root["canton"], country: root["country"], majorVersion: major, minorVersion: root["minorVersion"].flatMap { Int($0) },
            institution: institution?["name"] ?? "Finanzinstitut",
            clients: root.all("client").map { .init(number: $0["clientNumber"] ?? "", firstName: $0["firstName"], lastName: $0["lastName"]) },
            totalTaxValue: dec0(root["totalTaxValue"]), totalGrossRevenueA: dec0(root["totalGrossRevenueA"]),
            totalGrossRevenueB: dec0(root["totalGrossRevenueB"]), totalWithHoldingTaxClaim: dec0(root["totalWithHoldingTaxClaim"]),
            bankAccounts: (bankList?.all("bankAccount") ?? []).map(account), bankTotals: totals(bankList),
            liabilities: (liabilityList?.all("liabilityAccount") ?? []).map(account), liabilityTotals: totals(liabilityList),
            expenses: expenses, totalExpenses: dec(expenseList?["totalExpenses"]),
            depots: depots, securityTotals: securityTotals)
    }
}

/// Prüft einen E-Steuerauszug in sich: Summen, Bestände, Umrechnungen, Verrechnungssteuer.
/// Die Bank rundet erst nach dem Summieren (Totale unter 100 mit 3 Nachkommastellen) – verglichen wird mit Toleranz.
public enum TaxStatementCheck {

    public struct Finding: Hashable, Sendable {
        public enum Level: Sendable { case info, warning }
        public let level: Level
        public let text: String
    }

    static func close(_ a: Decimal, _ b: Decimal, tolerance: Decimal = Decimal(string: "0.02")!) -> Bool {
        let d = a - b
        return (d < 0 ? -d : d) <= tolerance
    }

    public static func check(_ t: TaxStatement) -> [Finding] {
        var out: [Finding] = []
        func warn(_ s: String) { out.append(.init(level: .warning, text: s)) }
        let fmt: (Decimal) -> String = { MoneyFormat.string($0) }

        // Wertschriften: Summe der Steuerwerte und Erträge = Total der Liste
        if let totals = t.securityTotals {
            let values = t.allSecurities.compactMap { $0.taxValue?.value }.reduce(Decimal(0), +)
            if !close(values, totals.base.taxValue, tolerance: Decimal(string: "0.05")!) {
                warn("Wertschriften: Summe der Steuerwerte \(fmt(values)) ≠ Total \(fmt(totals.base.taxValue)).")
            }
            let a = t.securityPayments.reduce(Decimal(0)) { $0 + $1.payment.grossRevenueA }
            let b = t.securityPayments.reduce(Decimal(0)) { $0 + $1.payment.grossRevenueB }
            if !close(a, totals.base.grossRevenueA, tolerance: Decimal(string: "0.05")!) { warn("Wertschriften: Erträge mit Verrechnungssteuer \(fmt(a)) ≠ Total \(fmt(totals.base.grossRevenueA)).") }
            if !close(b, totals.base.grossRevenueB, tolerance: Decimal(string: "0.05")!) { warn("Wertschriften: Erträge ohne Verrechnungssteuer \(fmt(b)) ≠ Total \(fmt(totals.base.grossRevenueB)).") }
        }
        // Konten
        if let totals = t.bankTotals {
            let values = t.bankAccounts.compactMap { $0.taxValue?.value }.reduce(Decimal(0), +)
            if !close(values, totals.taxValue, tolerance: Decimal(string: "0.05")!) {
                warn("Konten: Summe der Saldi \(fmt(values)) ≠ Total \(fmt(totals.taxValue)).")
            }
        }
        // Gesamttotal = Konten + Wertschriften
        let subtotal = (t.bankTotals?.taxValue ?? 0) + (t.securityTotals?.base.taxValue ?? 0)
        if (t.bankTotals != nil || t.securityTotals != nil) && !close(subtotal, t.totalTaxValue, tolerance: Decimal(string: "0.05")!) {
            warn("Gesamtsteuerwert \(fmt(t.totalTaxValue)) ≠ Konten + Wertschriften \(fmt(subtotal)).")
        }
        // Bestände: Anfang + Veränderungen = Bestand per Stichtag
        for s in t.allSecurities {
            guard !s.stock.isEmpty else { continue }
            let computed = s.stock.reduce(Decimal(0)) { $0 + $1.quantity }
            let closing = s.taxValue?.quantity ?? 0
            if computed != closing {
                warn("\(s.name): Bestand laut Veränderungen \(fmt(computed)) ≠ Bestand per Stichtag \(fmt(closing)).")
            }
        }
        // Umrechnung Ertrag × Kurs ≈ Bruttoertrag (Kursliste kann leicht abweichen)
        for (s, p) in t.securityPayments {
            guard let amount = p.amount, let rate = p.exchangeRate, amount > 0, p.gross > 0 else { continue }
            let expected = amount * rate
            let diff = expected - p.gross
            if (diff < 0 ? -diff : diff) > max(Decimal(string: "0.05")!, p.gross * Decimal(string: "0.02")!) {
                out.append(.init(level: .info, text: "\(s.name) \(p.date?.swissFormatted ?? ""): Ertrag \(fmt(amount)) \(p.amountCurrency ?? "") × Kurs ergibt \(fmt(expected)), ausgewiesen \(fmt(p.gross)) (Kursliste der ESTV)."))
            }
        }
        // Verrechnungssteuer: 35 % der Erträge mit VST
        for (s, p) in t.securityPayments where p.grossRevenueA > 0 {
            let expected = p.grossRevenueA * Decimal(string: "0.35")!
            if !close(expected, p.withHoldingTaxClaim, tolerance: max(Decimal(string: "0.05")!, expected * Decimal(string: "0.01")!)) {
                out.append(.init(level: .info, text: "\(s.name): Verrechnungssteuer \(fmt(p.withHoldingTaxClaim)) statt 35 % von \(fmt(p.grossRevenueA))."))
            }
        }
        return out
    }
}
