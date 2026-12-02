import XCTest
@testable import FinanceCore

/// Version 0.27: Saxo-Positionen mit umbrochenen Namen und Fremdwährungen (Anforderung: alle Positionen eines
/// Saxo-Auszugs erkennen; Marktwert in CHF, Kurs in Instrumentwährung).
final class SaxoPortfolioTests: XCTestCase {

    // Echter Aufbau eines Saxo-Auszugs (Abschnitt „Aktien“), Werte aus einem Beispiel des Auftraggebers.
    static let header = [
        "Aktien",
        "Instrument            Instrument     Menge   Umrechnungskurs   Eröffnungskurs/-   Aktueller Preis   Kursänderung in %   Nicht        Marktwert   Marktwert %",
        "                      enwährung                                preis                                                  realisierter G/V"
    ]
    static let alconNumbers = "                      CHF            5       1.00000           64.40000           64.04000          -0.56 %             -1.80        320.20      1.80 %"
    static let bpLine = "BP Plc (ISIN: GB0007980591)   EUR   20       0.91747            6.51900            6.82900           4.76 %              6.25        125.31      0.71 %"
    static let nestleNumbers = "                      CHF            2       1.00000           78.64000           86.52000          10.02 %             15.76        173.04      0.98 %"
    static let nvidiaNumbers = "                      USD            3       0.84711          165.76000          156.67000          -5.48 %            -18.98        398.15      2.24 %"

    func assertSaxoSample(_ r: PortfolioParseResult, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.positions.count, 4, "alle vier Positionen", file: file, line: line)
        guard r.positions.count == 4 else { return }
        let byISIN = Dictionary(uniqueKeysWithValues: r.positions.compactMap { p in p.isin.map { ($0, p) } })
        let alcon = byISIN["CH0432492467"], bp = byISIN["GB0007980591"], nestle = byISIN["CH0038863350"], nvidia = byISIN["US67066G1040"]
        XCTAssertEqual(alcon?.name, "Alcon Inc.", file: file, line: line)
        XCTAssertEqual(alcon?.quantity, 5, file: file, line: line)
        XCTAssertEqual(alcon?.price, Decimal(string: "64.04"), "aktueller Preis, nicht Eröffnungskurs", file: file, line: line)
        XCTAssertEqual(alcon?.marketValue, Decimal(string: "320.20"), file: file, line: line)
        XCTAssertEqual(alcon?.marketValueCurrency, "CHF", file: file, line: line)

        XCTAssertEqual(bp?.name, "BP Plc", file: file, line: line)
        XCTAssertEqual(bp?.quantity, 20, file: file, line: line)
        XCTAssertEqual(bp?.price, Decimal(string: "6.829"), file: file, line: line)
        XCTAssertEqual(bp?.currency, "EUR", "Kurs in Instrumentwährung", file: file, line: line)
        XCTAssertEqual(bp?.marketValue, Decimal(string: "125.31"), file: file, line: line)
        XCTAssertEqual(bp?.marketValueCurrency, "CHF", "Saxo weist den Marktwert in CHF aus", file: file, line: line)

        XCTAssertEqual(nestle?.name, "Nestle SA", file: file, line: line)
        XCTAssertEqual(nestle?.quantity, 2, file: file, line: line)
        XCTAssertEqual(nestle?.marketValue, Decimal(string: "173.04"), file: file, line: line)

        XCTAssertEqual(nvidia?.name, "NVIDIA Corp.", file: file, line: line)
        XCTAssertEqual(nvidia?.quantity, 3, file: file, line: line)
        XCTAssertEqual(nvidia?.price, Decimal(string: "156.67"), file: file, line: line)
        XCTAssertEqual(nvidia?.currency, "USD", file: file, line: line)
        XCTAssertEqual(nvidia?.marketValue, Decimal(string: "398.15"), file: file, line: line)
        XCTAssertEqual(nvidia?.marketValueCurrency, "CHF", file: file, line: line)

