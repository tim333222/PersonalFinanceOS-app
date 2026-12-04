import XCTest
@testable import FinanceCore

/// Swisscard-Kartenrechnung (Cashback Cards) im Layout des Originals, mit erfundenen Personen, Nummern und Beträgen.
/// Anforderung des Auftraggebers (Dezember 2026): Kartenrechnungen richtig einlesen – mehrere Karten auf einer Rechnung,
/// Übersicht „Saldo letzte Rechnung … Neuer Saldo“, Seitenübertrag, Fremdwährungszuschlag; die Zahlung vom Bankkonto
/// ist ein interner Transfer an die Karte, die Ausgaben kommen von der Kartenrechnung.
final class SwisscardStatementTests: XCTestCase {

    static let lines: [String] = [
        "                                                                                                                               Issued by",
        "Swisscard AECS GmbH        Telefon           +41 44 000 00 00                                                     Swisscard AECS GmbH",
        "Postfach 227",
        "CH-8810 Horgen",
        "www.cashback-cards.ch",
        "",
        "Kontonummer                      4000 1111 222                                   HERR",
        "Cashback                         4000 1111 222                                   MAX MUSTER",
        "Ausgabenlimite                   CHF 5'000.00                                    MUSTERWEG 1",
        "Teilzahlungsoption               nicht aktiviert                                 8000 ZÜRICH",
        "Rechnungsperiode                 25.10.26 – 24.11.26",
        "Rechnungsdatum                   24.11.2026",
        "Zahlbar bis                      16.12.2026",
        "",
        "Kontoinhaber",
        "MAX MUSTER",
        "Rechnung",
        "Cashback Cards",
        " Saldo letzte            Ihre Zahlungen                     Total neue                  Neuer Saldo zu        Mindestzahlung",
        " Rechnung                                                   Transaktionen               unseren Gunsten",
        " CHF 300.10              CHF 300.15                         CHF 574.05                  CHF 574.00            CHF 574.00",
        "",
        "Nichts verschenken",
        "Hinterlegen Sie Ihre Cashback American Express® bei Netflix, Apple Music, Uber und sammeln Sie",
        "automatisch und regelmässig 1 % Cashback.",
        "Datum                    Transaktion                                                                               Betrag in CHF",
        "Ihre Zahlungen",
        "26.10.2026               IHRE ZAHLUNG – BESTEN DANK                                                                         300.15",
        "Neue Transaktionen",
        "                         3700 00XXXX X1234 MAX MUSTER Cashback American Express",
        "01.11.2026               BEST SECRET GMBH, ASCHHEIM                                                                           51.25",
        "                         CHF 50.00, +2.5% Bearbeitungszuschlag (Auslandstransaktion)",
        "03.11.2026               COOP CITY BERN, BERN                                                                                 12.40",
        "05.11.2026               MIGROS ZÜRICH CITY, ZÜRICH                                                                            8.90",
        "07.11.2026               BOOKING.COM B.V., AMSTERDAM                                                                         210.00",
        "                         Zwischentotal                                                                                      282.55",
        "                                                                                                          Bitte wenden – Seite 1/2",
        "                                                                                                                                   Übertrag                       282.55",
        "10.11.2026                       DIGITEC - GALAXUS ONLINE, ZUERICH                                                                                                 99.00",
        "                                 Total der Transaktionen MAX MUSTER                                                                                               381.55",
        "                                 3700 11XXXX X5678 MAX MUSTER Platinum Card",
        "24.10.2026                       SELECTA AG, KIRCHBERG                                                                                                               2.50",
        "29.10.2026                       MY SWISSCOM, BERN                                                                                                                  40.00",
        "                                 Total der Transaktionen MAX MUSTER                                                                                                42.50",
        "                                 5100 22XX XXXX 9999 MAX MUSTER Cashback World Mastercard",
        "28.10.2026                       REVOLUT**1111*, ZURICH                                                                                                           100.00",
        "12.11.2026                       REVOLUT**1111*, ZURICH                                                                                                            50.00",
        "                                 Total der Transaktionen MAX MUSTER                                                                                               150.00",
        "                                 Total neue Transaktionen                                                                                                         574.05",
        "Übersicht Cashback",
        "Stand Ihres Cashbacks per Rechnungsdatum 24.11.2026                                                                                                      CHF        12.34",
        "Nächste Gutschrift erfolgt am 24.10.2027",
        "Der Cashback wird einmal jährlich dem Kartenkonto gutgeschrieben, vorausgesetzt, es ist zu diesem Zeitpunkt ungekündigt.",
        "Informationen zur Rechnung",
        "Bankverbindung: Musterbank AG, IBAN: CH12 3456 7890 1234 5678 9, Bitte geben Sie im Mitteilungsfeld",
        "immer Ihre Kartenkontonummer an.",
        "                                                                                                                                                                  Seite 2/2",
    ]

    var parsed: StatementParseResult { StatementTextParser.parse(lines: Self.lines, mode: .creditCard) }

    func describe(_ r: StatementParseResult) -> String {
        r.records.map { "\($0.bookingDate?.iso ?? "-") \($0.amount.map { "\($0)" } ?? "-") \($0.purpose)" }.joined(separator: "\n")
    }

    func testAllTransactionsOfAllCardsAreRead() {
        let r = parsed
        XCTAssertEqual(r.records.count, 10, describe(r))
        XCTAssertEqual(r.records.filter { ($0.amount ?? 0) > 0 }.count, 1, "Nur die Zahlung ist eine Gutschrift\n\(describe(r))")
        XCTAssertEqual(r.records.first { $0.purpose.contains("IHRE ZAHLUNG") }?.amount, 300.15)
        XCTAssertEqual(r.records.first { $0.purpose.contains("DIGITEC") }?.amount, -99)
        XCTAssertEqual(r.records.filter { $0.purpose.contains("REVOLUT") }.count, 2)
    }

