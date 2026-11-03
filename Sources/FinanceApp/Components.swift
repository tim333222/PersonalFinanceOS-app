import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore

// MARK: - Darstellung von Beträgen

struct MoneyText: View {
    let money: Money
    var signed = false
    var colored = false
    var font: Font = .body

    var body: some View {
        Text(money.formatted(signed: signed))
            .font(font)
            .monospacedDigit()
            .foregroundStyle(colored ? (money.isNegative ? Color.red : (money.isPositive ? Color.green : Color.primary)) : Color.primary)
    }
}

/// Grosse Kennzahl mit kleiner Beschriftung.
struct KPI: View {
    let title: String
    let value: String
    var detail: String? = nil
    var warning: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold)).monospacedDigit()
                .foregroundStyle(warning ? Color.orange : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.6)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Inhaltsbereich mit Titel.
struct Panel<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct WarningList: View {
    let warnings: [String]
    var body: some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                }
            }
        }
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
    var color: Color { confidence == .high ? .green : (confidence == .medium ? .orange : .red) }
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
            if date != nil {
                DatePicker("", selection: Binding(get: { (date ?? LocalDate.today()).date() }, set: { date = LocalDate(date: $0) }),
                           displayedComponents: .date).labelsHidden()
            }
        }
    }
}

struct MonthPicker: View {
    @Binding var month: YearMonth

    var body: some View {
        HStack(spacing: 6) {
            Button { month = month.previous } label: { Image(systemName: "chevron.left") }
            Text(month.displayName).font(.headline).frame(minWidth: 140)
            Button { month = month.next } label: { Image(systemName: "chevron.right") }
            Button("Heute") { month = YearMonth.current() }.disabled(month == YearMonth.current())
        }
        .buttonStyle(.borderless)
    }
}

struct CategoryPicker: View {
    let title: String
    let categories: [FinanceCategory]
    @Binding var selection: String?

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Keine").tag(String?.none)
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

    var body: some View {
        Picker(title, selection: $selection) {
            Text("Bitte wählen").tag(UUID?.none)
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

extension Money {
    func base(_ model: AppModel) -> Money { model.converter.convert(self) ?? self }
}
