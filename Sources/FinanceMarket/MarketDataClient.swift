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
    case openFigi = "api.openfigi.com"

    public var label: String {
        switch self {
        case .yahooQuery1, .yahooQuery2: return "Yahoo Finance (Kurse)"
        case .frankfurter: return "Frankfurter / EZB (Wechselkurse)"
        case .alphaVantage: return "Alpha Vantage (Kurse)"
        case .openFigi: return "OpenFIGI / Bloomberg (Handelsplätze je ISIN)"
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
    public var exchangeCode: String? = nil
}

/// Ein Handelsplatz einer Wertschrift: gleiche ISIN, aber eigene Börse, eigener Ticker und eigene Währung.
public struct Listing: Hashable, Sendable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public var name: String
    public var exchange: String
    public var type: String
    public var isin: String?
    public var currency: String?
    public var price: Decimal?
    public var priceTime: Date?
    public var sources: [String]

    public init(symbol: String, name: String, exchange: String, type: String, isin: String? = nil, currency: String? = nil,
                price: Decimal? = nil, priceTime: Date? = nil, sources: [String]) {
        self.symbol = symbol
        self.name = name
        self.exchange = exchange
        self.type = type
        self.isin = isin
        self.currency = currency
        self.price = price
        self.priceTime = priceTime
        self.sources = sources
    }

    /// Deutsche Bezeichnung der Wertschriftenart.
    public var typeLabel: String {
        switch type.uppercased() {
        case "ETF", "ETP": return "ETF"
        case "EQUITY", "COMMON STOCK": return "Aktie"
        case "MUTUALFUND", "OPEN-END FUND", "FUND": return "Fonds"
        case "CRYPTOCURRENCY": return "Krypto"
        case "INDEX": return "Index"
        case "": return ""
        default: return type.capitalized
        }
    }
}

/// Zuordnung von Börsenkürzeln (OpenFIGI) zu Yahoo-Tickerendungen und Börsennamen.
public enum Exchanges {
    public static let figi: [String: (suffix: String, name: String)] = [
        "SW": (".SW", "SIX Swiss Exchange"), "SE": (".SW", "SIX Swiss Exchange"), "VX": (".SW", "SIX Swiss Exchange"),
        "LN": (".L", "London"), "GY": (".DE", "XETRA"), "GR": (".F", "Frankfurt"), "GM": (".MU", "München"),
        "GS": (".SG", "Stuttgart"), "FP": (".PA", "Paris"), "NA": (".AS", "Amsterdam"), "IM": (".MI", "Mailand"),
        "SM": (".MC", "Madrid"), "BB": (".BR", "Brüssel"), "ID": (".IR", "Dublin"), "AV": (".VI", "Wien"),
        "SS": (".ST", "Stockholm"), "DC": (".CO", "Kopenhagen"), "NO": (".OL", "Oslo"), "FH": (".HE", "Helsinki"),
        "US": ("", "USA"), "UN": ("", "NYSE"), "UW": ("", "NASDAQ"), "UQ": ("", "NASDAQ"), "UP": ("", "NYSE Arca"),
        "UA": ("", "NYSE American"), "CN": (".TO", "Toronto"), "CT": (".TO", "Toronto"), "AT": (".AX", "Sydney"),
        "AU": (".AX", "Sydney"), "HK": (".HK", "Hongkong"), "JT": (".T", "Tokio"), "JP": (".T", "Tokio")
    ]

    /// Yahoo-Börsenkürzel → lesbarer Name.
    public static let yahoo: [String: String] = [
        "EBS": "SIX Swiss Exchange", "VTX": "SIX Swiss Exchange", "LSE": "London", "IOB": "London (IOB)", "GER": "XETRA",
        "FRA": "Frankfurt", "MUN": "München", "STU": "Stuttgart", "BER": "Berlin", "DUS": "Düsseldorf", "HAM": "Hamburg",
        "PAR": "Paris", "AMS": "Amsterdam", "MIL": "Mailand", "MCE": "Madrid", "BRU": "Brüssel", "VIE": "Wien",
        "NMS": "NASDAQ", "NGM": "NASDAQ", "NCM": "NASDAQ", "NYQ": "NYSE", "PCX": "NYSE Arca", "ASE": "NYSE American",
        "BTS": "Cboe BZX", "TOR": "Toronto", "ASX": "Sydney", "HKG": "Hongkong", "JPX": "Tokio", "CCC": "Krypto"
    ]

    public static func name(yahooCode: String?, display: String?) -> String {
        if let c = yahooCode, let n = yahoo[c.uppercased()] { return n }
        return display ?? yahooCode ?? ""
    }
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

