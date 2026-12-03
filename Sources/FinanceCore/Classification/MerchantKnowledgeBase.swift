import Foundation

/// Eine bekannte Marke: lesbarer Name und die Schreibweisen, unter denen sie auf Auszügen erscheint.
///
/// Schreibweise als Text: `"Anzeige|SCHREIBWEISE 1|SCHREIBWEISE 2"`. Ohne `|` ist die Anzeige zugleich die Schreibweise.
/// Ein vorangestelltes `~` kennzeichnet ein allgemeines Stichwort (z. B. „Restaurant“, „Miete“) – es ordnet ein,
/// ist aber kein Händlername: Anzeige und Lernschlüssel kommen dann aus dem Buchungstext.
public struct MerchantBrand: Hashable, Sendable {
    public let display: String
    public let phrases: [[String]]
    public let isGeneric: Bool

    public init(spec: String) {
        var text = spec.trimmingCharacters(in: .whitespaces)
        let generic = text.hasPrefix("~")
        if generic { text.removeFirst() }
        let parts = text.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let name = parts.first ?? text
        let spellings = parts.count > 1 ? Array(parts.dropFirst()) : [name]
        self.isGeneric = generic
        self.display = name
        self.phrases = spellings.map { TextNormalizer.tokens($0) }.filter { !$0.isEmpty }
    }

    /// Stabiler Lernschlüssel: Alle Filialen und Schreibweisen einer Marke lernen gemeinsam
    /// („COOP-4512 BASEL“ und „Coop Zürich HB“ → „COOP“).
    public var key: String { TextNormalizer.normalize(display) }
}

/// Eingebautes Grundwissen über verbreitete Schweizer Händler und Zahlungsempfänger.
/// Gelernte Benutzerregeln haben immer Vorrang. Das Grundwissen wird nur als Vorschlag verwendet.
public struct MerchantTemplate: Hashable, Sendable {
    public let brands: [MerchantBrand]
    public let categoryID: String?
    public let kind: TransactionKind
    public let confidence: Confidence
    public let recurrence: Recurrence?
    /// Wird typischerweise für einen längeren Zeitraum im Voraus bezahlt (z. B. Serafe, Versicherungen).
    public let typicallyPrepaid: Bool
    /// Kategorie für Gutschriften dieses Händlers, falls abweichend (z. B. Krankenkasse erstattet Arztkosten).
    public let refundCategoryID: String?
    public let note: String

    public init(_ brands: [String], category: String?, kind: TransactionKind = .expense, confidence: Confidence,
                recurrence: Recurrence? = nil, prepaid: Bool = false, refundCategory: String? = nil, note: String) {
        self.brands = brands.map { MerchantBrand(spec: $0) }
        self.categoryID = category
        self.kind = kind
        self.confidence = confidence
        self.recurrence = recurrence
        self.typicallyPrepaid = prepaid
        self.refundCategoryID = refundCategory
        self.note = note
    }

    public var phrases: [[String]] { brands.flatMap(\.phrases) }
    var longestPhraseLength: Int { phrases.map(\.count).max() ?? 0 }
}

/// Treffer in der Wissensbasis: welcher Händler, welche Regel.
public struct MerchantMatch: Hashable, Sendable {
    public let template: MerchantTemplate
    public let brand: MerchantBrand
    public let phraseLength: Int
}

public struct MerchantKnowledgeBase: Sendable {
    public let templates: [MerchantTemplate]

    public init(templates: [MerchantTemplate]) { self.templates = templates }

    /// Findet den spezifischsten Treffer (längste übereinstimmende Wortfolge; bei Gleichstand der erste).
    public func identify(tokens rawTokens: [String]) -> MerchantMatch? {
        let tokens = MerchantKnowledgeBase.matchable(rawTokens)
        guard !tokens.isEmpty else { return nil }
        var best: MerchantMatch?
        for template in templates {
            for brand in template.brands {
                for phrase in brand.phrases where phrase.count > (best?.phraseLength ?? 0) {
                    if TextNormalizer.contains(phrase: phrase, in: tokens) {
                        best = MerchantMatch(template: template, brand: brand, phraseLength: phrase.count)
                    }
                }
            }
        }
        return best
    }

    public func match(tokens: [String]) -> MerchantTemplate? { identify(tokens: tokens)?.template }

