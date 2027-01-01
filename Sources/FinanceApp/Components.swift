import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

// MARK: - Darstellung von Beträgen

/// Betrag mit Schweizer Format.
/// - `colored`: Veränderung (rot bei Minus, grün bei Plus) – für Abweichungen und Gewinne/Verluste.
/// - `flow`: Geldfluss (Einnahmen grün, Ausgaben neutral) – für Buchungslisten, damit Ausgaben nicht alarmierend wirken.
struct MoneyText: View {
    let money: Money
    var signed = false
    var colored = false
    var font: Font = .body
    var flow = false

    var body: some View {
        Text(money.formatted(signed: signed || flow && money.isPositive))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(color)
    }

    private var color: Color {
        if flow { return money.isPositive ? Theme.positive : Color.primary }
        if colored { return money.isNegative ? Theme.negative : (money.isPositive ? Theme.positive : Color.primary) }
        return Color.primary
    }
}

/// Auslastungsbalken (z. B. Budget) in Markenfarben, unabhängig vom Fensterzustand.
struct UsageBar: View {
    let value: Double
    var warnAt: Double = 0.85

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.subtle)
                Capsule().fill(color).frame(width: max(4, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 7)
    }

    private var color: Color { value > 1 ? Theme.negative : (value >= warnAt ? Theme.warning : Theme.brand) }
}

/// Kennzahl-Kachel: kleine Beschriftung, grosse Zahl, optionale Zusatzinfo.
struct KPI: View {
    let title: String
    let value: String
    var detail: String? = nil
    var warning: Bool = false
    var icon: String? = nil
    /// Optional: Klick öffnet den zugehörigen Bereich.
    var action: (() -> Void)? = nil
    @State private var hovering = false
    @Environment(\.fillsRowHeight) private var fillsRow

    var body: some View {
        if let action {
            Button(action: action) { tile.overlay(alignment: .topTrailing) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).padding(14)
            } }
            .buttonStyle(.plain)
            .scaleEffect(hovering ? 1.01 : 1)
            .shadow(color: .black.opacity(hovering ? 0.08 : 0), radius: 10, y: 4)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        } else {
            tile
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                        .frame(width: 22, height: 22)
                        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value)
                .font(Theme.valueFont)
                .monospacedDigit()
                .foregroundStyle(warning ? Theme.warning : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 92, maxHeight: fillsRow ? .infinity : nil, alignment: .topLeading)
        .card(highlighted: warning)
    }
}

/// Inhaltskarte mit Titel und optionaler Unterzeile.
struct Panel<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.fillsRowHeight) private var fillsRow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold))
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: fillsRow ? .infinity : nil, alignment: .topLeading)
        .card()
    }
}

struct WarningList: View {
    let warnings: [String]
    @State private var expanded = false
    @State private var hiddenKey: Int?