        let sum = r.positions.compactMap(\.marketValue).reduce(Decimal(0), +)
        XCTAssertEqual(sum, Decimal(string: "1016.70"), "Summe in CHF", file: file, line: line)
    }

    /// PDF-Text, bei dem die Zahlen zwischen den beiden Namenszeilen stehen (vertikal zentriert).
    func testSaxoWrappedNamesNumbersInBetween() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:", Self.alconNumbers, "CH0432492467)",
            Self.bpLine,
            "Nestle SA (ISIN:", Self.nestleNumbers, "CH0038863350)",
            "NVIDIA Corp. (ISIN:", Self.nvidiaNumbers, "US67066G1040)"
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// PDF-Text, bei dem die Zahlen auf der ersten Namenszeile stehen und die ISIN darunter.
    func testSaxoWrappedNamesNumbersOnFirstLine() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:" + Self.alconNumbers, "CH0432492467)",
            Self.bpLine,
            "Nestle SA (ISIN:" + Self.nestleNumbers, "CH0038863350)",
            "NVIDIA Corp. (ISIN:" + Self.nvidiaNumbers, "US67066G1040)"
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// PDF-Text mit Name, ISIN und Zahlen in je eigener Zeile.
    func testSaxoNameIsinNumbersOnSeparateLines() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN:", "CH0432492467)", Self.alconNumbers,
            Self.bpLine,
            "Nestle SA (ISIN:", "CH0038863350)", Self.nestleNumbers,
            "NVIDIA Corp. (ISIN:", "US67066G1040)", Self.nvidiaNumbers
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// Alles auf einer Zeile.
    func testSaxoSingleLineRows() {
        let lines = Self.header + [
            "Alcon Inc. (ISIN: CH0432492467)" + Self.alconNumbers,
            Self.bpLine,
            "Nestle SA (ISIN: CH0038863350)" + Self.nestleNumbers,
            "NVIDIA Corp. (ISIN: US67066G1040)" + Self.nvidiaNumbers
        ]
        assertSaxoSample(PortfolioTextParser.parse(lines: lines))
    }

    /// Unbekannte Börse oder Kürzel in Grossbuchstaben: Position bleibt erhalten (nur ohne Ticker).
    func testUnknownExchangeKeepsPosition() {
        let lines = [
            "Instrument            Symbol        Menge     Kurs     Marktwert",
            "Some Dublin ETF       ABCD:XDUB        10     5.00        50.00",
            "Vanguard FTSE All-World VWRL:XSWX       4   118.00       472.00"
        ]
        let r = PortfolioTextParser.parse(lines: lines)
        XCTAssertEqual(r.positions.count, 2)
        XCTAssertEqual(r.positions.first?.quantity, 10)
        XCTAssertNil(r.positions.first?.symbol)
        XCTAssertEqual(r.positions.last?.symbol, "VWRL.SW")
    }

    /// Umrechnungskurs wird nicht mit einem Kurs verwechselt.
    func testConvertedTupleUsesPlausibleRate() {
        let nums: [Decimal] = [20, Decimal(string: "0.91747")!, Decimal(string: "6.519")!, Decimal(string: "6.829")!,
                               Decimal(string: "4.76")!, Decimal(string: "6.25")!, Decimal(string: "125.31")!, Decimal(string: "0.71")!]
        let t = PortfolioTextParser.bestConvertedTuple(nums, currency: "EUR")
        XCTAssertEqual(t?.q, 20)
        XCTAssertEqual(t?.p, Decimal(string: "6.829"))
        XCTAssertEqual(t?.fx, Decimal(string: "0.91747"))
        XCTAssertEqual(t?.v, Decimal(string: "125.31"))
    }
}

/// Version 0.27: Eigene Konten aus der Einrichtung (Name, Bank, IBAN, Kartenziffern, Stichwörter) steuern die Zuordnung von
/// Auszügen und erkennen Umbuchungen (Anforderung: Umbuchungen zwischen eigenen Konten zählen nie als Ausgabe/Einnahme).
final class OwnAccountRecognitionTests: XCTestCase {
    let cats = DefaultConfiguration.categories
    let ubs = Institution(name: "UBS", kind: .bank)
    let viseca = Institution(name: "Viseca", kind: .creditCardIssuer)
    lazy var privat = Account(name: "UBS Privatkonto", institutionID: ubs.id, type: .checking, iban: "CH93 0076 2011 6238 5295 7")
    lazy var spar = Account(name: "UBS Sparkonto", institutionID: ubs.id, type: .savings)
    lazy var gold = Account(name: "Visa Gold", institutionID: viseca.id, type: .creditCard, cardLast4: "1111")
    lazy var silver = Account(name: "Mastercard Silber", institutionID: viseca.id, type: .creditCard, cardLast4: "2222")
    lazy var ferien = Account(name: "Ferien", type: .savings, iban: "CH56 0483 5012 3456 7800 9", keywords: ["Ferienkonto"])