    /// Lernschlüssel einer bekannten Marke (nil bei allgemeinen Stichwörtern oder unbekannten Händlern).
    public func brandKey(tokens: [String]) -> String? {
        guard let m = identify(tokens: tokens), !m.brand.isGeneric else { return nil }
        return m.brand.key
    }

    /// Filialnummern direkt am Namen abtrennen: „COOP4512“ → „COOP“, „LIDL0145“ → „LIDL“.
    static func matchable(_ tokens: [String]) -> [String] {
        tokens.map { token in
            let letters = token.prefix { $0.isLetter }
            let rest = token.dropFirst(letters.count)
            if letters.count >= 3, !rest.isEmpty, rest.allSatisfy(\.isNumber) { return String(letters) }
            return token
        }
    }

    // MARK: - Schweizer Grundwissen

    public static let swissDefault: MerchantKnowledgeBase = {
        let groups: [[MerchantTemplate]] = [banks, food, retailers, mobility, health, communication, home, personal,
                                            leisure, travel, insuranceAndTaxes, finance]
        return MerchantKnowledgeBase(templates: groups.flatMap { $0 })
    }()

    /// Banken, die nicht als Einkauf zählen dürfen (stehen vor „Migros“, „Coop“ usw.).
    static let banks: [MerchantTemplate] = [
        MerchantTemplate(["Migros Bank|MIGROS BANK|MIGROSBANK", "Bank Coop|BANK COOP", "Cembra Money Bank|CEMBRA MONEY BANK"],
                         category: nil, kind: .unclassified, confidence: .low,
                         note: "Zahlung an eine Bank – kein Einkauf. Bitte Art wählen (Umbuchung, Kredit, Hypothek …)")
    ]

    static let food: [MerchantTemplate] = [
        MerchantTemplate(["Migros|MIGROS|MIGROS SUPERMARKT|MIGROS MARKT|MM MIGROS|MMM MIGROS|MIGROS GENOSSENSCHAFT",
                          "Migros Online|MIGROS ONLINE|MIGROSONLINE",
                          "Coop|COOP|COOP SUPERMARKT|COOP ONLINE|COOP GENOSSENSCHAFT",
                          "Denner|DENNER|DENNER SATELLIT", "Aldi|ALDI|ALDI SUISSE", "Lidl|LIDL|LIDL SCHWEIZ|LIDL SUISSE",
                          "Volg", "Spar|SPAR|SPAR SUPERMARKT", "Farmy", "Alnatura", "Manor Food|MANOR FOOD",
                          "Globus Delicatessa|GLOBUS DELICATESSA", "Jelmoli Food|JELMOLI FOOD", "Primo", "TopCC|TOPCC|TOP CC",
                          "Prodega", "Aligro", "HelloFresh|HELLOFRESH|HELLO FRESH", "Too Good To Go|TOO GOOD TO GO|TOOGOODTOGO",
                          "Nespresso"],
                         category: "lebensmittel", confidence: .high, note: "Detailhändler für Lebensmittel"),
        MerchantTemplate(["Coop Pronto|COOP PRONTO|COOPPRONTO", "migrolino|MIGROLINO", "avec|AVEC", "k kiosk|K KIOSK|KKIOSK",
                          "Valora", "Press & Books|PRESS BOOKS", "Spar Express|SPAR EXPRESS", "Denner Express|DENNER EXPRESS",
                          "~BAECKEREI", "~BACKEREI", "~METZGEREI", "~KAESEREI", "~MOLKEREI", "~HOFLADEN"],
                         category: "lebensmittel", confidence: .medium, note: "Kiosk, Bäckerei oder Tankstellenshop")
    ]

