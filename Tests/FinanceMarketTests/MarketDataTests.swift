import XCTest
@testable import FinanceMarket

final class MarketParsingTests: XCTestCase {

    func testYahooChart() throws {
        let json = #"{"chart":{"result":[{"meta":{"currency":"CHF","symbol":"VWRL.SW","exchangeName":"EBS","regularMarketPrice":118.34,"regularMarketTime":1762160400}}],"error":null}}"#
        let q = try MarketParsing.yahooChart(Data(json.utf8), symbol: "VWRL.SW")
        XCTAssertEqual(q.price, Decimal(string: "118.34"))
        XCTAssertEqual(q.currency, "CHF")
        XCTAssertNotNil(q.marketTime)
    }

    func testYahooPenceAreConverted() throws {
        let json = #"{"chart":{"result":[{"meta":{"currency":"GBp","regularMarketPrice":2450}}],"error":null}}"#
        let q = try MarketParsing.yahooChart(Data(json.utf8), symbol: "VUSA.L")
        XCTAssertEqual(q.price, 24.5)
        XCTAssertEqual(q.currency, "GBP")
    }

    func testYahooUnknownSymbol() {
        let json = #"{"chart":{"result":null,"error":{"code":"Not Found","description":"No data found"}}}"#
        XCTAssertThrowsError(try MarketParsing.yahooChart(Data(json.utf8), symbol: "XYZ"))
    }

    func testFrankfurter() throws {
        let json = #"{"amount":1.0,"base":"EUR","date":"2026-11-03","rates":{"CHF":0.9312}}"#
        let fx = try MarketParsing.frankfurter(Data(json.utf8), from: "EUR", to: "CHF")
        XCTAssertEqual(fx.rate, Decimal(string: "0.9312"))
        XCTAssertEqual(fx.date, "2026-11-03")
    }

    func testYahooSearch() throws {
        let json = #"{"quotes":[{"symbol":"VWRL.SW","shortname":"Vanguard FTSE All-World","exchDisp":"Swiss","quoteType":"ETF"}]}"#
        let m = try MarketParsing.yahooSearch(Data(json.utf8))
        XCTAssertEqual(m.first?.symbol, "VWRL.SW")
        XCTAssertEqual(m.first?.exchange, "Swiss")
    }

    func testOpenFigi() throws {
        let json = #"[{"data":[{"figi":"BBG00LZ9X0Y4","name":"VANGUARD FTSE ALL-WORLD","ticker":"VWRL","exchCode":"SW","securityType":"ETP"},{"figi":"x","name":"VANGUARD FTSE ALL-WORLD","ticker":"VWRL","exchCode":"LN","securityType":"ETP"}]}]"#
        let r = try MarketParsing.openFigi(Data(json.utf8))
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(Exchanges.figi[r[0].exchCode]?.suffix, ".SW")
        XCTAssertEqual(Exchanges.figi[r[1].exchCode]?.name, "London")
        let none = #"[{"warning":"No identifier found."}]"#
        XCTAssertEqual(try MarketParsing.openFigi(Data(none.utf8)).count, 0)
    }

    func testListingTypeLabels() {
        XCTAssertEqual(Listing(symbol: "A", name: "", exchange: "", type: "EQUITY", sources: []).typeLabel, "Aktie")
        XCTAssertEqual(Listing(symbol: "A", name: "", exchange: "", type: "ETP", sources: []).typeLabel, "ETF")
        XCTAssertEqual(Exchanges.name(yahooCode: "EBS", display: "Swiss"), "SIX Swiss Exchange")
    }

    func testAlphaVantageRateLimit() {
        let json = #"{"Note":"Thank you for using Alpha Vantage! Our standard API rate limit is 25 requests per day."}"#
        XCTAssertThrowsError(try MarketParsing.alphaVantage(Data(json.utf8), symbol: "IBM")) { XCTAssertEqual($0 as? MarketError, .http(429)) }
    }
}

/// Nur öffentliche Kennungen dürfen das Gerät verlassen.
final class MarketValidationTests: XCTestCase {
    func testOnlyIdentifiersAreAccepted() throws {
        XCTAssertEqual(try MarketValidation.symbol("VWRL.SW"), "VWRL.SW")
        XCTAssertEqual(try MarketValidation.symbol("^SSMI"), "^SSMI")
        XCTAssertEqual(try MarketValidation.currency("eur"), "EUR")
        XCTAssertEqual(try MarketValidation.searchTerm("IE00BK5BQT80"), "IE00BK5BQT80")
        // Alles, was nach persönlichen Daten aussieht, wird abgelehnt
        XCTAssertThrowsError(try MarketValidation.symbol("CH93 0076 2011 6238 5295 7"))
        XCTAssertThrowsError(try MarketValidation.symbol("Migros Online 183.50"))
        XCTAssertThrowsError(try MarketValidation.symbol("a/b?c=d"))
        XCTAssertThrowsError(try MarketValidation.currency("CHF;DROP"))
        XCTAssertThrowsError(try MarketValidation.searchTerm("tim@example.com"))
        XCTAssertThrowsError(try MarketValidation.searchTerm(String(repeating: "A", count: 60)))
    }

    func testHostAllowList() {
        XCTAssertEqual(Set(MarketHost.allCases.map(\.rawValue)),
                       ["query1.finance.yahoo.com", "query2.finance.yahoo.com", "api.frankfurter.dev", "www.alphavantage.co", "api.openfigi.com"])
    }
}
