import XCTest
@testable import FinanceCore

/// Version 2.1 – Anforderung des Auftraggebers (01.01.2027): „Alle Auszüge komplett richtig einlesen … eTax von Saxo …
/// lieber ein paar Minuten und dafür fehlerfrei“ sowie „je nach Wohnort (Aarau) mit jeder Einnahme eine Steuerprognose“.
/// Alle Testdaten sind erfunden.
final class PDF417MacroTests: XCTestCase {
    // Erzeugt mit einem Macro-PDF417-Encoder (Bytemodus 901, Steuerblock 928, Dateiname/Anzahl 923, Ende 922)
    // aus zlib(XML) in zwei Segmenten; am Ende vier Attrappen-Fehlerkorrekturcodewörter.
    let seg0 = [133, 901, 202, 476, 410, 340, 862, 327, 91, 197, 255, 369, 18, 84, 142, 525, 199, 124, 832, 478, 797, 382, 259, 887, 357, 354, 258, 194, 764, 104, 834, 2, 92, 608, 581, 41, 245, 28, 482, 404, 412, 142, 404, 728, 524, 69, 338, 292, 232, 284, 217, 717, 91, 884, 342, 101, 143, 153, 655, 825, 98, 577, 213, 869, 245, 70, 711, 406, 123, 150, 881, 733, 237, 591, 151, 227, 497, 359, 275, 806, 563, 721, 13, 657, 842, 284, 37, 33, 226, 571, 38, 314, 231, 535, 865, 28, 233, 34, 177, 61, 622, 218, 249, 132, 436, 799, 33, 254, 174, 68, 205, 928, 111, 100, 197, 226, 194, 164, 923, 0, 67, 840, 244, 277, 863, 842, 2, 181, 63, 59, 923, 1, 12, 111, 222, 333, 444]
    let seg1 = [134, 901, 39, 29, 504, 411, 605, 174, 98, 435, 889, 605, 194, 670, 295, 445, 563, 179, 45, 121, 527, 260, 46, 719, 536, 610, 205, 63, 861, 55, 314, 30, 41, 349, 173, 666, 109, 135, 241, 284, 400, 890, 49, 397, 582, 766, 557, 138, 35, 685, 625, 266, 106, 768, 881, 510, 723, 55, 261, 391, 694, 436, 67, 359, 246, 670, 187, 312, 52, 238, 259, 543, 144, 269, 874, 211, 67, 122, 205, 56, 629, 461, 90, 796, 645, 739, 702, 395, 174, 371, 760, 776, 357, 129, 611, 462, 315, 227, 387, 655, 190, 1, 415, 897, 251, 585, 633, 8, 254, 118, 131, 928, 111, 101, 197, 226, 194, 164, 923, 0, 67, 840, 244, 277, 863, 842, 2, 181, 63, 59, 923, 1, 12, 922, 111, 222, 333, 444]
    let expectedHex = "78da6d90c14ec3301044effd0acbf7c48e5b4a8b925425529b238250b89a74452c12bb8a374d3e9f756911072c4bd6bef18ec79b6ea6ae6567e8bd7136e3492c39035bbba3b19f197fad76d18a6ff2598a7a7a418dd08145462dd667bc413c3d08318e630c7513d78db808028a3292c97a291467e698f1a294abc5fafe5dfeae44cd174aaa259d0967e4fd04bd71743540ce4e976ad7bbee87901bed1bafdc95262a0aedb5b618b26ff764e550b7959e0eba1d80be436fc5525ef9be77de3fc319ec00db20fe2f3d663c2837e9cd6053ba360c848c8b561b4a358fef48ef8c75fde1363ba5789e1aebd1e0804498d51d65a8c0e387b65f5ce4a9f83bc67cf60d08fe7683"

    func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    func testDecodesMacroSegments() throws {
        let a = try XCTUnwrap(PDF417Macro.decode(codewords: seg0))
        let b = try XCTUnwrap(PDF417Macro.decode(codewords: seg1))
        XCTAssertEqual(a.index, 0)
        XCTAssertEqual(b.index, 1)
        XCTAssertEqual(a.fileID, [197, 226, 194, 164])
        XCTAssertEqual(a.fileName, "CH08497X20261231", "Dateiname im Textmodus (Gross/Ziffern)")
        XCTAssertEqual(a.segmentCount, 2)
        XCTAssertFalse(a.isLast)
        XCTAssertTrue(b.isLast)
        XCTAssertEqual(a.data.count, 130)
        // Reihenfolge im PDF egal (Bankdokumente drucken sie oft umgekehrt), ein doppelt gelesenes Segment schadet nicht
        XCTAssertEqual(hex(try PDF417Macro.assemble([b, a, b])), expectedHex)
    }

    func testMissingOrForeignSegmentsAreRejected() throws {
        let a = try XCTUnwrap(PDF417Macro.decode(codewords: seg0))
        var b = try XCTUnwrap(PDF417Macro.decode(codewords: seg1))
        XCTAssertThrowsError(try PDF417Macro.assemble([b])) { XCTAssertEqual($0 as? PDF417Macro.AssemblyError, .missing(0)) }
        b.fileID = [1, 2, 3]
        XCTAssertThrowsError(try PDF417Macro.assemble([a, b])) { XCTAssertEqual($0 as? PDF417Macro.AssemblyError, .mixedFiles) }
    }

    func testCodewordByteOrderIsDetected() throws {
        func data(_ cw: [Int], bigEndian: Bool) -> Data {
            Data(cw.flatMap { v -> [UInt8] in bigEndian ? [UInt8(v >> 8), UInt8(v & 0xFF)] : [UInt8(v & 0xFF), UInt8(v >> 8)] })
        }
        XCTAssertEqual(PDF417Macro.codewords(fromPayload: data(seg0, bigEndian: true)), seg0)
        XCTAssertEqual(PDF417Macro.codewords(fromPayload: data(seg0, bigEndian: false)), seg0)
    }