    func identity(_ kind: DocumentKind, institution: String?, iban: String? = nil, card: String? = nil) -> DocumentIdentity {
        DocumentIdentity(kind: kind, institution: institution.flatMap { n in KnownInstitution.all.first { $0.name == n } },
                         iban: iban, cardLast4: card, accountNumber: nil, currency: "CHF", statementDate: nil, companyHolder: nil,
                         confidence: .high, reasons: [])
    }
    func tx(_ account: Account, _ amount: Decimal, _ counterparty: String, _ purpose: String = "") -> Transaction {
        Transaction(accountID: account.id, bookingDate: LocalDate(iso: "2026-11-12")!, amount: .chf(amount), counterparty: counterparty, purpose: purpose)
    }
    func context(owner: String = "") -> ClassifierContext {
        var c = ClassifierContext(accounts: [privat, spar, gold, silver, ferien], categories: cats, rules: [])
        c.institutions = [ubs, viseca]
        c.ownerName = owner
        return c
    }

    // MARK: Auszüge dem richtigen Konto zuordnen

    func testSavingsStatementGoesToSavingsAccountByName() {
        let id = identity(.bankStatement, institution: "UBS")
        let m = OwnAccountRecognizer.matchDocument(id, text: "UBS Switzerland AG Kontoauszug Sparkonto 01.11.–30.11.2026",
                                                   accounts: [privat, spar, gold, silver], institutions: [ubs, viseca])
        XCTAssertEqual(m?.account.id, spar.id, "„Sparkonto“ aus deinem Kontonamen steht im Auszug")
    }

    func testCardStatementGoesToCardByLastDigits() {
        let id = identity(.creditCardStatement, institution: "Viseca", card: "2222")
        let m = OwnAccountRecognizer.matchDocument(id, text: "Viseca Card Services Monatsrechnung Karte XXXX XXXX XXXX 2222",
                                                   accounts: [privat, spar, gold, silver], institutions: [ubs, viseca])
        XCTAssertEqual(m?.account.id, silver.id)
    }

    func testAmbiguousDocumentIsNotGuessed() {
        // Zwei UBS-Privatkonten, Auszug ohne Hinweis welches → kein Raten
        let miete = Account(name: "UBS Mietkonto", institutionID: ubs.id, type: .checking)
        let id = identity(.bankStatement, institution: "UBS")
        let m = OwnAccountRecognizer.matchDocument(id, text: "UBS Switzerland AG Kontoauszug", accounts: [privat, miete], institutions: [ubs])
        XCTAssertNil(m)
    }

    func testIBANWins() {
        let id = identity(.bankStatement, institution: "UBS", iban: "CH9300762011623852957")
        let m = OwnAccountRecognizer.matchDocument(id, text: "", accounts: [privat, spar], institutions: [ubs])
        XCTAssertEqual(m?.account.id, privat.id)
    }

    // MARK: Umbuchungen zwischen eigenen Konten