    static let retailers: [MerchantTemplate] = [
        MerchantTemplate(["Migros Restaurant|MIGROS RESTAURANT", "Coop Restaurant|COOP RESTAURANT", "Manor Restaurant|MANOR RESTAURANT",
                          "IKEA Restaurant|IKEA RESTAURANT"],
                         category: "restaurants", confidence: .high, note: "Restaurant"),
        MerchantTemplate(["Do it + Garden|DO IT|DOIT|DO IT GARDEN|MIGROS DO IT", "Micasa", "Coop Bau+Hobby|COOP BAU HOBBY|BAU HOBBY",
                          "IKEA", "Jumbo|JUMBO|JUMBO MARKT", "Hornbach", "Bauhaus", "OBI", "Landi|LANDI|LANDI SCHWEIZ",
                          "Otto's|OTTOS|OTTO S", "Interio", "Pfister|MOEBEL PFISTER", "Conforama", "Lipo",
                          "Maisons du Monde|MAISONS DU MONDE", "Westwing", "Fust", "Fressnapf", "Qualipet", "Tedi"],
                         category: "haushalt", confidence: .medium, note: "Haushalt / Einrichtung"),
        MerchantTemplate(["Coop City|COOP CITY", "Manor", "Globus", "Jelmoli", "Loeb|LOEB AG|LOEB BERN|WARENHAUS LOEB", "PKZ", "Peek & Cloppenburg|PEEK CLOPPENBURG"],
                         category: "kleidung", confidence: .medium, note: "Warenhaus – meist Kleidung oder Persönliches"),
        MerchantTemplate(["Coop Vitality|COOP VITALITY"], category: "arzt", confidence: .medium, note: "Apotheke")
    ]

    static let mobility: [MerchantTemplate] = [
        MerchantTemplate(["SBB|SBB|SBB CFF FFS|SBB CFF|SBB AG|SBB MOBILE|SBB EASYRIDE|CFF FFS", "ZVV", "BLS", "PostAuto|POSTAUTO|CARPOSTAL",
                          "VBZ", "TPG", "Bernmobil|BERNMOBIL", "BVB", "BLT", "VBL", "RBS", "SOB|SOB|SUEDOSTBAHN", "RhB|RHB|RHAETISCHE BAHN",
                          "MGB|MATTERHORN GOTTHARD", "Zentralbahn", "Thurbo", "FAIRTIQ", "Libero|LIBERO TARIFVERBUND", "Passepartout",
                          "A-Welle|A WELLE", "Ostwind", "Mobilis", "Unireso", "TL Lausanne|TRANSPORTS LAUSANNOIS", "SwissPass|SWISSPASS"],
                         category: "oev", confidence: .high, note: "Öffentlicher Verkehr"),
        MerchantTemplate(["NS|NS|NS GROEP|NEDERLANDSE SPOORWEGEN|NS INTERNATIONAL", "OVpay|OVPAY|OV CHIPKAART|OV-CHIPKAART", "GVB", "RET ROTTERDAM",
                          "Southern Railway|SOUTHERN RAILWAY|SOUTHERN RAIL", "Thameslink|THAMESLINK", "TfL|TFL|TRANSPORT FOR LONDON|TFL TRAVEL",
                          "National Rail|NATIONAL RAIL", "Trainline|TRAINLINE", "Eurostar|EUROSTAR", "Deutsche Bahn|DEUTSCHE BAHN|DB BAHN|DB VERTRIEB|DB FERNVERKEHR",
                          "SNCF|SNCF|SNCF CONNECT|SNCF VOYAGEURS", "Trenitalia|TRENITALIA", "ÖBB|OEBB|OBB", "Renfe|RENFE", "MVG", "Wiener Linien|WIENER LINIEN",
                          "RATP", "~RAILWAY"],
                         category: "oev", confidence: .high, note: "Öffentlicher Verkehr (Ausland)"),
        MerchantTemplate(["Halbtax|HALBTAX|HALBTAX ABO|HALBTAX PLUS", "GA|GENERALABONNEMENT|GA TRAVELCARD"],
                         category: "halbtax", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "ÖV-Abonnement (Halbtax/GA)"),
        MerchantTemplate(["Mobility|MOBILITY|MOBILITY CARSHARING", "PubliBike|PUBLIBIKE", "Lime|LIME", "Voi|VOI", "Tier|TIER MOBILITY",
                          "Bolt|BOLT", "Uber|UBER|UBER TRIP|UBER BV", "~TAXI", "Go Taxi|GO TAXI"],
                         category: "oev", confidence: .medium, note: "Taxi, Sharing oder Fahrdienst"),
        MerchantTemplate(["Shell", "BP", "Avia", "Socar", "Tamoil", "Eni", "Agrola", "Migrol", "Ruedi Rüssel|RUEDI RUESSEL", "Esso",
                          "Gulf", "Q8", "Oel-Pool|OEL POOL", "TotalEnergies|TOTALENERGIES|TOTAL ENERGIES",
                          "Tesla Supercharger|TESLA SUPERCHARGER", "Ionity", "Swisscharge|SWISSCHARGE", "evpass|EVPASS"],
                         category: "benzin", confidence: .medium, note: "Tankstelle oder Ladestation (Shop-Einkäufe möglich)"),
        MerchantTemplate(["EPARTNERS"], category: "parkplatz", confidence: .high, recurrence: .monthly, note: "Parkplatz bei EPARTNERS"),
        MerchantTemplate(["Parkingpay|PARKINGPAY", "EasyPark|EASYPARK", "PayByPhone|PAYBYPHONE", "~PARKHAUS", "~PARKING", "~PARKGEBUEHR"],
                         category: "parkplatz", confidence: .medium, note: "Parkgebühr"),
        MerchantTemplate(["Strassenverkehrsamt|STRASSENVERKEHRSAMT|STVA", "~VERKEHRSSTEUER", "~MOTORFAHRZEUGSTEUER"],
                         category: "autoversicherung", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "Verkehrssteuer wird jährlich im Voraus erhoben"),
        MerchantTemplate(["~GARAGE", "AMAG", "~AUTOWASCHANLAGE", "Emil Frey|EMIL FREY", "~CARROSSERIE", "Euromaster", "~PNEUHAUS"],
                         category: "autowartung", confidence: .medium, note: "Werkstatt / Autopflege")
    ]

