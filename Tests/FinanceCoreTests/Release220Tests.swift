import XCTest
@testable import FinanceCore

// Anforderung 2.2 (1.1.2027): „Es muss auch Steuerfreibeträge auf Einkommen einrechnen + mir erlauben, bei Einnahmen zu sagen,
// ob steuerpflichtig oder nicht (wenn z. B. Mutter Geld schickt, ist das ja nicht einkommensteuerpflichtig).“

final class TaxableIncomeTests: XCTestCase {
    private let account = UUID()
    private func income(_ counterparty: String, _ purpose: String = "", category: String? = "einkommen_sonstiges", amount: Decimal = 200,
                        kind: TransactionKind = .income, person: String? = nil, treatment: TaxTreatment? = nil) -> Transaction {
        var t = Transaction(accountID: account, bookingDate: LocalDate(year: 2027, month: 1, day: 15)!, amount: .chf(amount),
                            counterparty: counterparty, purpose: purpose, kind: kind, categoryID: category)
        t.person = person
        t.taxTreatment = treatment
        return t
    }
    private func decide(_ t: Transaction) -> TaxableIncome.Decision? {
        TaxableIncome.decide(t, category: DefaultConfiguration.categories.first { $0.id == t.categoryID })
    }

    func testSalaryIsTaxable() {
        let d = decide(income("Arbeitgeber AG", "Lohn Januar", category: "lohn", amount: 5_000))
        XCTAssertEqual(d?.taxable, true)
        XCTAssertEqual(d?.bucket, .salary)
        XCTAssertEqual(d?.uncertain, false)
        XCTAssertEqual(decide(income("Muster Nachhilfe", category: "nebenverdienst"))?.bucket, .sideIncome)
    }

    func testMoneyFromMotherIsTaxFree() {
        let d = decide(income("TWINT von Mama", "Für die Miete"))
        XCTAssertEqual(d?.taxable, false, "Geld von der Mutter ist Schenkung/Unterstützung, kein Einkommen")
        XCTAssertEqual(d?.uncertain, false)
        XCTAssertEqual(decide(income("Überweisung Eltern Muster", "Unterstützung Januar"))?.taxable, false)
        XCTAssertEqual(decide(income("Grossmutter", "Geburtstagsgeld"))?.taxable, false)
    }

    func testMoneyFromPrivatePersonIsTaxFreeButToConfirm() {
        let d = decide(income("TWINT Lisa Muster", person: "Lisa Muster"))
        XCTAssertEqual(d?.taxable, false)
        XCTAssertEqual(d?.uncertain, true, "könnte auch ein Entgelt sein → bestätigen")
        // Kurze Stichworte nur als ganzes Wort: „Alvaro“ ist keine Arbeitslosenkasse (ALV)
        XCTAssertEqual(decide(income("TWINT von Alvaro Muster", person: "Alvaro Muster"))?.taxable, false)
    }

    func testTaxFreeCategoriesAndWords() {
        XCTAssertEqual(decide(income("Tante", category: "geschenk_erhalten"))?.taxable, false)
        XCTAssertEqual(decide(income("Notariat", category: "erbschaft"))?.taxable, false)
        XCTAssertEqual(decide(income("Ricardo", category: "verkauf_privat"))?.taxable, false)
        XCTAssertEqual(decide(income("Kanton Aargau", "Stipendien 2026/27"))?.taxable, false)
        XCTAssertEqual(decide(income("Armee", "Sold WK"))?.taxable, false)
        XCTAssertEqual(decide(income("CSS Krankenversicherung", "Rückerstattung Arztrechnung"))?.taxable, false)
    }

    func testReplacementIncomeIsTaxable() {
        let d = decide(income("Arbeitslosenkasse Unia", "Taggeld Dezember"))
        XCTAssertEqual(d?.taxable, true)
        XCTAssertEqual(d?.bucket, .other)
        XCTAssertEqual(d?.uncertain, false)
        XCTAssertEqual(decide(income("SVA Aargau", "IV-Rente"))?.taxable, true)
    }

