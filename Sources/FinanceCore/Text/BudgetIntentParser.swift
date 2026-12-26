import Foundation

/// Was der Benutzer mit seinem Budget vorhat – aus einem Satz wie
/// „Ich will bis Juni 5'000 für Ferien in Japan sparen, Miete und Krankenkasse sind nicht verhandelbar, beim Ausgang kann ich kürzen.“
public struct BudgetIntent: Hashable, Sendable {
    public var targetAmount: Money?
    public var monthlyAmount: Money?
    public var deadline: YearMonth?
    public var goalName: String?
    public var alreadySaved: Money?
    public var spendingCap: Money?
    public var lockCategories: [String] = []
    public var flexibleCategories: [String] = []
    /// Einkommen ändert sich („ab Mai weniger Einnahmen“).
    public var incomeChangeMentioned = false
    /// true = weniger, false = mehr, nil = unklar.
    public var incomeLower: Bool?
    /// Neues Monatseinkommen („auf 2'900“) bzw. Veränderung („um 600 weniger“, Vorzeichen: weniger = negativ).
    public var incomeNew: Money?
    public var incomeDelta: Money?
    public var incomeFrom: YearMonth?
    /// Gewünschte Monatsbeträge je Kategorie („Restaurants 300“, „150 für Ausgang“).
    public var categoryAmounts: [String: Money] = [:]
    /// Gewünschter Betrag für „Grundlegendes“ (Fixkosten + Grundbedarf).
    public var basicsTotal: Money?
    /// Plan für einen Zeitraum („Januar bis Mai“): Einkommen, Ausgaben und Sonderbudgets nur in diesen Monaten.
    public var periodFrom: YearMonth?
    public var periodTo: YearMonth?
    /// Vom Benutzer genannte Anzahl Monate („in diesen 4 Monaten“) – zur Kontrolle gegen den Zeitraum.
    public var statedMonths: Int?
    /// Einmalige Beträge im Zeitraum („fürs Auto 800“, „für London 1'000“).
    public var specials: [SpecialBudget] = []
    /// „Was übrig bleibt, geht zurück ins allgemeine Budget“.
    public var specialLeftover: SpecialLeftoverPolicy?
    /// Ohne alte Defizite starten („sauberer Start“, „ohne Altlasten“).
    public var freshStart = false

    public var isPeriodPlan: Bool { periodFrom != nil && periodTo != nil }

    public init() {}

    /// Nichts Verwertbares erkannt.
    public var isEmpty: Bool {
        targetAmount == nil && monthlyAmount == nil && deadline == nil && spendingCap == nil
            && lockCategories.isEmpty && flexibleCategories.isEmpty && !incomeChangeMentioned
            && categoryAmounts.isEmpty && basicsTotal == nil && specials.isEmpty && !isPeriodPlan
    }

    /// Etwas, das der Budget-Coach rechnen kann (Betrag, Limit, Einkommensänderung, fix/flexibel).
    public var isActionable: Bool {
        targetAmount != nil || monthlyAmount != nil || spendingCap != nil || incomeChangeMentioned
            || !lockCategories.isEmpty || !flexibleCategories.isEmpty || !categoryAmounts.isEmpty || basicsTotal != nil
            || !specials.isEmpty || isPeriodPlan || specialLeftover != nil || freshStart
    }

    /// Antwort auf einen Vorschlag („Ausgang lieber 200“, „nur 800 sparen“, „bis August“): Neue Angaben ersetzen die alten,
    /// alles andere bleibt. So lässt sich ein Vorschlag im Gespräch schrittweise anpassen.
    public func updated(with followUp: BudgetIntent) -> BudgetIntent {
        var r = self
        var f = followUp
        // „nur 800 sparen“ auf einen Monatsplan bezogen: ist eine neue Monatsrate, kein Gesamtziel
        if r.targetAmount == nil, r.monthlyAmount != nil, let t = f.targetAmount, f.monthlyAmount == nil, f.deadline == nil {
            f.monthlyAmount = t
            f.targetAmount = nil
        }
        if let v = f.targetAmount { r.targetAmount = v }
        if let v = f.monthlyAmount { r.monthlyAmount = v }
        if let v = f.deadline { r.deadline = v }
        if let v = f.goalName { r.goalName = v }
        if let v = f.alreadySaved { r.alreadySaved = v }
        if let v = f.spendingCap { r.spendingCap = v }
        if f.incomeChangeMentioned {
            r.incomeChangeMentioned = true
            if let v = f.incomeLower { r.incomeLower = v }
            if let v = f.incomeNew { r.incomeNew = v; r.incomeDelta = nil }
            if let v = f.incomeDelta { r.incomeDelta = v; r.incomeNew = nil }
            if let v = f.incomeFrom { r.incomeFrom = v }
        }
        for (k, v) in f.categoryAmounts { r.categoryAmounts[k] = v }
        if let v = f.basicsTotal { r.basicsTotal = v }
        if let a = f.periodFrom, let b = f.periodTo { r.periodFrom = a; r.periodTo = b }
        if let n = f.statedMonths { r.statedMonths = n }
        if let l = f.specialLeftover { r.specialLeftover = l }
        if f.freshStart { r.freshStart = true }
        for sp in f.specials {
            // Gleicher Name → Betrag ersetzen, sonst neu dazu
            if let i = r.specials.firstIndex(where: { $0.name.lowercased() == sp.name.lowercased() }) {
                var n = sp
                // „London 800“ ohne Hinweis auf Ferien: bisherige Kategorie behalten
                if n.categoryID == nil || n.categoryID == "sonstiges" { n.categoryID = r.specials[i].categoryID }
                r.specials[i] = n
            } else { r.specials.append(sp) }
        }
        for c in f.lockCategories {
            r.flexibleCategories.removeAll { $0 == c }
            if !r.lockCategories.contains(c) { r.lockCategories.append(c) }
        }
        for c in f.flexibleCategories {
            r.lockCategories.removeAll { $0 == c }
            r.categoryAmounts.removeValue(forKey: c)
            if !r.flexibleCategories.contains(c) { r.flexibleCategories.append(c) }
        }
        return r
    }