    static let health: [MerchantTemplate] = [
        MerchantTemplate(["SWICA", "CSS|CSS|CSS VERSICHERUNG|CSS KRANKEN", "Helsana", "Sanitas", "Visana", "Concordia",
                          "Groupe Mutuel|GROUPE MUTUEL", "Assura", "KPT", "Atupri", "ÖKK|OEKK", "EGK|EGK GESUNDHEITSKASSE", "Sympany",
                          "Aquilana", "Agrisano", "SLKK", "Philos", "Avanex", "Mutuel Assurance|MUTUEL ASSURANCE"],
                         category: "krankenkasse", confidence: .high, recurrence: .monthly, refundCategory: "arzt",
                         note: "Krankenkasse – Gutschriften sind Rückerstattungen von Arztkosten"),
        MerchantTemplate(["~APOTHEKE", "Amavita", "Sun Store|SUN STORE|SUNSTORE", "TopPharm|TOPPHARM", "Dropa", "Benu|BENU",
                          "~PHARMACIE", "~ARZTPRAXIS", "~PRAXIS", "~SPITAL", "~KLINIK", "~ZAHNARZT", "~DENTAL", "Medbase",
                          "Santémed|SANTEMED", "~PERMANENCE", "~PHYSIOTHERAPIE", "~PHYSIO", "Fielmann", "Visilab",
                          "McOptic|MCOPTIC", "Kochoptik|KOCHOPTIK|KOCH OPTIK", "~OPTIK", "~LABOR"],
                         category: "arzt", confidence: .medium, note: "Gesundheitskosten")
    ]

