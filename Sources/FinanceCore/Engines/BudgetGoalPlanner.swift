import Foundation

/// Sparziel mit Termin („CHF 5'000 bis Juni 2027 für Ferien in Japan“).
public struct SavingsTarget: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var amount: Money
    /// Letzter Monat, in dem gespart wird (das Ziel ist Ende dieses Monats erreicht).
    public var deadline: YearMonth
    /// Erster Sparmonat.
    public var start: YearMonth
    /// Bereits vorhanden, als das Ziel gesetzt wurde (oder später vom Benutzer nachgeführt).
    public var saved: Money
    /// Monatlicher Betrag gemäss angenommenem Plan.
    public var monthlyPlan: Money

    public init(id: UUID = UUID(), name: String, amount: Money, deadline: YearMonth, start: YearMonth,
                saved: Money = .zero(), monthlyPlan: Money = .zero()) {
        self.id = id
        self.name = name
        self.amount = amount
        self.deadline = deadline
        self.start = start
        self.saved = saved
        self.monthlyPlan = monthlyPlan
    }

    enum CodingKeys: String, CodingKey { case id, name, amount, deadline, start, saved, monthlyPlan }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Sparziel"
        amount = try c.decode(Money.self, forKey: .amount)
        deadline = try c.decode(YearMonth.self, forKey: .deadline)
        start = try c.decodeIfPresent(YearMonth.self, forKey: .start) ?? deadline
        saved = try c.decodeIfPresent(Money.self, forKey: .saved) ?? .zero(amount.currency)
        monthlyPlan = try c.decodeIfPresent(Money.self, forKey: .monthlyPlan) ?? .zero(amount.currency)
    }

    /// Sparmonate ab `month` bis und mit Zielmonat (mindestens 1).
    public func monthsLeft(from month: YearMonth) -> Int { max(1, month.months(until: deadline) + 1) }

    /// Gemäss Plan bis Ende des Vormonats von `month` angespart (Schätzung: Startbetrag + Monatsbetrag × vergangene Monate).
    public func plannedProgress(at month: YearMonth) -> Money {
        let elapsed = max(0, min(start.months(until: month), start.months(until: deadline) + 1))
        return min(amount, saved + monthlyPlan.multiplied(by: Decimal(elapsed)))
    }

    /// Nötiger Betrag pro Monat ab `month`, auf ganze Franken aufgerundet.
    public func monthlyNeed(from month: YearMonth) -> Money {
        let remaining = amount - plannedProgress(at: month)
        guard remaining.isPositive else { return .zero(amount.currency) }
        return BudgetGoalPlanner.ceilFranc(Money(minorUnits: (remaining.minorUnits + Int64(monthsLeft(from: month)) - 1) / Int64(monthsLeft(from: month)),
                                                 currency: amount.currency))
    }

    public var isActive: Bool { true }
}

/// Was ist im Budget verhandelbar? Standard: Fixkosten (Miete, Krankenkasse …) sind gesperrt, alles andere flexibel –
/// der Benutzer kann jede Kategorie sperren oder freigeben.
public enum BudgetFlexibility {
    /// Grundbedarf: höchstens um 20 % kürzen.
    public static let essentialCategories: Set<String> = ["lebensmittel", "arzt", "oev", "benzin"]
    public static let essentialGroups: Set<CategoryGroup> = [.gesundheit, .essen]

    public static func isLocked(_ category: FinanceCategory?, id: String, overrides: [String: Bool]) -> Bool {
        if let o = overrides[id] { return o }
        guard let category else { return false }
        return category.nature == .fixed || category.isSavings
    }

    /// Untergrenze, auf die eine flexible Kategorie höchstens gekürzt wird: Grundbedarf höchstens −20 % und nie unter das
    /// realistische Schweizer Minimum (`SwissLivingCosts`), Ferien/Ausgang/Geschenke bis auf null.
    public static func floor(for category: FinanceCategory?, id: String, budget: Money) -> Money {
        SwissLivingCosts.floor(for: category, id: id, budget: budget)
    }
}

/// Rechnet ein Sparziel in ein Budget um: Was ist pro Monat nötig, reicht der Spielraum, und welche flexiblen Posten
/// werden wie stark gekürzt? Gesperrte Posten bleiben unverändert. Reicht es nicht, nennt der Plan den frühesten
/// realistischen Termin und den bis zum Wunschtermin erreichbaren Betrag – nichts wird geschönt.
public enum BudgetGoalPlanner {

