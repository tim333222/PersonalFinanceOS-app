import XCTest
@testable import FinanceCore

final class ScreenshotParserTests: XCTestCase {
    let ref = LocalDate(iso: "2026-11-05")!

    func testBankingAppScreenshot() {
        let lines = [
            "Privatkonto",
            "Kontostand CHF 1'915.21",
            "Heute",
            "Migros Zürich",
            "−CHF 23.40",
            "Gestern",
            "Lohn November Arbeitgeber AG",
            "+CHF 4'430.77",
            "Mo., 3. November",
            "SBB Mobile Ticket   −58.00",
            "28. Oktober",
            "Restaurant Helvetia",
            "CHF 64.50"
        ]
        let r = ScreenshotStatementParser.parse(lines: lines, reference: ref)
        let tx = r.filter { !BalanceLineDetector.isBalanceLine($0.counterparty) }
        XCTAssertEqual(tx.count, 4)
        XCTAssertEqual(tx[0].counterparty, "Migros Zürich")
        XCTAssertEqual(tx[0].amount, Decimal(string: "-23.40"))
        XCTAssertEqual(tx[0].bookingDate, ref, "Heute")
        XCTAssertEqual(tx[1].amount, Decimal(string: "4430.77"))
        XCTAssertEqual(tx[1].bookingDate, LocalDate(iso: "2026-11-04"), "Gestern")
        XCTAssertEqual(tx[2].bookingDate, LocalDate(iso: "2026-11-03"))
        XCTAssertEqual(tx[2].amount, -58)
        XCTAssertEqual(tx[3].bookingDate, LocalDate(iso: "2026-10-28"), "Jahr ergänzt")
        XCTAssertFalse(tx[3].issues.isEmpty, "ohne Vorzeichen → zur Prüfung")
        XCTAssertTrue(r.contains { BalanceLineDetector.isBalanceLine($0.counterparty) }, "Kontostand-Zeile erkannt")
    }

    func testYearIsNeverInTheFuture() {
        XCTAssertEqual(ScreenshotStatementParser.date(in: "15. Dezember", reference: LocalDate(iso: "2027-01-03")!), LocalDate(iso: "2026-12-15"))
        XCTAssertEqual(ScreenshotStatementParser.date(in: "04.11.", reference: ref), LocalDate(iso: "2026-11-04"))
    }

    func testLenientAIDates() {
        let src = "Gestern\nMo., 3. November\nSBB −58.00"
        let r = AIExtractionValidator.bookings([RawBooking(date: "03.11.2026", text: "SBB", amount: "58.00", isCredit: false)], source: src, lenientDates: true)
        XCTAssertEqual(r.records.count, 1)
        XCTAssertEqual(AIExtractionValidator.bookings([RawBooking(date: "05.11.2026", text: "SBB", amount: "58.00", isCredit: false)], source: src, lenientDates: true).records.count, 0)
    }
}

final class YearEndTests: XCTestCase {
    func testSaldobestaetigungIsYearEnd() {
        let text = "UBS Switzerland AG\nSaldobestätigung per 31.12.2025\nIBAN CH93 0076 2011 6238 5295 7\nSaldo per 31.12.2025   4'500.00"
        let id = DocumentIdentifier.identify(text: text, fileName: "Saldo.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertEqual(id.yearEndYear, 2025)
        XCTAssertEqual(id.kind, .bankStatement)
        XCTAssertEqual(id.statementDate, LocalDate(iso: "2025-12-31"))
    }

    func testQuarterlyStatementIsNotYearEnd() {
        let text = "Muster Consulting GmbH\nZwischenabschluss per 30.09.2026\nBilanz\nAktiven\nTotal Eigenkapital 32'000"
        let id = DocumentIdentifier.identify(text: text, fileName: "Q3.pdf", hasTransactions: false, hasPositions: false)
        XCTAssertNil(id.yearEndYear)
        XCTAssertEqual(id.kind, .companyStatement)
    }

    func testYearClosingDifference() {
        let c = YearClosing(accountID: UUID(), year: 2025, statementBalance: .chf(4500), computedBalance: .chf(4400), documentID: nil)
        XCTAssertEqual(c.difference, .chf(100))
        XCTAssertFalse(c.isReconciled)
    }
}

final class ParticipationTests: XCTestCase {
    func testCompanySharesInPrivateWealthWithoutDoubleCounting() {
        let converter = CurrencyConverter()
        let company = CompanyProfile(name: "Muster GmbH")
        let bank = Account(name: "Privat", type: .checking)
        let b = BalanceEngine.balance(of: bank, at: LocalDate(iso: "2026-11-30")!,
                                      snapshots: [BalanceSnapshot(accountID: bank.id, date: LocalDate(iso: "2026-11-01")!, balance: .chf(40000), source: .statement)],
                                      transactions: [])
        let loan = Loan(name: "SD", creditor: .person, debtor: .company(company.id), principal: .chf(10000), disbursementDate: LocalDate(iso: "2026-01-01")!, interestRatePercent: 0)
        let pos = LoanLedger.position(of: loan, events: [], asOf: LocalDate(iso: "2026-11-30")!)
        let st = CompanyStatement(companyID: company.id, periodStart: LocalDate(iso: "2026-01-01")!, periodEnd: LocalDate(iso: "2026-09-30")!,
                                  isInterim: true, cash: .chf(15000), shareholderLoans: .chf(10000))
        let companyNW = NetWorthCalculator.company(st, loanPositionsAtStatementDate: [pos])
        func personal(_ include: Bool) -> PersonalNetWorth {
            NetWorthCalculator.personal(NetWorthInput(asOf: LocalDate(iso: "2026-11-30")!, balances: [b], loanPositions: [pos], company: company,
                                                      companyStatement: st, converter: converter, includeParticipation: include))
        }
        let without = personal(false), with = personal(true)
        XCTAssertEqual(without.netWorth, .chf(50000), "Bank 40'000 + Forderung 10'000")
        XCTAssertEqual(with.netWorth, .chf(55000), "+ Eigenkapital GmbH 5'000 (15'000 − 10'000 Darlehen)")
        XCTAssertTrue(with.assets.contains { $0.label.hasPrefix("Beteiligung Muster GmbH") })
        let c1 = NetWorthCalculator.consolidated(personal: without, company: companyNW, ownershipPercent: 100, converter: converter)
        let c2 = NetWorthCalculator.consolidated(personal: with, company: companyNW, ownershipPercent: 100, converter: converter)
        XCTAssertEqual(c1.netWorth, c2.netWorth, "konsolidiert identisch – keine Doppelzählung")
        XCTAssertEqual(c2.grossAssets - c2.grossLiabilities, c2.netWorth)
    }
}
