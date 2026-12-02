import Foundation

/// Bestimmt die Anlageklasse einer Wertschrift aus Name, ISIN, Ticker und – falls vorhanden – dem Abschnitt des Auszugs
/// („Aktien“, „ETFs“, „Anleihen“ …). Nicht jede Position ist ein ETF: Apple Inc. ist eine Aktie, ein 3a-Indexfonds ein Fonds.
public enum AssetClassifier {

    static let etfWords: Set<String> = ["ETF", "ETFS", "UCITS", "ETP", "XTRACKERS", "ISHARES", "ISHS", "SPDR", "LYXOR", "WISDOMTREE",
                                        "VANECK", "INVESCO", "AMUNDI", "HSBC", "XETRA"]
    static let etfBrandOnly: Set<String> = ["XTRACKERS", "ISHARES", "ISHS", "SPDR", "LYXOR", "WISDOMTREE", "VANECK"]
    static let fundWords: Set<String> = ["FONDS", "FUND", "FUNDS", "ANLAGEFONDS", "SICAV", "VORSORGE", "PENSION", "STRATEGIE", "STRATEGY",
                                         "PORTFOLIO", "MIXTA", "BVG", "3A", "ANLAGESTIFTUNG", "INDEXFONDS", "TRACKER", "IMMOBILIENFONDS"]
    static let bondWords: Set<String> = ["ANLEIHE", "ANLEIHEN", "OBLIGATION", "OBLIGATIONEN", "BOND", "BONDS", "NOTE", "NOTES",
                                         "KASSENOBLIGATION", "PFANDBRIEF", "TREASURY", "BUND"]
    static let equityWords: Set<String> = ["INC", "CORP", "CORPORATION", "AG", "SA", "PLC", "NV", "SE", "LTD", "LIMITED", "HOLDING",
                                           "HOLDINGS", "GROUP", "CO", "ASA", "AB", "OYJ", "SPA", "AKTIE", "AKTIEN", "NAMENAKTIE",
                                           "INHABERAKTIE", "REG", "COMPANY", "TECHNOLOGIES", "ADR", "KGAA", "BHD", "NAM"]
    static let commodityWords: Set<String> = ["GOLD", "SILBER", "SILVER", "PLATIN", "PLATINUM", "ROHSTOFF", "ROHSTOFFE", "COMMODITY", "ETC"]
    static let cryptoWords: Set<String> = ["BITCOIN", "BTC", "ETHEREUM", "ETH", "SOLANA", "CARDANO", "RIPPLE", "XRP", "POLKADOT",
                                           "LITECOIN", "DOGECOIN", "KRYPTO", "CRYPTO"]
    static let realEstateWords: Set<String> = ["IMMOBILIEN", "IMMOBILIENFONDS", "REIT", "REAL", "ESTATE", "IMMO"]

    /// Abschnittsüberschrift eines Auszugs → Anlageklasse (Saxo: „Aktien“, „ETFs“, „Anleihen“, „Fonds“ …).
    public static func sectionHeading(_ line: String) -> AssetClass? {
        let n = TextNormalizer.normalize(line)
        guard !n.isEmpty, n.split(separator: " ").count <= 3 else { return nil }
        switch n {
        case "AKTIEN", "AKTIE", "EQUITIES", "STOCKS", "SHARES", "BETEILIGUNGSPAPIERE": return .equity
        case "ETFS", "ETF", "EXCHANGE TRADED FUNDS", "ETPS", "ETP": return .etf
        case "ANLEIHEN", "OBLIGATIONEN", "BONDS", "FIXED INCOME", "FESTVERZINSLICHE": return .bond
        case "FONDS", "ANLAGEFONDS", "FUNDS", "MUTUAL FUNDS", "INVESTMENTFONDS": return .fund
        case "KRYPTOWAEHRUNGEN", "KRYPTO", "CRYPTO", "CRYPTOCURRENCIES": return .crypto
        case "ROHSTOFFE", "COMMODITIES", "EDELMETALLE": return .commodity
        case "IMMOBILIEN", "REAL ESTATE": return .realEstate
        default: return nil
        }
    }

    public static func classify(name: String, isin: String? = nil, symbol: String? = nil, section: AssetClass? = nil) -> AssetClass {
        let tokens = Set(TextNormalizer.tokens(name))
        let sym = (symbol ?? "").uppercased()
        // Krypto (auch Ticker wie „BTC-CHF“)
        if sym.hasSuffix("-USD") || sym.hasSuffix("-CHF") || sym.hasSuffix("-EUR") { return .crypto }
        if !tokens.isDisjoint(with: cryptoWords) && tokens.isDisjoint(with: ["ETF", "ETP", "ETC", "FUND", "FONDS"]) { return .crypto }
        // Ausdrücklich ETF / ETP
        if tokens.contains("ETF") || tokens.contains("ETFS") || tokens.contains("ETP") || tokens.contains("UCITS") && tokens.isDisjoint(with: fundWords) {
            return !tokens.isDisjoint(with: commodityWords.subtracting(["ETC"])) && tokens.contains("ETC") ? .commodity : .etf
        }
        if tokens.contains("ETC") { return .commodity }
        // Fonds (z. B. 3a-Indexfonds „Swisscanto (CH) Index Equity Fund“)
        if !tokens.isDisjoint(with: fundWords) {
            return !tokens.isDisjoint(with: realEstateWords) ? .realEstate : .fund
        }
        if !tokens.isDisjoint(with: etfBrandOnly) { return .etf }
        if let section { return section }
        if !tokens.isDisjoint(with: bondWords) || name.contains("%") { return .bond }
        if !tokens.isDisjoint(with: realEstateWords) && tokens.contains("REIT") { return .realEstate }
        if !tokens.isDisjoint(with: equityWords) { return .equity }
        if tokens.contains("GOLD") || tokens.contains("SILBER") { return .commodity }
        return .other
    }
}