    public struct Input: Sendable {
        public var income: Money
        /// Aktive Monatsbudgets (ohne Sparkategorien).
        public var budgets: [String: Money]
        public var locked: Set<String>
        public var floors: [String: Money]
        /// Bereits verplant für Sparen: Säule 3a, Puffer, andere Sparziele.
        public var reserved: Money
        public var month: YearMonth
        /// Reihenfolge beim Kürzen (0 = zuerst). Leer = alle gleich, anteilig.
        public var tiers: [String: Int]

        public init(income: Money, budgets: [String: Money], locked: Set<String>, floors: [String: Money], reserved: Money, month: YearMonth,
                    tiers: [String: Int] = [:]) {
            self.income = income
            self.budgets = budgets
            self.locked = locked
            self.floors = floors
            self.reserved = reserved
            self.month = month
            self.tiers = tiers
        }
    }

    public struct Plan: Hashable, Sendable {
        public let monthlyNeed: Money
        public let months: Int
        /// Pro Monat frei für das Ziel – vor und nach der Anpassung.
        public let availableBefore: Money
        public let availableAfter: Money
        public let changes: [BudgetRebalancer.Change]
        public let feasible: Bool
        /// Fehlt pro Monat, selbst wenn alle flexiblen Posten bis zur Untergrenze gekürzt werden.
        public let shortfall: Money
        /// Frühester Zielmonat mit maximalem Spielraum (falls nicht machbar).
        public let earliestDeadline: YearMonth?
        /// Bis zum Wunschtermin erreichbar (falls nicht machbar).
        public let reachableAmount: Money?
        /// Bleibt nach dem Ziel pro Monat übrig.
        public var surplus: Money { availableAfter - monthlyNeed }
    }

    /// Einkommen ändert sich: Budget so anpassen, dass Ausgaben und Verplantes (3a, Puffer, Ziele) ins neue Einkommen passen.
    /// Nur flexible Posten werden gekürzt; reicht das nicht, zeigt `shortfall`, wie viel pro Monat fehlt.
    public static func fitIncome(_ newIncome: Money, input: Input) -> Plan {
        var i = input
        i.income = newIncome
        let none = SavingsTarget(name: "", amount: .zero(newIncome.currency), deadline: input.month, start: input.month)
        return plan(target: none, input: i)
    }

    public static func ceilFranc(_ m: Money) -> Money {
        let units = m.minorUnits
        let up = units >= 0 ? ((units + 99) / 100) * 100 : -(((-units) / 100) * 100)
        return Money(minorUnits: up, currency: m.currency)
    }

    static func floorFranc(_ m: Money) -> Money {
        Money(minorUnits: (m.minorUnits / 100) * 100, currency: m.currency)
    }

    public static func plan(target: SavingsTarget, input: Input) -> Plan {
        let currency = input.income.currency
        let need = target.monthlyNeed(from: input.month)
        let months = target.monthsLeft(from: input.month)
        let spending = BudgetRebalancer.total(input.budgets, currency: currency)
        let available = input.income - spending - input.reserved
        guard need > available else {
            return Plan(monthlyNeed: need, months: months, availableBefore: available, availableAfter: available, changes: [],
                        feasible: true, shortfall: .zero(currency), earliestDeadline: nil, reachableAmount: nil)
        }
        // In Schritten von CHF 5 kürzen: runde, gut lesbare Beträge
        let step: Int64 = 500
        let cutNeeded = Money(minorUnits: ((need - available).minorUnits + step - 1) / step * step, currency: currency)
        // Spielraum je flexibler Kategorie (in Schritten von CHF 5, nie unter die Untergrenze)
        let candidates = input.budgets.keys.filter { !input.locked.contains($0) && input.budgets[$0]!.isPositive }.sorted()
        var totalRoomUnits: Int64 = 0
        for id in candidates {
            let floor = input.floors[id] ?? .zero(currency)
            totalRoomUnits += max(0, (input.budgets[id]! - floor).minorUnits) / step
        }
        let totalRoom = Money(minorUnits: totalRoomUnits * step, currency: currency)
        // Zuerst Ferien/Ausgang/Geschenke, dann Übriges, Grundbedarf zuletzt
        let result = SwissLivingCosts.cut(min(cutNeeded, totalRoom), budgets: input.budgets, candidates: candidates,
                                          floors: input.floors, tiers: input.tiers, step: step)
        let cut = result.cut
        var changes: [BudgetRebalancer.Change] = result.budgets.keys.sorted().map {
            BudgetRebalancer.Change(categoryID: $0, from: input.budgets[$0]!, to: result.budgets[$0]!)
        }
        changes.sort { $0.delta < $1.delta }
        let after = available + cut
        if cutNeeded <= totalRoom {
            return Plan(monthlyNeed: need, months: months, availableBefore: available, availableAfter: after, changes: changes,
                        feasible: true, shortfall: .zero(currency), earliestDeadline: nil, reachableAmount: nil)
        }
        // Nicht machbar: maximaler Spielraum → frühester Termin bzw. erreichbarer Betrag
        let remaining = target.amount - target.plannedProgress(at: input.month)
        var earliest: YearMonth?
        if after.isPositive {
            let m = Int((remaining.minorUnits + after.minorUnits - 1) / after.minorUnits)
            earliest = input.month.adding(max(m, 1) - 1)
        }
        let reachable = target.plannedProgress(at: input.month) + (after.isPositive ? after.multiplied(by: Decimal(months)) : .zero(currency))
        return Plan(monthlyNeed: need, months: months, availableBefore: available, availableAfter: after, changes: changes,
                    feasible: false, shortfall: need - after, earliestDeadline: earliest, reachableAmount: min(reachable, target.amount))
    }
}