    func testUnknownIncomeCountsAsTaxableButIsFlagged() {
        let d = decide(income("Muster GmbH", "Zahlung"))
        XCTAssertEqual(d?.taxable, true, "im Zweifel vorsichtig: steuerpflichtig")
        XCTAssertEqual(d?.uncertain, true)
        XCTAssertEqual(decide(income("Swisslos", "Gewinn", category: "gewinn"))?.uncertain, true)
    }

    func testUserDecisionWins() {
        let d = decide(income("TWINT von Mama", treatment: .taxable))
        XCTAssertEqual(d?.taxable, true)
        XCTAssertEqual(d?.manual, true)
        let f = decide(income("Muster GmbH", "Zahlung", treatment: .taxFree))
        XCTAssertEqual(f?.taxable, false)
        XCTAssertEqual(f?.uncertain, false)
    }

    func testNonIncomesAreNotRelevant() {
        XCTAssertNil(decide(income("Migros", amount: -50, kind: .expense)))
        XCTAssertNil(decide(income("Zalando", kind: .refund)))
        XCTAssertNil(decide(income("Sparkonto", kind: .internalTransfer)))
        XCTAssertNil(decide(income("Lisa", kind: .personalAdvanceRepaid)))
        XCTAssertEqual(decide(income("Saxo", "Dividende", category: nil, kind: .dividendReceived))?.bucket, .capital)
    }

    func testTransactionKeepsTaxTreatmentAndOlderDataStaysReadable() throws {
        let t = income("TWINT von Mama", treatment: .taxFree)
        let data = try JSONEncoder().encode(t)
        XCTAssertEqual(try JSONDecoder().decode(Transaction.self, from: data).taxTreatment, .taxFree)
        // Ältere Buchungen ohne das Feld
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "taxTreatment")
        let old = try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.taxTreatment)
    }
}

final class TaxAllowanceTests: XCTestCase {
    private func d(_ s: String) -> Decimal { Decimal(string: s)! }
    private func deduction(_ r: SwissTax.Result, _ label: String, federal: Bool = false) -> Decimal? {
        (federal ? r.federalDeductions : r.deductions).first { $0.0 == label }?.1
    }

    func testSideIncomeFlatDeduction() {
        XCTAssertEqual(SwissTax.sideIncomeDeduction(0), 0)
        XCTAssertEqual(SwissTax.sideIncomeDeduction(500), 500, "unter 800 höchstens die Einkünfte")
        XCTAssertEqual(SwissTax.sideIncomeDeduction(3_000), 800, "mindestens 800")
        XCTAssertEqual(SwissTax.sideIncomeDeduction(10_000), 2_000, "20 %")
        XCTAssertEqual(SwissTax.sideIncomeDeduction(20_000), 2_400, "höchstens 2'400")
    }

    func testTaxFreeSalaryLimits2027() {
        // Alleinstehend, Aarau 2027, nur Pauschalen: Kanton steuerfrei bis steuerbar 14'500 (+ Berufskosten 2'000 + Versicherung 4'000),
        // Bund bis steuerbar 18'500 (Steuer unter CHF 25 wird nicht erhoben; + 2'000 + 1'800)
        let limit = SwissTax.taxFreeSalaryLimit(SwissTax.Input(year: 2027))
        XCTAssertEqual(limit.canton, 20_500)
        XCTAssertEqual(limit.federal, 22_300)
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 20_500
        XCTAssertEqual(SwissTax.estimate(i).simpleIncomeTax, 0)
        i.netSalary = 20_600
        XCTAssertGreaterThan(SwissTax.estimate(i).simpleIncomeTax, 0)
    }

    func testStudentWithSideIncomeAndStudyCosts() {
        var i = SwissTax.Input(year: 2027)
        i.sideIncome = 12_000
        i.education = 3_000
        let r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Nebenerwerb (Pauschale 20 %)"), 2_400)
        XCTAssertEqual(deduction(r, "Weiterbildung / Studium"), 3_000)
        XCTAssertEqual(r.taxableIncomeCanton, 2_600, "12'000 − 2'400 − 3'000 − 4'000")
        XCTAssertEqual(r.total, 0)
    }

