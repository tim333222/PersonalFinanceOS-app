import Foundation

// EINZIGES Modul mit Internetzugriff.
//
// Regeln (durch PrivacyGuardTests erzwungen):
// - Importiert nur Foundation. Kein Zugriff auf Datenbank, Dokumente oder Buchungen.
// - Anfragen enthalten ausschliesslich öffentliche Kennungen: Tickersymbole, ISINs, Währungscodes.
//   Jede Eingabe wird gegen ein striktes Muster geprüft, bevor sie in eine URL gelangt.
// - Nur Hosts aus `MarketHost` sind erlaubt. Keine Cookies, kein Cache, keine Weiterleitung auf fremde Hosts.

public enum MarketHost: String, CaseIterable, Sendable {
    case yahooQuery1 = "query1.finance.yahoo.com"
    case yahooQuery2 = "query2.finance.yahoo.com"
    case frankfurter = "api.frankfurter.dev"
    case alphaVantage = "www.alphavantage.co"

    public var label: String {
        switch self {
        case .yahooQuery1, .yahooQuery2: return "Yahoo Finance (Kurse)"
        case .frankfurter: return "Frankfurter / EZB (Wechselkurse)"
        case .alphaVantage: return "Alpha Vantage (Kurse)"
        }
    }
}

public struct MarketQuote: Hashable, Sendable {
    public let symbol: String
    public let price: Decimal
    public let currency: String
    public let marketTime: Date?
    public let exchange: String?
    public let source: String
}

public struct FXQuote: Hashable, Sendable {
    public let from: String
    public let to: String
    /// 1 `from` = `rate` `to`
    public let rate: Decimal
    public let date: String
    public let source: String
}

public struct SymbolMatch: Hashable, Sendable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let exchange: String
    public let type: String
}

public enum MarketError: Error, LocalizedError, Equatable {
    case invalidInput(String)
    case hostNotAllowed(String)
    case http(Int)
    case noData(String)
    case parsing(String)
    case disabled

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return "Ungültige Kennung „\(s)“ – es werden nur Tickersymbole, ISINs und Währungscodes gesendet."
        case .hostNotAllowed(let h): return "Adresse \(h) ist nicht freigegeben."
        case .http(let c): return c == 429 ? "Zu viele Anfragen beim Kursanbieter – bitte später erneut versuchen." : "Kursanbieter antwortet mit Fehler \(c)."
        case .noData(let s): return "Keine Kursdaten für \(s) gefunden."
        case .parsing(let s): return "Antwort des Kursanbieters nicht lesbar (\(s))."
        case .disabled: return "Kursaktualisierung ist in den Einstellungen ausgeschaltet."
        }
    }
}

/// Protokolliert jeden Zugriff (Transparenz). Wird von der App an die lokale Datenbank angebunden.
public typealias MarketRequestLog = @Sendable (_ host: String, _ path: String, _ purpose: String, _ status: String) -> Void

public enum MarketValidation {
    public static func symbol(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.range(of: #"^[A-Za-z0-9.\-^=]{1,24}$"#, options: .regularExpression) != nil else { throw MarketError.invalidInput(s) }
        return t
    }

    public static func currency(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        guard t.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else { throw MarketError.invalidInput(s) }
        return t
    }

    /// Suchbegriff für die Symbolsuche: ISIN oder kurzer Name (Buchstaben, Ziffern, Leerzeichen, Punkt, Bindestrich).
    public static func searchTerm(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.range(of: #"^[A-Za-z0-9 .\-&]{2,40}$"#, options: .regularExpression) != nil else { throw MarketError.invalidInput(s) }
        return t
    }
}

public final class MarketDataClient: @unchecked Sendable {
    private let session: URLSession
    private let log: MarketRequestLog?

    public init(log: MarketRequestLog? = nil, timeout: TimeInterval = 15) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (Macintosh) PersonalFinanceOS", "Accept": "application/json"]
        session = URLSession(configuration: config)
        self.log = log
    }

    // MARK: Öffentliche Abfragen

    /// Aktueller Kurs (Yahoo Finance, ohne Anmeldung; Kurse meist ~15 Min. verzögert).
    public func yahooQuote(symbol: String) async throws -> MarketQuote {
        let sym = try MarketValidation.symbol(symbol)
        let data = try await get(.yahooQuery1, path: "/v8/finance/chart/\(sym)",
                                 query: [("range", "5d"), ("interval", "1d")], purpose: "Kurs \(sym)")
        return try MarketParsing.yahooChart(data, symbol: sym)
    }

    /// Aktueller Kurs über Alpha Vantage (offizielle API, eigener kostenloser Schlüssel nötig).
    public func alphaVantageQuote(symbol: String, apiKey: String) async throws -> MarketQuote {
        let sym = try MarketValidation.symbol(symbol)
        guard apiKey.range(of: #"^[A-Za-z0-9]{8,40}$"#, options: .regularExpression) != nil else { throw MarketError.invalidInput("API-Schlüssel") }
        let data = try await get(.alphaVantage, path: "/query", query: [("function", "GLOBAL_QUOTE"), ("symbol", sym), ("apikey", apiKey)],
                                 purpose: "Kurs \(sym)", logPath: "/query?function=GLOBAL_QUOTE&symbol=\(sym)")
        return try MarketParsing.alphaVantage(data, symbol: sym)
    }

    /// EZB-Referenzkurs über Frankfurter (offiziell, ohne Anmeldung, werktäglich aktualisiert).
    public func fxRate(from: String, to: String) async throws -> FXQuote {
        let f = try MarketValidation.currency(from)
        let t = try MarketValidation.currency(to)
        let data = try await get(.frankfurter, path: "/v1/latest", query: [("base", f), ("symbols", t)], purpose: "Wechselkurs \(f)/\(t)")
        return try MarketParsing.frankfurter(data, from: f, to: t)
    }

    /// Tickersymbol zu einer ISIN oder einem Namen finden (z. B. für Positionen aus Depotauszügen).
    public func searchSymbol(_ term: String) async throws -> [SymbolMatch] {
        let q = try MarketValidation.searchTerm(term)
        let data = try await get(.yahooQuery2, path: "/v1/finance/search",
                                 query: [("q", q), ("quotesCount", "8"), ("newsCount", "0"), ("listsCount", "0")], purpose: "Symbolsuche \(q)")
        return try MarketParsing.yahooSearch(data)
    }

    // MARK: Transport

    private func get(_ host: MarketHost, path: String, query: [(String, String)], purpose: String, logPath: String? = nil) async throws -> Data {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host.rawValue
        comps.path = path
        comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = comps.url, url.host == host.rawValue, MarketHost(rawValue: url.host ?? "") != nil else {
            throw MarketError.hostNotAllowed(comps.host ?? "?")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        let shownPath = logPath ?? (path + (comps.percentEncodedQuery.map { "?" + $0 } ?? ""))
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw MarketError.http(0) }
            // Weiterleitungen auf fremde Hosts verwerfen
            if let finalHost = http.url?.host, MarketHost(rawValue: finalHost) == nil {
                log?(host.rawValue, shownPath, purpose, "abgelehnt: Weiterleitung nach \(finalHost)")
                throw MarketError.hostNotAllowed(finalHost)
            }
            log?(host.rawValue, shownPath, purpose, "HTTP \(http.statusCode)")
            guard (200..<300).contains(http.statusCode) else { throw MarketError.http(http.statusCode) }
            return data
        } catch let error as MarketError {
            throw error
        } catch {
            log?(host.rawValue, shownPath, purpose, "Fehler: \(error.localizedDescription)")
            throw error
        }
    }
}

// MARK: - Antworten lesen (offline testbar)

public enum MarketParsing {
    static func decimal(_ any: Any?) -> Decimal? {
        if let n = any as? NSNumber { return Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX")) }
        if let s = any as? String { return Decimal(string: s, locale: Locale(identifier: "en_US_POSIX")) }
        return nil
    }

    static func json(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw MarketError.parsing("kein JSON") }
        return obj
    }