    var body: some View {
        if !warnings.isEmpty && hiddenKey != warnings.hashValue {
            let shown = expanded ? warnings : Array(warnings.prefix(1))
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).padding(.top, 1)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(shown, id: \.self) { w in
                        Text(w).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if warnings.count > 1 {
                        Button(expanded ? "Weniger anzeigen" : "\(warnings.count - 1) weitere Hinweise anzeigen") {
                            withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                        }
                        .buttonStyle(.link).font(.caption)
                    }
                }
                Spacer(minLength: 0)
                Button { hiddenKey = warnings.hashValue } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Hinweis ausblenden")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// Hinweisbanner (z. B. offene Prüfungen) mit optionaler Aktion.
struct Banner: View {
    let text: String
    var icon: String = "info.circle.fill"
    var tint: Color = Theme.brand
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.borderedProminent).tint(tint).controlSize(.small)
            }
        }
        .padding(12)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ConfidenceBadge: View {
    let confidence: Confidence
    var body: some View {
        Text(confidence.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
    var color: Color { confidence == .high ? Theme.positive : (confidence == .medium ? Theme.warning : Theme.negative) }
}

struct StatusBadge: View {
    let status: ReviewStatus
    var body: some View {
        Text(status.label).font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

// MARK: - Eingabefelder

/// Betragsfeld mit Schweizer Zahlenformat („1'234.50“).
struct MoneyField: View {
    let title: String
    @Binding var money: Money
    @State private var text = ""
    @State private var invalid = false

    var body: some View {
        HStack {
            TextField(title, text: $text)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .onSubmit(commit)
                .onChange(of: text) { _, _ in commit() }
                .foregroundStyle(invalid ? Color.red : Color.primary)
            Text(money.currency).foregroundStyle(.secondary)
        }
        .onAppear { text = MoneyFormat.string(money.decimalValue).replacingOccurrences(of: "−", with: "-") }
        .onChange(of: money) { _, new in
            // Von aussen geändert (z. B. Schnellwahl-Knopf): Anzeige nachführen, ohne die eigene Eingabe zu überschreiben
            if NumberParser.parse(text, style: .dotDecimal).map({ Money($0, currency: new.currency) }) != new {
                text = MoneyFormat.string(new.decimalValue).replacingOccurrences(of: "−", with: "-")
            }
        }
    }

    private func commit() {
        if let v = NumberParser.parse(text, style: .dotDecimal) {
            invalid = false
            let new = Money(v, currency: money.currency)
            if new != money { money = new }
        } else {
            invalid = !text.isEmpty
        }
    }
}

struct DecimalField: View {
    let title: String
    @Binding var value: Decimal
    var suffix: String? = nil
    @State private var text = ""

    var body: some View {
        HStack {
            TextField(title, text: $text)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .onChange(of: text) { _, new in if let v = NumberParser.parse(new, style: .dotDecimal) { value = v } }
            if let suffix { Text(suffix).foregroundStyle(.secondary) }
        }
        .onAppear { text = NSDecimalNumber(decimal: value).stringValue }
    }
}

struct LocalDatePicker: View {
    let title: String
    @Binding var date: LocalDate

    var body: some View {
        DatePicker(title, selection: Binding(get: { date.date() }, set: { date = LocalDate(date: $0) }), displayedComponents: .date)
    }
}

struct OptionalLocalDatePicker: View {
    let title: String
    @Binding var date: LocalDate?

    var body: some View {
        HStack {
            Toggle(title, isOn: Binding(get: { date != nil }, set: { date = $0 ? (date ?? LocalDate.today()) : nil }))
                .fixedSize()
            if date != nil {
                DatePicker("", selection: Binding(get: { (date ?? LocalDate.today()).date() }, set: { date = LocalDate(date: $0) }),
                           displayedComponents: .date).labelsHidden()
            }
        }
    }
}

struct MonthPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var month: YearMonth

    var body: some View {
        let atStart = model.trackingStartMonth.map { month <= $0 } ?? false
        HStack(spacing: 6) {
            Button { month = month.previous } label: { Image(systemName: "chevron.left") }
                .disabled(atStart)
                .help(atStart ? "Ab \(model.trackingStartMonth?.displayName ?? "") gilt alles – frühere Monate zählen nicht" : "Vorheriger Monat")
            Text(month.displayName).font(.headline).lineLimit(1).frame(minWidth: 130)
            Button { month = month.next } label: { Image(systemName: "chevron.right") }
            Button("Heute") { month = YearMonth.current() }.disabled(month == YearMonth.current())
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

struct CategoryPicker: View {
    let title: String
    let categories: [FinanceCategory]
    @Binding var selection: String?
    var noneLabel: String = "Keine"

    var body: some View {
        Picker(title, selection: $selection) {
            Text(noneLabel).tag(String?.none)
            ForEach(CategoryGroup.allCases, id: \.self) { group in
                let items = categories.filter { $0.group == group && !$0.isArchived }
                if !items.isEmpty {
                    Section(group.label) {
                        ForEach(items) { c in Text(c.name).tag(String?.some(c.id)) }
                    }
                }
            }
        }
    }
}

struct AccountPicker: View {
    let title: String
    let accounts: [Account]
    @Binding var selection: UUID?
    var noneLabel: String = "Bitte wählen"

    var body: some View {
        Picker(title, selection: $selection) {
            Text(noneLabel).tag(UUID?.none)
            ForEach(accounts.filter { !$0.isArchived }) { a in
                Text("\(a.name) (\(a.owner.isPerson ? "privat" : "GmbH"))").tag(UUID?.some(a.id))
            }
        }
    }
}

// MARK: - Datei-Dialoge (lokal)

enum FileDialogs {
    static func save(name: String, types: [UTType]) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = types
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    static var xlsx: UTType { UTType(filenameExtension: "xlsx") ?? .data }

    static let importTypes: [UTType] = [.pdf, .commaSeparatedText, .tabSeparatedText, .plainText, .png, .jpeg, .heic, .tiff]
        + [UTType(filenameExtension: "xlsx"), UTType(filenameExtension: "xls")].compactMap { $0 }
}

// MARK: - Diagrammdaten

struct ChartPoint: Identifiable {
    let id = UUID()
    let date: Date
    let label: String
    let value: Double
    var series: String = ""
}

extension YearMonth {
    var chartDate: Date { firstDay.date() }
}


/// Betragsfeld für direkte Bearbeitung in Tabellen: speichert erst bei Enter oder beim Verlassen des Feldes.
struct InlineMoneyField: View {
    let value: Money
    var width: CGFloat = 110
    let onCommit: (Money) -> Void
    @State private var text = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(focused ? Theme.card : (hovering ? Theme.subtle : Color.clear)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(focused ? Theme.brand : (hovering ? Theme.cardBorder : Color.clear), lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .onHover { hovering = $0 }
            .onSubmit { commit(); focused = false }
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onAppear { text = Self.format(value) }
            .onChange(of: value) { _, new in if !focused { text = Self.format(new) } }
            .help("Klicken, Betrag eingeben, Enter")
    }

    static func format(_ m: Money) -> String {
        MoneyFormat.string(m.decimalValue).replacingOccurrences(of: "−", with: "-")
    }

    private func commit() {
        guard let d = NumberParser.parse(text, style: .dotDecimal), d >= 0 else { text = Self.format(value); return }
        let m = Money(d, currency: value.currency)
        text = Self.format(m)
        if m != value { onCommit(m) }
    }
}


extension Decimal {
    /// Stückzahl ohne überflüssige Nachkommastellen: 120 → „120“, 0.025 → „0.025“, 3.5 → „3.5“.
    var quantityString: String {
        var t = MoneyFormat.string(self, fractionDigits: 6)
        guard t.contains(".") else { return t }
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t
    }
}

/// Zahlenfeld (z. B. Stückzahl) zur direkten Bearbeitung: speichert bei Enter oder beim Verlassen.
struct InlineDecimalField: View {
    let value: Decimal
    var width: CGFloat = 90
    let onCommit: (Decimal) -> Void
    @State private var text = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(focused ? Theme.card : (hovering ? Theme.subtle : Color.clear)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(focused ? Theme.brand : (hovering ? Theme.cardBorder : Color.clear), lineWidth: focused ? 1.5 : 1))
            .focused($focused)
            .onHover { hovering = $0 }
            .onSubmit { commit(); focused = false }
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onAppear { text = value.quantityString }
            .onChange(of: value) { _, new in if !focused { text = new.quantityString } }
            .help("Klicken, Zahl eingeben, Enter")
    }

    private func commit() {
        let cleaned = text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "").replacingOccurrences(of: ",", with: ".")
        guard let d = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), d >= 0 else { text = value.quantityString; return }
        text = d.quantityString
        if d != value { onCommit(d) }
    }
}


/// Sichere Bindung an ein Listenelement über seine ID (statt über die Position).
/// Ist das Element nicht mehr vorhanden (gelöscht oder Liste ersetzt), wird der letzte bekannte Wert gelesen
/// und Schreiben ignoriert – SwiftUI kann so nie mit „Index out of range“ abstürzen.
func safeBinding<E: Identifiable>(_ list: Binding<[E]>, _ element: E) -> Binding<E> {
    Binding(
        get: { list.wrappedValue.first { $0.id == element.id } ?? element },
        set: { new in
            if let i = list.wrappedValue.firstIndex(where: { $0.id == element.id }) { list.wrappedValue[i] = new }
        }
    )
}


extension Date {
    /// Schweizer Datum mit Uhrzeit, z. B. „05.11.2026 19:32“ (unabhängig von der Systemsprache).
    var swissDateTime: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_CH")
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f.string(from: self)
    }
}