    func testSummaryPeriodAndReconciliation() {
        let r = parsed
        XCTAssertEqual(r.meta.periodStart, d("2026-10-25"))
        XCTAssertEqual(r.meta.periodEnd, d("2026-11-24"))
        XCTAssertEqual(r.meta.openingBalance, Decimal(string: "300.10"), "Saldo letzte Rechnung – nicht der Seitenübertrag")
        XCTAssertEqual(r.meta.closingBalance, Decimal(string: "574.00"), "Neuer Saldo zu unseren Gunsten")
        XCTAssertEqual(r.reconciliation?.isBalanced, true, "\(String(describing: r.reconciliation))\n\(describe(r))")
        XCTAssertTrue(r.warnings.isEmpty, r.warnings.joined(separator: " | "))
    }

    func testNoNoiseAppendedToTransactions() {
        let r = parsed
        for rec in r.records {
            for noise in ["XXXX", "Bitte wenden", "Neue Transaktionen", "Cashback wird", "Übersicht", "Bankverbindung", "Total"] {
                XCTAssertFalse(rec.purpose.contains(noise), "„\(noise)“ in \(rec.purpose)")
            }
        }
        XCTAssertTrue(r.records.first { $0.purpose.contains("BEST SECRET") }?.purpose.contains("Bearbeitungszuschlag") ?? false,
                      "Fremdwährungszuschlag bleibt beim Kauf")
    }

    func testIdentifiedAsSwisscardWithAllCards() {
        let text = Self.lines.joined(separator: "\n")
        let id = DocumentIdentifier.identify(text: text, fileName: "20261124_Kartenrechnung.pdf", hasTransactions: true, hasPositions: false)
        XCTAssertEqual(id.kind, .creditCardStatement)
        XCTAssertEqual(id.institution?.name, "Swisscard")
        XCTAssertEqual(Set(id.cardLast4s), ["1234", "5678", "9999"])
        // Konto in der Einrichtung mit der Mastercard-Nummer angelegt → trotzdem richtig zugeordnet
        let inst = Institution(name: "Swisscard", kind: .creditCardIssuer)
        var card = Account(name: "Swisscard Kreditkarte", institutionID: inst.id, type: .creditCard)
        card.cardLast4 = "9999"
        let bank = Account(name: "ZKB Privatkonto", type: .checking)
        let match = OwnAccountRecognizer.matchDocument(id, text: text, accounts: [bank, card], institutions: [inst])
        XCTAssertEqual(match?.account.id, card.id, match?.reason ?? "keine Zuordnung")
    }

    func testImportedPaymentAndTopUpsAreTransfersPurchasesAreExpenses() {
        let inst = Institution(name: "Swisscard", kind: .creditCardIssuer)
        let card = Account(name: "Swisscard Kreditkarte", institutionID: inst.id, type: .creditCard)
        let revolut = Account(name: "Revolut Privatkonto", type: .checking)
        let r = parsed
        var ctx = ClassifierContext(accounts: [card, revolut], categories: DefaultConfiguration.categories, rules: [])
        ctx.institutions = [inst]
        let plan = ImportPlanner.plan(records: r.records, account: card, existing: [], context: ctx, documentID: UUID(), batchID: UUID(),
                                      meta: r.meta, reconciliation: r.reconciliation, warnings: r.warnings)
        let txs = plan.candidates.map(\.transaction)
        XCTAssertEqual(txs.count, 10)
        XCTAssertEqual(txs.first { $0.purpose.contains("IHRE ZAHLUNG") }?.kind, .creditCardSettlement, "Zahlung = Transfer an die Karte")
        for t in txs where t.purpose.contains("REVOLUT") {
            XCTAssertEqual(t.kind, .internalTransfer, "Revolut aufgeladen = Umbuchung")
            XCTAssertEqual(t.linkedAccountID, revolut.id)
        }
        XCTAssertFalse(txs.contains { $0.purpose.contains("COOP") && $0.kind.flowClass != .consumption && $0.kind != .unclassified })
        XCTAssertEqual(plan.balanceSnapshot?.balance, .chf(-574), "Kartenschuld am Rechnungsdatum")
        XCTAssertEqual(plan.balanceSnapshot?.date, d("2026-11-24"))
    }

    func testLatePostedPurchaseBelongsToItsStatementInContinuityCheck() {
        // Oktober-Rechnung bis 24.10. (Saldo −300.10), November-Rechnung bis 24.11. (−574.00). Selecta vom 24.10.
        // steht erst auf der November-Rechnung – trotzdem keine Differenz.
        let card = Account(name: "Swisscard", type: .creditCard)
        let oct = UUID(), nov = UUID()
        let snaps = [BalanceSnapshot(accountID: card.id, date: d("2026-10-24"), balance: .chf(-300.10), source: .statement, documentID: oct),
                     BalanceSnapshot(accountID: card.id, date: d("2026-11-24"), balance: .chf(-574), source: .statement, documentID: nov)]
        let r = parsed
        let txs = r.records.map { rec in
            Transaction(accountID: card.id, bookingDate: rec.bookingDate!, amount: Money(rec.amount!, currency: "CHF"), purpose: rec.purpose,
                        kind: .expense, reviewStatus: .confirmed, sourceDocumentID: nov)
        }
        XCTAssertEqual(BalanceContinuity.gaps(for: card, snapshots: snaps, transactions: txs), [])
    }
}