    /// Yahoo `v8/finance/chart`. Kurse in Pence (GBp) usw. werden in die Hauptwährung umgerechnet.
    public static func yahooChart(_ data: Data, symbol: String) throws -> MarketQuote {
        let root = try json(data)
        guard let chart = root["chart"] as? [String: Any] else { throw MarketError.parsing("chart fehlt") }
        guard let result = (chart["result"] as? [[String: Any]])?.first, let meta = result["meta"] as? [String: Any] else {
            throw MarketError.noData(symbol)
        }
        guard var price = decimal(meta["regularMarketPrice"]), price > 0 else { throw MarketError.noData(symbol) }
        var currency = (meta["currency"] as? String) ?? ""
        switch currency {
        case "GBp", "GBX": price /= 100; currency = "GBP"
        case "ZAc": price /= 100; currency = "ZAR"
        case "ILA": price /= 100; currency = "ILS"
        default: currency = currency.uppercased()
        }
        guard currency.count == 3 else { throw MarketError.parsing("Währung fehlt") }
        let time = (meta["regularMarketTime"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return MarketQuote(symbol: symbol, price: price, currency: currency, marketTime: time,
                           exchange: meta["exchangeName"] as? String, source: "Yahoo Finance")
    }

    public static func alphaVantage(_ data: Data, symbol: String) throws -> MarketQuote {
        let root = try json(data)
        if root["Note"] != nil || root["Information"] != nil { throw MarketError.http(429) }
        guard let q = root["Global Quote"] as? [String: Any], let price = decimal(q["05. price"]), price > 0 else {
            throw MarketError.noData(symbol)
        }
        var time: Date?
        if let day = q["07. latest trading day"] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "America/New_York")
            time = f.date(from: day)
        }
        // Alpha Vantage liefert keine Währung; Annahme USD für US-Titel, wird in der App mit der Wertschrift abgeglichen.
        return MarketQuote(symbol: symbol, price: price, currency: "", marketTime: time, exchange: nil, source: "Alpha Vantage")
    }

    public static func frankfurter(_ data: Data, from: String, to: String) throws -> FXQuote {
        let root = try json(data)
        guard let rates = root["rates"] as? [String: Any], let rate = decimal(rates[to]), rate > 0 else { throw MarketError.noData("\(from)/\(to)") }
        let base = decimal(root["amount"]) ?? 1
        return FXQuote(from: from, to: to, rate: base == 1 ? rate : rate / base, date: (root["date"] as? String) ?? "", source: "EZB-Referenzkurs (Frankfurter)")
    }

    public static func yahooSearch(_ data: Data) throws -> [SymbolMatch] {
        let root = try json(data)
        let quotes = (root["quotes"] as? [[String: Any]]) ?? []
        return quotes.compactMap { q in
            guard let sym = q["symbol"] as? String else { return nil }
            let name = (q["longname"] as? String) ?? (q["shortname"] as? String) ?? sym
            return SymbolMatch(symbol: sym, name: name, exchange: (q["exchDisp"] as? String) ?? (q["exchange"] as? String) ?? "",
                               type: (q["quoteType"] as? String) ?? "")
        }
    }
}
