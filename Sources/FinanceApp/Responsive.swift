import SwiftUI

// MARK: - Verfügbare Breite

private struct LayoutWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 1200 }
private struct FillsRowHeightKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Breite des Inhaltsbereichs (ohne Seitenleiste). Tabellen blenden bei wenig Platz Nebenspalten aus.
    var layoutWidth: CGFloat {
        get { self[LayoutWidthKey.self] }
        set { self[LayoutWidthKey.self] = newValue }
    }

    /// Verfügbare Höhe des Inhaltsbereichs (für schwebende Fenster wie den Coach).
    var layoutHeight: CGFloat {
        get { self[LayoutHeightKey.self] }
        set { self[LayoutHeightKey.self] = newValue }
    }

    /// Karten in einer `FlexRow` werden gleich hoch.
    var fillsRowHeight: Bool {
        get { self[FillsRowHeightKey.self] }
        set { self[FillsRowHeightKey.self] = newValue }
    }
}

/// Misst die Breite und gibt sie als `layoutWidth` an alle enthaltenen Ansichten weiter.
struct MeasuresLayoutWidth: ViewModifier {
    @State private var width: CGFloat = 1200

    func body(content: Content) -> some View {
        content
            .environment(\.layoutWidth, width)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, new in
                        // Nur spürbare Änderungen weitergeben (verhindert Flackern beim Ziehen)
                        if abs(new - width) >= 8 { width = new }
                    }
            })
    }
}

extension View {
    func measuresLayoutWidth() -> some View { modifier(MeasuresLayoutWidth()) }
    func measuresLayoutHeight() -> some View { modifier(MeasuresLayoutHeight()) }
}

private struct LayoutHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 900 }

/// Misst die Höhe und gibt sie als `layoutHeight` weiter.
struct MeasuresLayoutHeight: ViewModifier {
    @State private var height: CGFloat = 900

    func body(content: Content) -> some View {
        content
            .environment(\.layoutHeight, height)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { height = g.size.height }
                    .onChange(of: g.size.height) { _, new in if abs(new - height) >= 8 { height = new } }
            })
    }
}

/// Kompaktmodus für Tabellen: weniger Spalten, Nebenangaben als zweite Zeile.
struct CompactBreakpoint {
    static let table: CGFloat = 880
}

// MARK: - Umbrechendes Raster

/// Ordnet Karten in gleich breiten Spalten an und bricht um, sobald eine Karte schmaler als `minItemWidth` würde.
/// Zeilen werden ausgeglichen (4 Karten → 2 + 2 statt 3 + 1); Karten einer Zeile sind gleich hoch.
struct FlexGridLayout: Layout {
    var minItemWidth: CGFloat
    var spacing: CGFloat

    private func columns(width: CGFloat, count: Int) -> Int {
        guard count > 0, width.isFinite, width > 0 else { return max(count, 1) }
        let fit = max(1, Int((width + spacing) / (minItemWidth + spacing)))
        let cols = min(count, fit)
        let rows = Int((Double(count) / Double(cols)).rounded(.up))
        return Int((Double(count) / Double(rows)).rounded(.up))
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (cols: Int, itemWidth: CGFloat, heights: [CGFloat]) {
        let cols = columns(width: width, count: subviews.count)
        let itemWidth = max(0, (width - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        var heights: [CGFloat] = []
        var index = 0
        while index < subviews.count {
            let row = subviews[index..<min(index + cols, subviews.count)]
            heights.append(row.map { $0.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)).height }.max() ?? 0)
            index += cols
        }
        return (cols, itemWidth, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // SwiftUI fragt auch mit „unendlich“ oder ohne Vorschlag an → dann ideale Breite (alles in einer Reihe)
        let ideal = minItemWidth * CGFloat(subviews.count) + spacing * CGFloat(max(subviews.count - 1, 0))
        let width: CGFloat
        if let w = proposal.width, w.isFinite { width = max(0, w) } else { width = ideal }
        let r = rows(subviews, width: width)
        let height = r.heights.reduce(0, +) + spacing * CGFloat(max(r.heights.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard bounds.width.isFinite else { return }
        let r = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (rowIndex, height) in r.heights.enumerated() {
            var x = bounds.minX
            let start = rowIndex * r.cols
            for i in start..<min(start + r.cols, subviews.count) {
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: r.itemWidth, height: height))
                x += r.itemWidth + spacing
            }
            y += height + spacing
        }
    }
}

/// Reihe von Karten (Kennzahlen, Panels), die sich jeder Fensterbreite anpasst.
struct FlexRow<Content: View>: View {
    var minItemWidth: CGFloat = 190
    var spacing: CGFloat = Theme.gap
    @ViewBuilder var content: Content

    var body: some View {
        FlexGridLayout(minItemWidth: minItemWidth, spacing: spacing).callAsFunction { content }
            .environment(\.fillsRowHeight, true)
    }
}