    /// Ergänzt fehlende Angaben aus einer zweiten Quelle (z. B. KI), ohne Erkanntes zu überschreiben.
    public func merged(with other: BudgetIntent) -> BudgetIntent {
        var r = self
        r.targetAmount = r.targetAmount ?? other.targetAmount
        r.monthlyAmount = r.monthlyAmount ?? other.monthlyAmount
        r.deadline = r.deadline ?? other.deadline
        r.goalName = r.goalName ?? other.goalName
        r.alreadySaved = r.alreadySaved ?? other.alreadySaved
        r.spendingCap = r.spendingCap ?? other.spendingCap
        r.incomeChangeMentioned = r.incomeChangeMentioned || other.incomeChangeMentioned
        r.incomeLower = r.incomeLower ?? other.incomeLower
        r.incomeNew = r.incomeNew ?? other.incomeNew
        r.incomeDelta = r.incomeDelta ?? other.incomeDelta
        r.incomeFrom = r.incomeFrom ?? other.incomeFrom
        for (k, v) in other.categoryAmounts where r.categoryAmounts[k] == nil { r.categoryAmounts[k] = v }
        r.basicsTotal = r.basicsTotal ?? other.basicsTotal
        if r.periodFrom == nil { r.periodFrom = other.periodFrom; r.periodTo = other.periodTo }
        if r.specials.isEmpty { r.specials = other.specials }
        for c in other.lockCategories where !r.lockCategories.contains(c) && !r.flexibleCategories.contains(c) { r.lockCategories.append(c) }
        for c in other.flexibleCategories where !r.flexibleCategories.contains(c) && !r.lockCategories.contains(c) { r.flexibleCategories.append(c) }
        return r
    }

    /// Sparziel daraus (Termin aus Betrag und Monatsrate, falls nicht genannt). nil, wenn kein Sparziel erkennbar.
    public func savingsTarget(today: YearMonth) -> SavingsTarget? {
        let currency = targetAmount?.currency ?? monthlyAmount?.currency ?? "CHF"
        if let amount = targetAmount {
            var deadline = self.deadline
            if deadline == nil, let m = monthlyAmount, m.isPositive {
                let remaining = amount - (alreadySaved ?? .zero(currency))
                let months = max(1, Int((remaining.minorUnits + m.minorUnits - 1) / m.minorUnits))
                deadline = today.adding(months - 1)
            }
            guard let deadline else { return nil }
            return SavingsTarget(name: goalName ?? "Sparziel", amount: amount, deadline: deadline, start: today,
                                 saved: alreadySaved ?? .zero(currency))
        }
        if let m = monthlyAmount, m.isPositive {
            // „Jeden Monat 500 sparen“ – als Ziel bis zum genannten Termin bzw. für ein Jahr
            let deadline = self.deadline ?? today.adding(11)
            let months = Decimal(max(1, today.months(until: deadline) + 1))
            return SavingsTarget(name: goalName ?? "Monatlich sparen", amount: m.multiplied(by: months), deadline: deadline, start: today)
        }
        return nil
    }
}

/// Einmaliger Betrag in einem Zeitraum („für London 1'000“), einer Kategorie zugeordnet.
public struct SpecialBudget: Hashable, Codable, Sendable {
    public var name: String
    public var amount: Money
    public var categoryID: String?
    public init(name: String, amount: Money, categoryID: String?) {
        self.name = name
        self.amount = amount
        self.categoryID = categoryID
    }
}

/// Was mit dem Rest der Sonderbudgets am Ende des Zeitraums passiert.
public enum SpecialLeftoverPolicy: String, Codable, Sendable {
    /// Im Monatsabschluss fragen.
    case ask
    /// Zurück ins allgemeine Budget (wird frei bzw. gespart).
    case release
    /// Im Folgemonat noch verfügbar lassen.
    case keep
}

/// Sonderbudgets eines Zeitraums – gespeichert, damit der Monatsabschluss am Ende fragen kann, was mit dem Rest passiert.
public struct SpecialBudgetPlan: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var from: YearMonth
    public var to: YearMonth
    public var specials: [SpecialBudget]
    public var leftover: SpecialLeftoverPolicy
    /// Kategorien, für die die App das Ansparen eingeschaltet hat (damit Geld von Januar im April noch da ist).
    public var enabledAccumulate: [String]
    public var resolved: Bool
    /// Vom Plan angelegte Budgetzeilen und die Zeilen vor dem Plan – damit sich ein Plan sauber ersetzen oder aufheben lässt.
    public var createdLineIDs: [UUID]
    public var originalLines: [BudgetLine]
    /// Einnahmen im Zeitraum (falls genannt).
    public var income: Money?
    /// Wunsch in Worten (für die Anzeige).
    public var request: String
    /// Sonderbudgets dieses Plans (seit 2.0 als `BudgetSpecial` gespeichert).
    public var specialIDs: [UUID] = []
    /// Auf das Modell 2.0 umgestellt (Sonderbudgets als eigene Schicht).
    public var migrated: Bool = false

    public init(id: UUID = UUID(), from: YearMonth, to: YearMonth, specials: [SpecialBudget], leftover: SpecialLeftoverPolicy = .ask,
                enabledAccumulate: [String] = [], resolved: Bool = false, createdLineIDs: [UUID] = [], originalLines: [BudgetLine] = [],
                income: Money? = nil, request: String = "") {
        self.id = id; self.from = from; self.to = to; self.specials = specials; self.leftover = leftover
        self.enabledAccumulate = enabledAccumulate; self.resolved = resolved
        self.createdLineIDs = createdLineIDs; self.originalLines = originalLines; self.income = income; self.request = request
    }

    enum CodingKeys: String, CodingKey {
        case id, from, to, specials, leftover, enabledAccumulate, resolved, createdLineIDs, originalLines, income, request, specialIDs, migrated
    }

    /// Tolerant: Pläne aus 0.56/0.57 kennen die neuen Felder noch nicht.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        from = try c.decode(YearMonth.self, forKey: .from)
        to = try c.decode(YearMonth.self, forKey: .to)
        specials = (try? c.decodeIfPresent([SpecialBudget].self, forKey: .specials)) ?? nil ?? []
        leftover = (try? c.decodeIfPresent(SpecialLeftoverPolicy.self, forKey: .leftover)) ?? nil ?? .ask
        enabledAccumulate = (try? c.decodeIfPresent([String].self, forKey: .enabledAccumulate)) ?? nil ?? []
        resolved = (try? c.decodeIfPresent(Bool.self, forKey: .resolved)) ?? nil ?? false
        createdLineIDs = (try? c.decodeIfPresent([UUID].self, forKey: .createdLineIDs)) ?? nil ?? []
        originalLines = (try? c.decodeIfPresent([BudgetLine].self, forKey: .originalLines)) ?? nil ?? []
        income = (try? c.decodeIfPresent(Money.self, forKey: .income)) ?? nil
        request = (try? c.decodeIfPresent(String.self, forKey: .request)) ?? nil ?? ""
        specialIDs = (try? c.decodeIfPresent([UUID].self, forKey: .specialIDs)) ?? nil ?? []
        migrated = (try? c.decodeIfPresent(Bool.self, forKey: .migrated)) ?? nil ?? false
    }

    /// Überschneidet sich der Zeitraum mit einem anderen?
    public func overlaps(_ a: YearMonth, _ b: YearMonth) -> Bool { !(to < a || from > b) }

    /// Sonderbudget je Kategorie über den ganzen Zeitraum.
    public var totalsByCategory: [String: Money] {
        var out: [String: Money] = [:]
        for sp in specials { out[sp.categoryID ?? "sonstiges", default: .zero(sp.amount.currency)] += sp.amount }
        return out
    }

    public var title: String { specials.isEmpty ? "Plan \(from.displayName) – \(to.displayName)" : specials.map(\.name).joined(separator: ", ") }

    /// Pläne, deren Zeitraum mit diesem Monat endet und die noch nicht abgeschlossen sind.
    public static func ending(in month: YearMonth, _ plans: [SpecialBudgetPlan]) -> [SpecialBudgetPlan] {
        plans.filter { !$0.resolved && $0.to == month }
    }

    /// Pläne, die im Monat laufen.
    public static func active(in month: YearMonth, _ plans: [SpecialBudgetPlan]) -> [SpecialBudgetPlan] {
        plans.filter { !$0.resolved && $0.from <= month && month <= $0.to }
    }
}

