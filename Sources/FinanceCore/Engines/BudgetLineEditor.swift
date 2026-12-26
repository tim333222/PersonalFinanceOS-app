import Foundation

/// Für welche Monate gilt eine Budgetänderung?
public enum BudgetScope: Hashable, Sendable {
    /// Nur dieser eine Monat (z. B. Geburtstag im März).
    case month(YearMonth)
    /// Ab diesem Monat dauerhaft.
    case from(YearMonth)
    /// Nur in diesem Zeitraum, danach wieder wie vorher.
    case period(YearMonth, YearMonth)

    public var start: YearMonth {
        switch self {
        case .month(let m), .from(let m): return m
        case .period(let a, _): return a
        }
    }

    public var end: YearMonth? {
        switch self {
        case .month(let m): return m
        case .from: return nil
        case .period(_, let b): return b
        }
    }
}

/// Budgetzeilen ändern – eine einzige, getestete Stelle für alle Bearbeitungen (Budget-Seite, Coach, Pläne).
///
/// Regeln: Zeitraum-Zeilen („nur März“, „Januar bis April“) haben im Zeitraum Vorrang vor normalen Zeilen
/// (`BudgetEngine.activeLines`) – danach gilt automatisch wieder das normale Budget. Eine dauerhafte Änderung
/// („ab März“) ersetzt das normale Budget ab diesem Monat und auch einen Zeitraum, der in diesem Monat läuft;
/// spätere Zeiträume (z. B. ein Plan für den Sommer) bleiben.
public enum BudgetLineEditor {

    public struct Edit: Hashable, Sendable {
        /// Neue oder geänderte Zeilen.
        public var save: [BudgetLine] = []
        /// Zu löschende Zeilen.
        public var delete: [BudgetLine] = []
        /// Neu angelegte Zeilen (Teil von `save`).
        public var created: [UUID] = []
        /// Stand aller betroffenen Zeilen vorher (zum Rückgängigmachen).
        public var originals: [BudgetLine] = []
        public var isEmpty: Bool { save.isEmpty && delete.isEmpty }
        public init(save: [BudgetLine] = [], delete: [BudgetLine] = [], created: [UUID] = [], originals: [BudgetLine] = []) {
            self.save = save; self.delete = delete; self.created = created; self.originals = originals
        }
    }

    /// - Parameter amount: neuer Monatsbetrag; `nil` = kein Budget mehr in diesem Bereich.
    public static func set(_ amount: Money?, categoryID: String, scope: BudgetScope, lines: [BudgetLine], sortOrder: Int) -> Edit {
        var edit = Edit()
        let own = lines.filter { $0.categoryID == categoryID }
        let order = own.first?.sortOrder ?? sortOrder
        let currency = amount?.currency ?? own.first?.monthlyAmount.currency ?? "CHF"
        func touch(_ l: BudgetLine) { if !edit.originals.contains(where: { $0.id == l.id }) { edit.originals.append(l) } }

        switch scope {
        case .month, .period:
            let a = scope.start, b = scope.end ?? scope.start
            // Andere Zeitraum-Zeilen, die sich überschneiden, weichen (kürzen, teilen oder entfallen)
            for l in own where l.isPeriod {
                let lEnd = l.validTo ?? l.validFrom
                guard !(lEnd < a || l.validFrom > b) else { continue }
                touch(l)
                if l.validFrom >= a && lEnd <= b {
                    edit.delete.append(l)
                } else if l.validFrom < a && lEnd > b {
                    var head = l; head.validTo = a.previous
                    let tail = BudgetLine(categoryID: l.categoryID, monthlyAmount: l.monthlyAmount, validFrom: b.next, validTo: lEnd,
                                          sortOrder: l.sortOrder, kind: .period)
                    edit.save += [head, tail]
                    edit.created.append(tail.id)
                } else if l.validFrom < a {
                    var head = l; head.validTo = a.previous
                    edit.save.append(head)
                } else {
                    var tail = l; tail.validFrom = b.next
                    edit.save.append(tail)
                }
            }
            let line = BudgetLine(categoryID: categoryID, monthlyAmount: amount ?? .zero(currency), validFrom: a, validTo: b,
                                  sortOrder: order, kind: .period)
            edit.save.append(line)
            edit.created.append(line.id)

        case .from(let m):
            var reused = false
            for l in own {
                if l.isPeriod {
                    // Ein Zeitraum, der in m läuft, endet vor m; spätere Zeiträume bleiben
                    let lEnd = l.validTo ?? l.validFrom
                    guard l.validFrom <= m && lEnd >= m else { continue }
                    touch(l)
                    if l.validFrom == m { edit.delete.append(l) } else { var head = l; head.validTo = m.previous; edit.save.append(head) }
                } else if l.validFrom >= m {
                    touch(l)
                    // Normale Zeile genau ab m wiederverwenden (auch wenn sie ein Ende hatte), spätere entfallen
                    if l.validFrom == m, !reused, let amount {
                        var same = l; same.monthlyAmount = amount; same.validTo = nil
                        edit.save.append(same)
                        reused = true
                    } else {
                        edit.delete.append(l)
                    }
                } else if l.validTo.map({ $0 >= m }) ?? true {
                    // Bisherige normale Zeile endet vor m
                    touch(l)
                    var head = l; head.validTo = m.previous
                    edit.save.append(head)
                }
            }
            if let amount, !reused {
                let line = BudgetLine(categoryID: categoryID, monthlyAmount: amount, validFrom: m, sortOrder: order)
                edit.save.append(line)
                edit.created.append(line.id)
            }
        }
        return edit
    }

    /// Wendet eine Bearbeitung auf eine Liste an (für Tests und Vorschauen).
    public static func applying(_ edit: Edit, to lines: [BudgetLine]) -> [BudgetLine] {
        var out = lines.filter { l in !edit.delete.contains { $0.id == l.id } }
        for s in edit.save {
            if let i = out.firstIndex(where: { $0.id == s.id }) { out[i] = s } else { out.append(s) }
        }
        return out
    }

    /// Betrag einer Kategorie in einem Monat (nach den Vorrang-Regeln).
    public static func amount(_ categoryID: String, in month: YearMonth, lines: [BudgetLine]) -> Money? {
        BudgetEngine.activeLines(lines.filter { $0.categoryID == categoryID }, in: month).first?.monthlyAmount
    }
}
