import XCTest
@testable import FinanceCore

/// Version 0.33 – Anforderung des Auftraggebers (Dezember 2026): Im Budget zählt jede Buchung im Monat, in dem sie
/// tatsächlich stattfand. Verschoben/verteilt wird nur, was der Benutzer selbst festlegt. Reste und Defizite werden in den
/// Folgemonat übertragen. 3a-Einzahlungen und Depot-Überweisungen lassen sich auf mehrere Monate verteilen.
final class ActualDateBudgetTests: XCTestCase {
    let categories = DefaultConfiguration.categories
    let converter = CurrencyConverter(baseCurrency: "CHF")
    let bank = Account(name: "Privatkonto", type: .checking)
    let pillar = Account(name: "frankly 3a", type: .pillar3a)
    let saxo = Account(name: "Saxo Depot", type: .brokerage)

    func ctx(actual: Bool = true) -> CashflowContext {
        var c = CashflowContext(accounts: [bank, pillar, saxo], categories: categories, converter: converter)
        c.budgetByActualDate = actual
        return c
    }

    func testRentCountsInMonthPaidWhenActualDateMode() {
        let rent = Transaction(accountID: bank.id, bookingDate: d("2026-11-25"), servicePeriod: .month(YearMonth(2026, 12)),
                               amount: .chf(-1200), counterparty: "Hausverwaltung", purpose: "Miete Dezember",
                               kind: .expense, categoryID: "wohnen", reviewStatus: .confirmed)
        let nov = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [rent], context: ctx())
        let dec = CashflowAnalyzer.summary(for: YearMonth(2026, 12), transactions: [rent], context: ctx())
        XCTAssertEqual(nov.expensesByCategory["wohnen"], .chf(1200), "Bezahlt im November → zählt im November-Budget")
        XCTAssertNil(dec.expensesByCategory["wohnen"])
        // Wirtschaftliche Sicht bleibt verfügbar (Beispiel 1 der Anforderungen)
        let decEco = CashflowAnalyzer.summary(for: YearMonth(2026, 12), transactions: [rent], context: ctx(actual: false))
        XCTAssertEqual(decEco.expensesByCategory["wohnen"], .chf(1200))
    }

    func testCardPurchaseCountsOnPurchaseDate() {
        let card = Account(name: "Visa", type: .creditCard)
        let t = Transaction(accountID: card.id, transactionDate: d("2026-11-29"), bookingDate: d("2026-12-02"), amount: .chf(-80),
                            counterparty: "Coop", purpose: "", kind: .expense, categoryID: "lebensmittel", reviewStatus: .confirmed)
        var c = ctx()
        c.accounts.append(card)
        XCTAssertEqual(CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [t], context: c).expensesByCategory["lebensmittel"], .chf(80),
                       "Einkauf am 29.11. gehört in den November, auch wenn die Karte ihn am 2.12. bucht")
    }

    func testUserSpreadStillApplies() {
        var premium = Transaction(accountID: bank.id, bookingDate: d("2026-11-10"), servicePeriod: ServicePeriod(start: d("2026-11-01"), end: d("2027-02-28")),
                                  amount: .chf(-400), counterparty: "Mobiliar", purpose: "", kind: .expense, categoryID: "versicherungen", reviewStatus: .confirmed)
        premium.servicePeriodManual = true
        let nov = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [premium], context: ctx())
        XCTAssertEqual(nov.expensesByCategory["versicherungen"], .chf(100), "Vom Benutzer auf 4 Monate verteilt")
    }

    func testPillar3aLumpSumCanBeSpreadOverMonths() {
        var out = Transaction(accountID: bank.id, bookingDate: d("2026-11-05"), amount: .chf(-1000), counterparty: "frankly", purpose: "Einzahlung 3a",
                              kind: .pillar3aContribution, reviewStatus: .confirmed)
        // ohne Verteilung: ganz im November
        XCTAssertEqual(CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [out], context: ctx()).pillar3aContributions, .chf(1000))
        out.servicePeriod = ServicePeriod(start: d("2026-11-01"), end: d("2027-02-28"))
        out.servicePeriodManual = true
        for m in [YearMonth(2026, 11), YearMonth(2026, 12), YearMonth(2027, 1), YearMonth(2027, 2)] {
            XCTAssertEqual(CashflowAnalyzer.summary(for: m, transactions: [out], context: ctx()).pillar3aContributions, .chf(250), "\(m)")
        }
        // Steuerlich bleibt die Einzahlung im Zahlungsjahr
        XCTAssertEqual(Pillar3aEngine.contributionsByYear(transactions: [out], limits: [:]).first?.contributions, .chf(1000))
    }

    func testInvestmentTransferIsSavingNotExpenseAndCanBeSpread() {
        var toSaxo = Transaction(accountID: bank.id, bookingDate: d("2026-11-15"), amount: .chf(-3000), counterparty: "Saxo Bank", purpose: "Einzahlung Depot",
                                 kind: .investmentTransfer, reviewStatus: .confirmed)
        let nov = CashflowAnalyzer.summary(for: YearMonth(2026, 11), transactions: [toSaxo], context: ctx())
        XCTAssertEqual(nov.expensesEconomic, .zero(), "Investieren ist keine Ausgabe")
        XCTAssertEqual(nov.investmentNetContributions, .chf(3000))
        toSaxo.servicePeriod = ServicePeriod(start: d("2026-11-01"), end: d("2027-01-31"))
        toSaxo.servicePeriodManual = true
        XCTAssertEqual(CashflowAnalyzer.summary(for: YearMonth(2026, 12), transactions: [toSaxo], context: ctx()).investmentNetContributions, .chf(1000))
    }

    func testRestsAndDeficitsCarryByDefault() {
        let s = AppSettings()
        XCTAssertTrue(s.envelopeCarryAll)
        XCTAssertTrue(s.budgetByActualDate)
        XCTAssertTrue(s.accumulates("lebensmittel", in: YearMonth(2026, 11)), "Reste werden standardmässig übertragen")
        var off = s
        off.envelopeAccumulateOff["lebensmittel"] = YearMonth(2026, 12)
        XCTAssertTrue(off.accumulates("lebensmittel", in: YearMonth(2026, 11)))
        XCTAssertFalse(off.accumulates("lebensmittel", in: YearMonth(2026, 12)), "einzeln abschaltbar, nie rückwirkend")
        // Ältere Einstellungen ohne die neuen Felder: Standard = ja
        let data = try! JSONEncoder().encode(["baseCurrency": "CHF"])
        let decoded = try! JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertTrue(decoded.envelopeCarryAll && decoded.budgetByActualDate)
    }

    func testNovemberSurplusAndDeficitCarryIntoDecember() {
        let lines = [BudgetLine(categoryID: "lebensmittel", monthlyAmount: .chf(400), validFrom: YearMonth(2026, 11)),
                     BudgetLine(categoryID: "restaurants", monthlyAmount: .chf(100), validFrom: YearMonth(2026, 11))]
        let spent: [YearMonth: [String: Money]] = [YearMonth(2026, 11): ["lebensmittel": .chf(300), "restaurants": .chf(160)]]
        let dec = EnvelopeEngine.compute(target: YearMonth(2026, 12), start: YearMonth(2026, 11), budgetLines: lines, categories: categories,
                                         allocations: [], accumulates: { id, m in AppSettings().accumulates(id, in: m) }, currency: "CHF") { m in spent[m] ?? [:] }
        XCTAssertEqual(dec.line("lebensmittel")?.carryIn, .chf(100), "Rest November +100 → Dezember")
        XCTAssertEqual(dec.line("restaurants")?.carryIn, .chf(-60), "Defizit November −60 → Dezember")
        XCTAssertEqual(dec.line("lebensmittel")?.available, .chf(500))
        XCTAssertEqual(dec.line("restaurants")?.available, .chf(40))
    }
}
