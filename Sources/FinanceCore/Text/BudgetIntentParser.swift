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

    public init() {}

    /// Nichts Verwertbares erkannt.
    public var isEmpty: Bool {
        targetAmount == nil && monthlyAmount == nil && deadline == nil && spendingCap == nil
            && lockCategories.isEmpty && flexibleCategories.isEmpty && !incomeChangeMentioned
    }

    /// Etwas, das der Budget-Coach rechnen kann (Betrag, Limit, Einkommensänderung, fix/flexibel).
    public var isActionable: Bool {
        targetAmount != nil || monthlyAmount != nil || spendingCap != nil || incomeChangeMentioned
            || !lockCategories.isEmpty || !flexibleCategories.isEmpty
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

        // 1. Termin (und Fundstellen ausblenden, damit Jahreszahlen nicht als Betrag gelten)
        let (deadline, masked) = findDeadline(in: t, today: today)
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
            let capContext = before.range(of: #"(hoechstens|maximal|max\.?|nicht mehr als|limit von|limite von|limit)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                && (after.contains("ausgeb") || before.contains("ausgeb") || after.contains("limit") || before.contains("limit"))
            let savedContext = before.range(of: #"(schon|bereits|aktuell|habe)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                || after.range(of: #"^\s*(chf|fr\.?)?\s*(schon|bereits)?\s*(gespart|auf der seite|zur seite gelegt|auf dem konto)"#, options: .regularExpression) != nil
            let incomeAbsolute = intent.incomeChangeMentioned
                && (before.range(of: #"(auf|nur noch|noch|neu|einkommen von|lohn von|einnahmen von|verdiene|verdienst von|gehalt von)\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                    || after.range(of: #"^\s*(chf|fr\.?)?\s*(netto|lohn|einkommen|verdienen|verdiene)"#, options: .regularExpression) != nil)
            let incomeRelative = intent.incomeChangeMentioned
                && (before.range(of: #"\bum\s*(chf|fr\.?)?\s*$"#, options: .regularExpression) != nil
                    || after.range(of: #"^\s*(chf|fr\.?)?\s*(weniger|mehr)"#, options: .regularExpression) != nil)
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

        // 4. Was ist fix, was flexibel?
        let (locks, flex) = findFlexibility(in: fold(text), categories: categories)
        intent.lockCategories = locks
        intent.flexibleCategories = flex
        return intent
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
