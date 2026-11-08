import Foundation

/// Eingebautes Grundwissen über verbreitete Schweizer Händler und Zahlungsempfänger.
/// Gelernte Benutzerregeln haben immer Vorrang. Das Grundwissen wird nur als Vorschlag verwendet.
public struct MerchantTemplate: Hashable, Sendable {
    public let phrases: [[String]]
    public let categoryID: String?
    public let kind: TransactionKind
    public let confidence: Confidence
    public let recurrence: Recurrence?
    /// Wird typischerweise für einen längeren Zeitraum im Voraus bezahlt (z. B. Serafe, Versicherungen).
    public let typicallyPrepaid: Bool
    public let note: String

    public init(_ phrases: [String], category: String?, kind: TransactionKind = .expense, confidence: Confidence,
                recurrence: Recurrence? = nil, prepaid: Bool = false, note: String) {
        self.phrases = phrases.map { TextNormalizer.tokens($0) }
        self.categoryID = category
        self.kind = kind
        self.confidence = confidence
        self.recurrence = recurrence
        self.typicallyPrepaid = prepaid
        self.note = note
    }

    var longestPhraseLength: Int { phrases.map(\.count).max() ?? 0 }
}

public struct MerchantKnowledgeBase: Sendable {
    public let templates: [MerchantTemplate]

    public init(templates: [MerchantTemplate]) { self.templates = templates }

    /// Findet den spezifischsten Treffer (längste übereinstimmende Wortfolge).
    public func match(tokens: [String]) -> MerchantTemplate? {
        var best: (template: MerchantTemplate, length: Int)?
        for template in templates {
            for phrase in template.phrases where TextNormalizer.contains(phrase: phrase, in: tokens) {
                if best == nil || phrase.count > best!.length {
                    best = (template, phrase.count)
                }
            }
        }
        return best?.template
    }

