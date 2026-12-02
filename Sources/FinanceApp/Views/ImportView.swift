import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore
import FinanceImport

struct ManualImportView: View {
    @Environment(AppModel.self) private var model
    @State private var queue: [URL] = []
    @State private var analysis: DocumentAnalysis?
    @State private var purpose: DocumentPurpose = .accountStatement
    @State private var accountID: UUID?
    @State private var plan: ImportPlan?
    @State private var candidates: [ImportCandidate] = []
    @State private var showPicker = false
    @State private var dropTargeted = false
    @State private var busy = false
    @State private var alreadyImported = false

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                dropZone
                if !queue.isEmpty {
                    Text("Warteschlange").font(.headline)
                    List(queue, id: \.self) { url in
                        HStack {
                            Image(systemName: icon(url))
                            Text(url.lastPathComponent).lineLimit(1)
                            Spacer()
                            if analysis?.url == url { Image(systemName: "arrow.right.circle.fill").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { load(url) }
                    }
                    .frame(minHeight: 120)
                }
                Text("Archiv (\(model.documents.count))").font(.headline)
                if model.documents.isEmpty {
                    Text("Importierte Originaldokumente werden hier lokal abgelegt.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                } else {
                List(model.documents) { doc in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(doc.fileName).lineLimit(1)
                            Text("\(doc.kind) · \(doc.importedAt.formatted(date: .abbreviated, time: .omitted))\(doc.usedOCR ? " · OCR" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { if let url = model.documentURL(doc) { NSWorkspace.shared.open(url) } } label: { Image(systemName: "eye") }
                            .buttonStyle(.borderless)
                    }
                }
                .scrollContentBackground(.hidden)
                }
            }
            .padding(14)
            .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)

            Group {
                if busy {
                    ProgressView("Dokument wird lokal gelesen …").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let analysis {
                    analysisView(analysis)
                } else {
                    BigDropArea(targeted: dropTargeted) { showPicker = true }
                        .padding(Theme.pageInset)
                        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                            for provider in providers {
                                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                                    if let url { Task { @MainActor in enqueue([url]) } }
                                }
                            }
                            return true
                        }
                }
            }
            .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: FileDialogs.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { enqueue(urls) }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("Dateien hierher ziehen").font(.headline)
            Button("Dateien auswählen …") { showPicker = true }
        }
        .frame(maxWidth: .infinity, minHeight: 130)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
            .foregroundStyle(dropTargeted ? Theme.brand : Color.secondary.opacity(0.4)))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in enqueue([url]) } }
                }
            }
            return true
        }
    }

    private func icon(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "csv", "txt", "tsv": return "tablecells"
        case "xlsx", "xls": return "tablecells.badge.ellipsis"
        default: return "photo"
        }
    }

    private func enqueue(_ urls: [URL]) {
        for url in urls where !queue.contains(url) { queue.append(url) }
        if analysis == nil, let first = queue.first { load(first) }
    }

    private func load(_ url: URL, forceOCR: Bool = false) {
        busy = true
        plan = nil
        candidates = []
        Task { @MainActor in
            defer { busy = false }
            do {
                let a = try await model.analyze(url, forceOCR: forceOCR)
                analysis = a
                purpose = a.suggestedPurpose
                accountID = a.matchedAccountID
                alreadyImported = model.isAlreadyImported(a)
                rebuildPlan()
            } catch {
                analysis = nil
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func finish() {
        if let a = analysis { queue.removeAll { $0 == a.url } }
        analysis = nil
        plan = nil
        candidates = []
        if let next = queue.first { load(next) }
    }

    private func rebuildPlan() {
        guard let a = analysis, purpose == .accountStatement, let accountID else { plan = nil; candidates = []; return }
        plan = model.plan(for: a, accountID: accountID)
        candidates = plan?.candidates ?? []
    }

    // MARK: Analyse

    @ViewBuilder
    private func analysisView(_ a: DocumentAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(a.fileName).font(.title3.bold())
                        Text("\(a.kind.uppercased()) · \(a.pageCount) Seite(n)\(a.usedOCR ? " · lokale OCR" : "")\(a.detectedIBAN.map { " · IBAN \($0)" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if a.kind == "pdf" { Button("Mit OCR neu lesen") { load(a.url, forceOCR: true) } }
                    Button("Überspringen") { finish() }
                }
                if alreadyImported {
                    Label("Diese Datei wurde bereits importiert. Doppelte Buchungen werden erkannt und standardmässig nicht übernommen.",
                          systemImage: "doc.on.doc").foregroundStyle(Theme.warning)
                }
                WarningList(warnings: a.warnings)
                HStack {
                    Picker("Verwendung", selection: $purpose) {
                        ForEach(DocumentPurpose.allCases) { Text($0.label).tag($0) }
                    }.frame(width: 420)
                    if purpose != .companyStatement && purpose != .archiveOnly {
                        AccountPicker(title: "Zielkonto", accounts: model.accounts, selection: $accountID).frame(width: 320)
                    }
                }
                .onChange(of: purpose) { _, _ in rebuildPlan() }
                .onChange(of: accountID) { _, _ in rebuildPlan() }

                switch purpose {
                case .accountStatement: statementSection(a)
                case .positions: PositionsImportSection(analysis: a, accountID: accountID, onDone: finish)
                case .valuation: ValuationImportSection(analysis: a, accountID: accountID, onDone: finish)
                case .companyStatement: CompanyImportSection(analysis: a, onDone: finish)
                case .archiveOnly:
                    Button("Im lokalen Archiv ablegen") { if model.archive(a) != nil { finish() } }.buttonStyle(.borderedProminent)
                }
            }
            .pageLayout()
        }
    }

    @ViewBuilder
    private func statementSection(_ a: DocumentAnalysis) -> some View {
        if model.accounts.isEmpty {
            Label("Zuerst unter „Konten & Liquidität“ ein Konto anlegen.", systemImage: "info.circle")
        }
        if a.table != nil, let layout = a.layout {
            ColumnMappingEditor(analysis: a, layout: layout) { newLayout in
                analysis = DocumentAnalyzer.reparse(a, layout: newLayout)
                rebuildPlan()
            }
        }
        if let rec = a.statement?.reconciliation {
            Label(rec.isBalanced ? "Abstimmung erfolgreich: Summe der Buchungen entspricht der Saldoveränderung."
                                 : "Abstimmung fehlgeschlagen: Differenz \(rec.difference). Bitte alle Buchungen prüfen.",
                  systemImage: rec.isBalanced ? "checkmark.seal" : "exclamationmark.triangle")
                .foregroundStyle(rec.isBalanced ? .green : .orange)
        }
        if let plan {
            PreviewTable(candidates: $candidates)
            ImportCommitBar(analysis: a, plan: plan, candidates: candidates, onDone: finish)
        } else if accountID == nil {
            Text("Bitte Zielkonto wählen, um die Vorschau zu sehen.").foregroundStyle(.secondary)
        }
    }
}