    func testByteModeSixAndNumeric() {
        // 924: 6 Bytes „ABCDEF“ als 5 Codewörter (Basis 900); 902: Zahl 123 → führende 1 entfällt
        var v: UInt64 = 0
        for c in Array("ABCDEF".utf8) { v = v << 8 | UInt64(c) }
        var five: [Int] = []
        for _ in 0..<5 { five.insert(Int(v % 900), at: 0); v /= 900 }
        let cw = [1 + 1 + 5 + 1 + 2] + [924] + five + [902, 1, 223]   // 1123 = 1 × 900 + 223
        let s = PDF417Macro.decode(codewords: cw)
        XCTAssertEqual(s.map { String(decoding: $0.data, as: UTF8.self) }, "ABCDEF123")
        XCTAssertNil(s?.index, "kein Macro-Symbol")
    }
}

final class TaxStatementTests: XCTestCase {
    /// Erfundener Auszug im Aufbau eines Schweizer Brokers (Saxo-ähnlich): CHF- und USD-Konto, eine Schweizer Aktie
    /// mit Verrechnungssteuer, eine US-Aktie mit Quellensteuer (DA-1), Depotgebühr.
    static let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <taxStatement xmlns="http://www.ech.ch/xmlns/eCH-0196/2" id="CH08497000000001234520261231" creationDate="2027-02-20T10:00:00"
      taxPeriod="2026" periodFrom="2026-01-01" periodTo="2026-12-31" country="CH" canton="AG" totalTaxValue="1768.38"
      totalGrossRevenueA="8.80" totalGrossRevenueB="1.10" totalWithHoldingTaxClaim="3.080" minorVersion="22">
      <institution name="Testbank (Schweiz) AG"/>
      <client clientNumber="12345" firstName="Max" lastName="Muster"/>
      <listOfBankAccounts totalTaxValue="800.00" totalGrossRevenueA="0.000" totalGrossRevenueB="0.000" totalWithHoldingTaxClaim="0.000">
        <bankAccount iban="CH93 0076 2011 6238 5295 7" bankAccountNumber="80000/12345" bankAccountName="Hauptkonto CHF" bankAccountCountry="CH"
          bankAccountCurrency="CHF" totalTaxValue="800.00" totalGrossRevenueA="0" totalGrossRevenueB="0" totalWithHoldingTaxClaim="0">
          <taxValue referenceDate="2026-12-31" balanceCurrency="CHF" balance="800.00" exchangeRate="1" value="800.00"/>
        </bankAccount>
      </listOfBankAccounts>
      <listOfExpenses totalExpenses="12.00">
        <expense name="Depotgebühr" amountCurrency="CHF" amount="12.00" expenses="12.00" expenseType="22"/>
      </listOfExpenses>
      <listOfSecurities totalTaxValue="968.38" totalGrossRevenueA="8.80" totalGrossRevenueB="1.10" totalWithHoldingTaxClaim="3.080"
        totalLumpSumTaxCredit="0.165" totalNonRecoverableTax="0.165" totalAdditionalWithHoldingTaxUSA="0.000"
        totalGrossRevenueIUP="0.000" totalGrossRevenueConversion="0.000">
        <depot depotNumber="80000/12345">
          <security positionId="1" valorNumber="3886335" isin="CH0038863350" country="CH" currency="CHF" quotationType="PIECE"
            securityCategory="SHARE" securityName="Nestle SA">
            <taxValue referenceDate="2026-12-31" quotationType="PIECE" quantity="2" balanceCurrency="CHF" unitPrice="86.96" exchangeRate="1" value="173.92"/>
            <payment paymentDate="2026-04-22" exDate="2026-04-18" name="Dividende" quotationType="PIECE" quantity="2" amountCurrency="CHF"
              amountPerUnit="3.10" amount="6.20" exchangeRate="1" grossRevenueA="6.20" grossRevenueB="0" withHoldingTaxClaim="2.17"/>
            <stock referenceDate="2026-01-01" mutation="0" quotationType="PIECE" quantity="2" balanceCurrency="CHF"/>
          </security>
          <security positionId="2" isin="CH0432492467" country="CH" currency="CHF" quotationType="PIECE" securityCategory="SHARE" securityName="Alcon Inc.">
            <taxValue referenceDate="2026-12-31" quotationType="PIECE" quantity="5" balanceCurrency="CHF" unitPrice="67.04" exchangeRate="1" value="335.20"/>
            <payment paymentDate="2026-05-14" name="Dividende" quotationType="PIECE" quantity="5" amountCurrency="CHF" amount="2.60"
              exchangeRate="1" grossRevenueA="2.60" grossRevenueB="0" withHoldingTaxClaim="0.91"/>
            <stock referenceDate="2026-03-02" mutation="1" name="Kauf" quotationType="PIECE" quantity="5" balanceCurrency="CHF" unitPrice="64.40"/>
          </security>
          <security positionId="3" isin="US67066G1040" country="US" currency="USD" quotationType="PIECE" securityCategory="SHARE" securityName="NVIDIA Corp.">
            <taxValue referenceDate="2026-12-31" quotationType="PIECE" quantity="3" balanceCurrency="USD" unitPrice="175.40" exchangeRate="0.87448" value="459.26"/>
            <payment paymentDate="2026-06-27" name="Dividend" quotationType="PIECE" quantity="3" amountCurrency="USD" amount="1.26"
              exchangeRate="0.873" grossRevenueA="0" grossRevenueB="1.10" withHoldingTaxClaim="0" lumpSumTaxCredit="1"
              lumpSumTaxCreditPercent="15" lumpSumTaxCreditAmount="0.165" nonRecoverableTaxPercent="15" nonRecoverableTaxAmount="0.165"
              additionalWithHoldingTaxUSA="0"/>
            <stock referenceDate="2026-01-01" mutation="0" quotationType="PIECE" quantity="1" balanceCurrency="USD"/>
            <stock referenceDate="2026-08-11" mutation="1" name="Kauf" quotationType="PIECE" quantity="2" balanceCurrency="USD" unitPrice="165.76"/>
          </security>
        </depot>
      </listOfSecurities>
    </taxStatement>
    """

    func testParsesStatement() throws {
        let t = try TaxStatementParser.parse(Data(Self.xml.utf8))
        XCTAssertEqual(t.taxPeriod, 2026)
        XCTAssertEqual(t.canton, "AG")
        XCTAssertEqual(t.majorVersion, 2)
        XCTAssertEqual(t.minorVersion, 22)
        XCTAssertEqual(t.institution, "Testbank (Schweiz) AG")
        XCTAssertEqual(t.clientName, "Max Muster")
        XCTAssertEqual(t.bankAccounts.first?.iban, "CH9300762011623852957")
        XCTAssertEqual(t.bankAccounts.first?.taxValue?.value, 800)
        XCTAssertEqual(t.allSecurities.count, 3)
        XCTAssertEqual(t.allSecurities.first { $0.isin == "US67066G1040" }?.taxValue?.quantity, 3)
        XCTAssertEqual(t.totalTaxValue, Decimal(string: "1768.38"))
        XCTAssertEqual(t.totalWithHoldingTaxClaim, Decimal(string: "3.08"))
        XCTAssertEqual(t.totalNonRecoverableTax, Decimal(string: "0.165"))
        XCTAssertEqual(t.expenses.first?.expenseType, 22)
        let nestle = try XCTUnwrap(t.securityPayments.first { $0.security.isin == "CH0038863350" })
        XCTAssertEqual(TaxStatement.netRevenue(nestle.payment), Decimal(string: "4.03"), "6.20 brutto − 35 % VST")
        let nvidia = try XCTUnwrap(t.securityPayments.first { $0.security.isin == "US67066G1040" })
        XCTAssertEqual(TaxStatement.netRevenue(nvidia.payment), Decimal(string: "0.935"), "1.10 − 15 % US-Quellensteuer")
    }

    func testConsistentStatementHasNoWarnings() throws {
        let t = try TaxStatementParser.parse(Data(Self.xml.utf8))
        XCTAssertEqual(TaxStatementCheck.check(t).filter { $0.level == .warning }.map(\.text), [])
    }

    func testInconsistenciesAreReported() throws {
        let broken = Self.xml.replacingOccurrences(of: #"quantity="3" balanceCurrency="USD" unitPrice="175.40""#,
                                                   with: #"quantity="4" balanceCurrency="USD" unitPrice="175.40""#)
            .replacingOccurrences(of: #"totalTaxValue="968.38""#, with: #"totalTaxValue="990.00""#)
        let t = try TaxStatementParser.parse(Data(broken.utf8))
        let warnings = TaxStatementCheck.check(t).filter { $0.level == .warning }.map(\.text)
        XCTAssertTrue(warnings.contains { $0.hasPrefix("NVIDIA Corp.: Bestand") }, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.hasPrefix("Wertschriften: Summe der Steuerwerte") }, "\(warnings)")
    }

    func testRejectsOtherXML() {
        XCTAssertThrowsError(try TaxStatementParser.parse(Data("<camt><x/></camt>".utf8)))
        XCTAssertFalse(TaxStatementParser.looksLikeTaxStatement(Data("<camt/>".utf8)))
        XCTAssertTrue(TaxStatementParser.looksLikeTaxStatement(Data(Self.xml.utf8)))
    }
}

/// Steuertarife Aargau und Bund gegen die amtlichen Prüfwerte (ag.ch-Tarif 2025/2026, Abstimmungsbroschüre 2027,
/// DBG Art. 36 mit Verordnung kalte Progression 2026/2027).
final class SwissTaxTests: XCTestCase {
    func d(_ s: String) -> Decimal { Decimal(string: s)! }

    func testCantonTariff2026MatchesOfficialTable() {
        let a: [(Decimal, Decimal)] = [(10_000, 76), (50_000, 2_384), (100_000, 6_938), (150_000, 11_887), (200_000, 17_005), (500_000, 49_242), (505_000, 49_792), (220_000, 19_105)]
        for (income, tax) in a { XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(income, year: 2026, tariffB: false), tax, "A \(income)") }
        let b: [(Decimal, Decimal)] = [(10_000, 14), (50_000, 1_278), (100_000, 4_768), (150_000, 9_126), (200_000, 13_876), (500_000, 44_511), (505_000, 45_036)]
        for (income, tax) in b { XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(income, year: 2026, tariffB: true), tax, "B \(income)") }
    }

    func testCantonTariff2027() {
        XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(100_000, year: 2027, tariffB: false), 6_797)
        XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(200_000, year: 2027, tariffB: false), 16_493)
        XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(1_000_000, year: 2027, tariffB: false), 94_493)
        XCTAssertEqual(SwissTax.cantonSimpleIncomeTax(14_400, year: 2027, tariffB: false), 0, "ab 2027 bis 14'500 steuerfrei")
    }

    func testFederalTariff() {
        XCTAssertEqual(SwissTax.federalIncomeTax(50_000, year: 2026, married: false), d("400.80"))
        XCTAssertEqual(SwissTax.federalIncomeTax(100_000, year: 2026, married: false), d("2684.35"))
        XCTAssertEqual(SwissTax.federalIncomeTax(150_000, year: 2026, married: false), d("7075.55"))
        XCTAssertEqual(SwissTax.federalIncomeTax(100_000, year: 2026, married: true), 1_816)
        XCTAssertEqual(SwissTax.federalIncomeTax(100_000, year: 2027, married: false), d("2667.90"))
        XCTAssertEqual(SwissTax.federalIncomeTax(15_000, year: 2026, married: false), 0)
        XCTAssertEqual(SwissTax.federalIncomeTax(800_000, year: 2026, married: false), 92_000, "ab 794'000: 11.5 % vom Ganzen")
    }

    func testWealthTax() {
        XCTAssertEqual(SwissTax.cantonSimpleWealthTax(107_000, year: 2026), d("74.90"))
        XCTAssertEqual(SwissTax.cantonSimpleWealthTax(214_000, year: 2026), d("181.90"))
        XCTAssertEqual(SwissTax.cantonSimpleWealthTax(215_000, year: 2027), d("182.90"))
        XCTAssertEqual(SwissTax.cantonSimpleWealthTax(999, year: 2026), 0, "Restbeträge unter 1'000 fallen weg")
        XCTAssertEqual(SwissTax.wealthAllowance(status: .single, children: 0), 130_000)
        XCTAssertEqual(SwissTax.wealthAllowance(status: .married, children: 2), 292_000)
    }

    func testEstimateForAarau() {
        var i = SwissTax.Input(year: 2026)
        i.confession = .reformed
        i.netSalary = 70_000
        i.capitalIncome = 500
        i.pillar3a = 9_000          // wird auf 7'258 begrenzt
        i.wealth = 200_000
        let r = SwissTax.estimate(i)
        XCTAssertEqual(r.rates.total, 214, "Kanton 103 + Aarau 96 + reformiert 15")
        XCTAssertEqual(r.taxableIncomeCanton, 57_300)
        XCTAssertEqual(r.simpleIncomeTax, 2_998)
        XCTAssertEqual(r.cantonTax, d("3087.90"))
        XCTAssertEqual(r.municipalTax, d("2878.05"))
        XCTAssertEqual(r.churchTax, d("449.70"))
        XCTAssertEqual(r.taxableIncomeFederal, 59_300)
        XCTAssertEqual(r.federalTax, d("650.60"))
        XCTAssertEqual(r.taxableWealth, 70_000)
        XCTAssertEqual(r.wealthTax, d("104.85"))
        XCTAssertEqual(r.total, d("7171.10"))
        // Grenzsteuersatz: von zusätzlichen 1'000 gehen 8.5 % × 214 % + 2.97 % ≈ 21 % an Steuern
        let m = SwissTax.marginalRate(i)
        XCTAssertGreaterThan(m, d("0.19"))
        XCTAssertLessThan(m, d("0.23"))
    }

    func testLowIncomeDeductionOnlyUntil2026AndQualifiedDividends() {
        var i = SwissTax.Input(year: 2026)
        i.netSalary = 15_000
        XCTAssertEqual(SwissTax.estimate(i).taxableIncomeCanton, 0, "15'000 − 2'000 − 3'800 = 9'200 → Kleinverdienerabzug 12'000 (2026)")
        var g = SwissTax.Input(year: 2027)
        g.qualifyingDividends = 20_000
        let r = SwissTax.estimate(g)
        XCTAssertEqual(r.taxableIncomeCanton, 6_000, "50 % von 20'000 − Versicherungsabzug 4'000")
        XCTAssertEqual(r.taxableIncomeFederal, 12_200, "70 % von 20'000 − 1'800")
    }
}

/// Übernahme aus dem E-Steuerauszug: Erträge ohne Doppelte, Depotabgleich per 31.12.
final class TaxStatementImportTests: XCTestCase {
    func testIncomesSkipBookingsAlreadyImportedFromBankStatement() throws {
        let t = try TaxStatementParser.parse(Data(TaxStatementTests.xml.utf8))
        let depot = UUID()
        // Dividende Nestlé bereits aus dem Kontoauszug (Bank rechnet leicht anders, einen Tag später)
        let existing = [Transaction(accountID: depot, bookingDate: LocalDate(year: 2026, month: 4, day: 23)!, amount: .chf(Decimal(string: "4.01")!))]
        let r = TaxStatementImport.incomes(t, existing: existing, accountIDs: [depot])
        XCTAssertEqual(r.duplicates, 1)
        XCTAssertEqual(r.incomes.map(\.net), [Decimal(string: "1.69"), Decimal(string: "0.94")].compactMap { $0 })
        XCTAssertTrue(r.incomes.allSatisfy(\.isDividend))
        XCTAssertEqual(r.incomes.first?.record.bookingDate, LocalDate(year: 2026, month: 5, day: 14))
        XCTAssertTrue(r.incomes.first?.record.purpose.contains("Verrechnungssteuer CHF 0.91") ?? false)
        // Andere Konten zählen nicht als Duplikat
        XCTAssertEqual(TaxStatementImport.incomes(t, existing: existing, accountIDs: [UUID()]).incomes.count, 3)
    }

    func testDepotComparison() throws {
        let t = try TaxStatementParser.parse(Data(TaxStatementTests.xml.utf8))
        let c = TaxStatementImport.compare(t, app: [("Nestle SA", "CH0038863350", 2), ("Alcon Inc.", "CH0432492467", 4), ("BP Plc", "GB0007980591", 20)])
        XCTAssertEqual(c.matching, ["Nestle SA 2"])
        XCTAssertEqual(c.differences, ["Alcon Inc.: Steuerauszug 5, App 4"])
        XCTAssertEqual(c.onlyInStatement, ["NVIDIA Corp. (3 Stk.)"])
        XCTAssertEqual(c.onlyInApp, ["BP Plc (20 Stk.)"])
        XCTAssertFalse(c.isConsistent)
        XCTAssertEqual(TaxStatementImport.positions(t).map(\.quantity), [2, 5, 3])
        XCTAssertEqual(TaxStatementImport.positions(t).first?.marketValueCurrency, "CHF")
    }
}

final class TaxForecastTests: XCTestCase {
    func testAnnualizeAndReserve() {
        XCTAssertEqual(TaxForecast.annualize(ytd: 15_000, monthly: 5_000, monthsCovered: 3), 60_000)
        XCTAssertEqual(TaxForecast.annualize(ytd: 70_000, monthly: 5_000, monthsCovered: 12), 70_000)
        XCTAssertEqual(TaxForecast.reserveDue(total: 12_000, month: 3), 3_000)
    }

    func testPillar3aOpportunity() {
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 70_000
        i.pillar3a = 2_000
        let o = TaxForecast.pillar3aOpportunity(i)
        XCTAssertEqual(o.room, 5_373, "Maximum 2027 mit Pensionskasse 7'373")
        XCTAssertGreaterThan(o.saving, 900, "bei rund 21 % Grenzsteuersatz über CHF 1'000 Ersparnis")
        XCTAssertLessThan(o.saving, 1_300)
        i.pillar3a = 7_373
        XCTAssertEqual(TaxForecast.pillar3aOpportunity(i).room, 0)
    }
}

/// Kartenabrechnungen der Schweizer Anbieter (Aufbau gemäss veröffentlichten Musterrechnungen und Exporten; Werte erfunden).
final class CardStatementFormatTests: XCTestCase {
    func d(_ s: String) -> Decimal { Decimal(string: s)! }

    /// Zeile im Spaltenraster einer Cembra-Rechnung: Einkaufsdatum | Verbucht am | Beschreibung | Gutschrift CHF | Belastung CHF.
    func cembra(_ a: String, _ b: String, _ text: String, credit: String = "", debit: String = "") -> String {
        func pad(_ s: String, _ n: Int) -> String { s.padding(toLength: n, withPad: " ", startingAt: 0) }
        func right(_ s: String, _ n: Int) -> String { String(repeating: " ", count: max(0, n - s.count)) + s }
        return pad(a, 16) + pad(b, 13) + pad(text, 42) + right(credit, 16) + right(debit, 16)
    }

    func testCembraColumnsDecideCreditOrDebit() {
        let lines = [
            "Rechnung Cumulus-Mastercard        Rechnungsdatum 30.11.2026",
            cembra("Einkaufs-Datum", "Verbucht am", "Beschreibung", credit: "Gutschrift CHF", debit: "Belastung CHF"),
            cembra("", "", "Saldovortrag letzte Rechnung", debit: "1’050.00"),
            "Cumulus-Mastercard Hauptkarte endet auf XXXX XXXX XXXX 1234 Max Muster",
            cembra("17.11.2026", "18.11.2026", "Migros Basel", debit: "33.80"),
            cembra("18.11.2026", "19.11.2026", "Hotel Paris", debit: "56.10"),
            "                             55.00 EUR FX 1.10",
            cembra("20.11.2026", "21.11.2026", "Zalando Retoure", credit: "40.00"),
            cembra("02.11.2026", "", "Ihre Zahlung – Vielen Dank", credit: "500.00"),
            "Diverses",
            cembra("25.11.2026", "25.11.2026", "Gutschrift Umsatzbonus", credit: "5.00"),
            cembra("", "", "Saldo per 30.11.2026 zu unseren Gunsten CHF", debit: "594.90")
        ]
        let r = StatementTextParser.parse(lines: lines, mode: .creditCard)
        XCTAssertEqual(r.records.map(\.amount), [d("-33.80"), d("-56.10"), 40, 500, 5], "\(r.records.map(\.purpose))")
        XCTAssertTrue(r.records[1].purpose.contains("EUR FX"), "Fremdwährung gehört zum Hotel")
        XCTAssertEqual(r.records[0].transactionDate, LocalDate(year: 2026, month: 11, day: 17))
        XCTAssertEqual(r.records[0].bookingDate, LocalDate(year: 2026, month: 11, day: 18))
        XCTAssertEqual(r.meta.openingBalance, 1050)
        XCTAssertEqual(r.meta.closingBalance, d("594.90"))
        XCTAssertEqual(r.reconciliation?.isBalanced, true, "1'050 + 89.90 − 545 = 594.90")
    }

    func testVisecaTwoDigitYearsAndTrailingMinus() {
        let lines = [
            "Datum     Valuta    Details                                   Betrag CHF",
            "15.11.26  16.11.26  COOP-1234 ZUERICH                              45.60",
            "18.11.26  19.11.26  NETFLIX.COM                                    17.90",
            "20.11.26  20.11.26  IHRE ZAHLUNG                                  300.00-",
            "22.11.26  22.11.26  ZALANDO                                        25.00-",
            "Totalbetrag                                                       261.50"
        ]
        let r = StatementTextParser.parse(lines: lines, mode: .creditCard)
        XCTAssertEqual(r.records.map(\.amount), [d("-45.60"), d("-17.90"), 300, 25])
        XCTAssertEqual(r.records.first?.bookingDate, LocalDate(year: 2026, month: 11, day: 16))
    }

    func records(_ csv: String, card: Bool = true) -> [ParsedRecord] {
        let table = CSVParser.parse(csv)
        return TabularImporter.records(from: table, layout: TabularImporter.analyzeLayout(table, isCreditCard: card))
    }

    func testSwisscardCSVUsesDebitCreditColumnAndSkipsPending() {
        let csv = """
        Transaction date,Description,Merchant,Card number,Currency,Amount,Foreign Currency,Amount in foreign currency,Debit/Credit,Status,Merchant Category,Registered Category
        13.11.2026,MUSTER SHOP LAUSANNE,Muster Shop,XXXX 0001,CHF,189.00,,,Debit,Booked,Shopping,Shopping
        16.11.2026,REMBOURSEMENT MUSTER SHOP,Muster Shop,XXXX 0001,CHF,-40.00,,,Credit,Booked,Shopping,Shopping
        18.11.2026,ONLINE SHOP,Online,XXXX 0001,,,EUR,54.89,Debit,Pending,Shopping,Shopping
        """
        let r = records(csv)
        XCTAssertEqual(r.map(\.amount), [-189, 40])
        XCTAssertEqual(r.first?.bookingDate, LocalDate(year: 2026, month: 11, day: 13))
        XCTAssertEqual(r.first?.counterparty, "Muster Shop")
    }

    func testSwisscardItalianValutaIsCurrency() {
        let csv = """
        Data transazione,Descrizione,Commerciante,Numero di carta,Valuta,Importo,Valuta estera,Importo Estero,Debito/Credito,Stato,Categoria commerciante,Categoria Registrata
        13.11.2026,MUSTER SHOP,Muster Shop,XXXX 0001,CHF,23.70,,,Addebito,Contabilizzata,Shopping,Shopping
        15.11.2026,RIMBORSO MUSTER,Muster Shop,XXXX 0001,CHF,-12.00,,,Accredito,Contabilizzata,Shopping,Shopping
        """
        let r = records(csv)
        XCTAssertEqual(r.map(\.amount), [d("-23.70"), 12])
        XCTAssertEqual(r.map(\.currency), ["CHF", "CHF"])
        XCTAssertNil(r.first?.valueDate)
    }

    func testUBSCardCSVUsesSettlementAmountNotOriginal() {
        let csv = """
        Numéro de compte;Numéro de carte;Titulaire de compte/carte;Date d'achat;Texte comptable;Secteur;Montant;Monnaie originale;Cours;Monnaie;Débit;Crédit;Ecriture
        ZZZZ;XXXX XXXX XXXX 0001;JEAN MUSTER;13.11.2026;www.example.ch LUGANO CHE;Magasin;189.00;CHF;;CHF;189.00;;15.11.2026
        ZZZZ;XXXX XXXX XXXX 0001;JEAN MUSTER;14.11.2026;HOTEL PARIS;Hotel;100.00;EUR;0.95;CHF;95.00;;16.11.2026
        ZZZZ;XXXX XXXX XXXX 0001;JEAN MUSTER;16.11.2026;Remboursement achat;Restaurants;40.00;CHF;;CHF;;40.00;18.11.2026
        """
        let r = records(csv)
        XCTAssertEqual(r.map(\.amount), [-189, -95, 40])
        XCTAssertEqual(r.first?.bookingDate, LocalDate(year: 2026, month: 11, day: 15), "Ecriture = Buchungsdatum")
        XCTAssertEqual(r.first?.transactionDate, LocalDate(year: 2026, month: 11, day: 13))
        XCTAssertEqual(r[1].currency, "CHF")
    }

    func testPostFinanceCardCSVWithPreamble() {
        let csv = """
        Kartenkonto:;0000 0000 0000 0001;;;;
        Karte:;XXXX XXXX XXXX 0001 PostFinance Visa;;;;
        Karteninhaber:;HANS MUSTER;;;;
        Buchungsart:;Alle;;;;