/// Versteht Budgetwünsche in Alltagssprache – regelbasiert, ohne KI (die KI ergänzt nur, was hier fehlt).
public enum BudgetIntentParser {

    static let monthNames: [(String, Int)] = [
        ("januar", 1), ("jan", 1), ("februar", 2), ("feb", 2), ("maerz", 3), ("marz", 3), ("mar", 3), ("april", 4), ("apr", 4),
        ("mai", 5), ("juni", 6), ("jun", 6), ("juli", 7), ("jul", 7), ("august", 8), ("aug", 8), ("september", 9), ("sept", 9),
        ("sep", 9), ("oktober", 10), ("okt", 10), ("november", 11), ("nov", 11), ("dezember", 12), ("dez", 12)
    ]
    static let numberWords: [String: Int] = [
        "ein": 1, "einen": 1, "einem": 1, "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fuenf": 5, "sechs": 6, "sieben": 7,
        "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwoelf": 12, "achtzehn": 18, "vierundzwanzig": 24
    ]

    /// Umgangssprachliche Namen je Kategorie-ID (zusätzlich zum Kategorienamen).
    static let synonyms: [String: [String]] = [
        "wohnen": ["miete", "wohnung", "nebenkosten", "wohnen"],
        "krankenkasse": ["krankenkasse", "krankenversicherung", "kk", "swica", "praemie", "praemien"],
        "telekom": ["handy", "natel", "internet", "handyabo", "swisscom", "salt", "sunrise"],
        "abos": ["abos", "abo", "abonnemente", "streaming", "netflix", "spotify", "software"],
        "lebensmittel": ["lebensmittel", "essen", "einkauf", "einkaeufe", "einkaufen", "coop", "migros", "groceries"],
        "ausgang": ["ausgang", "bar", "bars", "party", "partys", "alkohol", "club", "clubs", "feiern"],
        "restaurants": ["restaurant", "restaurants", "auswaerts"],
        "kleidung": ["kleider", "kleidern", "kleidung", "shopping", "mode"],
        "ferien": ["ferien", "reisen", "urlaub", "geschenke"],
        "benzin": ["benzin", "tanken", "sprit"],
        "autowartung": ["wartung", "reparatur", "reparaturen", "garage"],
        "oev": ["oev", "zug", "bus", "tram"],
        "arzt": ["arzt", "selbstbehalt", "zahnarzt"],
        "haushalt": ["strom", "serafe", "haushalt"],
        "parkplatz": ["parkplatz"],
        "autoversicherung": ["autoversicherung", "verkehrssteuer"],
        "steuern": ["steuern", "steuer"],
        "halbtax": ["halbtax", "ga"],
        "saeule3a": ["3a", "saeule"],
        "versicherungen": ["hausrat", "haftpflicht", "versicherungen"],
        "mitgliedschaften": ["mitgliedschaft", "mitgliedschaften", "verein", "fitness", "gym"]
    ]

    static let incomeSegmentWords = ["einnahmen", "einkommen", "lohn", "verdiene", "verdienen", "gehalt", "salaer"]

    static let genericNameWords: Set<String> = ["BANK", "WEITERE", "GELEGENTLICHER", "RUECKSTELLUNG", "SONSTIGE", "SONSTIGES", "INKL"]

    static let lockWords = ["nicht verhandelbar", "unverhandelbar", "fix", "fest", "bleiben", "bleibt", "nicht kuerzen", "nicht anfassen",
                            "unveraendert", "tabu", "muss so", "nicht reduzieren", "nicht sparen", "nicht weniger", "sperren", "gesperrt"]
    static let flexWords = ["kuerzen", "kuerze", "weniger", "einsparen", "sparen bei", "reduzieren", "verzichten", "flexibel", "verhandelbar",
                            "streichen", "runter", "anpassen", "kann ich sparen", "kann man sparen"]