    static let communication: [MerchantTemplate] = [
        MerchantTemplate(["Swisscom", "Sunrise", "Salt|SALT|SALT MOBILE", "Wingo", "Yallo", "Init7", "Quickline",
                          "M-Budget Mobile|M BUDGET MOBILE", "Coop Mobile|COOP MOBILE", "Lebara", "Lycamobile",
                          "Digital Republic|DIGITAL REPUBLIC", "Galaxus Mobile|GALAXUS MOBILE", "spusu|SPUSU", "iWay|IWAY",
                          "green.ch|GREEN CH", "UPC"],
                         category: "telekom", confidence: .high, recurrence: .monthly, note: "Telekom-Anbieter"),
        MerchantTemplate(["Spotify", "Netflix", "Apple|APPLE COM BILL|APPLE COM|ITUNES|ITUNES COM|ICLOUD|APPLE SERVICES|APPLE MUSIC|APPLE ONE",
                          "Google|GOOGLE STORAGE|GOOGLE ONE|GOOGLE PLAY|GOOGLE WORKSPACE|GOOGLE CLOUD",
                          "YouTube Premium|YOUTUBE PREMIUM|YOUTUBEPREMIUM|GOOGLE YOUTUBE", "Adobe",
                          "Microsoft|MICROSOFT|MSFT|MICROSOFT 365|XBOX", "Disney+|DISNEY PLUS|DISNEYPLUS", "OpenAI|OPENAI|CHATGPT",
                          "Anthropic|ANTHROPIC|CLAUDE AI", "Amazon Prime|AMAZON PRIME|PRIME VIDEO|AMZN PRIME", "Audible",
                          "Kindle Unlimited|KINDLE UNLIMITED", "DAZN", "Teleboy", "Zattoo", "Sky|SKY SHOW|SKY SPORT|SKY CH",
                          "Dropbox", "Notion", "GitHub|GITHUB", "LinkedIn|LINKEDIN", "Tinder", "Bumble", "Duolingo", "Strava",
                          "Headspace", "PlayStation|PLAYSTATION|SONY INTERACTIVE", "Nintendo", "Steam|STEAM|STEAMPOWERED",
                          "Patreon", "Canva", "Proton|PROTON AG|PROTONMAIL", "1Password|1PASSWORD", "NordVPN|NORDVPN", "Twitch",
                          "Paramount+|PARAMOUNT PLUS", "Crunchyroll", "NZZ|NZZ|NZZ ABO", "Tages-Anzeiger|TAGES ANZEIGER|TAMEDIA",
                          "Blick+|BLICK PLUS"],
                         category: "abos", confidence: .medium, recurrence: .monthly, note: "Software-, Streaming- oder Zeitungsabo")
    ]

    static let home: [MerchantTemplate] = [
        MerchantTemplate(["Serafe"], category: "haushalt", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "Radio- und Fernsehabgabe (jährliche Rechnung)"),
        MerchantTemplate(["EKZ", "ewz|EWZ", "BKW", "CKW", "IWB", "Romande Energie|ROMANDE ENERGIE", "Axpo", "Groupe E|GROUPE E", "SAK",
                          "WWZ", "Repower", "EBM", "EKT", "Primeo Energie|PRIMEO ENERGIE|PRIMEO", "Energie 360°|ENERGIE 360", "EWB",
                          "EWL", "~ELEKTRIZITAETSWERK", "~STROMRECHNUNG"],
                         category: "haushalt", confidence: .high, note: "Strom / Energie"),
        MerchantTemplate(["~MIETE", "~MIETZINS", "~WOHNUNGSMIETE", "~HAUSVERWALTUNG", "Livit", "Wincasa", "Privera", "Apleona",
                          "Verit|VERIT IMMOBILIEN"],
                         category: "wohnen", confidence: .high, recurrence: .monthly, note: "Mietzahlung")
    ]

