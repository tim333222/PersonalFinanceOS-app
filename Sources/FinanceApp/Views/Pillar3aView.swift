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

    var body: some View {
        let year = model.today.year
        let accounts = model.accounts.filter { $0.type.isRetirement && $0.owner.isPerson && !$0.isArchived }
        let balances = accounts.map { BalanceEngine.balance(of: $0, at: model.today, snapshots: model.snapshots, transactions: model.transactions) }
        let total = balances.reduce(MoneyAccumulator(converter: model.converter)) { var a = $0; a.add($1.balance); return a }.total
        let years = Pillar3aEngine.contributionsByYear(transactions: model.transactions, limits: model.settings.pillar3aLimits, currency: model.base)
        let thisYear = years.first { $0.year == year } ?? Pillar3aYear(year: year, contributions: .zero(model.base), limit: model.settings.pillar3aLimit(for: year))
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack(spacing: Theme.gap) {
                    KPI(title: "Vorsorgeguthaben total", value: total.compact, detail: "gebunden, getrennt vom frei verfügbaren Vermögen")
                    KPI(title: "Einzahlungen \(String(year))", value: thisYear.contributions.compact,
                        detail: thisYear.limit.map { "Maximalbetrag \($0.compact)" } ?? "Maximalbetrag nicht hinterlegt", warning: thisYear.exceedsLimit)
                    KPI(title: "Noch möglich \(String(year))", value: thisYear.remainingRoom.map { $0.compact } ?? "–",
                        detail: thisYear.exceedsLimit ? "Maximalbetrag überschritten – Rückforderung nötig" : "steuerlich abzugsfähig", warning: thisYear.exceedsLimit)
                    KPI(title: "Monatsziel", value: model.settings.savingsGoals.pillar3aMonthly.compact,
                        detail: "× 12 = \(model.settings.savingsGoals.pillar3aMonthly.multiplied(by: 12).compact)")
                }
                Panel(title: "Maximalbetrag \(String(year))", subtitle: "Wird nicht aus dem Internet geladen. Jährlich hier oder unter Einstellungen › Säule 3a nachtragen.") {
                    HStack {
                        MoneyField(title: "Maximalbetrag", money: $limitDraft).frame(width: 220).id(limitKey)
                        Button("Für \(String(year)) speichern") {
                            var s = model.settings
                            s.setPillar3aLimit(limitDraft.isZero ? nil : limitDraft, for: year)
                            model.saveSettings(s)
                        }
                        if model.settings.pillar3aLimit(for: year) == nil {
                            Label("Für \(String(year)) ist noch kein Maximalbetrag erfasst.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        }
                    }
                }
                .onAppear { limitDraft = model.settings.pillar3aLimit(for: year) ?? .zero(model.base); limitKey = UUID() }

                Panel(title: "Konten") {
                    if accounts.isEmpty {
                        Text("Noch kein Säule-3a-Konto erfasst (z. B. frankly, Pilla oder Saxo 3a). Unter „Konten & Liquidität“ mit Typ „Säule 3a“ anlegen.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(balances, id: \.account.id) { b in
                        HStack {
                            Text(b.account.name)
                            Text(model.institutions.first { $0.id == b.account.institutionID }?.name ?? "").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(b.basis).font(.caption).foregroundStyle(.secondary)
                            MoneyText(money: b.balance)
                        }
                    }
                }
                HStack(alignment: .top, spacing: Theme.gap) {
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
                ForEach(accounts.filter { a in model.snapshots.filter { $0.accountID == a.id }.count >= 2 }) { a in
                    DepotPanel(account: a)
                }
            }
            .pageLayout()
        }
    }

    private func exportTax(_ years: [Pillar3aYear]) {
        guard let url = FileDialogs.save(name: "Saeule3a-Einzahlungen.csv", types: [.commaSeparatedText]) else { return }
        let rows = years.map { [String($0.year), MoneyFormat.string($0.contributions.decimalValue).replacingOccurrences(of: "'", with: ""),
                                $0.limit.map { MoneyFormat.string($0.decimalValue).replacingOccurrences(of: "'", with: "") } ?? ""] }
        model.exportTable(name: "Säule 3a", header: ["Jahr", "Einzahlungen", "Maximalbetrag"], rows: rows, to: url, asXLSX: false)
    }
}