// MARK: - Spaltenzuordnung

struct ColumnMappingEditor: View {
    let analysis: DocumentAnalysis
    @State var layout: TableLayout
    let onChange: (TableLayout) -> Void

    init(analysis: DocumentAnalysis, layout: TableLayout, onChange: @escaping (TableLayout) -> Void) {
        self.analysis = analysis
        self._layout = State(initialValue: layout)
        self.onChange = onChange
    }

    func role(of column: Int) -> ColumnRole {
        layout.mapping.first { $0.value.contains(column) }?.key ?? .ignore
    }

    var body: some View {
        DisclosureGroup("Spaltenzuordnung und Format (\(layout.headers.count) Spalten erkannt)") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(layout.headers.enumerated()), id: \.offset) { index, header in
                    HStack {
                        Text(header.isEmpty ? "Spalte \(index + 1)" : header).frame(width: 220, alignment: .leading).lineLimit(1)
                        Picker("", selection: Binding(get: { role(of: index) }, set: { setRole($0, for: index) })) {
                            ForEach(ColumnRole.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 240)
                        Text(sample(index)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                HStack {
                    Picker("Datumsformat", selection: $layout.dateFormat) {
                        Text("Nicht erkannt").tag(DateFormatPattern?.none)
                        ForEach(DateFormatPattern.allCases, id: \.self) { Text($0.rawValue).tag(DateFormatPattern?.some($0)) }
                    }.frame(width: 260)
                    Picker("Zahlen", selection: $layout.decimalStyle) {
                        ForEach(DecimalStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.frame(width: 340)
                    Picker("Vorzeichen", selection: $layout.signConvention) {
                        ForEach(SignConvention.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.frame(width: 360)
                }
                Button("Neu einlesen") { onChange(layout) }
            }
            .padding(.top, 6)
        }
    }

    private func sample(_ col: Int) -> String {
        guard let table = analysis.table else { return "" }
        let start = (layout.headerRowIndex ?? -1) + 1
        return table.rows.dropFirst(start).prefix(3).compactMap { $0.indices.contains(col) ? $0[col] : nil }.joined(separator: " | ")
    }

    private func setRole(_ role: ColumnRole, for column: Int) {
        for key in Array(layout.mapping.keys) {
            layout.mapping[key]?.removeAll { $0 == column }
            if layout.mapping[key]?.isEmpty == true { layout.mapping[key] = nil }
        }
        guard role != .ignore else { return }
        if role == .purpose {
            layout.mapping[.purpose, default: []].append(column)
        } else {
            layout.mapping[role] = [column]
        }
    }
}

// MARK: - Vorschau

struct PreviewTable: View {
    @Environment(AppModel.self) private var model
    @Binding var candidates: [ImportCandidate]

    var body: some View {
        let dupCertain = candidates.filter { $0.duplicate?.level == .certain }.count
        let dupProbable = candidates.filter { $0.duplicate?.level == .probable }.count
        let review = candidates.filter { $0.include && $0.transaction.reviewStatus == .needsReview }.count
        VStack(alignment: .leading, spacing: 6) {
            Text("\(candidates.count) Buchungen erkannt · \(dupCertain) sichere Duplikate (ausgelassen) · \(dupProbable) mögliche Duplikate · \(review) gehen ins Review-Center")
                .font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Übern."); Text("Datum"); Text("Text"); Text("Betrag"); Text("Vorschlag"); Text("Sicherheit"); Text("Hinweis")
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(candidates) { c in
                    GridRow {
                        Toggle("", isOn: safeBinding($candidates, c).include).labelsHidden()
                        Text(c.transaction.bookingDate.swissFormatted).monospacedDigit()
                        Text(c.transaction.displayText).lineLimit(1).frame(maxWidth: 300, alignment: .leading)
                        MoneyText(money: c.transaction.amount, flow: true)
                        Text(suggestion(c.transaction)).lineLimit(1).frame(maxWidth: 200, alignment: .leading)
                        ConfidenceBadge(confidence: c.transaction.confidence)
                        Text(c.duplicate?.reason ?? c.transaction.reasons.first ?? "")
                            .font(.caption).foregroundStyle(c.duplicate != nil ? .orange : .secondary).lineLimit(2)
                            .frame(maxWidth: 320, alignment: .leading)
                    }
                }
            }
        }
    }

    private func suggestion(_ t: Transaction) -> String {
        let kind = t.kind == .unclassified ? (t.suggestedKind?.label ?? "?") : t.kind.label
        let cat = model.categoryName(t.categoryID ?? t.suggestedCategoryID)
        return "\(kind) · \(cat)"
    }
}

struct ImportCommitBar: View {
    @Environment(AppModel.self) private var model
    let analysis: DocumentAnalysis
    let plan: ImportPlan
    let candidates: [ImportCandidate]
    let onDone: () -> Void
    @State private var profileName = ""

    var body: some View {
        HStack {
            if analysis.table != nil {
                TextField("Als Importprofil speichern (Name, optional)", text: $profileName).frame(width: 300)
            }
            if let snap = plan.balanceSnapshot {
                Text("Saldo \(snap.balance.formatted()) per \(snap.date.swissFormatted) wird übernommen").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("\(candidates.filter(\.include).count) Buchungen übernehmen") {
                var p = plan
                p.candidates = candidates
                model.commitTransactions(analysis, plan: p, profileName: profileName)
                onDone()
            }
            .buttonStyle(.borderedProminent)
            .disabled(candidates.filter(\.include).isEmpty && plan.balanceSnapshot == nil)
        }
    }
}

// MARK: - Positionen / Vermögensstand / GmbH

struct PositionsImportSection: View {
    @Environment(AppModel.self) private var model
    let analysis: DocumentAnalysis
    let accountID: UUID?
    let onDone: () -> Void
    @State private var date = LocalDate.today()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if analysis.positions.isEmpty {
                Text("Keine Positionen erkannt. Für PDF-Depotauszüge „Vermögensauszug“ wählen und den Gesamtwert übernehmen, oder einen Excel-/CSV-Export verwenden.")
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    GridRow { Text("Wertschrift"); Text("ISIN"); Text("Anzahl"); Text("Kurs"); Text("Marktwert") }.font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(analysis.positions.enumerated()), id: \.offset) { _, p in
                        GridRow {
                            Text(p.name).lineLimit(1)
                            Text(p.isin ?? "").font(.caption)
                            Text(NSDecimalNumber(decimal: p.quantity).stringValue).monospacedDigit()
                            Text(p.price.map { "\(p.currency) \(MoneyFormat.string($0, fractionDigits: 2))" } ?? "–").monospacedDigit()
                            Text(p.marketValue.map { "\(p.marketValueCurrency) \(MoneyFormat.string($0))" } ?? "–").monospacedDigit()
                        }
                    }
                }
                LocalDatePicker(title: "Stichtag des Auszugs", date: $date).frame(width: 300)
                Button("Positionen übernehmen") {
                    guard let accountID else { return }
                    model.commitPositions(analysis, accountID: accountID, date: date)
                    onDone()
                }.buttonStyle(.borderedProminent).disabled(accountID == nil)
                Text("Kurse aus dem Auszug werden als Bewertungskurse mit Stichtag gespeichert. Mit Tickersymbol werden sie danach automatisch aktualisiert.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ValuationImportSection: View {
    @Environment(AppModel.self) private var model
    let analysis: DocumentAnalysis
    let accountID: UUID?
    let onDone: () -> Void
    @State private var value = Money.zero()
    @State private var date = LocalDate.today()
    @State private var fieldKey = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !analysis.valuations.isEmpty {
                Text("Gefundene Gesamtwerte – zum Übernehmen anklicken:").font(.callout)
                ForEach(Array(analysis.valuations.prefix(8).enumerated()), id: \.offset) { _, v in
                    Button {
                        value = Money(v.value, currency: model.account(accountID)?.currency ?? "CHF")
                        if let d = v.date { date = d }
                        fieldKey = UUID()
                    } label: {
                        HStack { Text(MoneyFormat.string(v.value)).monospacedDigit().bold(); Text(v.sourceLine).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }.buttonStyle(.plain)
                }
            }
            MoneyField(title: "Stand / Guthaben", money: $value).frame(width: 300).id(fieldKey)
            LocalDatePicker(title: "Stichtag", date: $date).frame(width: 300)
            Button("Stand übernehmen") {
                guard let accountID else { return }
                model.commitValuation(analysis, accountID: accountID, value: value, date: date)
                onDone()
            }.buttonStyle(.borderedProminent).disabled(accountID == nil || value.isZero)
        }
    }
}

struct CompanyImportSection: View {
    @Environment(AppModel.self) private var model
    let analysis: DocumentAnalysis
    let onDone: () -> Void
    @State private var statement: CompanyStatement?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.primaryCompany == nil {
                Label("Zuerst im Bereich „GmbH“ die Gesellschaft erfassen.", systemImage: "info.circle")
            } else if statement != nil {
                Text("Vorgeschlagene Werte aus dem Dokument – bitte prüfen und korrigieren. Es wird nichts ungeprüft übernommen.")
                    .font(.callout).foregroundStyle(.secondary)
                if !analysis.companyFigures.isEmpty {
                    DisclosureGroup("Fundstellen im Dokument") {
                        ForEach(analysis.companyFigures, id: \.figure) { f in
                            Text("\(f.figure.label): \(MoneyFormat.string(f.value)) – „\(f.sourceLine)“").font(.caption)
                        }
                    }
                }
                CompanyStatementForm(statement: Binding(get: { statement! }, set: { statement = $0 }))
                Button("Abschluss speichern") {
                    if let statement { model.commitCompanyStatement(analysis, statement: statement) }
                    onDone()
                }.buttonStyle(.borderedProminent)
            }
        }
        .onAppear { prefill() }
    }

    private func prefill() {
        guard let company = model.primaryCompany, statement == nil else { return }
        let figures = Dictionary(uniqueKeysWithValues: analysis.companyFigures.map { ($0.figure, $0.value) })
        func m(_ f: CompanyFigure) -> Money { .chf(figures[f] ?? 0) }
        let year = LocalDate.today().year - 1
        var st = CompanyStatement(companyID: company.id, periodStart: LocalDate(year: year, month: 1, day: 1)!,
                                  periodEnd: LocalDate(year: year, month: 12, day: 31)!, cash: m(.cash), receivables: m(.receivables),
                                  inventory: m(.inventory), fixedAssets: m(.fixedAssets), shareholderLoans: m(.shareholderLoans),
                                  reportedEquity: figures[.equity].map { .chf($0) }, revenue: m(.revenue),
                                  operatingResult: m(.operatingResult), netIncome: m(.netIncome))
        // Fremdkapital im Abschluss enthält meist die Gesellschafterdarlehen → abziehen, damit nichts doppelt zählt.
        if let total = figures[.liabilitiesThirdParty] {
            let third = total - (figures[.shareholderLoans] ?? 0)
            st.liabilitiesThirdParty = .chf(third > 0 ? third : total)
        }
        if let totalAssets = figures[.totalAssets] {
            let known = st.cash + st.receivables + st.inventory + st.fixedAssets
            let rest = Money.chf(totalAssets) - known
            if rest.isPositive { st.otherAssets = rest }
        }
        statement = st
    }
}

struct CompanyStatementForm: View {
    @Binding var statement: CompanyStatement

    var body: some View {
        Form {
            Section("Periode") {
                LocalDatePicker(title: "Beginn", date: $statement.periodStart)
                LocalDatePicker(title: "Bilanzstichtag", date: $statement.periodEnd)
                Toggle("Zwischenabschluss", isOn: $statement.isInterim)
            }
            Section("Aktiven") {
                MoneyField(title: "Flüssige Mittel", money: $statement.cash)
                MoneyField(title: "Forderungen", money: $statement.receivables)
                MoneyField(title: "Vorräte", money: $statement.inventory)
                MoneyField(title: "Anlagevermögen", money: $statement.fixedAssets)
                MoneyField(title: "Übrige Aktiven", money: $statement.otherAssets)
                LabeledContent("Total Aktiven") { MoneyText(money: statement.totalAssets) }
            }
            Section("Passiven") {
                MoneyField(title: "Fremdkapital ohne Gesellschafter", money: $statement.liabilitiesThirdParty)
                MoneyField(title: "Verbindlichkeiten gegenüber Gesellschafter", money: $statement.shareholderLoans)
                LabeledContent("Eigenkapital (rechnerisch)") { MoneyText(money: statement.computedEquity) }
                MoneyField(title: "Eigenkapital gemäss Abschluss", money: Binding(get: { statement.reportedEquity ?? .zero() }, set: { statement.reportedEquity = $0 }))
                if let diff = statement.equityDifference, !diff.isZero {
                    Label("Abweichung \(diff.formatted()) – Zahlen prüfen", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                }
            }
            Section("Erfolgsrechnung") {
                MoneyField(title: "Umsatz", money: $statement.revenue)
                MoneyField(title: "Betriebsergebnis", money: $statement.operatingResult)
                MoneyField(title: "Jahresgewinn / -verlust", money: $statement.netIncome)
            }
            TextField("Notizen", text: $statement.notes)
        }
        .formStyle(.grouped)
        .frame(minHeight: 520)
    }
}

/// Grosse Ablagefläche, solange kein Dokument geöffnet ist.
struct BigDropArea: View {
    let targeted: Bool
    let choose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 46, weight: .regular))
                .foregroundStyle(Theme.brand)
            Text("Auszüge hierher ziehen").font(.system(size: 22, weight: .semibold))
            Text("Kontoauszüge, Kreditkartenabrechnungen, Depot- und Vorsorgeauszüge, GmbH-Abschlüsse oder Schuldscheine.\nAlles wird lokal auf diesem Mac gelesen – nichts verlässt das Gerät.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(["PDF", "Scan (OCR)", "CSV", "Excel", "TXT"], id: \.self) { f in
                    Text(f).font(.caption.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.subtle, in: Capsule())
                        .foregroundStyle(Theme.brand)
                }
            }
            Button("Dateien auswählen …", action: choose).buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(targeted ? Theme.subtle : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? Theme.brand : Theme.cardBorder)
        )
    }
}