    func testOwnIBANInTextIsTransfer() {
        let r = TransactionClassifier.classify(tx(privat, -500, "Tim Muster", "Übertrag CH56 0483 5012 3456 7800 9"), context: context())
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.linkedAccountID, ferien.id)
        XCTAssertEqual(r.confidence, .high)
    }

    func testOwnKeywordIsTransfer() {
        let r = TransactionClassifier.classify(tx(privat, -200, "", "Dauerauftrag Ferienkonto"), context: context())
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.linkedAccountID, ferien.id)
    }

    func testAccountNameWithTransferWordIsTransfer() {
        let r = TransactionClassifier.classify(tx(privat, -1000, "", "Kontoübertrag auf Sparkonto"), context: context())
        XCTAssertEqual(r.kind, .internalTransfer)
        XCTAssertEqual(r.linkedAccountID, spar.id)
    }

    func testTransferToOwnNameIsTransferNotPersonPayment() {
        let r = TransactionClassifier.classify(tx(privat, -300, "Tim Muster", "TWINT Senden"), context: context(owner: "Tim Muster"))
        XCTAssertEqual(r.kind, .internalTransfer, "Geld an dich selbst ist keine Ausgabe")
        let salary = TransactionClassifier.classify(tx(privat, 6000, "Tim Muster", "Lohn November Arbeitgeber AG"), context: context(owner: "Tim Muster"))
        XCTAssertNotEqual(salary.kind, .internalTransfer, "Lohn mit eigenem Namen bleibt Lohn")
    }

    func testOwnCardDigitsLinkSettlementToRightCard() {
        let r = TransactionClassifier.classify(tx(privat, -812.40, "Viseca Card Services SA", "Rechnung Karte XXXX 2222"), context: context())
        XCTAssertEqual(r.kind, .creditCardSettlement)
        XCTAssertEqual(r.linkedAccountID, silver.id)
    }

    func testSettlementWithSeveralCardsIsNotGuessed() {
        let r = TransactionClassifier.classify(tx(privat, -812.40, "Viseca Card Services SA", "Kreditkartenabrechnung November"), context: context())
        XCTAssertEqual(r.kind, .creditCardSettlement)
        XCTAssertNil(r.linkedAccountID, "zwei Viseca-Karten ohne Ziffern: nicht raten")
    }

    func testOldAccountsWithoutNewFieldsStillDecode() throws {
        // Konto aus Version 0.26 (ohne cardLast4/keywords) muss weiterhin lesbar sein
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Privatkonto","owner":{"person":{}},"type":"checking","currency":"CHF","isArchived":false,"notes":""}"#
        let old = try? JSONDecoder().decode(Account.self, from: Data(json.utf8))
        let encoded = try JSONEncoder().encode(Account(name: "Privatkonto", type: .checking))
        let roundTrip = try JSONDecoder().decode(Account.self, from: encoded)
        XCTAssertNil(roundTrip.cardLast4)
        XCTAssertNil(roundTrip.keywords)
        if let old { XCTAssertNil(old.cardLast4) }
    }
}

/// Version 0.27: Abstimmung Auszug ↔ Buchungen (Anforderung: fehlende oder doppelte Buchungen auffinden).
final class BalanceContinuityTests: XCTestCase {
    let account = Account(name: "UBS Privatkonto", type: .checking)
    func d(_ s: String) -> LocalDate { LocalDate(iso: s)! }
    func snap(_ date: String, _ amount: Decimal) -> BalanceSnapshot {
        BalanceSnapshot(accountID: account.id, date: d(date), balance: .chf(amount), source: .statement)
    }
    func tx(_ date: String, _ amount: Decimal, _ text: String) -> Transaction {
        Transaction(accountID: account.id, bookingDate: d(date), amount: .chf(amount), counterparty: text, purpose: "")
    }

    func testMatchingStatementsHaveNoGap() {
        let gaps = BalanceContinuity.gaps(for: account, snapshots: [snap("2026-10-31", 1000), snap("2026-11-30", 700)],
                                          transactions: [tx("2026-11-05", -200, "Miete"), tx("2026-11-12", -100, "Coop")])
        XCTAssertTrue(gaps.isEmpty)
    }

    func testDuplicateBookingIsFound() {
        let first = tx("2026-11-12", -100, "Coop"), second = tx("2026-11-13", -100, "COOP-4512")
        let gaps = BalanceContinuity.gaps(for: account, snapshots: [snap("2026-10-31", 1000), snap("2026-11-30", 700)],
                                          transactions: [tx("2026-11-05", -200, "Miete"), first, second])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.difference, .chf(100), "CHF 100 zu viel belastet")
        XCTAssertEqual(Set(gaps.first?.suspectedDuplicates ?? []), [first.id, second.id])
    }

    func testMissingBookingIsFound() {
        let gaps = BalanceContinuity.gaps(for: account, snapshots: [snap("2026-10-31", 1000), snap("2026-11-30", 700)],
                                          transactions: [tx("2026-11-05", -200, "Miete")])
        XCTAssertEqual(gaps.first?.difference, .chf(-100), "eine Belastung von CHF 100 fehlt")
        XCTAssertEqual(gaps.first?.suspectedDuplicates, [])
    }

    func testDepotIsNotChecked() {
        let depot = Account(name: "Saxo", type: .brokerage)
        XCTAssertTrue(BalanceContinuity.gaps(for: depot, snapshots: [], transactions: []).isEmpty)
    }
}

