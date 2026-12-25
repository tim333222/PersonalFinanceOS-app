import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct Pillar3aView: View {
    @Environment(AppModel.self) private var model
    @State private var limitDraft = Money.zero()
    @State private var limitKey = UUID()
    @State private var editLimit = false

    var body: some View {
        let year = model.today.year
        let accounts = model.accounts.filter { $0.type.isRetirement && $0.owner.isPerson && !$0.isArchived }
        let balances = accounts.map { BalanceEngine.balance(of: $0, at: model.today, snapshots: model.snapshots, transactions: model.balanceTransactions) }
        // Mit Fonds: Wert mit aktuellen Kursen (wie in der Fondsliste), sonst letzter Stand
        let total = balances.reduce(MoneyAccumulator(converter: model.converter)) { var a = $0; a.add(model.liveValuation(of: $1.account)?.value ?? $1.balance); return a }.total
        let years = Pillar3aEngine.contributionsByYear(transactions: model.transactions, limits: model.settings.pillar3aLimits, currency: model.base)
        let thisYear = years.first { $0.year == year } ?? Pillar3aYear(year: year, contributions: .zero(model.base), limit: model.settings.pillar3aLimit(for: year))
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                hero(total: total, year: year, thisYear: thisYear)

                if accounts.isEmpty {
                    Panel(title: "Konten") {
                        Text("Noch kein Säule-3a-Konto erfasst (z. B. frankly, VIAC, finpension). Unter „Konten“ mit Kontoart „Säule 3a“ anlegen.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // 3a ist auch Anlage: Fonds wie ein Depot verfolgen (Positionen, Kurse, Gewinn/Verlust, Aufteilung)
                    if accounts.contains(where: { a in !model.portfolio(a).positions.isEmpty }) {
                        PortfolioOverview(accounts: accounts, unitLabel: "Vorsorgekonto/-konten", showHero: false)
                    }
                    ForEach(accounts) { a in DepotPanel(account: a) }
                }
                let contributions = model.transactions.filter { $0.kind == .pillar3aContribution && ($0.amount.isNegative || $0.linkedTransactionID == nil) }
                    .sorted { $0.bookingDate > $1.bookingDate }
                if !contributions.isEmpty {
                    Panel(title: "Einzahlungen", subtitle: "Zählen im Budget im Monat der Einzahlung – grössere Beträge lassen sich auf mehrere Monate verteilen") {
                        ForEach(contributions.prefix(12)) { t in
                            HStack(spacing: 10) {
                                Text(t.bookingDate.swissFormatted).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                                Text(t.displayMerchant).lineLimit(1)
                                Spacer()
                                if t.servicePeriodManual == true, let p = t.servicePeriod {
                                    Text("verteilt \(p.start.yearMonth.shortName)–\(p.end.yearMonth.shortName)").font(.caption).foregroundStyle(Theme.brand)
                                }
                                MoneyText(money: t.amount.magnitude)
                                Button("Verteilen …") { model.timingRequest = t }.buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                }
                FlexRow(minItemWidth: 340) {
                    Panel(title: "Einzahlungen je Jahr", subtitle: "Steuerlich relevante Jahresbeträge (Zahlungsdatum)") {
                        Chart {
                            ForEach(years) { y in
                                BarMark(x: .value("Jahr", String(y.year)), y: .value("CHF", y.contributions.doubleValue))
                                    .foregroundStyle(y.exceedsLimit ? Color.red : Theme.brand)
                                if let l = y.limit {
                                    PointMark(x: .value("Jahr", String(y.year)), y: .value("Maximum", l.doubleValue)).symbol(.diamond)
                                }
                            }
                        }
                        .frame(height: 200)
                        ForEach(years.reversed()) { y in
                            HStack {
                                Text(String(y.year)).monospacedDigit()
                                Spacer()
                                MoneyText(money: y.contributions)
                                Text(y.limit.map { "/ \($0.compact)" } ?? "/ Maximum fehlt").font(.caption).foregroundStyle(y.limit == nil ? .orange : .secondary)
                            }
                        }
                        Button("Steuerübersicht exportieren …") { exportTax(years) }
                    }
                    Panel(title: "Entwicklung des Guthabens", subtitle: "Bestätigte Stände aus Auszügen") {
                        let points = model.snapshots.filter { s in accounts.contains { $0.id == s.accountID } }
                            .map { s in ChartPoint(date: s.date.date(), label: s.date.swissFormatted, value: s.balance.doubleValue,
                                                   series: model.account(s.accountID)?.name ?? "") }
                        if points.isEmpty {
                            Text("Noch keine Stände importiert. Vorsorgeauszug als „Vermögens-/Vorsorgeauszug“ importieren.").foregroundStyle(.secondary)
                        } else {
                            Chart(points) { p in
                                LineMark(x: .value("Datum", p.date), y: .value("CHF", p.value)).foregroundStyle(by: .value("Konto", p.series))
                                PointMark(x: .value("Datum", p.date), y: .value("CHF", p.value)).foregroundStyle(by: .value("Konto", p.series))
                            }
            .chartForegroundStyleScale(range: Theme.chart)
                            .frame(height: 220)
                        }
                    }
                }
            }
            .pageLayout()
        }
    }

    private func hero(total: Money, year: Int, thisYear: Pillar3aYear) -> some View {
        let limit = thisYear.limit
        let fraction: Double? = limit.flatMap { l -> Double? in l.isPositive ? thisYear.contributions.doubleValue / l.doubleValue : nil }
        return PageHero(label: "Vorsorgeguthaben Säule 3a", value: total.formatted(fractionDigits: 0)) {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                HeroChip("Einzahlungen \(String(year)): \(thisYear.contributions.compact)", "arrow.down.circle", Theme.brand)
                if thisYear.exceedsLimit {
                    HeroChip("Maximalbetrag überschritten – Rückforderung nötig", "exclamationmark.triangle.fill", Theme.negative)
                } else if let room = thisYear.remainingRoom {
                    HeroChip(room.isPositive ? "noch \(room.compact) steuerlich abzugsfähig" : "Maximum erreicht",
                             room.isPositive ? "sparkles" : "checkmark.seal.fill", Theme.positive)
                }
                if model.settings.savingsGoals.pillar3aMonthly.isPositive {
                    HeroChip("Monatsziel \(model.settings.savingsGoals.pillar3aMonthly.compact) · × 12 = \(model.settings.savingsGoals.pillar3aMonthly.multiplied(by: 12).compact)", "target")
                }
            }
            Text("Gebunden – getrennt vom frei verfügbaren Vermögen.").font(.caption).foregroundStyle(.tertiary).padding(.top, 4)
        } trailing: {
            VStack(spacing: 6) {
                ProgressRing(fraction: fraction,
                             center: fraction.map { "\(Int(($0 * 100).rounded())) %" } ?? "?",
                             caption: limit.map { "von \($0.compact) Maximalbetrag \(String(year))" } ?? "Maximalbetrag \(String(year)) fehlt")
                Button(limit == nil ? "Maximalbetrag erfassen …" : "Maximalbetrag ändern …") {
                    limitDraft = limit ?? .zero(model.base); limitKey = UUID(); editLimit = true
                }
                .buttonStyle(.link).font(.caption)
                .popover(isPresented: $editLimit, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Maximalbetrag \(String(year))").font(.headline)
                        Text("Wird nicht aus dem Internet geladen – jährlich hier nachtragen.").font(.caption).foregroundStyle(.secondary)
                        MoneyField(title: "Maximalbetrag", money: $limitDraft).frame(width: 220).id(limitKey)
                        HStack {
                            Spacer()
                            Button("Abbrechen") { editLimit = false }
                            Button("Speichern") {
                                var s = model.settings
                                s.setPillar3aLimit(limitDraft.isZero ? nil : limitDraft, for: year)
                                model.saveSettings(s)
                                editLimit = false
                            }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func exportTax(_ years: [Pillar3aYear]) {
        guard let url = FileDialogs.save(name: "Saeule3a-Einzahlungen.csv", types: [.commaSeparatedText]) else { return }
        let rows = years.map { [String($0.year), MoneyFormat.string($0.contributions.decimalValue).replacingOccurrences(of: "'", with: ""),
                                $0.limit.map { MoneyFormat.string($0.decimalValue).replacingOccurrences(of: "'", with: "") } ?? ""] }
        model.exportTable(name: "Säule 3a", header: ["Jahr", "Einzahlungen", "Maximalbetrag"], rows: rows, to: url, asXLSX: false)
    }
}
