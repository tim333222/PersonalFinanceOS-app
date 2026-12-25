import SwiftUI
import AppKit
import Charts
import FinanceCore

/// Gemeinsamer Seitenkopf im Stil des Budgets: eine grosse Zahl, darunter kurze Hinweise als Chips,
/// rechts ein Bild (Verlauf, Ring). Ersetzt die KPI-Reihen – eine Aussage statt vier gleich lauter Kacheln.
struct PageHero<Below: View, Trailing: View>: View {
    let label: String
    let value: String
    var tint: Color? = nil
    @ViewBuilder var below: () -> Below
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 28) {
                main.frame(maxWidth: .infinity, alignment: .leading)
                trailing()
            }
            VStack(alignment: .leading, spacing: 20) {
                main
                trailing()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.headline).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 52, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            below()
        }
        .frame(minWidth: 320, alignment: .leading)
    }
}

extension PageHero where Trailing == EmptyView {
    init(label: String, value: String, tint: Color? = nil, @ViewBuilder below: @escaping () -> Below) {
        self.init(label: label, value: value, tint: tint, below: below, trailing: { EmptyView() })
    }
}

/// Kurzer Hinweis unter der grossen Zahl.
struct HeroChip: View {
    let text: String
    let icon: String
    var tint: Color = .secondary
    var action: (() -> Void)? = nil

    init(_ text: String, _ icon: String, _ tint: Color = .secondary, action: (() -> Void)? = nil) {
        self.text = text; self.icon = icon; self.tint = tint; self.action = action
    }

    var body: some View {
        let label = Label(text, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(tint).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tint.opacity(0.1), in: Capsule())
        if let action {
            Button(action: action) { label }.buttonStyle(.plain).pointingHandCursor()
        } else {
            label
        }
    }
}

/// Aufteilung als ein waagrechter Balken mit Legende (statt Kuchen-/Ringdiagrammen).
struct SplitBar: View {
    struct Item: Identifiable {
        let id: String
        let value: Double
        var color: Color? = nil
    }
    var title: String? = nil
    let items: [Item]
    var maxItems = 6
    var height: CGFloat = 12

    var body: some View {
        let shown = condensed
        let total = shown.reduce(0) { $0 + max(0, $1.value) }
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.subheadline.weight(.semibold)) }
            if total > 0 {
                GeometryReader { geo in
                    HStack(spacing: 3) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { index, item in
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color(item, index))
                                .frame(width: max(2, geo.size.width * CGFloat(max(0, item.value) / total) - 3))
                        }
                    }
                }
                .frame(height: height)
                WrapLayout(spacing: 14, lineSpacing: 6) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(color(item, index)).frame(width: 9, height: 9)
                            Text(item.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(Int((max(0, item.value) / total * 100).rounded())) %").font(.caption.weight(.semibold)).monospacedDigit()
                        }
                        .fixedSize()
                    }
                }
            } else {
                Text("Keine Daten").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Kleine Posten zu „Übrige“ zusammenfassen, damit der Balken lesbar bleibt.
    private var condensed: [Item] {
        let sorted = items.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        guard sorted.count > maxItems else { return sorted }
        let rest = sorted.dropFirst(maxItems - 1).reduce(0) { $0 + $1.value }
        return Array(sorted.prefix(maxItems - 1)) + [Item(id: "Übrige", value: rest, color: Color.secondary.opacity(0.35))]
    }

    private func color(_ item: Item, _ index: Int) -> Color {
        item.color ?? Theme.chart[index % Theme.chart.count]
    }
}

/// Fortschritt als Ring (z. B. Säule-3a-Maximalbetrag).
struct ProgressRing: View {
    let fraction: Double?
    let center: String
    let caption: String
    var tint: Color = Theme.brand

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Theme.subtle, lineWidth: 14)
                if let fraction {
                    Circle().trim(from: 0, to: min(1, max(0, fraction)))
                        .stroke(fraction > 1 ? Theme.negative : tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(center).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
            }
            .frame(width: 140, height: 140)
            Text(caption).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 200)
        }
        .padding(.horizontal, 12)
    }
}

/// Verlauf als Fläche (Darstellung – die Beträge rechnet die App in Rappen).
struct HeroSparkline: View {
    let points: [ChartPoint]
    let caption: String

    var body: some View {
        if points.count >= 2 {
            Chart(points) { p in
                AreaMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(LinearGradient(colors: [Theme.brand.opacity(0.35), Theme.brand.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Monat", p.date, unit: .month), y: .value("CHF", p.value))
                    .foregroundStyle(Theme.brand).lineStyle(StrokeStyle(lineWidth: 2.5)).interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis { AxisMarks(values: .stride(by: .month, count: 3)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine(); AxisValueLabel() } }
            .frame(minWidth: 240, idealWidth: 360, maxWidth: 380, minHeight: 170, maxHeight: 170)
            .padding(.top, 18)
            .overlay(alignment: .topLeading) { Text(caption).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

extension AppModel {
    /// Summe der Stände der Konten per Monatsende (laufender Monat: heute), führende leere Monate weggelassen.
    func balanceHistory(_ accounts: [Account], months: Int = 12) -> [ChartPoint] {
        let current = today.yearMonth
        let first = firstDataMonth ?? current
        let range = YearMonth.range(clampToStart(max(current.adding(-(months - 1)), first)), current)
        let points = range.map { m -> ChartPoint in
            let date = m == current ? today : m.lastDay
            var acc = MoneyAccumulator(converter: converter)
            for a in accounts {
                acc.add(BalanceEngine.balance(of: a, at: date, snapshots: snapshots, transactions: balanceTransactions).balance)
            }
            return ChartPoint(date: m.chartDate, label: m.shortName, value: acc.total.doubleValue)
        }
        return Array(points.drop { $0.value == 0 })
    }
}

extension View {
    /// Zeigehand über klickbaren Flächen.
    func pointingHandCursor() -> some View {
        onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}