    static let personal: [MerchantTemplate] = [
        MerchantTemplate(["BestSecret|BESTSECRET|BEST SECRET", "Zalando|ZALANDO|ZALANDO SE", "Zalando Lounge|ZALANDO LOUNGE",
                          "H&M|H M|HM COM|H UND M|HENNES MAURITZ", "Zara", "Uniqlo", "COS", "Mango", "C&A|C UND A|C A MODE|CUNDA", "Bershka",
                          "Pull&Bear|PULL BEAR", "Massimo Dutti|MASSIMO DUTTI", "Stradivarius", "Primark", "About You|ABOUT YOU|ABOUTYOU",
                          "ASOS", "Shein", "Nike|NIKE|NIKE COM", "Adidas", "Snipes", "Foot Locker|FOOT LOCKER|FOOTLOCKER", "Dosenbach",
                          "Vögele Shoes|VOEGELE SHOES|VOEGELE", "Bata", "Ochsner Shoes|OCHSNER SHOES", "Tommy Hilfiger|TOMMY HILFIGER",
                          "Levi's|LEVIS|LEVI S", "Lacoste", "Calvin Klein|CALVIN KLEIN", "Hugo Boss|HUGO BOSS", "Tally Weijl|TALLY WEIJL",
                          "New Yorker|NEW YORKER", "Chicorée|CHICOREE", "Esprit", "Mytheresa", "Farfetch", "Vinted", "Only|ONLY STORES",
                          "Jack & Jones|JACK JONES", "Tom Tailor|TOM TAILOR", "s.Oliver|S OLIVER", "Zebra Fashion|ZEBRA FASHION"],
                         category: "kleidung", confidence: .high, note: "Kleidung und Schuhe"),
        MerchantTemplate(["Douglas|PARFUMERIE DOUGLAS|DOUGLAS PARFUMERIE|DOUGLAS CH", "Marionnaud", "Import Parfumerie|IMPORT PARFUMERIE", "Sephora", "Lush",
                          "The Body Shop|BODY SHOP", "Rituals", "KIKO|KIKO MILANO", "dm|DM DROGERIE|DM DROGERIE MARKT|DM FILIALE",
                          "Müller|MUELLER DROGERIE|MUELLER HANDELS", "~DROGERIE", "~COIFFEUR", "~COIFFURE", "~BARBER", "~BARBERSHOP",
                          "~KOSMETIK", "~NAGELSTUDIO"],
                         category: "kleidung", confidence: .high, note: "Drogerie, Kosmetik, Coiffeur"),
        MerchantTemplate(["Ochsner Sport|OCHSNER SPORT", "SportX|SPORTX|SPORT X|SPORTXX|SPORT XX", "Decathlon", "Intersport", "Transa",
                          "Bächli Bergsport|BAECHLI|BAECHLI BERGSPORT", "Athleticum", "Chaussures Aeschbach|AESCHBACH"],
                         category: "kleidung", confidence: .medium, note: "Sportgeschäft"),
        MerchantTemplate(["Digitec|DIGITEC|DIGITEC GALAXUS", "Galaxus|GALAXUS|GALAXUS CH", "Brack|BRACK|BRACK CH", "Interdiscount",
                          "MediaMarkt|MEDIA MARKT|MEDIAMARKT", "Microspot", "melectronics|MELECTRONICS|MIGROS MELECTRONICS",
                          "Apple Store|APPLE STORE|APPLE RETAIL", "Steg Electronics|STEG ELECTRONICS", "mobilezone|MOBILEZONE",
                          "Conrad|CONRAD ELECTRONIC", "Amazon|AMAZON|AMZN|AMZN MKTP|AMAZON MARKETPLACE|AMAZON EU|AMAZON DE|AMAZON SERVICES|AMAZON PAYMENTS",
                          "AliExpress|ALIEXPRESS", "Temu", "Wish", "eBay|EBAY", "Ricardo|RICARDO|RICARDO CH",
                          "Ex Libris|EX LIBRIS|EXLIBRIS", "Orell Füssli|ORELL FUESSLI", "Thalia|THALIA BUECHER|THALIA CH", "Weltbild", "Manor Online|MANOR CH"],
                         category: "kleidung", confidence: .medium, note: "Online-Warenhaus / Elektronik – Kategorie je nach Einkauf")
    ]

