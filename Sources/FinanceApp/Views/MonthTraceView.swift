import SwiftUI
import FinanceCore

/// Monat nachvollziehen: woher das Geld kam, wohin es ging, was nicht zählt – jede Zahl bis zur einzelnen Buchung aufklappbar.
struct MonthTraceView: View {
    @Environment(AppModel.self) private var model
    let month: YearMonth
    /// Vor dem Öffnen der Buchungsliste aufrufen (z. B. Fenster schliessen).
    var close: () -> Void = {}
    @State private var open: Set<String> = []

    var body: some View {
        let summary = model.monthSummary(month)
        let env = model.envelope(month)
        VStack(alignment: .leading, spacing: 16) {
            flowPanel(summary)
            categoriesPanel(summary, env)
            FlexRow(minItemWidth: 400) {
                incomesPanel
                accountsPanel
            }
            neutralPanel
        }
    }

    // MARK: Geldfluss

    private func flowPanel(_ s: MonthSummary) -> some View {
        Panel(title: "Geldfluss \(month.displayName)", subtitle: "So entsteht dein Sparbetrag – jede Zeile unten aufklappbar bis zur einzelnen Buchung") {
            VStack(spacing: 6) {
                flowRow("Einnahmen", s.incomeEconomic, icon: "arrow.down.circle.fill", tint: Theme.positive,
                        note: s.extraordinaryIncomeEconomic.isPositive ? "davon ausserordentlich (Geschenke, Verkäufe …) \(s.extraordinaryIncomeEconomic.formatted())" : nil)
                flowRow("− Ausgaben", -s.expensesEconomic, icon: "arrow.up.circle.fill", tint: Theme.negative,
                        note: "Fixkosten \(s.fixedExpensesEconomic.formatted(fractionDigits: 0)) · variabel \(s.variableExpensesEconomic.formatted(fractionDigits: 0))")
                Divider()
                flowRow("= Gespart", s.savingsAmount, icon: "banknote.fill", tint: s.savingsAmount.isNegative ? Theme.negative : Theme.brand, bold: true,
                        note: s.savingsRate.map { "Sparquote \($0.percentString())" })
                if s.pillar3aContributions.isPositive || !s.investmentNetContributions.isZero {
                    Text("Davon angelegt").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    if s.pillar3aContributions.isPositive { flowRow("in die Säule 3a", s.pillar3aContributions, icon: "shield.lefthalf.filled", tint: Theme.brand) }
                    if !s.investmentNetContributions.isZero { flowRow("ins Depot (netto)", s.investmentNetContributions, icon: "chart.line.uptrend.xyaxis", tint: Theme.brand) }
                    flowRow("bleibt auf den Konten", s.savingsAmount - s.pillar3aContributions - s.investmentNetContributions, icon: "building.columns", tint: .secondary)
                }
                if s.pendingReviewCount > 0 {
                    Label("\(s.pendingReviewCount) Buchungen (\(s.pendingReviewAmount.formatted())) sind noch ungeprüft und zählen erst nach der Bestätigung.",
                          systemImage: "questionmark.circle")
                        .font(.caption).foregroundStyle(Theme.warning).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
                if !s.unconvertible.isEmpty {
                    Label("Ohne Wechselkurs nicht gezählt: " + s.unconvertible.map { $0.formatted() }.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warning).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func flowRow(_ label: String, _ value: Money, icon: String, tint: Color, bold: Bool = false, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(bold ? .callout.weight(.bold) : .callout)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(value.formatted()).font(bold ? .callout.weight(.bold) : .callout).monospacedDigit()
        }
    }

    // MARK: Ausgaben je Kategorie

    private func categoriesPanel(_ s: MonthSummary, _ env: EnvelopeMonth) -> some View {
        let ids = Set(s.expensesByCategory.keys).union(env.lines.filter { $0.available.isPositive || $0.spent.isPositive }.map(\.categoryID))
        let rows = ids.map { id -> CategoryRow in
            let line = env.line(id)
            return CategoryRow(id: id, spent: s.expensesByCategory[id] ?? line?.spent ?? .zero(model.base), available: line?.available, rest: line?.rest)
        }
        .sorted { $0.spent > $1.spent }
        return Panel(title: "Ausgaben je Kategorie", subtitle: "Verfügbar = Budget + Übertrag + Zuteilungen. Klick auf eine Zeile zeigt die Buchungen.") {
            VStack(spacing: 0) {
                HStack {
                    Text("Kategorie").frame(maxWidth: .infinity, alignment: .leading)
                    Text("verfügbar").frame(width: 100, alignment: .trailing)
                    Text("ausgegeben").frame(width: 100, alignment: .trailing)
                    Text("Rest").frame(width: 100, alignment: .trailing)
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
                if rows.isEmpty { Text("Keine Ausgaben in \(month.displayName).").font(.callout).foregroundStyle(.secondary) }
                ForEach(rows) { r in
                    VStack(spacing: 0) {
                        Button {
                            if open.contains(r.id) { open.remove(r.id) } else { open.insert(r.id) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: open.contains(r.id) ? "chevron.down" : "chevron.right").font(.caption2).foregroundStyle(.tertiary).frame(width: 10)
                                CategoryAvatar(category: model.category(r.id), size: 20)
                                Text(model.categoryName(r.id)).font(.callout).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(r.available.map { $0.formatted(currencyCode: false) } ?? "ohne Budget").font(r.available == nil ? .caption : .callout).monospacedDigit()
                                    .foregroundStyle(r.available == nil ? Theme.warning : .secondary).frame(width: 100, alignment: .trailing)
                                Text(r.spent.formatted(currencyCode: false)).font(.callout).monospacedDigit().frame(width: 100, alignment: .trailing)
                                Text((r.rest ?? -r.spent).formatted(currencyCode: false)).font(.callout.weight(.medium)).monospacedDigit()
                                    .foregroundStyle((r.rest ?? -r.spent).isNegative ? (r.rest == nil ? Theme.warning : Theme.negative) : Theme.positive)
                                    .frame(width: 100, alignment: .trailing)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if open.contains(r.id) {
                            CategoryEntriesInline(categoryID: r.id, month: month) { openTransactions(category: r.id) }
                                .padding(.leading, 38).padding(.bottom, 8)
                        }
                        Divider().opacity(0.5)
                    }
                }
                HStack {
                    Text("Total").font(.callout.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(env.totalAvailable.formatted(currencyCode: false)).frame(width: 100, alignment: .trailing)
                    Text(s.expensesEconomic.formatted(currencyCode: false)).frame(width: 100, alignment: .trailing)
                    Text(env.totalRest.formatted(currencyCode: false)).foregroundStyle(env.totalRest.isNegative ? Theme.negative : Theme.positive).frame(width: 100, alignment: .trailing)
                }
                .font(.callout.weight(.semibold)).monospacedDigit().padding(.top, 8)
            }
        }
    }

    private struct CategoryRow: Identifiable {
        let id: String
        let spent: Money
        let available: Money?
        let rest: Money?
    }

    // MARK: Einnahmen

    private var incomesPanel: some View {
        let incomes = model.monthIncomes(month)
        return Panel(title: "Einnahmen (\(incomes.count))", subtitle: "Mit Steuerpflicht – ändern auf der Seite Steuern") {
            VStack(spacing: 4) {
                if incomes.isEmpty { Text("Keine Einnahmen in \(month.displayName).").font(.callout).foregroundStyle(.secondary) }
                ForEach(incomes.prefix(15)) { t in
                    let d = TaxableIncome.decide(t, category: model.category(t.categoryID))
                    HStack(spacing: 8) {
                        Text(t.bookingDate.swissFormatted.prefix(6)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(t.displayMerchant).font(.callout).lineLimit(1)
                            Text(model.categoryName(t.categoryID) + (d.map { " · " + ($0.taxable ? "steuerpflichtig" : "steuerfrei") } ?? ""))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(t.amount.formatted()).font(.callout).monospacedDigit().foregroundStyle(Theme.positive)
                    }
                }
                if incomes.count > 15 { Text("… und \(incomes.count - 15) weitere").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: Konten

    private var accountsPanel: some View {
        let moves = model.accountMovements(month)
        return Panel(title: "Konten", subtitle: "Anfang + Eingänge − Ausgänge = Ende") {
            VStack(spacing: 8) {
                if moves.isEmpty { Text("Keine Kontobewegungen.").font(.callout).foregroundStyle(.secondary) }
                ForEach(moves) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(m.account.name).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text(m.end.formatted()).font(.callout.weight(.semibold)).monospacedDigit()
                        }
                        Text("\(m.start.formatted(fractionDigits: 0)) + \(m.inflow.formatted(currencyCode: false, fractionDigits: 0)) − \(m.outflow.magnitude.formatted(currencyCode: false, fractionDigits: 0)) · \(m.count) Buchungen"
                             + (m.adjustment.magnitude.minorUnits >= 100 ? " · Stand laut Auszug/Bewertung \(m.adjustment.formatted(signed: true, fractionDigits: 0))" : ""))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { openTransactions(account: m.account.id) }
                    .help("Buchungen dieses Kontos im \(month.displayName) anzeigen")
                }
            }
        }
    }

    // MARK: Nicht gezählt

    private var neutralPanel: some View {
        let groups = model.neutralGroups(month)
        let pending = model.pendingInMonth(month)
        return Panel(title: "Nicht als Einnahme oder Ausgabe gezählt", subtitle: "Geld, das nur zwischen deinen Konten oder in Anlagen fliesst – deshalb nicht im Budget") {
            VStack(alignment: .leading, spacing: 6) {
                if groups.isEmpty && pending.isEmpty { Text("Nichts – alle Buchungen sind Einnahmen oder Ausgaben.").font(.callout).foregroundStyle(.secondary) }
                ForEach(groups) { g in
                    HStack {
                        Text(g.kind.label).font(.callout)
                        Text("\(g.transactions.count) Buchungen").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(g.outgoing.isPositive ? "↗ \(g.outgoing.formatted(fractionDigits: 0))" : "").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Text(g.incoming.isPositive ? "↙ \(g.incoming.formatted(fractionDigits: 0))" : "").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Button("ansehen") { openTransactions(kind: g.kind) }.buttonStyle(.link).font(.caption)
                    }
                }
                if !pending.isEmpty {
                    HStack {
                        Label("\(pending.count) ungeprüft – zählen erst nach der Bestätigung", systemImage: "questionmark.circle").font(.callout).foregroundStyle(Theme.warning)
                        Spacer()
                        Button("durchsehen") { close(); model.selection = .review }.buttonStyle(.link).font(.caption)
                    }
                }
            }
        }
    }

    // MARK: Buchungsliste öffnen

    private func openTransactions(category: String? = nil, account: UUID? = nil, kind: TransactionKind? = nil) {
        var f = TransactionFilter()
        f.from = month.firstDay
        f.to = month.lastDay
        f.categoryID = category
        f.accountID = account
        f.kind = kind
        model.transactionFilterRequest = f
        model.transactionSearch = ""
        close()
        model.selection = .transactions
    }
}

/// Eigenes Fenster: Monat nachvollziehen (aus dem Budget).
struct MonthTraceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var month: YearMonth

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { month = month.previous } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                Text("\(month.displayName) nachvollziehen").font(.title2.bold())
                Button { month = month.next } label: { Image(systemName: "chevron.right") }.buttonStyle(.borderless)
                    .disabled(month >= YearMonth.current())
                Spacer()
                Button("Fertig") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 26).padding(.vertical, 16)
            Divider()
            ScrollView {
                MonthTraceView(month: month) { dismiss() }
                    .padding(26)
                    .id(month)
            }
        }
        .frame(width: 1000, height: 820)
        .background(Theme.page)
    }
}
