import Foundation

/// Startkonfiguration gemäss Vorgabe. Alle Werte sind in der App vollständig bearbeitbar.
public enum DefaultConfiguration {

    public static let categories: [FinanceCategory] = [
        // Budgetkategorien gemäss persönlicher Planung
        FinanceCategory(id: "wohnen", name: "Wohnung inkl. Nebenkosten", group: .wohnen, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "krankenkasse", name: "SWICA inkl. Zusatzversicherung Maxi", group: .gesundheit, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "arzt", name: "Arztkosten / Selbstbehalt", group: .gesundheit),
        FinanceCategory(id: "parkplatz", name: "Parkplatz bei EPARTNERS", group: .mobilitaet, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "benzin", name: "Benzin", group: .mobilitaet),
        FinanceCategory(id: "autoversicherung", name: "Autoversicherung und Verkehrssteuer", group: .mobilitaet, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "autowartung", name: "Wartung und Reparaturen", group: .mobilitaet),
        FinanceCategory(id: "autoersatz", name: "Rückstellung für Autoersatz", group: .mobilitaet, nature: .fixed, isProvision: true),
        FinanceCategory(id: "lebensmittel", name: "Lebensmittel", group: .essen),
        FinanceCategory(id: "ausgang", name: "Ausgang / Alkohol / Bars / Clubs", group: .freizeit),
        FinanceCategory(id: "restaurants", name: "Restaurants / Freizeit", group: .freizeit),
        FinanceCategory(id: "telekom", name: "Handy und Internet", group: .kommunikation, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "haushalt", name: "Strom / Serafe / Haushalt", group: .haushalt, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "kleidung", name: "Kleidung / Persönliches", group: .persoenlich),
        FinanceCategory(id: "ferien", name: "Ferien / Geschenke", group: .ferien),
        FinanceCategory(id: "halbtax", name: "Halbtax", group: .mobilitaet, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "oev", name: "Gelegentlicher ÖV", group: .mobilitaet),
        FinanceCategory(id: "saeule3a", name: "Säule 3a", group: .vorsorge, nature: .fixed, isSavings: true),
        // Weitere Kategorien ohne Startbudget
        FinanceCategory(id: "abos", name: "Abonnemente / Software", group: .kommunikation, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "versicherungen", name: "Weitere Versicherungen", group: .finanzen, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "gebuehren", name: "Bank- und Kartengebühren", group: .finanzen, nature: .fixed),
        FinanceCategory(id: "steuern", name: "Steuern", group: .steuern, nature: .fixed),
        FinanceCategory(id: "mitgliedschaften", name: "Mitgliedschaften", group: .freizeit, nature: .fixed, isTypicallyPeriodic: true),
        FinanceCategory(id: "geschenke_gemacht", name: "Geschenke an andere", group: .ferien),
        FinanceCategory(id: "sonstiges", name: "Sonstiges", group: .sonstiges),
        // Cashback einer Kreditkarte: wird auf die Käufe der Abrechnung verteilt, erscheint daher nicht als eigene Ausgabe
        FinanceCategory(id: "cashback", name: "Cashback / Rückvergütung", group: .finanzen),
        // Einkommen
        FinanceCategory(id: "lohn", name: "Lohn Hauptjob", group: .einkommen, nature: .fixed, isIncome: true),
        FinanceCategory(id: "nebenverdienst", name: "Nebenverdienst", group: .einkommen, isIncome: true),
        FinanceCategory(id: "zinsertrag", name: "Zinsen / Dividenden", group: .einkommen, isIncome: true),
        FinanceCategory(id: "einkommen_sonstiges", name: "Sonstige Einnahmen", group: .einkommen, isIncome: true),
        // Ausserordentliche Einnahmen – separat ausgewiesen, nicht Teil des normalisierten Einkommens
        FinanceCategory(id: "geschenk_erhalten", name: "Geschenk erhalten", group: .einkommen, isIncome: true, isExtraordinary: true),
        FinanceCategory(id: "erbschaft", name: "Erbschaft / Schenkung", group: .einkommen, isIncome: true, isExtraordinary: true),
        FinanceCategory(id: "verkauf_privat", name: "Verkauf privater Gegenstände", group: .einkommen, isIncome: true, isExtraordinary: true),
        FinanceCategory(id: "gewinn", name: "Gewinn / Prämie / Bonus einmalig", group: .einkommen, isIncome: true, isExtraordinary: true),
        FinanceCategory(id: "rueckzahlung_privat", name: "Rückzahlung von Privatpersonen", group: .einkommen, isIncome: true, isExtraordinary: true),
        // GmbH (für Buchungen auf GmbH-Konten)
        FinanceCategory(id: "gmbh_aufwand", name: "GmbH Geschäftsaufwand", group: .geschaeft),
        FinanceCategory(id: "gmbh_ertrag", name: "GmbH Ertrag", group: .geschaeft, isIncome: true)
    ]