    static let leisure: [MerchantTemplate] = [
        MerchantTemplate(["~CLUB", "~LOUNGE", "~PUB", "~BAR", "~WEINBAR", "~BIERGARTEN", "~COCKTAIL"],
                         category: "ausgang", confidence: .medium, note: "Bar / Club"),
        MerchantTemplate(["~RESTAURANT", "~RISTORANTE", "~PIZZERIA", "~TRATTORIA", "~OSTERIA", "~BRASSERIE", "~GASTHAUS", "~GASTHOF",
                          "~CAFE", "~BISTRO", "~KEBAB", "~SUSHI", "~TAKEAWAY", "~KANTINE", "~MENSA",
                          "McDonald's|MCDONALDS|MC DONALDS|MCDONALD S", "Burger King|BURGER KING", "KFC", "Subway", "Starbucks",
                          "Holy Cow|HOLY COW", "tibits|TIBITS", "Hiltl", "Vapiano", "Nordsee", "Dieci", "Domino's|DOMINOS|DOMINO S",
                          "Brezelkönig|BREZELKOENIG|BREZEL KOENIG", "Caffè Spettacolo|SPETTACOLO", "Sprüngli|SPRUENGLI",
                          "Läderach|LAEDERACH", "~CONFISERIE", "Uber Eats|UBER EATS|UBEREATS", "Just Eat|JUST EAT|JUSTEAT|EAT CH",
                          "Smood", "Wolt", "Foodora", "~KINO", "Pathé|PATHE", "Kitag", "blue Cinema|BLUE CINEMA",
                          "Arena Cinemas|ARENA CINEMAS", "Ticketcorner", "Ticketmaster", "Starticket", "Eventim",
                          "See Tickets|SEETICKETS|SEE TICKETS", "Europa-Park|EUROPA PARK|EUROPAPARK", "~ZOO", "~MUSEUM",
                          "~HALLENBAD", "~BERGBAHN", "~BERGBAHNEN", "~SKIPASS", "Alpamare", "~BOWLING", "~MINIGOLF"],
                         category: "restaurants", confidence: .medium, note: "Restaurant / Freizeit"),
        MerchantTemplate(["Activ Fitness|ACTIV FITNESS|ACTIVFITNESS", "Update Fitness|UPDATE FITNESS", "Migros Fitness|MIGROS FITNESS",
                          "John Reed|JOHN REED", "clever fit|CLEVER FIT|CLEVERFIT", "Basefit|BASEFIT", "Kieser|KIESER TRAINING",
                          "Holmes Place|HOLMES PLACE", "Injoy", "~FITNESS", "~FITNESSCENTER"],
                         category: "mitgliedschaften", confidence: .medium, recurrence: .monthly, note: "Fitness-Abo"),
        MerchantTemplate(["Rega|REGA|SCHWEIZERISCHE RETTUNGSFLUGWACHT"],
                         category: "mitgliedschaften", confidence: .high, recurrence: .annual, prepaid: true, note: "Rega-Gönnerschaft"),
        MerchantTemplate(["~SPENDE", "UNICEF", "Caritas", "Glückskette|GLUECKSKETTE", "Pro Juventute|PRO JUVENTUTE",
                          "Pro Senectute|PRO SENECTUTE", "Ärzte ohne Grenzen|AERZTE OHNE GRENZEN", "Schweizer Berghilfe|BERGHILFE",
                          "Rotes Kreuz|ROTES KREUZ|SRK", "Amnesty|AMNESTY INTERNATIONAL", "Greenpeace", "WWF", "Helvetas"],
                         category: "geschenke_gemacht", confidence: .medium, note: "Spende")
    ]

    static let travel: [MerchantTemplate] = [
        MerchantTemplate(["Booking.com|BOOKING COM|BOOKING", "Airbnb|AIRBNB", "SWISS|SWISS INTERNATIONAL|SWISS INT AIR|SWISS AIR LINES",
                          "easyJet|EASYJET", "Edelweiss|EDELWEISS|EDELWEISS AIR", "~HOTEL", "~HOSTEL", "~CAMPING", "Expedia",
                          "Lufthansa", "Air France|AIR FRANCE", "KLM", "British Airways|BRITISH AIRWAYS", "Ryanair", "Wizz Air|WIZZ AIR",
                          "Helvetic Airways|HELVETIC AIRWAYS", "TUI", "Hotels.com|HOTELS COM", "Opodo", "ebookers|EBOOKERS",
                          "Marriott", "Hilton", "Accor", "ibis|IBIS", "NH Hotel|NH HOTEL", "Hostelworld", "trivago|TRIVAGO",
                          "Emirates", "Turkish Airlines|TURKISH AIRLINES", "Condor", "Eurowings", "FlixBus|FLIXBUS", "Trenitalia",
                          "SNCF", "Deutsche Bahn|DEUTSCHE BAHN|DB BAHN", "Hotelplan", "Kuoni", "Holidaycheck", "Interhome",
                          "GetYourGuide|GETYOURGUIDE", "Viator", "Hertz", "Sixt", "Europcar", "Rentalcars|RENTALCARS",
                          "Agoda", "Trip.com|TRIP COM", "Kayak", "Skyscanner"],
                         category: "ferien", confidence: .medium, note: "Reise / Unterkunft")
    ]