        Rechnungsperiode;Buchungsdatum;Einkaufsdatum;Buchungsdetails;Gutschrift in CHF;Lastschrift in CHF
        Laufende Abrechnungsperiode;31.10.2026;28.10.2026;Einkauf Boutique;;-45.9
        30.09.2026 − 27.10.2026;05.10.2026;03.10.2026;Rückerstattung Bestellung;20;
        Disclaimer:;;;;;
        Der Inhalt dieses Dokuments wurde anhand der Filtereinstellungen erstellt.;;;;;
        """
        let r = records(csv)
        XCTAssertEqual(r.map(\.amount), [d("-45.9"), 20], "Lastschrift steht mit Minus in der Belastungsspalte – nicht doppelt umkehren")
        XCTAssertEqual(r.first?.bookingDate, LocalDate(year: 2026, month: 10, day: 31))
    }

    func testVisecaCSVSkipsAuthorizations() {
        let csv = """
        Date;ValutaDate;TransactionId;Amount;Currency;MerchantName;MerchantPlace;MerchantCountry;StateType;Details
        2026-09-15;2026-09-16;TX0000123;105.45;CHF;Muster Shop;Lausanne;CH;Booked;Card payment
        2026-09-17;2026-09-17;AUTH0000124;12.00;CHF;Cafe;Bern;CH;authorized;Card payment
        2026-09-22;2026-09-23;TX0000125;-40.00;CHF;Muster Shop;Lausanne;CH;Booked;Refund
        2026-09-25;2026-09-26;TX0000126;22.50;CHF;Kiosk;Bern;CH;Booked;Card payment
        """
        let r = records(csv)
        XCTAssertEqual(r.map(\.amount), [d("-105.45"), 40, d("-22.50")])
        XCTAssertEqual(r.first?.reference, "TX0000123")
        XCTAssertEqual(r.first?.counterparty, "Muster Shop")
    }
}

// MARK: - Gegenlesen mit lokaler KI (Anforderung 2.1: „jede einzelne Position perfekt analysieren – lieber langsamer und fehlerfrei“)

final class ImportCrossCheckTests: XCTestCase {
    private func dec(_ s: String) -> Decimal { Decimal(string: s)! }
    private func day(_ s: String) -> LocalDate { LocalDate(iso: s)! }
    private func rec(_ row: Int, _ date: String, _ amount: String, _ text: String, purchase: String? = nil) -> ParsedRecord {
        ParsedRecord(rowNumber: row, bookingDate: day(date), transactionDate: purchase.map(day), amount: dec(amount), counterparty: text, purpose: text)
    }

    func testMatchingBookingsAreConfirmed() {
        let rules = [rec(1, "2026-11-02", "-45.20", "MIGROS ZUERICH LIMMATPLATZ"), rec(2, "2026-11-25", "5000.00", "Lohn November Muster AG")]
        let ai = [rec(1, "2026-11-25", "5000.00", "Lohn November"), rec(2, "2026-11-02", "-45.20", "Migros Zürich")]
        let result = ImportCrossCheck.compare(rules: rules, ai: ai)
        XCTAssertEqual(result.verdicts, [.confirmed, .confirmed])
        XCTAssertTrue(result.isClean)
        let outcome = ImportCrossCheck.apply(result, to: rules, reconciled: nil)
        XCTAssertEqual(outcome.flagged, 0)
        XCTAssertEqual(outcome.records, rules, "bestätigte Buchungen bleiben unverändert")
        XCTAssertTrue(outcome.summary.contains("alle 2 Buchungen bestätigt"))
    }

    func testCardPurchaseDateIsUsedForMatching() {
        // Karte: Regeln buchen per Verbuchungsdatum, die KI nimmt das Einkaufsdatum
        let rules = [rec(1, "2026-11-09", "-89.90", "GALAXUS.CH", purchase: "2026-11-02")]
        let ai = [rec(1, "2026-11-02", "-89.90", "Galaxus.ch")]
        XCTAssertEqual(ImportCrossCheck.compare(rules: rules, ai: ai, dateToleranceDays: 3).verdicts, [.confirmed])
    }

    func testSignDisagreementGoesToReviewWithoutReconciliation() {
        let rules = [rec(1, "2026-11-04", "-120.00", "Rückvergütung Zalando")]
        let ai = [rec(1, "2026-11-04", "120.00", "Rückvergütung Zalando")]
        let result = ImportCrossCheck.compare(rules: rules, ai: ai)
        XCTAssertEqual(result.verdicts, [.signDiffers])
        let outcome = ImportCrossCheck.apply(result, to: rules, reconciled: nil)
        XCTAssertEqual(outcome.flagged, 1)
        XCTAssertTrue(outcome.records[0].issues.contains { $0.hasPrefix(ImportCrossCheck.marker) && $0.contains("Gutschrift") })

        // Import-Planer: abweichende Buchung zählt nicht, bis sie bestätigt ist
        let account = Account(name: "Karte", type: .creditCard)
        let plan = ImportPlanner.plan(records: outcome.records, account: account, existing: [],
                                      context: ClassifierContext(accounts: [account], categories: DefaultConfiguration.categories, rules: []),
                                      documentID: nil, batchID: UUID())
        let t = plan.candidates[0].transaction
        XCTAssertEqual(t.reviewStatus, .needsReview)
        XCTAssertEqual(t.kind, .unclassified)
        XCTAssertEqual(t.confidence, .low)
        XCTAssertTrue(t.openQuestions.contains { $0.type == .signUncertain && $0.prompt.contains("Gutschrift") })
    }

    func testBalancedStatementProvesTheRules() {
        // Geht die Saldo-Abstimmung mit den Regeln auf, sind deren Beträge rechnerisch belegt → nur vermerken
        let rules = [rec(1, "2026-11-04", "-120.00", "Zalando"), rec(2, "2026-11-06", "-12.50", "COOP PRONTO BADEN")]
        let ai = [rec(1, "2026-11-04", "120.00", "Zalando"), rec(2, "2026-11-06", "-125.00", "Coop Pronto Baden")]
        let result = ImportCrossCheck.compare(rules: rules, ai: ai)
        XCTAssertEqual(result.verdicts, [.signDiffers, .amountDiffers(ai: dec("-125.00"))])
        let outcome = ImportCrossCheck.apply(result, to: rules, reconciled: true)
        XCTAssertEqual(outcome.flagged, 0)
        XCTAssertTrue(outcome.records.allSatisfy { r in !r.issues.contains { $0.hasPrefix(ImportCrossCheck.marker) } })
        XCTAssertTrue(outcome.records[1].issues.contains { $0.contains("125.00") && $0.contains("Saldo-Abstimmung") })
        // Geht sie nicht auf: beide zur Prüfung
        XCTAssertEqual(ImportCrossCheck.apply(result, to: rules, reconciled: false).flagged, 2)
    }

    func testBookingFoundOnlyByAIIsAddedForReview() {
        let rules = [rec(1, "2026-11-02", "-45.20", "Migros"), rec(2, "2026-11-03", "-9.80", "SBB Mobile"), rec(3, "2026-11-05", "-60.00", "Shell Baden")]
        let ai = rules + [rec(9, "2026-11-07", "-23.40", "Denner Aarau")]
        let result = ImportCrossCheck.compare(rules: rules, ai: ai)
        XCTAssertEqual(result.aiOnly.map(\.counterparty), ["Denner Aarau"])
        let open = ImportCrossCheck.apply(result, to: rules, reconciled: false)
        XCTAssertEqual(open.added, 1)
        XCTAssertEqual(open.records.count, 4)
        XCTAssertEqual(open.records.last?.rowNumber, 4)
        XCTAssertTrue(open.records.last?.issues.first?.hasPrefix(ImportCrossCheck.marker) == true)
        // Saldo geht mit den Regeln auf → Zusatzfund wird nicht übernommen
        let proven = ImportCrossCheck.apply(result, to: rules, reconciled: true)
        XCTAssertEqual(proven.added, 0)
        XCTAssertEqual(proven.records.count, 3)
    }

    func testMissingBookingIsOnlyAFindingWhenTheAIReadWell() {
        let rules = (1...5).map { rec($0, "2026-11-0\($0)", "-1\($0).00", "Händler \($0)") }
        // KI findet 4 von 5 → verlässlich → die fehlende kommt in die Durchsicht
        let good = ImportCrossCheck.compare(rules: rules, ai: Array(rules.prefix(4)))
        XCTAssertEqual(good.notFound, 1)
        XCTAssertEqual(ImportCrossCheck.apply(good, to: rules, reconciled: nil).flagged, 1)
        // KI findet nur 1 von 5 → ihre Lesung ist unvollständig, das ist kein Befund über die Buchungen
        let poor = ImportCrossCheck.compare(rules: rules, ai: Array(rules.prefix(1)))
        let outcome = ImportCrossCheck.apply(poor, to: rules, reconciled: nil)
        XCTAssertEqual(outcome.flagged, 0)
        XCTAssertTrue(outcome.summary.contains("nur einen Teil"))
    }

    func testDateDifferenceMattersOnlyAcrossMonths() {
        let rules = [rec(1, "2026-10-30", "-1850.00", "Miete Wohnung"), rec(2, "2026-11-10", "-55.00", "Swisscom Mobile")]
        let ai = [rec(1, "2026-12-01", "-1850.00", "Miete Wohnung"), rec(2, "2026-11-28", "-55.00", "Swisscom Mobile")]
        let result = ImportCrossCheck.compare(rules: rules, ai: ai)
        XCTAssertEqual(result.verdicts, [.dateDiffers(ai: day("2026-12-01")), .dateDiffers(ai: day("2026-11-28"))])
        let outcome = ImportCrossCheck.apply(result, to: rules, reconciled: nil)
        XCTAssertEqual(outcome.flagged, 1, "nur die Miete fällt in einen anderen Monat")
    }

    func testSimilarityToleratesAbbreviations() {
        XCTAssertGreaterThanOrEqual(ImportCrossCheck.similarity("MIGROS ZUERICH LIMMATPLATZ", "Migros Zürich"), 0.99)
        XCTAssertEqual(ImportCrossCheck.similarity("Coop Pronto", "Shell Tankstelle"), 0)
    }

    func testPositionsAreComparedByISINAndQuantity() {
        let rules = [PositionRecord(name: "Muster Holding AG", isin: "CH0012345678", symbol: nil, quantity: 10, price: 85, marketValue: 850, costBasis: nil, currency: "CHF"),
                     PositionRecord(name: "Global Equity ETF", isin: nil, symbol: nil, quantity: dec("12.5"), price: 100, marketValue: 1250, costBasis: nil, currency: "USD")]
        let same = ImportCrossCheck.comparePositions(rules: rules, ai: rules)
        XCTAssertEqual(same.confirmed, 2)
        XCTAssertTrue(same.findings.isEmpty)

        var ai = rules
        ai[0].quantity = 1
        ai.append(PositionRecord(name: "Beispiel Tech Inc.", isin: nil, symbol: nil, quantity: 3, price: nil, marketValue: 300, costBasis: nil, currency: "USD"))
        let diff = ImportCrossCheck.comparePositions(rules: rules, ai: ai)
        XCTAssertEqual(diff.confirmed, 1)
        XCTAssertTrue(diff.findings.contains { $0.serious && $0.text.contains("Stückzahl 10") && $0.text.contains("liest 1") })
        XCTAssertTrue(diff.findings.contains { $0.serious && $0.text.contains("Beispiel Tech") })
    }
}

final class AIJSONReaderTests: XCTestCase {

    func testReadsBookingsFromChattyAnswer() {
        let answer = """
        <think>kurz nachdenken</think>
        Hier die Buchungen:
        ```json
        {"buchungen": [
          {"datum": "02.11.2026", "text": "Migros Aarau", "betrag": "45.20", "richtung": "belastung", "saldo": null},
          {"datum": "25.11.2026", "text": "Lohn", "betrag": 5000, "richtung": "gutschrift", "saldo": "7'250.40"},
          {"datum": "27.11.2026", "text": "TWINT an Lisa", "betrag": "-30.00"},
          {"text": "ohne Datum", "betrag": "1.00"}
        ]}
        ```
        """
        let b = AIJSONReader.bookings(from: answer)
        XCTAssertEqual(b.count, 3, "Einträge ohne Datum werden verworfen")
        XCTAssertEqual(b[0], RawBooking(date: "02.11.2026", text: "Migros Aarau", amount: "45.20", isCredit: false, balance: nil))
        XCTAssertEqual(b[1].amount, "5000.00", "Zahlen werden mit zwei Nachkommastellen übernommen")
        XCTAssertTrue(b[1].isCredit)
        XCTAssertEqual(b[1].balance, "7'250.40")
        XCTAssertEqual(b[2].amount, "30.00")
        XCTAssertFalse(b[2].isCredit, "Minus ohne Richtung = Belastung")

        // Danach prüft der Validator jede Angabe gegen den Originaltext
        let source = "02.11.2026 Migros Aarau 45.20\n25.11.2026 Lohn 5'000.00 7'250.40\n27.11.2026 TWINT an Lisa 30.00"
        let v = AIExtractionValidator.bookings(b, source: source)
        XCTAssertEqual(v.records.map(\.amount), [Decimal(string: "-45.20"), 5000, -30])
        XCTAssertEqual(v.rejected, 0)
    }

    func testReadsPlainArrayAndPositions() {
        XCTAssertEqual(AIJSONReader.bookings(from: #"[{"datum":"01.12.2026","text":"X","betrag":"9.90","richtung":"gutschrift"}]"#).count, 1)
        let p = AIJSONReader.positions(from: #"{"positionen":[{"name":"Muster Holding AG","isin":"CH0012345678","anzahl":"10","kurs":"85.00","wert":"850.00","waehrung":"CHF"},{"name":"ohne Wert","anzahl":"1"}]}"#)
        XCTAssertEqual(p, [RawPosition(name: "Muster Holding AG", isin: "CH0012345678", quantity: "10", price: "85.00", value: "850.00", currency: "CHF")])
        XCTAssertTrue(AIJSONReader.bookings(from: "Keine Buchungen gefunden.").isEmpty)
    }
}

/// Saxo-Portfolioauszug im aktuellen Layout (mit „Nicht realisierter G/V“ und „Marktwert %“). Werte erfunden.
final class SaxoPortfolioLayoutTests: XCTestCase {
    func testCurrentSaxoPositionTable() {
        let lines = [
            "Saxo Bank (Schweiz) AG   Portfolio-Bericht   31.12.2026   Basiswährung: CHF",
            "Performance",
            "Instrument   Einnahmen   Kosten   G/V   % Rendite",
            "Muster Pharma AG   6.00   0.00   20.00   8.00 %",
            "Aktien",
            "Instrument   Instrumentwährung   Menge   Umrechnungskurs   Eröffnungskurs/-preis   Aktueller Preis   Kursänderung in %   Nicht realisierter G/V   Marktwert   Marktwert %",
            "Roche Holding AG (ISIN: CH0012032048)   CHF   4   1.00000   250.00000   262.50000   5.00 %   50.00   1'050.00   5.25 %",
            "Siemens AG (ISIN: DE0007236101)   EUR   3   0.93000   180.00000   200.00000   11.11 %   55.80   558.00   2.79 %",
            "Apple Inc. (ISIN: US0378331005)   USD   2   0.80000   200.00000   190.00000   -5.00 %   -16.00   304.00   1.52 %"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 3, "Performance-Tabelle ohne ISIN erzeugt keine Positionen")
        let roche = r.positions.first { $0.isin == "CH0012032048" }
        XCTAssertEqual(roche?.quantity, 4)
        XCTAssertEqual(roche?.price, Decimal(string: "262.5"), "aktueller Preis, nicht Eröffnungskurs")
        XCTAssertEqual(roche?.marketValue, 1050)
        let siemens = r.positions.first { $0.isin == "DE0007236101" }
        XCTAssertEqual(siemens?.quantity, 3)
        XCTAssertEqual(siemens?.price, 200)
        XCTAssertEqual(siemens?.marketValue, 558)
        XCTAssertEqual(siemens?.currency, "EUR")
        XCTAssertEqual(siemens?.valueCurrency, "CHF", "Marktwert in CHF umgerechnet")
        let apple = r.positions.first { $0.isin == "US0378331005" }
        XCTAssertEqual(apple?.quantity, 2)
        XCTAssertEqual(apple?.marketValue, 304)
        XCTAssertEqual(apple?.valueCurrency, "CHF")
        XCTAssertTrue(roche?.name.contains("Roche") == true)
    }
}

final class FileNameDateTests: XCTestCase {
    func testStatementDateFromFileName() {
        XCTAssertEqual(DocumentIdentifier.date(inFileName: "SaxoTraderGO_Positions_2026-10-31.csv"), LocalDate(iso: "2026-10-31"))
        XCTAssertEqual(DocumentIdentifier.date(inFileName: "Depot_31.12.2026.pdf"), LocalDate(iso: "2026-12-31"))
        XCTAssertEqual(DocumentIdentifier.date(inFileName: "Export_20261130.xlsx"), LocalDate(iso: "2026-11-30"))
        XCTAssertNil(DocumentIdentifier.date(inFileName: "Saxo_Portfolio_Oktober.pdf"))
        XCTAssertNil(DocumentIdentifier.date(inFileName: "Konto_2026-13-45.csv"), "ungültiges Datum")
        XCTAssertNil(DocumentIdentifier.date(inFileName: "Auftrag_1202612345.csv"), "lange Nummern sind kein Datum")
    }
}
