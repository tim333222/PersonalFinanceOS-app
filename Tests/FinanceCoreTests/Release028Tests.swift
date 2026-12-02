import XCTest
@testable import FinanceCore

/// Version 0.28: Mehrwährungskonten (Saxo mit CHF-, USD- und EUR-Guthaben).
/// Anforderung: nie Währungen ohne Umrechnung addieren; jede Währung bleibt erhalten.
final class MultiCurrencyAccountTests: XCTestCase {

    func testCashPerCurrencyIsNotAddedUp() {
        let lines = [
            "Saxo Bank (Schweiz) AG   Kontoauszug per 30.11.2026",
            "Instrument            Instrument     Menge   Umrechnungskurs   Eröffnungskurs   Aktueller Preis   Marktwert",
            "Alcon Inc. (ISIN: CH0432492467)   CHF   5   1.00000   64.40000   64.04000   320.20",
            "NVIDIA Corp. (ISIN: US67066G1040)   USD   3   0.84711   165.76000   156.67000   398.15",
            "Kontostand CHF   1'250.40",
            "Kontostand USD   500.00",
            "Kontostand EUR   200.00   0.93500   187.00"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.cash, Decimal(string: "1437.40"), "CHF direkt + EUR-Gegenwert in CHF aus dem Auszug")
        XCTAssertEqual(r.foreignCash, ["USD": 500], "USD ohne Gegenwert bleibt in USD")
        XCTAssertTrue(r.notes.contains { $0.contains("USD") })
    }

    func testAccountCurrencyPrefersReferenceCurrency() {
        XCTAssertEqual(DocumentIdentifier.accountCurrency(in: "Saxo  Basiswährung: CHF  Positionen USD EUR USD USD"), "CHF")
        XCTAssertEqual(DocumentIdentifier.accountCurrency(in: "Positionen USD 10 CHF 20 CHF 30 CHF"), "CHF", "häufigste Währung")
        XCTAssertEqual(DocumentIdentifier.accountCurrency(in: "Revolut EUR Statement EUR"), "EUR")
    }

    func testAllCurrenciesAndToleratedDecoding() throws {
        let saxo = Account(name: "Saxo Depot", type: .brokerage, currency: "CHF", extraCurrencies: ["USD", "EUR", "CHF"])
        XCTAssertEqual(saxo.allCurrencies, ["CHF", "USD", "EUR"])
        let data = try JSONEncoder().encode(Account(name: "Alt", type: .checking))
        XCTAssertNil(try JSONDecoder().decode(Account.self, from: data).extraCurrencies, "ältere Konten ohne Feld bleiben lesbar")
    }

    func testForeignCashPositionIsCash() {
        XCTAssertEqual(PortfolioCalculator.key(securityID: nil, name: "Liquidität USD"), "cash:USD")
        XCTAssertEqual(PortfolioCalculator.key(securityID: nil, name: "Liquidität"), "cash")
        XCTAssertEqual(PortfolioCalculator.key(securityID: nil, name: "Liquidität Partners AG"), "name:LIQUIDITAET PARTNERS AG")
    }

    func testForeignTransactionInMultiCurrencyAccountIsNoCurrencyWarning() {
        let saxo = Account(name: "Saxo Depot", type: .brokerage, currency: "CHF", extraCurrencies: ["USD"])
        let rec = ParsedRecord(rowNumber: 1, bookingDate: LocalDate(iso: "2026-11-05")!, amount: -100, currency: "USD", counterparty: "Saxo", purpose: "Gebühr")
        let plan = ImportPlanner.plan(records: [rec], account: saxo, existing: [],
                                      context: ClassifierContext(accounts: [saxo], categories: DefaultConfiguration.categories, rules: []),
                                      documentID: nil, batchID: UUID())
        XCTAssertFalse(plan.candidates.first?.transaction.reasons.contains { $0.contains("weicht von Kontowährung") } ?? true)
    }
}

/// Version 0.30: Eigene Kategorien direkt in der Durchsicht anlegen.
final class CategoryFactoryTests: XCTestCase {
    let cats = DefaultConfiguration.categories

    func testNewCategoryGetsUniqueIDAndGroup() throws {
        let r = CategoryFactory.make(name: "  Hund & Katze ", group: .persoenlich, isIncome: false, existing: cats)
        let c = try r.get()
        XCTAssertEqual(c.name, "Hund & Katze")
        XCTAssertEqual(c.group, .persoenlich)
        XCTAssertFalse(c.isIncome)
        XCTAssertTrue(c.id.hasPrefix("eigen_"))
        let second = try CategoryFactory.make(name: "Hund Katze 2", group: .persoenlich, isIncome: false, existing: cats + [c]).get()
        XCTAssertNotEqual(second.id, c.id)
    }

    func testDuplicateOrEmptyNameIsRefused() {
        let existing = cats.first { !$0.isArchived }!
        XCTAssertEqual(CategoryFactory.make(name: existing.name.uppercased(), group: .sonstiges, isIncome: false, existing: cats),
                       .failure(.duplicateName(existing.name)))
        XCTAssertEqual(CategoryFactory.make(name: "   ", group: .sonstiges, isIncome: false, existing: cats), .failure(.emptyName))
    }

    func testIncomeCategoryIsInIncomeGroup() throws {
        let c = try CategoryFactory.make(name: "Mieteinnahmen Garage", group: .wohnen, isIncome: true, existing: cats).get()
        XCTAssertEqual(c.group, .einkommen)
        XCTAssertTrue(c.isIncome)
    }
}