    /// Klingt der Satz nach einer Frage („Wie viel …?“) statt nach einem Vorhaben? Fragen beantwortet die KI, Vorhaben rechnet der Coach.
    public static func looksLikeQuestion(_ text: String) -> Bool {
        let t = fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if t.hasSuffix("?") { return true }
        let starts = ["wie ", "was ", "wo ", "wann ", "warum ", "wieso ", "welche", "wer ", "zeig", "erklaer", "habe ich", "hab ich",
                      "bin ich", "kann ich mir", "lohnt", "soll ich", "gib mir", "liste", "wieviel"]
        return starts.contains { t.hasPrefix($0) }
    }

    /// Kleinbuchstaben, Umlaute ausgeschrieben, Apostrophe vereinheitlicht – Satzzeichen bleiben.
    static func fold(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss"), ("’", "'"), ("`", "'"), ("´", "'")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "de_CH"))
    }

    static var monthAlternation: String { monthNames.map(\.0).sorted { $0.count > $1.count }.joined(separator: "|") }

    public static func parse(_ text: String, categories: [FinanceCategory], today: YearMonth, currency: String = "CHF") -> BudgetIntent {
        var intent = BudgetIntent()
        var t = fold(text)
        let original = t

        // 0. Zeitraum („Januar bis Mai“, „von Februar bis April 2027“) – Einkommen, Ausgaben und Sonderbudgets gelten nur dann
        if let (from, to, range) = findPeriod(in: t, today: today) {
            intent.periodFrom = from
            intent.periodTo = to
            t = (t as NSString).replacingCharacters(in: range, with: String(repeating: " ", count: range.length))
        }
        // „Sonderbudget London 1'000 bis April“: Zeitraum ab jetzt bis zu diesem Monat
        var periodUntilOnly = false
        if intent.periodFrom == nil, t.contains("sonderbudget"),
           let m = RX(#"\bbis(?:\s+(?:ende|und\s+mit))?\s+("# + monthAlternation + #")\b\.?(?:\s+(20\d{2})\b)?"#).matches(t).first,
           let name = m.groups[1], let mo = monthNames.first(where: { $0.0 == name })?.1 {
            var to = m.groups[2].flatMap { Int($0) }.map { YearMonth($0, mo) } ?? YearMonth(today.year, mo)
            if to < today { to = YearMonth(to.year + 1, mo) }
            intent.periodFrom = today
            intent.periodTo = to
            periodUntilOnly = true
            t = (t as NSString).replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }
        if let m = RX(#"\b(?:in\s+)?(?:diesen|den|die)\s+(\d{1,2}|[a-z]+)\s+monat(?:e|en)?\b"#).matches(t).first,
           let raw = m.groups[1], let n = Int(raw) ?? numberWords[raw] {
            intent.statedMonths = n
            t = (t as NSString).replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
        }

        // Stand vor dem Ausblenden von Terminen: so erkennt der Betragsteil, ob im selben Teilsatz ein Termin stand
        let beforeDeadlines = t

        // 1. Termin (und Fundstellen ausblenden, damit Jahreszahlen nicht als Betrag gelten)
        let (deadline, masked) = intent.isPeriodPlan ? (nil, t) : findDeadline(in: t, today: today)
        intent.deadline = deadline
        t = masked

        // 1b. Einkommen ändert sich? („ab Mai weniger Einnahmen“, „ich verdiene ab März nur noch 3'000“)
        let incomeWords = ["einnahmen", "einkommen", "lohn", "verdiene", "verdienen", "verdienst", "gehalt", "salaer", "pensum", "teilzeit", "arbeitslos", "kuendigung"]
        if incomeWords.contains(where: { t.contains($0) }) {
            intent.incomeChangeMentioned = true
            if ["weniger", "tiefer", "sinkt", "reduz", "kleiner", "nur noch", "teilzeit", "arbeitslos", "kuendigung", "faellt weg", "verliere"].contains(where: { t.contains($0) }) {
                intent.incomeLower = true
            } else if ["mehr", "hoeher", "steigt", "erhoeh", "lohnerhoehung", "zusaetzlich"].contains(where: { t.contains($0) }) {
                intent.incomeLower = false
            }
            let fromRX = RX(#"\b(?:ab|seit|per)\s+(?:(anfang|mitte|ende)\s+)?("# + monthAlternation + #")\b\.?(?:\s+(20\d{2})\b)?"#)
            if let m = fromRX.matches(t).first, let name = m.groups[2], let mo = monthNames.first(where: { $0.0 == name })?.1 {
                var ym = m.groups[3].flatMap { Int($0) }.map { YearMonth($0, mo) }
                    ?? (mo >= today.month ? YearMonth(today.year, mo) : YearMonth(today.year + 1, mo))
                if m.groups[1] == "ende" { ym = ym.adding(1) }
                intent.incomeFrom = ym
                t = (t as NSString).replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
            } else if let m = RX(#"\bab\s+(\d{1,2})\s*[./]\s*(20\d{2})\b"#).matches(t).first,
                      let mo = m.groups[1].flatMap({ Int($0) }), (1...12).contains(mo), let y = m.groups[2].flatMap({ Int($0) }) {
                intent.incomeFrom = YearMonth(y, mo)
                t = (t as NSString).replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
            } else if t.contains("naechsten monat") || t.contains("ab sofort") {
                intent.incomeFrom = t.contains("ab sofort") ? today : today.adding(1)
            }
            // Ein Termin „ab …“ ist kein Spartermin
            if intent.deadline == intent.incomeFrom { intent.deadline = nil }
            if intent.isPeriodPlan && intent.incomeFrom == nil { intent.incomeFrom = intent.periodFrom }
        }

        // 2. Beträge mit Kontext
        let amountRX = RX(#"(?<![\d.,'a-z])(?:chf|fr\.?|sfr\.?)?\s*(\d{1,3}(?:['’ .]\d{3})+|\d+)(?:[.,](\d{1,2}))?(?![\d])(\s*(?:k\b|tausend|'000))?"#)
        for m in amountRX.matches(t) {
            guard let intRaw = m.groups[1] else { continue }
            let digits = intRaw.filter(\.isNumber)
            guard var value = Decimal(string: digits) else { continue }
            if let cents = m.groups[2], let c = Decimal(string: cents) { value += c / (cents.count == 1 ? 10 : 100) }
            if m.groups[3] != nil { value *= 1000 }
            let ns = t as NSString
            let beforeStart = max(0, m.range.location - 40)
            let before = ns.substring(with: NSRange(location: beforeStart, length: m.range.location - beforeStart))
            let afterStart = m.range.location + m.range.length
            let after = ns.substring(with: NSRange(location: afterStart, length: min(40, ns.length - afterStart)))
            // „3a“ ist keine Zahl
            if after.hasPrefix("a") && digits == "3" { continue }
            // Monatsanzahl („in 6 Monaten“) wurde schon als Termin gelesen
            if after.range(of: #"^\s*(monat|monate|monaten|jahr|jahre|jahren|wochen)\b"#, options: .regularExpression) != nil { continue }
            let money = Money(value, currency: currency)
            let isMonthly = after.range(of: #"^\s*(chf|fr\.?)?\s*(pro|im|je|/|jeden|a)\s*(monat|mt\b|mte\b)|^\s*(chf|fr\.?)?\s*monatlich"#, options: .regularExpression) != nil
                || before.range(of: #"(monatlich|jeden monat|pro monat|im monat)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
            let capContext = before.range(of: #"(hoechstens|maximal|max\.?|nicht mehr als|limit von|limite von|limit|nur)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                && (after.contains("ausgeb") || before.contains("ausgeb") || after.contains("limit") || before.contains("limit"))
            let savedContext = before.range(of: #"(schon|bereits|aktuell|habe)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                || after.range(of: #"^\s*(chf|fr\.?)?\s*(schon|bereits)?\s*(gespart|auf der seite|zur seite gelegt|auf dem konto)"#, options: .regularExpression) != nil
            let incomeAbsolute = intent.incomeChangeMentioned
                && (before.range(of: #"(auf|nur noch|noch|neu|einkommen von|lohn von|einnahmen von|verdiene|verdienst von|gehalt von)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                    || after.range(of: #"^\s*(chf|fr\.?)?\s*(pro monat\s*|im monat\s*|monatlich\s*)?(netto|lohn|einkommen|einnahmen|verdienen|verdiene|gehalt|salaer)"#, options: .regularExpression) != nil)
            let incomeRelative = intent.incomeChangeMentioned
                && (before.range(of: #"\bum\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                    || after.range(of: #"^\s*(chf|fr\.?)?\s*(weniger|mehr)"#, options: .regularExpression) != nil)
            // Betrag für eine Kategorie oder für „Grundlegendes“? („Restaurants 300“, „150 für Ausgang“, „2'000 für Grundlegendes“)
            let clause = clauseAround(original, range: m.range)
            // Termin im selben Teilsatz („in 6 Monaten 3'000 für Ferien“) → Sparziel, kein Kategoriebudget
            let deadlineInClause = clauseAround(t, range: m.range) != clauseAround(beforeDeadlines, range: m.range)
            let savingClause = clause.contains("spar") || clause.contains("zur seite") || (clause.contains(" bis ") && !periodUntilOnly) || deadlineInClause
            let periodMode = intent.isPeriodPlan || original.contains("sonderbudget")
            if periodMode && !capContext && !savedContext && !incomeRelative && !incomeAbsolute && !savingClause && !isMonthly,
               let special = specialBudget(before: before, after: after, clause: clause, amount: money, categories: categories) {
                intent.specials.append(special)
                continue
            }
            if !capContext && !savedContext && !incomeRelative && !incomeAbsolute && !savingClause {
                if basicsWords.contains(where: { near(before, after, $0) }) {
                    intent.basicsTotal = intent.basicsTotal ?? money
                    continue
                }
                if let id = categoryNear(before: before, after: after, categories: categories) {
                    intent.categoryAmounts[id] = intent.categoryAmounts[id] ?? money
                    continue
                }
            }
            if capContext {
                intent.spendingCap = intent.spendingCap ?? money
            } else if incomeRelative && intent.incomeDelta == nil {
                let lower = intent.incomeLower ?? after.contains("weniger")
                intent.incomeDelta = lower ? -money : money
            } else if incomeAbsolute && intent.incomeNew == nil {
                intent.incomeNew = money
            } else if savedContext {
                intent.alreadySaved = intent.alreadySaved ?? money
            } else if isMonthly {
                intent.monthlyAmount = intent.monthlyAmount ?? money
            } else if value >= 50 {
                intent.targetAmount = intent.targetAmount ?? money
            }
        }

        // 3. Wofür?
        intent.goalName = findGoalName(in: fold(text))
        if intent.isPeriodPlan { intent.goalName = nil }
        intent.specialLeftover = findLeftoverPolicy(in: fold(text))
        let folded = fold(text)
        intent.freshStart = ["sauberer start", "sauber starten", "ohne altlasten", "defizite nicht mitnehmen", "defizit nicht mitnehmen",
                             "bei null starten", "bei null beginnen", "neu starten", "ohne defizit"].contains { folded.contains($0) }
        // „150 für Ausgang“ ist eine Budgetvorgabe – kein Name für das Sparziel
        if let g = intent.goalName, mentions(in: fold(g), categories: categories).contains(where: { intent.categoryAmounts[$0] != nil }) {
            intent.goalName = nil
        }

        // 4. Was ist fix, was flexibel?
        let (locks, flex) = findFlexibility(in: fold(text), categories: categories)
        intent.lockCategories = locks.filter { intent.categoryAmounts[$0] == nil }
        intent.flexibleCategories = flex.filter { intent.categoryAmounts[$0] == nil }
        return intent
    }

    // MARK: Zeitraum und Sonderbudgets

    /// „Was übrig bleibt, geht zurück ins allgemeine Budget“ / „Rest behalten“.
    static func findLeftoverPolicy(in t: String) -> SpecialLeftoverPolicy? {
        // Nur wenn im selben Satz von Sonderbudgets/Töpfen und einem Rest die Rede ist
        for sentence in t.components(separatedBy: CharacterSet(charactersIn: "!?\n;")) {
            let aboutSpecials = ["sonderbudget", "toepf", "topf", "spezialbudget", "extrabudget"].contains { sentence.contains($0) }
            let aboutRest = ["uebrig", "rest", "nicht gebraucht", "nicht aufgebraucht", "zu viel", "bleibt"].contains { sentence.contains($0) }
            guard aboutSpecials && aboutRest else { continue }
            if ["behalten", "uebertragen", "mitnehmen", "stehen lassen", "weiter verwenden", "aufheben", "bleiben"].contains(where: { sentence.contains($0) })
                && !sentence.contains("zurueck") { return .keep }
            if ["zurueck", "allgemein", "allg", "freigeben", "aufloesen", "ins sparen", "wieder ins budget"].contains(where: { sentence.contains($0) }) { return .release }
        }
        return nil
    }

    /// Auftrag, den Vorschlag umzusetzen („übernehmen“, „ja, so machen“, „akzeptiert“).
    public static func isAcceptance(_ text: String) -> Bool {
        let t = fold(text)
        let words = TextNormalizer.tokens(text)
        guard words.count <= 12, RX(#"\d"#).first(t) == nil else { return false }
        let phrases = ["uebernehm", "uebernimm", "akzeptier", "einverstanden", "umsetzen", "setz es um", "setze es um", "so machen", "mach es so",
                       "machs so", "so umsetzen", "anwenden", "speichern", "speicher es", "uebernommen", "bestaetig"]
        return phrases.contains { t.contains($0) } && !t.contains("nicht")
    }

    /// Nur Zustimmung („perfekt“, „passt“, „ok danke“) – nichts zu ändern.
    public static func isAcknowledgement(_ text: String) -> Bool {
        let words = TextNormalizer.tokens(text)
        guard !words.isEmpty, words.count <= 6 else { return false }
        let ok: Set<String> = ["PERFEKT", "GENAU", "PASST", "OK", "OKAY", "SUPER", "DANKE", "TOP", "GUT", "SO", "JA", "MERCI", "SUPPI", "TIPTOP",
                               "TOLL", "SCHOEN", "PRIMA", "COOL", "GENIAL", "DAS", "ES", "IST", "SIEHT", "AUS", "STIMMT", "VIELEN", "SEHR", "MEGA"]
        return words.allSatisfy { ok.contains($0) }
    }

    /// „Januar bis Mai (2027)“, „von Februar bis April“, „Jan–Mai“ → erster und letzter Monat (nächstes Vorkommen).
    static func findPeriod(in t: String, today: YearMonth) -> (YearMonth, YearMonth, NSRange)? {
        let rx = RX(#"\b(?:von\s+|ab\s+)?("# + monthAlternation + #")\.?(?:\s+(20\d{2}))?\s*(?:bis(?:\s+(?:ende|und\s+mit))?|-|–)\s*("# + monthAlternation + #")\b\.?(?:\s+(20\d{2})\b)?"#)
        guard let m = rx.matches(t).first, let a = m.groups[1], let b = m.groups[3],
              let ma = monthNames.first(where: { $0.0 == a })?.1, let mb = monthNames.first(where: { $0.0 == b })?.1 else { return nil }
        var from = m.groups[2].flatMap { Int($0) }.map { YearMonth($0, ma) }
            ?? (ma >= today.month ? YearMonth(today.year, ma) : YearMonth(today.year + 1, ma))
        if from < today { from = YearMonth(from.year + 1, ma) }
        var to = m.groups[4].flatMap { Int($0) }.map { YearMonth($0, mb) } ?? YearMonth(from.year, mb)
        if to < from { to = YearMonth(to.year + 1, mb) }
        return (from, to, m.range)
    }

    static let travelWords = ["ferien", "reise", "reisen", "urlaub", "ski", "skifahren", "skifahre", "skiferien", "snowboard", "flug", "fluege", "hotel",
                              "trip", "ausflug", "staedtereise", "badeferien", "weekend", "wochenende"]

    /// Einmaliger Betrag „für X“ im Zeitraum: Name aus dem Text, Kategorie aus Stichworten (Ferien, Auto …).
    static func specialBudget(before: String, after: String, clause: String, amount: Money, categories: [FinanceCategory]) -> SpecialBudget? {
        let (b, a) = sameClause(before, after)
        // „für X 800“ oder „800 für X“
        let forRX = #"\b(?:fuer|fur|fuers|furs)\s+(?:das\s+|den\s+|die\s+|ein\s+|eine\s+|einen\s+)?([a-z0-9\- ]{2,40}?)\s*(?:\(([^)]*)\))?\s*(?:chf|fr\.?)?\s*$"#
        var name: String?
        var hint = ""
        if let r = b.range(of: forRX, options: .regularExpression) {
            let piece = String(b[r])
            let m = RX(forRX).matches(piece).first
            name = m?.groups[1]; hint = m?.groups[2] ?? ""
        } else if let m = RX(#"^\s*(?:chf|fr\.?)?\s*(?:fuer|fur|fuers|furs)\s+(?:das\s+|den\s+|die\s+|ein\s+|eine\s+)?([a-z0-9\- ]{2,40}?)\s*(?:\(([^)]*)\))?\s*$"#).matches(a).first {
            name = m.groups[1]; hint = m.groups[2] ?? ""
        }
        // Ohne „für“: Wort direkt vor dem Betrag („London 800“, „Auto 600“)
        if name == nil {
            let words = TextNormalizer.tokens(b).reversed().drop { fillerWords.contains($0) }
            // Ein Kategoriename („Parkplatz 0“) ist eine Vorgabe für diese Kategorie, kein Sonderbudget
            if let w = words.first, mentions(in: w.lowercased(), categories: categories).isEmpty, w.count >= 3, w.allSatisfy(\.isLetter),
               !(incomeSegmentWords + basicsWords + ["ausgaben", "ausgeben", "budget", "sparen", "rest", "total", "insgesamt", "sonderbudget"])
                .contains(where: { w.lowercased().hasPrefix($0) }) {
                name = w.lowercased()
            }
        }
        guard var n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
        if basicsWords.contains(where: { n.hasPrefix($0) }) || n.contains("monat") { return nil }
        // Kategorie: genannte Kategorie, Reise-Stichwort → Ferien, Auto → Wartung/Reparaturen, sonst Sonstiges
        let context = n + " " + hint + " " + clause
        let ids = Set(categories.map(\.id))
        var categoryID = mentions(in: n + " " + hint, categories: categories).first
        if categoryID == nil, travelWords.contains(where: { context.contains($0) }), ids.contains("ferien") { categoryID = "ferien" }
        if categoryID == nil, context.contains("auto"), ids.contains("autowartung") { categoryID = "autowartung" }
        if categoryID == nil, ids.contains("sonstiges") { categoryID = "sonstiges" }
        n = n.split(separator: " ").prefix(4).joined(separator: " ")
        return SpecialBudget(name: n.prefix(1).uppercased() + n.dropFirst(), amount: amount, categoryID: categoryID)
    }

    // MARK: Beträge je Kategorie

    static let basicsWords = ["grundlegendes", "grundlegende", "grundbedarf", "lebenshaltung", "lebenskosten", "noetigste", "notwendiges", "grundkosten", "fixkosten"]
    static let fillerWords: Set<String> = ["CHF", "FR", "SFR", "FUER", "FUR", "IN", "BEIM", "BEI", "AUF", "MIT", "LIEBER", "NUR", "NOCH", "BITTE", "DOCH",
                                           "PRO", "MONAT", "IM", "MONATLICH", "ETWA", "CA", "RUND", "DIE", "DEN", "DAS", "DER", "MAL", "SO", "ALS",
                                           "BUDGET", "MAXIMAL", "MAX", "UNGEFAEHR", "GENAU", "STATT", "NEU", "SETZEN", "SETZE", "MACHEN", "MACH", "JE"]

    /// Teilsatz um eine Fundstelle (getrennt durch Komma, Semikolon, Punkt oder „und“).
    static func clauseAround(_ t: String, range: NSRange) -> String {
        let ns = t as NSString
        let separators = CharacterSet(charactersIn: ",;.\n!?")
        var start = range.location, end = range.location + range.length
        while start > 0, let u = UnicodeScalar(ns.character(at: start - 1)), !separators.contains(u) { start -= 1 }
        while end < ns.length, let u = UnicodeScalar(ns.character(at: end)), !separators.contains(u) { end += 1 }
        var clause = ns.substring(with: NSRange(location: start, length: end - start))
        // Bei „und“ nur den Teil mit dem Betrag
        let amountText = ns.substring(with: range)
        for part in clause.components(separatedBy: " und ") where part.contains(amountText.trimmingCharacters(in: .whitespaces)) {
            clause = part
            break
        }
        return " " + clause.trimmingCharacters(in: .whitespaces) + " "
    }

    /// Nur Text bis zum nächsten Satzzeichen bzw. „und“ – „Restaurants 300, 150 Ausgang“ ordnet 150 nicht den Restaurants zu.
    static func sameClause(_ before: String, _ after: String) -> (String, String) {
        let seps = CharacterSet(charactersIn: ",;.!?\n")
        var b = before.components(separatedBy: seps).last ?? before
        var a = after.components(separatedBy: seps).first ?? after
        if let r = b.range(of: " und ", options: .backwards) { b = String(b[r.upperBound...]) }
        if let r = a.range(of: " und ") { a = String(a[..<r.lowerBound]) }
        return (b, a)
    }

    /// Steht das Wort direkt vor oder nach dem Betrag (nur Füllwörter dazwischen)?
    static func near(_ before: String, _ after: String, _ word: String) -> Bool {
        let (before, after) = sameClause(before, after)
        let w = word.uppercased()
        let afterTokens = TextNormalizer.tokens(after).drop { fillerWords.contains($0) }
        let beforeTokens = TextNormalizer.tokens(before).reversed().drop { fillerWords.contains($0) }
        return afterTokens.first.map { $0.hasPrefix(w) } == true || beforeTokens.first.map { $0.hasPrefix(w) } == true
    }

    /// Kategorie direkt vor oder nach dem Betrag (nur Füllwörter dazwischen): „Restaurants 300“, „300 für Restaurants“.
    static func categoryNear(before: String, after: String, categories: [FinanceCategory]) -> String? {
        let (before, after) = sameClause(before, after)
        let afterTokens = Array(TextNormalizer.tokens(after).drop { fillerWords.contains($0) }.prefix(3))
        let beforeTokens = Array(TextNormalizer.tokens(before).reversed().drop { fillerWords.contains($0) }.prefix(3).reversed())
        // Nach dem Betrag zuerst („300 für Ausgang“), sonst davor („Ausgang 300“)
        if let first = afterTokens.first, let id = mentions(in: first.lowercased(), categories: categories).first { return id }
        if let last = beforeTokens.last, let id = mentions(in: last.lowercased(), categories: categories).first { return id }
        return nil
    }

    // MARK: Termin

    static func findDeadline(in t: String, today: YearMonth) -> (YearMonth?, String) {
        var masked = t
        func mask(_ r: NSRange) {
            masked = (masked as NSString).replacingCharacters(in: r, with: String(repeating: " ", count: r.length))
        }
        func nextOccurrence(_ month: Int) -> YearMonth {
            month > today.month ? YearMonth(today.year, month) : YearMonth(today.year + 1, month)
        }
        func year(_ s: String?) -> Int? {
            guard let s, let y = Int(s) else { return nil }
            return y < 100 ? 2000 + y : y
        }
        // „bis 06/2027“, „bis 6.27“
        if let m = RX(#"\b(?:bis|ende|per|zum|vor)\s+(?:ende\s+)?(\d{1,2})\s*[./]\s*(20\d{2}|\d{2})\b"#).matches(t).first,
           let mo = m.groups[1].flatMap({ Int($0) }), (1...12).contains(mo), let y = year(m.groups[2]) {
            mask(m.range); return (YearMonth(y, mo), masked)
        }
        // „bis (Ende|Anfang) Juni (2027)“
        let monthRX = RX(#"\b(?:bis|ende|zum|im|per|vor|in|anfang|mitte)\s+(?:(ende|anfang|mitte)\s+)?("# + monthAlternation + #")\b\.?(?:\s+(20\d{2})\b)?"#)
        for m in monthRX.matches(t) {
            guard let name = m.groups[2], let mo = monthNames.first(where: { $0.0 == name })?.1 else { continue }
            var ym = year(m.groups[3]).map { YearMonth($0, mo) } ?? nextOccurrence(mo)
            let full = (t as NSString).substring(with: m.range)
            if m.groups[1] == "anfang" || full.hasPrefix("anfang") || full.hasPrefix("vor") { ym = ym.adding(-1) }
            mask(m.range); return (ym, masked)
        }
        // „bis Ende 2027“, „bis 2027“
        if let m = RX(#"\b(?:bis|ende|per)\s+(?:ende\s+)?(20\d{2})\b"#).matches(t).first, let y = year(m.groups[1]) {
            mask(m.range); return (YearMonth(y, 12), masked)
        }
        // „in 6 Monaten“, „in einem Jahr“, „innert zwei Jahren“
        if let m = RX(#"\b(?:in|innert|innerhalb(?:\s+von)?|ueber|während|waehrend|fuer die naechsten|die naechsten)\s+(\d{1,2}|[a-z]+)\s+(monat|monate|monaten|jahr|jahre|jahren)\b"#).matches(t).first,
           let raw = m.groups[1], let n = Int(raw) ?? numberWords[raw] {
            let months = (m.groups[2] ?? "").hasPrefix("jahr") ? n * 12 : n
            mask(m.range); return (today.adding(max(1, months) - 1), masked)
        }
        // Feste Ausdrücke
        let phrases: [(String, () -> YearMonth)] = [
            ("ende jahr", { today.month == 12 ? YearMonth(today.year + 1, 12) : YearMonth(today.year, 12) }),
            ("ende des jahres", { today.month == 12 ? YearMonth(today.year + 1, 12) : YearMonth(today.year, 12) }),
            ("ende naechsten jahres", { YearMonth(today.year + 1, 12) }),
            ("naechstes jahr", { YearMonth(today.year + 1, 12) }),
            ("bis weihnachten", { today.month == 12 ? YearMonth(today.year + 1, 11) : YearMonth(today.year, 11) }),
            ("bis ostern", { nextOccurrence(3) }),
            ("bis zum sommer", { nextOccurrence(5) }),
            ("bis sommer", { nextOccurrence(5) }),
            ("bis im sommer", { nextOccurrence(5) }),
            ("bis herbst", { nextOccurrence(8) }),
            ("bis zum herbst", { nextOccurrence(8) })
        ]
        for (p, f) in phrases {
            let r = (t as NSString).range(of: p)
            if r.location != NSNotFound { mask(r); return (f(), masked) }
        }
        return (nil, masked)
    }

    // MARK: Wofür

    static func findGoalName(in t: String) -> String? {
        let rx = RX(#"\b(?:fuer|fur)\s+(?:(?:ein|eine|einen|meine|meinen|mein|die|den|das|unsere|unser)\s+)?([a-z0-9 \-]{2,40}?)(?=\s+(?:bis|in\s+(?:\d|einem|einer|zwei|drei|vier|sechs|zwoelf)|innert|ab|und|sparen|zur seite|zusammen|haben|brauche)\b|[,.;!?]|$)"#)
        for m in rx.matches(t) {
            guard var name = m.groups[1]?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { continue }
            if ["mich", "uns", "dich", "den monat", "jeden monat", "das budget", "später", "spaeter"].contains(name) { continue }
            // „für Grundlegendes“ oder „für Restaurants“ sind Budgetvorgaben, keine Sparzwecke
            if basicsWords.contains(where: { name.hasPrefix($0) }) { continue }
            if name.range(of: #"^\d"#, options: .regularExpression) != nil { continue }
            // „für die nächsten Monate“, „für das Budget“ sind keine Sparzwecke
            if name.hasPrefix("naechst") || name.hasPrefix("kommend") || name.contains("monat") || name.contains("budget") || name.contains("jahr") { continue }
            name = name.split(separator: " ").prefix(4).joined(separator: " ")
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return nil
    }

    // MARK: Fix und flexibel

    static func mentions(in segment: String, categories: [FinanceCategory]) -> [String] {
        let tokens = TextNormalizer.tokens(segment)
        var found: [String] = []
        for c in categories where !c.isIncome && !c.isArchived {
            var phrases = (synonyms[c.id] ?? []).map { TextNormalizer.tokens($0) }
            // Erstes aussagekräftiges Wort des Kategorienamens („Lebensmittel“, „Kleidung / Persönliches“ → „KLEIDUNG“)
            if let first = TextNormalizer.tokens(c.name).first(where: { $0.count >= 4 && !genericNameWords.contains($0) }) { phrases.append([first]) }
            if phrases.contains(where: { !$0.isEmpty && TextNormalizer.contains(phrase: $0, in: tokens) }) { found.append(c.id) }
        }
        return found
    }

    static func findFlexibility(in t: String, categories: [FinanceCategory]) -> (locks: [String], flex: [String]) {
        var locks: [String] = [], flex: [String] = []
        let sentences = t.components(separatedBy: CharacterSet(charactersIn: ".;!?\n"))
        for sentence in sentences {
            // Teilsätze: „…, aber …“ / „…, beim … kann ich kürzen“ – Aufzählungen ohne Stichwort übernehmen das nächste Stichwort
            let segments = sentence.replacingOccurrences(of: " aber ", with: ",").replacingOccurrences(of: " sondern ", with: ",")
                .replacingOccurrences(of: " dafuer ", with: ",").components(separatedBy: ",")
            var pending: [String] = []
            for seg in segments {
                // „weniger Einnahmen“ betrifft das Einkommen, nicht eine Kategorie
                if incomeSegmentWords.contains(where: { seg.contains($0) }) { pending = []; continue }
                let cats = mentions(in: seg, categories: categories)
                let isLock = lockWords.contains { seg.contains($0) }
                let isFlex = !isLock && flexWords.contains { seg.contains($0) }
                if isLock {
                    for c in pending + cats where !locks.contains(c) { locks.append(c) }
                    pending = []
                } else if isFlex {
                    for c in pending + cats where !flex.contains(c) && !locks.contains(c) { flex.append(c) }
                    pending = []
                } else if TextNormalizer.tokens(seg).count <= 3 {
                    // Aufzählung („Miete, Krankenkasse und Handy sind fix“)
                    pending += cats
                } else {
                    pending = []
                }
            }
        }
        return (locks, flex.filter { !locks.contains($0) })
    }
}