/// Lernt aus den letzten Monaten: Wo ist das Budget dauerhaft zu knapp, wo zu grosszügig?
/// Daraus entstehen Vorschläge, die der Benutzer annimmt oder verwirft.
public enum BudgetAdvisor {

    public struct Suggestion: Hashable, Sendable, Identifiable {
        public var id: String { categoryID }
        public let categoryID: String
        public let from: Money
        public let to: Money
        public let average: Money
        public let monthsOver: Int
        public var delta: Money { to - from }
        public var isRaise: Bool { to > from }
    }

    /// Unregelmässige Ausgaben (Ferien, Reparaturen, Arzt, Geschenke): ein paar ruhige Monate heissen nicht, dass das Geld nicht gebraucht wird.
    public static let sporadic: Set<String> = ["ferien", "autowartung", "arzt", "geschenke_gemacht", "autoersatz", "steuern", "versicherungen"]

    static func roundUp10(_ m: Money) -> Money {
        let units = max(0, m.minorUnits)
        return Money(minorUnits: ((units + 999) / 1000) * 1000, currency: m.currency)
    }

    /// - Parameter history: Ausgaben je Kategorie der letzten Monate (ältester zuerst), nur vollständige Monate.
    public static func suggestions(budgets: [String: Money], history: [[String: Money]], locked: Set<String>) -> [Suggestion] {
        guard history.count >= 2 else { return [] }
        var out: [Suggestion] = []
        for (id, budget) in budgets where budget.isPositive {
            let spent = history.map { $0[id] ?? .zero(budget.currency) }
            let total = spent.reduce(Int64(0)) { $0 + $1.minorUnits }
            let avg = Money(minorUnits: total / Int64(spent.count), currency: budget.currency)
            let over = spent.filter { $0 > budget }.count
            let wellUnder = spent.filter { $0.minorUnits * 10 < budget.minorUnits * 7 }.count
            if over >= max(2, spent.count - 1) {
                let to = roundUp10(avg)
                if to > budget { out.append(Suggestion(categoryID: id, from: budget, to: to, average: avg, monthsOver: over)) }
            } else if !locked.contains(id), !sporadic.contains(id), avg.isPositive, wellUnder == spent.count, budget >= .chf(50) {
                var to = roundUp10(avg.multiplied(by: Decimal(string: "1.1")!))
                // Nie unter das realistische Minimum (z. B. Lebensmittel nur teilweise per Karte bezahlt)
                if let m = SwissLivingCosts.minimum(for: id, currency: budget.currency), to < m { to = m }
                if to < budget && (budget - to) >= .chf(10) {
                    out.append(Suggestion(categoryID: id, from: budget, to: to, average: avg, monthsOver: 0))
                }
            }
        }
        return out.sorted { abs($0.delta.minorUnits) > abs($1.delta.minorUnits) }
    }
}
