import XCTest
@testable import FinanceCore

final class PortfolioCalculatorTests: XCTestCase {
    let account = UUID()
    let vwrl = Security(name: "Vanguard FTSE All-World", isin: "IE00BK5BQT80", symbol: "VWRL.SW", currency: "CHF", assetClass: .etf)
    let apple = Security(name: "Apple", isin: "US0378331005", symbol: "AAPL", currency: "USD", assetClass: .equity)
    var converter: CurrencyConverter {
        var c = CurrencyConverter()
        c.setRate("USD", Decimal(string: "0.80")!, date: nil)
        return c
    }

    func statement() -> PositionSnapshot {
        PositionSnapshot(accountID: account, date: d("2026-10-31"), positions: [
            .init(securityID: vwrl.id, name: vwrl.name, isin: vwrl.isin, quantity: 120, price: 110, marketValue: .chf(13200), costBasis: .chf(12000)),
            .init(securityID: apple.id, name: apple.name, isin: apple.isin, quantity: 10, price: 200, marketValue: Money(2000, currency: "USD"), costBasis: Money(1800, currency: "USD")),
            .init(securityID: nil, name: "Liquidität", isin: nil, quantity: 1, price: nil, marketValue: .chf(1000), costBasis: nil)
        ])
    }

    func compute(_ snaps: [PositionSnapshot], _ txs: [InvestmentTransaction] = [], _ quotes: [PriceQuote] = []) -> PortfolioSummary {
        PortfolioCalculator.compute(accountID: account, accountCurrency: "CHF", snapshots: snaps, transactions: txs,
                                    securities: [vwrl, apple], quotes: quotes, converter: converter, asOf: d("2026-11-15"))
    }

    func testStatementValuesWithFX() {
        let s = compute([statement()])
        XCTAssertEqual(s.total, .chf(15800), "13'200 + 2'000 USD × 0.80 + 1'000")
        XCTAssertEqual(s.invested, .chf(13440), "12'000 + 1'800 USD × 0.80")
        XCTAssertEqual(s.cash, .chf(1000))
        XCTAssertEqual(s.positions.last?.isCash, true, "Liquidität zuletzt")
    }

    func testLiveQuoteRevaluesAndShowsChange() {
        let quotes = [PriceQuote(securityID: vwrl.id, date: d("2026-11-13"), price: 118, currency: "CHF", source: "Yahoo"),
                      PriceQuote(securityID: vwrl.id, date: d("2026-11-14"), price: 120, currency: "CHF", source: "Yahoo")]
        let p = compute([statement()], [], quotes).positions.first { $0.securityID == vwrl.id }!
        XCTAssertEqual(p.marketValue, .chf(14400))
        XCTAssertEqual(p.unrealizedGain, .chf(2400))
        XCTAssertEqual(p.unrealizedPercent, Decimal(string: "0.2"))
        XCTAssertEqual(p.priceChange?.rounded(4), Decimal(string: "0.0169"), "118 → 120")
    }

    func testBuyAndSellAfterStatement() {
        let txs = [
            InvestmentTransaction(accountID: account, securityID: vwrl.id, date: d("2026-11-05"), type: .buy, quantity: 10, pricePerUnit: 115, grossAmount: .chf(1150), fee: .chf(5)),
            InvestmentTransaction(accountID: account, securityID: vwrl.id, date: d("2026-11-10"), type: .sell, quantity: 30, pricePerUnit: 118, grossAmount: .chf(3540), fee: .chf(5))
        ]
        let s = compute([statement()], txs)
        let p = s.positions.first { $0.securityID == vwrl.id }!
        XCTAssertEqual(p.quantity, 100, "120 + 10 − 30")
        // Einstand: 12'000 + 1'155 = 13'155 für 130 Stk → 30 Stk verkauft: 13'155 × 30/130 = 3'035.77
        XCTAssertEqual(p.costBasis, .chf(Decimal(string: "10119.23")!))
        XCTAssertEqual(p.realizedGain, .chf(Decimal(string: "499.23")!), "3'540 − 5 − 3'035.77")
        XCTAssertEqual(s.cash, .chf(3380), "1'000 − 1'155 + 3'535")
        XCTAssertEqual(p.marketValue, .chf(11800), "Kurs aus letzter Transaktion 118 × 100")
    }

    func testManualQuantityEditIsKeptAndLaterTradesApply() {
        let first = compute([statement()])
        // Benutzer korrigiert Apple von 10 auf 12 Stück
        var edited = PortfolioCalculator.snapshot(from: first, accountID: account, date: d("2026-11-12"), appliedTransactionIDs: [], note: "Anzahl Apple korrigiert")
        if let i = edited.positions.firstIndex(where: { $0.securityID == apple.id }) { edited.positions[i].quantity = 12 }
        let buy = InvestmentTransaction(accountID: account, securityID: apple.id, date: d("2026-11-12"), type: .buy, quantity: 3, pricePerUnit: 210,
                                        grossAmount: Money(630, currency: "USD"))
        let s = compute([statement(), edited], [buy])
        XCTAssertEqual(s.positions.first { $0.securityID == apple.id }?.quantity, 15, "12 (korrigiert) + 3 (danach gekauft)")
        XCTAssertEqual(s.baseSnapshot?.editNote, "Anzahl Apple korrigiert")
    }

    func testSeveralEditsOnSameDayLatestWins() {
        let first = compute([statement()])
        var e1 = PortfolioCalculator.snapshot(from: first, accountID: account, date: d("2026-11-12"), appliedTransactionIDs: [], note: "1", sequence: 1)
        e1.positions[0].quantity = 125
        var e2 = PortfolioCalculator.snapshot(from: first, accountID: account, date: d("2026-11-12"), appliedTransactionIDs: [], note: "2", sequence: 2)
        e2.positions[0].quantity = 131
        e1.editedAt = e2.editedAt   // gleiche Sekunde
        XCTAssertEqual(compute([statement(), e2, e1]).positions.first { $0.securityID == vwrl.id }?.quantity, 131)
        XCTAssertEqual(PortfolioCalculator.nextSequence(for: account, in: [e1, e2]), 3)
    }

    func testRemovedPositionDisappears() {
        let first = compute([statement()])
        var edited = PortfolioCalculator.snapshot(from: first, accountID: account, date: d("2026-11-12"), appliedTransactionIDs: [], note: "Apple entfernt")
        edited.positions.removeAll { $0.securityID == apple.id }
        XCTAssertNil(compute([statement(), edited]).positions.first { $0.securityID == apple.id })
    }

    func testOldSnapshotJSONWithoutNewFields() throws {
        let snap = statement()
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as! [String: Any]
        json.removeValue(forKey: "appliedTransactionIDs"); json.removeValue(forKey: "editNote"); json.removeValue(forKey: "editedAt")
        let back = try JSONDecoder().decode(PositionSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.appliedTransactionIDs)
    }
}