    func testEducationCaps() {
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 80_000
        i.education = 20_000
        let r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Weiterbildung / Studium"), 18_000)
        XCTAssertEqual(deduction(r, "Weiterbildung / Studium", federal: true), 13_100)
        i.year = 2026
        XCTAssertEqual(deduction(SwissTax.estimate(i), "Weiterbildung / Studium", federal: true), 13_000)
    }

    func testDonationsAndMedicalCostsDependOnNetIncome() {
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 50_000
        i.donations = 20_000
        var r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Spenden"), 8_800, "höchstens 20 % von 44'000 (50'000 − 2'000 − 4'000)")
        XCTAssertEqual(deduction(r, "Spenden", federal: true), 9_240, "20 % von 46'200")
        i.donations = 80
        XCTAssertNil(deduction(SwissTax.estimate(i), "Spenden"), "unter CHF 100 kein Abzug")
        i.donations = 0
        i.medicalCosts = 3_000
        r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Krankheitskosten (über 5 %)"), 800, "3'000 − 5 % von 44'000")
        XCTAssertEqual(deduction(r, "Krankheitskosten (über 5 %)", federal: true), 690, "3'000 − 5 % von 46'200")
        i.medicalCosts = 1_000
        XCTAssertNil(deduction(SwissTax.estimate(i), "Krankheitskosten (über 5 %)"), "unter dem Selbstbehalt")
    }

    func testSupportDeductionAndPensionBuyIn() {
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 60_000
        i.supportedPersons = 1
        i.pensionBuyIn = 5_000
        let r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Unterstützungsabzug"), 2_600)
        XCTAssertEqual(deduction(r, "Unterstützungsabzug", federal: true), 6_800)
        XCTAssertEqual(deduction(r, "Versicherungen und Sparzinsen", federal: true), 2_500, "1'800 + 700 je unterstützte Person")
        XCTAssertEqual(deduction(r, "Einkauf Pensionskasse"), 5_000)
    }

    func testLowIncomeDeductionUsesNetIncomeBeforeSocialDeductions() {
        // Aargau 2026: zusätzlicher Sozialabzug nach dem Reineinkommen (Ziffer 23), vor dem Kinderabzug
        var i = SwissTax.Input(year: 2026)
        i.netSalary = 30_000
        i.children = 1
        let r = SwissTax.estimate(i)
        XCTAssertEqual(deduction(r, "Sozialabzug tiefe Einkommen"), 3_000, "Reineinkommen 24'200 → 3'000")
        XCTAssertEqual(r.taxableIncomeCanton, 11_900, "30'000 − 2'000 − 3'800 − 3'000 − 9'300")
    }

    func testDebtInterestIsLimited() {
        var i = SwissTax.Input(year: 2027)
        i.netSalary = 60_000
        i.capitalIncome = 1_000
        i.debtInterest = 70_000
        XCTAssertEqual(deduction(SwissTax.estimate(i), "Schuldzinsen"), 51_000, "höchstens Vermögensertrag + 50'000")
    }

    func testProfileKeepsNewDeductionsAndReadsOlderSettings() throws {
        var p = TaxProfile()
        p.education = 2_500
        p.supportedPersons = 1
        p.taxFreePlanLines = [UUID()]
        let back = try JSONDecoder().decode(TaxProfile.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
        let old = try JSONDecoder().decode(TaxProfile.self, from: Data(#"{"municipality":"Baden","children":1}"#.utf8))
        XCTAssertEqual(old.municipality, "Baden")
        XCTAssertEqual(old.education, 0)
        XCTAssertTrue(old.taxFreePlanLines.isEmpty)
        var input = SwissTax.Input(year: 2027)
        back.apply(to: &input, year: 2027)
        XCTAssertEqual(input.education, 2_500)
        XCTAssertEqual(input.supportedPersons, 1)
    }
}