    static let insuranceAndTaxes: [MerchantTemplate] = [
        MerchantTemplate(["AXA|AXA|AXA WINTERTHUR", "Mobiliar|MOBILIAR|DIE MOBILIAR", "Zurich Versicherung|ZURICH VERSICHERUNG|ZURICH INSURANCE",
                          "Allianz|ALLIANZ|ALLIANZ SUISSE", "Helvetia", "Generali", "TCS|TCS|TOURING CLUB", "Baloise",
                          "Smile|SMILE|SMILE DIRECT", "Vaudoise", "Simpego", "Elvia", "Emmental Versicherung|EMMENTAL VERSICHERUNG",
                          "Swiss Life|SWISS LIFE", "GVB|GVB|GEBAEUDEVERSICHERUNG"],
                         category: "versicherungen", confidence: .low, recurrence: .annual, prepaid: true,
                         note: "Versicherer – Art der Police (Auto, Hausrat, Haftpflicht) unklar"),
        MerchantTemplate(["Ausgleichskasse|AUSGLEICHSKASSE", "SVA|SVA|SOZIALVERSICHERUNGSANSTALT"],
                         category: "versicherungen", confidence: .medium, note: "AHV/IV/EO-Beiträge"),
        MerchantTemplate(["Steueramt|STEUERAMT|KANTONALES STEUERAMT", "Steuerverwaltung|STEUERVERWALTUNG|KANTONALE STEUERVERWALTUNG",
                          "~GEMEINDESTEUERN", "ESTV", "~DIREKTE BUNDESSTEUER", "~QUELLENSTEUER", "~STAATSSTEUER", "~STEUERRECHNUNG"],
                         category: "steuern", kind: .tax, confidence: .high, note: "Steuerbehörde")
    ]

    static let finance: [MerchantTemplate] = [
        MerchantTemplate(["~KONTOFUEHRUNGSGEBUEHR", "~JAHRESGEBUEHR KARTE", "~PREIS FUER KONTOFUEHRUNG", "~SPESEN", "~JAHRESGEBUEHR",
                          "~KARTENGEBUEHR", "~BEARBEITUNGSGEBUEHR", "~BEARBEITUNGSZUSCHLAG", "~FREMDWAEHRUNGSGEBUEHR",
                          "~FREMDWAEHRUNGSZUSCHLAG", "~AUSLANDEINSATZGEBUEHR", "~AUSLANDGEBUEHR", "~BARGELDBEZUGSGEBUEHR",
                          "~BEZUGSGEBUEHR", "~MAHNGEBUEHR", "~VERZUGSZINS", "~SOLLZINS", "~SOLLZINSEN", "~KONTOFUEHRUNG",
                          "~DEPOTGEBUEHR", "~DEPOTGEBUEHREN", "~PAKETGEBUEHR", "~BANKPAKET", "~KARTENKOSTEN", "~KONTOFUEHRUNGSPREIS"],
                         category: "gebuehren", confidence: .high, note: "Bank- oder Kartengebühr"),
        MerchantTemplate(["~LOHN", "~SALAER", "~GEHALT", "~SALAIRE", "~LOHNZAHLUNG", "~SALARY", "~PAYROLL"],
                         category: "lohn", kind: .income, confidence: .high, recurrence: .monthly, note: "Lohnzahlung"),
        MerchantTemplate(["~ZINS", "~HABENZINS", "~ZINSGUTSCHRIFT", "~ZINSERTRAG"],
                         category: "zinsertrag", kind: .income, confidence: .medium, note: "Zinsertrag"),
        MerchantTemplate(["frankly|FRANKLY", "Pilla|PILLA", "VIAC", "finpension|FINPENSION", "~VORSORGESTIFTUNG", "~SAEULE 3A", "~3A"],
                         category: "saeule3a", kind: .pillar3aContribution, confidence: .medium, recurrence: .monthly,
                         note: "Einzahlung in die Säule 3a"),
        MerchantTemplate(["Saxo|SAXO|SAXO BANK", "Swissquote", "Interactive Brokers|INTERACTIVE BROKERS|IBKR", "Selma|SELMA FINANCE",
                          "True Wealth|TRUE WEALTH|TRUEWEALTH", "Inyova"],
                         category: nil, kind: .investmentTransfer, confidence: .medium,
                         note: "Überweisung an Broker (Depot oder 3a – bitte Zielkonto prüfen)"),
        MerchantTemplate(["DHL|DHL|DHL EXPRESS", "UPS", "FedEx|FEDEX"],
                         category: "sonstiges", confidence: .medium, note: "Versand- oder Zollgebühren")
    ]
}