/// Version 0.27: Zufällig gleiche Beträge auf zwei Konten sind keine Umbuchung, wenn eine Seite ein sicher erkannter Händler ist.
final class TransferMatcherPrecisionTests: XCTestCase {
    func testMerchantPurchaseIsNotPairedWithUnrelatedCredit() {
        let card = Account(name: "Visa", type: .creditCard)
        let bank = Account(name: "Privatkonto", type: .checking)
        var coop = Transaction(accountID: card.id, bookingDate: LocalDate(iso: "2026-11-10")!, amount: .chf(-50), counterparty: "Coop", purpose: "")
        coop.kind = .expense
        coop.confidence = .high
        var friend = Transaction(accountID: bank.id, bookingDate: LocalDate(iso: "2026-11-11")!, amount: .chf(50), counterparty: "Lisa Muster", purpose: "TWINT")
        friend.kind = .personalAdvanceRepaid
        friend.confidence = .low
        XCTAssertTrue(TransferMatcher.findPairs(in: [coop, friend], accounts: [card, bank]).isEmpty)
    }

    func testUnknownTransferBetweenOwnAccountsIsStillPaired() {
        let bank = Account(name: "Privatkonto", type: .checking)
        let savings = Account(name: "Sparkonto", type: .savings)
        var out = Transaction(accountID: bank.id, bookingDate: LocalDate(iso: "2026-11-10")!, amount: .chf(-500), counterparty: "", purpose: "Auftrag 4711")
        out.kind = .expense
        out.confidence = .low
        var inc = Transaction(accountID: savings.id, bookingDate: LocalDate(iso: "2026-11-11")!, amount: .chf(500), counterparty: "", purpose: "Gutschrift 4711")
        inc.kind = .income
        inc.confidence = .low
        let pairs = TransferMatcher.findPairs(in: [out, inc], accounts: [bank, savings])
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.suggestedKind, .internalTransfer)
    }
}

/// Version 0.27: Buchungen mit „Übertrag“ im Text (Kontoübertrag) gehen beim Einlesen nicht mehr verloren
/// (Anforderung: keine Buchung stillschweigend verwerfen).
final class TransferLineParsingTests: XCTestCase {
    func testAccountTransferLineIsABookingNotACarryOver() {
        let lines = [
            "UBS Switzerland AG",
            "Kontoauszug 01.11.2026 - 30.11.2026",
            "Saldovortrag 5'000.00",
            "02.11.2026 Lohn November Arbeitgeber AG 4'800.00 9'800.00",
            "03.11.2026 Kontoübertrag auf Sparkonto 1'000.00 8'800.00",
            "Übertrag von Seite 1 8'800.00",
            "20.11.2026 Viseca Card Services 812.40 7'987.60",
            "Schlusssaldo 7'987.60"
        ]
        let r = StatementTextParser.parse(lines: lines)
        XCTAssertEqual(r.records.count, 3, "Lohn, Kontoübertrag, Viseca")
        let transfer = r.records.first { ($0.counterparty + $0.purpose).contains("Kontoübertrag") }
        XCTAssertEqual(transfer?.amount, -1000)
        XCTAssertEqual(r.records.last?.amount, Decimal(string: "-812.40"), "Vorzeichen aus dem laufenden Saldo")
        XCTAssertEqual(r.meta.openingBalance, 5000)
        XCTAssertEqual(r.meta.closingBalance, Decimal(string: "7987.60"))
    }

    func testCarryOverLineDetection() {
        XCTAssertTrue(StatementTextParser.isCarryOverLine(TextNormalizer.normalize("Übertrag von Seite 1   12'345.00")))
        XCTAssertTrue(StatementTextParser.isCarryOverLine(TextNormalizer.normalize("Übertrag 12'345.00")))
        XCTAssertFalse(StatementTextParser.isCarryOverLine(TextNormalizer.normalize("03.11.2026 Kontoübertrag auf Sparkonto 1'000.00")))
        XCTAssertFalse(StatementTextParser.isCarryOverLine(TextNormalizer.normalize("Übertrag an Lisa Muster 50.00")))
    }
}