    public static let swissDefault = MerchantKnowledgeBase(templates: [
        // Lebensmittel
        MerchantTemplate(["MIGROS ONLINE", "MIGROS", "COOP", "COOP PRONTO", "DENNER", "ALDI", "LIDL", "VOLG", "SPAR", "FARMY"],
                         category: "lebensmittel", confidence: .high, note: "Detailhändler für Lebensmittel"),
        // Mobilität
        MerchantTemplate(["SBB", "SBB CFF FFS", "ZVV", "BLS", "POSTAUTO", "VBZ", "TPG", "BERNMOBIL", "SBB MOBILE"],
                         category: "oev", confidence: .high, note: "Öffentlicher Verkehr"),
        MerchantTemplate(["HALBTAX", "HALBTAX ABO"], category: "halbtax", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "Halbtax-Abonnement"),
        MerchantTemplate(["SHELL", "BP", "AVIA", "SOCAR", "TAMOIL", "ENI", "AGROLA", "MIGROL", "RUEDI RUESSEL"],
                         category: "benzin", confidence: .medium, note: "Tankstelle (Shop-Einkäufe möglich)"),
        MerchantTemplate(["EPARTNERS"], category: "parkplatz", confidence: .high, recurrence: .monthly, note: "Parkplatz bei EPARTNERS"),
        MerchantTemplate(["STRASSENVERKEHRSAMT", "VERKEHRSSTEUER", "MOTORFAHRZEUGSTEUER", "STVA"],
                         category: "autoversicherung", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "Verkehrssteuer wird jährlich im Voraus erhoben"),
        MerchantTemplate(["GARAGE", "AMAG", "AUTOWASCHANLAGE"], category: "autowartung", confidence: .medium, note: "Werkstatt / Autopflege"),
        // Gesundheit
        MerchantTemplate(["SWICA"], category: "krankenkasse", confidence: .high, recurrence: .monthly,
                         note: "Krankenkasse SWICA"),
        MerchantTemplate(["APOTHEKE", "AMAVITA", "SUN STORE", "TOPPHARM", "ARZTPRAXIS", "PRAXIS", "SPITAL", "ZAHNARZT", "MEDBASE"],
                         category: "arzt", confidence: .medium, note: "Gesundheitskosten"),
        // Kommunikation
        MerchantTemplate(["SWISSCOM", "SUNRISE", "SALT", "WINGO", "YALLO", "INIT7", "QUICKLINE"],
                         category: "telekom", confidence: .high, recurrence: .monthly, note: "Telekom-Anbieter"),
        MerchantTemplate(["SPOTIFY", "NETFLIX", "APPLE COM BILL", "GOOGLE STORAGE", "ADOBE", "MICROSOFT", "DISNEY PLUS", "YOUTUBE PREMIUM", "OPENAI", "ANTHROPIC"],
                         category: "abos", confidence: .medium, recurrence: .monthly, note: "Software- oder Streaming-Abo"),
        // Haushalt
        MerchantTemplate(["SERAFE"], category: "haushalt", confidence: .high, recurrence: .annual, prepaid: true,
                         note: "Radio- und Fernsehabgabe (jährliche Rechnung)"),
        MerchantTemplate(["EKZ", "EWZ", "BKW", "CKW", "IWB", "ROMANDE ENERGIE", "AXPO"],
                         category: "haushalt", confidence: .high, note: "Strom"),
        MerchantTemplate(["IKEA", "JUMBO", "HORNBACH", "DO IT"], category: "haushalt", confidence: .medium, note: "Haushalt / Einrichtung"),
        // Wohnen
        MerchantTemplate(["MIETE", "MIETZINS", "WOHNUNGSMIETE"], category: "wohnen", confidence: .high, recurrence: .monthly,
                         note: "Mietzahlung"),
        // Persönliches
        MerchantTemplate(["ZALANDO", "H M", "ZARA", "MANOR", "GLOBUS", "UNIQLO", "COS", "BRACK"],
                         category: "kleidung", confidence: .medium, note: "Kleidung / Persönliches"),
        // Freizeit
        MerchantTemplate(["BAR", "CLUB", "LOUNGE", "PUB"], category: "ausgang", confidence: .medium, note: "Bar / Club"),
        MerchantTemplate(["RESTAURANT", "PIZZERIA", "MCDONALDS", "STARBUCKS", "BURGER KING", "UBER EATS", "JUST EAT", "SMOOD", "KINO", "PATHE"],
                         category: "restaurants", confidence: .medium, note: "Restaurant / Freizeit"),
        // Ferien
        MerchantTemplate(["BOOKING COM", "AIRBNB", "SWISS INTERNATIONAL", "EASYJET", "EDELWEISS", "HOTEL", "EXPEDIA", "LUFTHANSA",
                          "AIR FRANCE", "KLM", "BRITISH AIRWAYS", "RYANAIR", "WIZZ AIR", "HELVETIC AIRWAYS", "TUI", "HOTELS COM",
                          "OPODO", "EBOOKERS", "MARRIOTT", "HILTON", "ACCOR", "IBIS", "NH HOTEL", "HOSTELWORLD", "TRIVAGO", "EMIRATES",
                          "TURKISH AIRLINES", "CONDOR", "EUROWINGS", "FLIXBUS", "TRENITALIA", "SNCF", "DEUTSCHE BAHN"],
                         category: "ferien", confidence: .medium, note: "Reise / Unterkunft"),
        // Versicherungen allgemein (zu unspezifisch für hohe Sicherheit)
        MerchantTemplate(["AXA", "MOBILIAR", "ZURICH VERSICHERUNG", "ALLIANZ", "HELVETIA", "GENERALI", "TCS", "BALOISE", "SMILE"],
                         category: "versicherungen", confidence: .low, recurrence: .annual, prepaid: true,
                         note: "Versicherer – Art der Police (Auto, Hausrat, Haftpflicht) unklar"),
        // Steuern
        MerchantTemplate(["STEUERAMT", "KANTONALES STEUERAMT", "STEUERVERWALTUNG", "GEMEINDESTEUERN"],
                         category: "steuern", kind: .tax, confidence: .high, note: "Steuerbehörde"),
        // Gebühren
        MerchantTemplate(["KONTOFUEHRUNGSGEBUEHR", "JAHRESGEBUEHR KARTE", "PREIS FUER KONTOFUEHRUNG", "SPESEN"],
                         category: "gebuehren", confidence: .high, note: "Bankgebühr"),
        // Einkommen
        MerchantTemplate(["LOHN", "SALAER", "GEHALT", "SALAIRE", "LOHNZAHLUNG"], category: "lohn", kind: .income, confidence: .high,
                         recurrence: .monthly, note: "Lohnzahlung"),
        MerchantTemplate(["ZINS", "HABENZINS", "ZINSGUTSCHRIFT"], category: "zinsertrag", kind: .income, confidence: .medium, note: "Zinsertrag"),
        // Vorsorge & Anlagen (Gegenkonto wird zusätzlich geprüft)
        MerchantTemplate(["FRANKLY", "PILLA", "VIAC", "FINPENSION", "VORSORGESTIFTUNG", "SAEULE 3A", "3A"],
                         category: "saeule3a", kind: .pillar3aContribution, confidence: .medium, recurrence: .monthly,
                         note: "Einzahlung in die Säule 3a"),
        MerchantTemplate(["SAXO", "SAXO BANK"], category: nil, kind: .investmentTransfer, confidence: .medium,
                         note: "Überweisung an Broker (Depot oder 3a – bitte Zielkonto prüfen)")
    ])
}