    /// Monatsbudget gemäss Vorgabe (Startwerte).
    public static let budgetAmounts: [(String, Decimal)] = [
        ("wohnen", 1200), ("krankenkasse", 500), ("arzt", 50), ("parkplatz", 200), ("benzin", 100),
        ("autoversicherung", 140), ("autowartung", 100), ("autoersatz", 100), ("lebensmittel", 400),
        ("ausgang", 400), ("restaurants", 100), ("telekom", 70), ("haushalt", 60), ("kleidung", 100),
        ("ferien", 100), ("halbtax", 17), ("oev", 60), ("saeule3a", 250)
    ]

    /// In der Vorgabe genannte Gesamtsumme. Die Einzelpositionen ergeben rechnerisch CHF 3'947 –
    /// die App rechnet immer mit der Summe der Positionen und zeigt die Abweichung an.
    public static let statedBudgetTotal = Money.chf(3847)

    public static func budgetLines(from month: YearMonth) -> [BudgetLine] {
        budgetAmounts.enumerated().map { index, item in
            BudgetLine(categoryID: item.0, monthlyAmount: .chf(item.1), validFrom: month, sortOrder: index)
        }
    }

    public static let incomePlan = IncomePlan(lines: [
        IncomePlanLine(name: "Hauptjob (netto, inkl. anteiligem 13. Monatslohn)", monthlyAmount: .chf(4800), kind: .netSalary),
        IncomePlanLine(name: "Nebenverdienst (brutto)", monthlyAmount: .chf(500), kind: .sideIncomeGross),
        IncomePlanLine(name: "Reserve für Abgaben auf Nebenverdienst", monthlyAmount: .chf(150), kind: .reserveDeduction)
    ], salaryPaymentsPerYear: 13, thirteenthSalaryMonth: 11)

    public static let savingsGoals = SavingsGoals(
        freeSavingMonthly: .chf(1000),
        pillar3aMonthly: .chf(250),
        bufferMonthly: .chf(303)
    )

    /// Bekannte Institute. Bewusst ohne jede API-Anbindung: Daten kommen nur aus manuell importierten Auszügen.
    public static let institutions: [Institution] = [
        Institution(name: "frankly (Zürcher Kantonalbank)", kind: .pension,
                    integrationNote: "Manueller Import: PDF-Vermögensauszug oder Export aus der frankly Web-Version."),
        Institution(name: "Pilla (Crédit Agricole next bank Suisse)", kind: .pension,
                    integrationNote: "Manueller Import: PDF-, CSV- oder Excel-Auszüge."),
        Institution(name: "Saxo", kind: .broker,
                    integrationNote: "Manueller Import: Positions- und Transaktionsexporte (Excel/CSV) oder PDF-Depotauszug.")
    ]

    /// Startwerte (Erwerbstätige mit Pensionskasse). Werden in den Einstellungen gepflegt und jährlich ergänzt;
    /// die App lädt keine Werte aus dem Internet.
    public static let pillar3aMaxContribution: [Int: Money] = [
        2025: .chf(7258),
        2026: .chf(7258)
    ]
}