    /// Alle Handelsplätze zu einem Suchbegriff – mit Börse, Währung und aktuellem Kurs.
    /// Quellen: Yahoo-Suche; bei einer ISIN zusätzlich OpenFIGI (Bloomberg) für eine vollständige Liste der Börsen.
    public func listings(for term: String, limit: Int = 14) async throws -> [Listing] {
        let q = try MarketValidation.searchTerm(term)
        let isISIN = q.range(of: #"^[A-Za-z]{2}[A-Za-z0-9]{9}[0-9]$"#, options: .regularExpression) != nil
        var bySymbol: [String: Listing] = [:]
        var order: [String] = []
        func add(_ l: Listing) {
            if var existing = bySymbol[l.symbol] {
                existing.sources = Array(Set(existing.sources + l.sources)).sorted()
                if existing.name.count < l.name.count { existing.name = l.name }
                if existing.isin == nil { existing.isin = l.isin }
                bySymbol[l.symbol] = existing
            } else {
                bySymbol[l.symbol] = l
                order.append(l.symbol)
            }
        }
        if let matches = try? await searchSymbol(q) {
            for m in matches {
                add(Listing(symbol: m.symbol, name: m.name, exchange: Exchanges.name(yahooCode: m.exchangeCode, display: m.exchange),
                            type: m.type, isin: isISIN ? q.uppercased() : nil, sources: ["Yahoo"]))
            }
        }
        if isISIN, let figi = try? await openFigiListings(isin: q.uppercased()) {
            for f in figi {
                guard let ex = Exchanges.figi[f.exchCode.uppercased()] else { continue }
                let ticker = f.ticker.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: " ", with: "-")
                guard (try? MarketValidation.symbol(ticker + ex.suffix)) != nil else { continue }
                add(Listing(symbol: ticker.uppercased() + ex.suffix, name: f.name, exchange: ex.name, type: f.securityType,
                            isin: q.uppercased(), sources: ["OpenFIGI"]))
            }
        }
        // Währung und Kurs je Handelsplatz (parallel). Handelsplätze nur aus OpenFIGI ohne Kurs werden verworfen.
        let candidates = order.prefix(limit).compactMap { bySymbol[$0] }
        var enriched: [Listing] = []
        await withTaskGroup(of: Listing?.self) { group in
            for c in candidates {
                group.addTask {
                    var l = c
                    if let quote = try? await self.yahooQuote(symbol: c.symbol) {
                        l.currency = quote.currency
                        l.price = quote.price
                        l.priceTime = quote.marketTime
                        if l.exchange.isEmpty, let e = quote.exchange { l.exchange = Exchanges.name(yahooCode: e, display: e) }
                        return l
                    }
                    return c.sources == ["OpenFIGI"] ? nil : l
                }
            }
            for await r in group { if let r { enriched.append(r) } }
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return enriched.sorted { (rank[$0.symbol] ?? 99) < (rank[$1.symbol] ?? 99) }
    }

    struct FigiListing {
        let name: String
        let ticker: String
        let exchCode: String
        let securityType: String
    }

    /// OpenFIGI (Bloomberg): alle Handelsplätze einer ISIN. Gesendet wird nur die ISIN.
    func openFigiListings(isin: String) async throws -> [FigiListing] {
        guard isin.range(of: #"^[A-Z]{2}[A-Z0-9]{9}[0-9]$"#, options: .regularExpression) != nil else { throw MarketError.invalidInput(isin) }
        let body = try JSONSerialization.data(withJSONObject: [["idType": "ID_ISIN", "idValue": isin]])
        let data = try await send(.openFigi, path: "/v3/mapping", query: [], method: "POST", body: body, purpose: "Handelsplätze \(isin)")
        return try MarketParsing.openFigi(data)
    }

    // MARK: Transport

    private func get(_ host: MarketHost, path: String, query: [(String, String)], purpose: String, logPath: String? = nil) async throws -> Data {
        try await send(host, path: path, query: query, method: "GET", body: nil, purpose: purpose, logPath: logPath)
    }

    private func send(_ host: MarketHost, path: String, query: [(String, String)], method: String, body: Data?, purpose: String,
                      logPath: String? = nil) async throws -> Data {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host.rawValue
        comps.path = path
        comps.queryItems = query.isEmpty ? nil : query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = comps.url, url.host == host.rawValue, MarketHost(rawValue: url.host ?? "") != nil else {
            throw MarketError.hostNotAllowed(comps.host ?? "?")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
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

    /// OpenFIGI-Antwort: [{"data":[{"name","ticker","exchCode","securityType",…}]}] oder [{"warning": …}].
    static func openFigi(_ data: Data) throws -> [MarketDataClient.FigiListing] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw MarketError.parsing("OpenFIGI") }
        return arr.flatMap { job -> [MarketDataClient.FigiListing] in
            ((job["data"] as? [[String: Any]]) ?? []).compactMap { d in
                guard let ticker = d["ticker"] as? String, let ex = d["exchCode"] as? String else { return nil }
                return MarketDataClient.FigiListing(name: (d["name"] as? String) ?? ticker, ticker: ticker, exchCode: ex,
                                                    securityType: (d["securityType"] as? String) ?? (d["securityType2"] as? String) ?? "")
            }
        }
    }

    public static func yahooSearch(_ data: Data) throws -> [SymbolMatch] {
        let root = try json(data)
        let quotes = (root["quotes"] as? [[String: Any]]) ?? []
        return quotes.compactMap { q in
            guard let sym = q["symbol"] as? String else { return nil }
            let name = (q["longname"] as? String) ?? (q["shortname"] as? String) ?? sym
            return SymbolMatch(symbol: sym, name: name, exchange: (q["exchDisp"] as? String) ?? (q["exchange"] as? String) ?? "",
                               type: (q["quoteType"] as? String) ?? "", exchangeCode: q["exchange"] as? String)
        }
    }
}
