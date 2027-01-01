import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore
import FinanceMarket
import FinanceLLM

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, planning, categories, rules, data, market, currencies, pillar3a, audit, ai

    var id: String { rawValue }

    /// Nach Themen gruppiert – jede Einstellung hat genau einen Ort.
    static let groups: [(title: String, panes: [SettingsPane])] = [
        ("Persönlich", [.general]),
        ("Planung", [.planning, .pillar3a]),
        ("Einordnen & KI", [.ai, .categories, .rules]),
        ("Internet", [.market, .currencies]),
        ("Daten & Sicherheit", [.data, .audit])
    ]

    var title: String {
        switch self {
        case .general: return "Du & Grundeinstellungen"
        case .planning: return "Einkommen & Sparziele"
        case .pillar3a: return "Säule-3a-Maximum"
        case .ai: return "KI & Durchsicht"
        case .market: return "Kurse & Internet"
        case .currencies: return "Wechselkurse"
        case .categories: return "Kategorien"
        case .rules: return "Was die App gelernt hat"
        case .data: return "Daten, Backup & Updates"
        case .audit: return "Änderungsprotokoll"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Name, Startmonat, Währung, GmbH-Anteile"
        case .ai: return "Was die lokale KI für dich tut – alles bleibt auf diesem Mac"
        case .planning: return "Monatliches Einkommen, 13. Monatslohn, Sparziele und Puffer"
        case .pillar3a: return "Maximalbeträge je Jahr – jährlich nachtragen"
        case .market: return "Automatische Kurse und Wechselkurse, Protokoll aller Internetzugriffe"
        case .currencies: return "Aktuelle Wechselkurse und manuelle Korrekturen"
        case .categories: return "Ausgaben- und Einnahmenkategorien anpassen"
        case .rules: return "Jede Bestätigung fliesst ein – hier siehst und korrigierst du das Gelernte"
        case .data: return "Speicherort, automatische und manuelle Backups, Export"
        case .audit: return "Alle Änderungen mit Rückgängig-Funktion"
        }
    }

    var icon: String {
        switch self {
        case .general: return "person.crop.circle.fill"
        case .ai: return "sparkles"
        case .planning: return "banknote.fill"
        case .pillar3a: return "shield.lefthalf.filled"
        case .market: return "chart.line.uptrend.xyaxis"
        case .currencies: return "dollarsign.arrow.circlepath"
        case .categories: return "tag.fill"
        case .rules: return "brain.head.profile"
        case .data: return "externaldrive.fill"
        case .audit: return "clock.arrow.circlepath"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .ai: return .purple
        case .planning: return Theme.positive
        case .pillar3a: return Theme.brand
        case .market: return .blue
        case .currencies: return .indigo
        case .categories: return .orange
        case .rules: return .pink
        case .data: return Theme.brandDeep
        case .audit: return .brown
        }
    }
}

struct SettingsView: View {
    @State private var pane: SettingsPane

    init(initialPane: SettingsPane = .general) { _pane = State(initialValue: initialPane) }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { Optional(pane) }, set: { if let p = $0 { pane = p } })) {
                ForEach(SettingsPane.groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.panes) { p in paneRow(p) }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 250)
            .scrollContentBackground(.hidden)
            .background(Theme.subtle.opacity(0.5))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: pane.icon)
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pane.title).font(.title2.weight(.semibold))
                        Text(pane.subtitle).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 6)
                Group {
                    switch pane {
                    case .general: GeneralSettings()
                    case .ai: AISettings()
                    case .planning: PlanSettings()
                    case .pillar3a: Pillar3aSettings()
                    case .market: MarketSettings()
                    case .currencies: FXSettings()
                    case .categories: CategorySettings()
                    case .rules: RuleSettings()
                    case .data: DataSettings()
                    case .audit: AuditSettings()
                    }
                }
                .frame(maxWidth: 820, maxHeight: .infinity, alignment: .top)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func paneRow(_ p: SettingsPane) -> some View {
        HStack(spacing: 10) {
            Image(systemName: p.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(p.color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(p.title)
        }
        .padding(.vertical, 2)
        .tag(p)
    }
}

/// Allgemeine Einstellungen – jede Änderung wird sofort gespeichert.
struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = model.settings
        change(&s)
        model.saveSettings(s)
    }

    var body: some View {
        Form {
            Section {
                TextField("Dein Name", text: Binding(get: { model.settings.ownerName }, set: { v in update { $0.ownerName = v } }),
                          prompt: Text("Vor- und Nachname"))
                Text("Hilft, Überweisungen zwischen deinen eigenen Konten zu erkennen.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Ab wann gilt alles?", selection: Binding(get: { model.settings.trackingStart }, set: { v in update { $0.trackingStart = v } })) {
                    ForEach((0...36).map { model.today.yearMonth.adding(-$0) }, id: \.self) { m in
                        Text(m.displayName).tag(YearMonth?.some(m))
                    }
                    Text("Alles seit Beginn").tag(YearMonth?.none)
                }
                Text("Budget, Auswertungen, Durchsicht und Monatsabschlüsse beginnen in diesem Monat. Ältere Buchungen bleiben gespeichert (für Kontostände und Abstimmung), zählen aber nirgends.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Basiswährung", value: model.settings.baseCurrency)
            }
            Section("Vermögen") {
                Toggle("Wert meiner GmbH-Anteile zum Privatvermögen zählen", isOn: Binding(get: { model.settings.includeCompanyInNetWorth }, set: { v in update { $0.includeCompanyInNetWorth = v } }))
                Text("Eigenkapital gemäss letztem hochgeladenem Abschluss (z. B. Quartalsabschluss) × deine Beteiligung. Die konsolidierte Sicht zählt nichts doppelt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Version") {
                LabeledContent("Personal Finance OS", value: AppModel.appVersion)
            }
        }
        .formStyle(.grouped)
    }
}

/// KI & Durchsicht – was die lokale KI übernimmt.
struct AISettings: View {
    @Environment(AppModel.self) private var model

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = model.settings
        change(&s)
        model.saveSettings(s)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Lokale KI verwenden", isOn: Binding(get: { model.settings.aiImportEnabled }, set: { v in update { $0.aiImportEnabled = v } }))
                Label(LocalAI.shared.availability.isAvailable ? "Bereit: \(LocalAI.shared.backendName)" : LocalAI.shared.availability.message,
                      systemImage: LocalAI.shared.availability.isAvailable ? "checkmark.seal.fill" : "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(LocalAI.shared.availability.isAvailable ? Theme.positive : Theme.warning)
            }
            QwenSettingsSection()
            Section("Import") {
                Toggle("Gründlich prüfen: die KI liest jeden Auszug zusätzlich und vergleicht jede Position", isOn: Binding(get: { model.settings.thoroughImportCheck }, set: { v in update { $0.thoroughImportCheck = v } }))
                Text("Dauert pro Auszug einige Minuten. Stimmen Regeln und KI nicht überein, kommt die Buchung mit Begründung in die Durchsicht statt ins Budget.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Das übernimmt die KI") {
                aiRow("doc.text.magnifyingglass", "Auszüge lesen", "Liest unklare PDFs und Scans mit, wenn die Regeln nicht reichen – jede Zahl wird gegen das Dokument geprüft.")
                aiRow("tag", "Neue Händler einordnen", "Schlägt für unbekannte Händler Art und Kategorie vor – schon bevor die Durchsicht startet. Du bestätigst.")
                aiRow("text.bubble", "Notizen verstehen", "„War für die GmbH“ oder „Geschenk für Mama“ – die KI ordnet danach ein.")
                aiRow("chart.bar.doc.horizontal", "Monat erklären", "Fasst deinen Monat in wenigen Sätzen zusammen und nennt Auffälligkeiten im Budget.")
                aiRow("square.stack.3d.up", "Wertschriften einordnen", "Erkennt bei unklaren Namen, ob es eine Aktie, ein ETF, ein Fonds oder eine Obligation ist.")
                aiRow("sparkles", "Coach", "Beantwortet Fragen zu deinen Finanzen in eigenen Worten (Bereich Coach, Leiste unten oder ⌘K).")
            }
            Section("Durchsicht") {
                Text("Nach jedem Import gehst du die Buchungen kurz durch. Sicher Erkanntes bestätigst du mit ⏎ – jede Entscheidung merkt sich die App.")
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("Feineinstellungen") {
                    Stepper("Duplikate erkennen bei ±\(model.settings.duplicateDateToleranceDays) Tagen Datumsabweichung",
                            value: Binding(get: { model.settings.duplicateDateToleranceDays }, set: { v in update { $0.duplicateDateToleranceDays = v } }), in: 0...10)
                    Stepper("An Verlängerungen \(model.settings.reminderLeadDays) Tage vorher erinnern",
                            value: Binding(get: { model.settings.reminderLeadDays }, set: { v in update { $0.reminderLeadDays = v } }), in: 0...120, step: 5)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func aiRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.purple).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Planung

/// Startet direkt mit den gespeicherten Einstellungen (kein Austausch nach dem Erscheinen).
struct PlanSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View { PlanSettingsForm(initial: model.settings) }
}

struct PlanSettingsForm: View {
    @Environment(AppModel.self) private var model
    @State private var s: AppSettings

    init(initial: AppSettings) { _s = State(initialValue: initial) }

    var body: some View {
        Form {
            Section("Monatliche Einkommensplanung") {
                ForEach(s.incomePlan.lines) { item in
                    let line = safeBinding($s.incomePlan.lines, item)
                    HStack {
                        TextField("", text: line.name, prompt: Text("Bezeichnung")).labelsHidden()
                        Picker("", selection: line.kind) { ForEach(IncomePlanKind.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 230)
                        MoneyField(title: "", money: line.monthlyAmount).frame(width: 160)
                        Button(role: .destructive) { s.incomePlan.lines.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                Button("Zeile hinzufügen") { s.incomePlan.lines.append(IncomePlanLine(name: "", monthlyAmount: .zero(s.baseCurrency), kind: .other)) }
                Stepper("Lohnzahlungen pro Jahr: \(s.incomePlan.salaryPaymentsPerYear)", value: $s.incomePlan.salaryPaymentsPerYear, in: 12...14)
                Picker("13. Monatslohn wird ausbezahlt im", selection: $s.incomePlan.thirteenthSalaryMonth) {
                    ForEach(1...12, id: \.self) { Text(YearMonth.germanMonthNames[$0 - 1]).tag($0) }
                }
                LabeledContent("Budgetierbares Einkommen") { MoneyText(money: s.incomePlan.budgetableMonthlyIncome).bold() }
                LabeledContent("Regulärer Monatslohn (Zahlung)") { MoneyText(money: s.incomePlan.regularMonthlySalaryPayment) }
            }
            Section("Budget") {
                Toggle("Buchungen im Monat zählen, in dem sie stattfanden (empfohlen)", isOn: $s.budgetByActualDate)
                Text("Eine Miete für Dezember, die du im November bezahlst, zählt im November. Verteilt oder verschoben wird nur, was du selbst festlegst (Buchung › „Auf Monate verteilen“). Ausgeschaltet: wirtschaftliche Sicht – Leistungsmonat aus dem Buchungstext.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Reste und Überzüge in den nächsten Monat übertragen", isOn: $s.envelopeCarryAll)
                Text("Bleibt im November Geld übrig, steht es im Dezember zusätzlich zur Verfügung; ein Überzug wird abgezogen. Einzelne Kategorien schaltest du im Budget über ⋯ ab.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Sparziele pro Monat") {
                MoneyField(title: "Freies Sparen", money: $s.savingsGoals.freeSavingMonthly)
                MoneyField(title: "Säule 3a", money: $s.savingsGoals.pillar3aMonthly)
                MoneyField(title: "Puffer", money: $s.savingsGoals.bufferMonthly)
                let budget = Money.sum(BudgetEngine.activeLines(model.budgetLines, in: YearMonth.current()).map(\.monthlyAmount), currency: s.baseCurrency)
                LabeledContent("Rechnerischer Puffer") {
                    MoneyText(money: s.incomePlan.budgetableMonthlyIncome - budget - s.savingsGoals.freeSavingMonthly)
                }
                Text("= budgetierbares Einkommen − Monatsbudget (\(budget.formatted())) − freies Sparen").font(.caption).foregroundStyle(.secondary)
                Toggle("Abweichung zur ursprünglich genannten Budgetsumme anzeigen", isOn: Binding(get: { s.statedBudgetTotal != nil },
                                                                                                   set: { s.statedBudgetTotal = $0 ? DefaultConfiguration.statedBudgetTotal : nil }))
            }
            Section {
                HStack {
                    if s != model.settings { Text("Ungespeicherte Änderungen").foregroundStyle(Theme.warning) }
                    Spacer()
                    Button("Zurücksetzen") { s = model.settings }.disabled(s == model.settings)
                    Button("Speichern") { model.saveSettings(s) }.keyboardShortcut("s").buttonStyle(.borderedProminent).disabled(s == model.settings)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Säule 3a

struct Pillar3aSettings: View {
    @Environment(AppModel.self) private var model
    @State private var year = LocalDate.today().year + 1
    @State private var amount = Money.chf(7258)
    @State private var key = UUID()

    var body: some View {
        let limits = model.settings.pillar3aLimits.sorted { $0.key > $1.key }
        Form {
            Section {
                Text("Die Maximalbeträge werden vom Bund jährlich festgelegt und hier manuell gepflegt. Die App lädt keine Werte aus dem Internet. Die hinterlegten Beträge gelten für Erwerbstätige mit Pensionskasse – ohne Pensionskasse gilt eine andere Limite, die du hier ebenfalls eintragen kannst.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Hinterlegte Maximalbeträge") {
                if limits.isEmpty { Text("Keine Beträge erfasst.").foregroundStyle(Theme.warning) }
                ForEach(limits, id: \.key) { entry in
                    HStack {
                        Text(String(entry.key)).monospacedDigit().frame(width: 60, alignment: .leading)
                        MoneyField(title: "", money: Binding(get: { entry.value }, set: { new in
                            var s = model.settings
                            s.setPillar3aLimit(new, for: entry.key)
                            model.saveSettings(s)
                        })).frame(width: 200)
                        Spacer()
                        Button(role: .destructive) {
                            var s = model.settings
                            s.setPillar3aLimit(nil, for: entry.key)
                            model.saveSettings(s)
                        } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                if model.settings.pillar3aLimit(for: LocalDate.today().year) == nil {
                    Label("Für das laufende Jahr fehlt der Maximalbetrag.", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                }
            }
            Section("Jahr hinzufügen oder ändern") {
                Stepper("Jahr \(String(year))", value: $year, in: 2000...2100)
                MoneyField(title: "Maximalbetrag", money: $amount).id(key)
                Button("Für \(String(year)) speichern") {
                    var s = model.settings
                    s.setPillar3aLimit(amount, for: year)
                    model.saveSettings(s)
                }.disabled(amount.isZero)
            }
        }
        .formStyle(.grouped)
        .onChange(of: year) { _, y in
            if let existing = model.settings.pillar3aLimit(for: y) { amount = existing; key = UUID() }
        }
    }
}

// MARK: - Wechselkurse

struct FXSettings: View {
    @Environment(AppModel.self) private var model
    @State private var currency = "EUR"
    @State private var rate: Decimal = 0
    @State private var date = LocalDate.today()
    @State private var source = "Manuell (z. B. Kurs aus Bankauszug)"

    var body: some View {
        Form {
            Section {
                Text("Wechselkurse werden automatisch (EZB-Referenzkurse) aktualisiert, sofern unter „Kurse & Internet“ eingeschaltet. Du kannst sie hier auch manuell setzen, z. B. den Kurs aus einem Kreditkartenauszug. Fehlt ein Kurs, wird nichts geschätzt, sondern der Betrag als „nicht umrechenbar“ angezeigt.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Erfasste Kurse") {
                if model.fxRates.isEmpty { Text("Keine Kurse erfasst.").foregroundStyle(.secondary) }
                ForEach(model.fxRates.sorted { $0.currency < $1.currency }) { r in
                    HStack {
                        Text("1 \(r.currency) = \(NSDecimalNumber(decimal: r.rate).stringValue) \(model.base)").monospacedDigit()
                        Text("per \(r.date.swissFormatted) · \(r.source)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(role: .destructive) { model.delete(r, reason: "Kurs entfernt") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
            }
            Section("Kurs erfassen oder aktualisieren") {
                TextField("Währung (ISO, z. B. EUR, USD)", text: $currency)
                DecimalField(title: "1 Einheit =", value: $rate, suffix: model.base)
                LocalDatePicker(title: "Kursdatum", date: $date)
                TextField("Quelle", text: $source)
                Button("Speichern") {
                    model.save(FXRate(currency: currency.uppercased(), rate: rate, date: date, source: source), reason: "Wechselkurs erfasst")
                }.disabled(currency.count != 3 || rate <= 0 || currency.uppercased() == model.base)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Kategorien

struct CategorySettings: View {
    @Environment(AppModel.self) private var model
    @State private var newName = ""
    @State private var newGroup: CategoryGroup = .sonstiges

    var body: some View {
        Form {
            ForEach(CategoryGroup.allCases, id: \.self) { group in
                let items = model.categories.filter { $0.group == group }
                if !items.isEmpty {
                    Section(group.label) {
                        ForEach(items) { c in CategoryRow(category: c) }
                    }
                }
            }
            Section("Neue Kategorie") {
                TextField("Name", text: $newName)
                Picker("Gruppe", selection: $newGroup) { ForEach(CategoryGroup.allCases, id: \.self) { Text($0.label).tag($0) } }
                Button("Anlegen") {
                    if model.createCategory(name: newName, group: newGroup, isIncome: newGroup == .einkommen) != nil { newName = "" }
                }.disabled(newName.isEmpty)
            }
        }
        .formStyle(.grouped)
    }
}

struct CategoryRow: View {
    @Environment(AppModel.self) private var model
    let category: FinanceCategory
    @State private var draft: FinanceCategory

    init(category: FinanceCategory) {
        self.category = category
        _draft = State(initialValue: category)
    }

    var body: some View {
        HStack {
            TextField("", text: $draft.name).labelsHidden()
            Picker("", selection: $draft.nature) { ForEach(CostNature.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 120)
            Toggle("periodisch", isOn: $draft.isTypicallyPeriodic).help("Wird typischerweise im Voraus für eine Periode bezahlt (Monatsangaben im Text werden ausgewertet)")
            Toggle("archiviert", isOn: $draft.isArchived)
            if draft != category {
                Button("Sichern") { model.save(draft, reason: "Kategorie geändert") }
            }
        }
    }
}

// MARK: - Regeln und Profile

struct RuleSettings: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""

    private func title(_ key: String) -> String {
        key.split(separator: " ").map { w -> String in w.count <= 3 ? String(w) : String(w.prefix(1)) + w.dropFirst().lowercased() }.joined(separator: " ")
    }

    var body: some View {
        let query = TextNormalizer.normalize(search)
        let rules = model.rules
            .filter { query.isEmpty || $0.merchantKey.contains(query) || model.categoryName($0.dominantCategory?.id).uppercased().contains(query) }
            .sorted { $0.totalConfirmations != $1.totalConfirmations ? $0.totalConfirmations > $1.totalConfirmations : $0.merchantKey < $1.merchantKey }
        Form {
            Section {
                TextField("Händler oder Kategorie suchen", text: $search)
                Text("Jedes Mal, wenn du eine Buchung bestätigst, merkt sich die App den Händler – für alle Filialen und Schreibweisen gemeinsam. Hier kannst du Gelerntes fixieren oder vergessen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("\(model.rules.count) gelernte Händler") {
                if model.rules.isEmpty {
                    Text("Noch nichts gelernt. Sobald du Buchungen bestätigst, erscheint hier, was die App sich gemerkt hat.").foregroundStyle(.secondary)
                }
                ForEach(rules) { r in
                    let cat = model.category(r.dominantCategory?.id)
                    HStack(spacing: 10) {
                        CategoryAvatar(category: cat, systemImage: cat == nil ? "arrow.left.arrow.right" : nil, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(r.merchantKey)).font(.callout.weight(.semibold))
                            Text(r.categoryCounts.isEmpty
                                 ? (r.dominantKind?.label ?? "–")
                                 : r.categoryCounts.sorted { $0.value > $1.value }.map { "\(model.categoryName($0.key)) ×\($0.value)" }.joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Toggle("immer so", isOn: Binding(get: { r.pinnedCategoryID != nil || r.pinnedKind != nil }, set: { on in
                            var x = r
                            x.pinnedCategoryID = on ? r.dominantCategory?.id : nil
                            x.pinnedKind = on ? r.dominantKind : nil
                            model.save(x, reason: on ? "Regel fixiert" : "Fixierung gelöst")
                        }))
                        .toggleStyle(.checkbox)
                        .help("Immer so zuordnen, auch wenn der Betrag ungewöhnlich ist")
                        Toggle("aktiv", isOn: Binding(get: { r.isActive }, set: { var x = r; x.isActive = $0; model.save(x, reason: "Regel geändert") }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                            .help("Deaktivierte Regeln werden nicht mehr vorgeschlagen")
                        Button(role: .destructive) { model.delete(r, reason: "Regel vergessen") } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Vergessen")
                    }
                }
            }
            Section("Importprofile (\(model.profiles.count))") {
                ForEach(model.profiles) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.name).bold()
                            Text("Konto: \(model.account(p.defaultAccountID)?.name ?? "–") · Datum \(p.dateFormat?.rawValue ?? "?") · \(p.decimalStyle.label)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { model.delete(p, reason: "Importprofil gelöscht") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Daten, Backup, Datenschutz

struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRestore: URL?
    @State private var confirmStartOver = false

    var body: some View {
        Form {
            Section("Sperre") {
                Toggle("Beim Öffnen mit \(AppLock.biometryName) entsperren", isOn: Binding(get: { model.settings.appLockEnabled }, set: { v in
                    var s = model.settings; s.appLockEnabled = v; model.saveSettings(s)
                }))
                Text("Sperrt auch nach 5 Minuten im Hintergrund und wenn der Bildschirm schläft. Fingerabdrücke bleiben bei macOS – die App sieht sie nie.")
                    .font(.caption).foregroundStyle(.secondary)
                if !AppLock.canAuthenticate {
                    Label("Auf diesem Mac ist kein Anmeldepasswort bzw. Touch ID eingerichtet – die Sperre ist nicht verfügbar.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
            }
            Section("Datenschutz und Updates") {
                Label("Alle Daten, Dokumente und Backups bleiben auf diesem Mac. Einzige Internetverbindung: öffentliche Kurse und Wechselkurse (abschaltbar).", systemImage: "lock.shield")
                Label("PDF-Text und OCR werden mit PDFKit und Vision lokal verarbeitet.", systemImage: "doc.viewfinder")
                Label("Updates: Die Daten liegen ausserhalb der App. Eine neue Version ersetzt nur das Programm; vor dem ersten Start legt sie automatisch ein Backup an.", systemImage: "arrow.down.app")
                LabeledContent("Version", value: AppModel.appVersion)
                if let repo = model.repo {
                    Button("Automatische Backups im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([DataSafety.backupsDirectory(root: repo.rootDirectory)])
                    }
                }
                if let repo = model.repo {
                    LabeledContent("Speicherort") { Text(repo.rootDirectory.path).font(.caption).textSelection(.enabled) }
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([repo.rootDirectory]) }
                }
            }
            Section("Neu beginnen") {
                Button("Einrichtung erneut durchlaufen …") { model.restartSetup() }
                Text("Einnahmen, Fixkosten und Ziele neu erfassen und das Budget neu berechnen. Deine Konten und Buchungen bleiben erhalten.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Bei null neu starten …", role: .destructive) { confirmStartOver = true }
                Text("Alle Daten werden vorher vollständig gesichert und als Ordner beiseitegelegt – nichts wird endgültig gelöscht. Danach beginnst du mit dem Einrichtungsassistenten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Backup") {
                Text("Ein Backup enthält die Datenbank, alle Originaldokumente und ein Manifest mit Prüfsummen. Es wird nach dem Erstellen automatisch geprüft.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Backup erstellen …") {
                    if let folder = FileDialogs.chooseFolder(prompt: "Backup hier speichern") { model.backup(to: folder) }
                }
                Button("Backup prüfen …") {
                    if let folder = FileDialogs.chooseFolder(prompt: "Backup-Ordner prüfen") {
                        do { try BackupService.verify(folder); model.infoMessage = "Backup ist vollständig und unbeschädigt." }
                        catch { model.errorMessage = error.localizedDescription }
                    }
                }
                Button("Backup wiederherstellen …") { confirmRestore = FileDialogs.chooseFolder(prompt: "Backup-Ordner wählen") }
            }
            Section("Export") {
                Button("Vollständiger Datenexport (JSON) …") {
                    if let url = FileDialogs.save(name: "PersonalFinanceOS-Export.json", types: [.json]) { model.exportFullJSON(to: url) }
                }
                Button("Alle Buchungen als Excel …") {
                    if let url = FileDialogs.save(name: "Alle-Buchungen.xlsx", types: [FileDialogs.xlsx]) { model.exportTransactions(model.transactions, to: url, asXLSX: true) }
                }
                Text("Gefilterte Exporte (Zeitraum, Kategorie, Konto) im Bereich „Transaktionen“ über „Export“.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Backup wiederherstellen?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } })) {
            Button("Wiederherstellen", role: .destructive) { if let url = confirmRestore { model.restore(from: url) } }
        } message: {
            Text("Die aktuellen Daten werden vorher vollständig als Sicherheitskopie beiseitegelegt.")
        }
        .confirmationDialog("Wirklich bei null neu starten?", isPresented: $confirmStartOver) {
            Button("Sichern und neu starten", role: .destructive) { model.startOver() }
        } message: {
            Text("Es wird zuerst ein geprüftes Backup erstellt. Deine bisherigen Daten liegen danach im Ordner „PersonalFinanceOS (vor Neustart …)“ und können jederzeit über „Backup wiederherstellen“ zurückgeholt werden.")
        }
    }
}

struct AuditSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let entries = model.recentAudit()
        Table(entries) {
            TableColumn("Zeit") { e in Text(e.at.swissDateTime).monospacedDigit() }.width(130)
            TableColumn("Objekt") { e in Text(e.entityKind) }.width(110)
            TableColumn("Aktion") { e in Text(e.action) }.width(70)
            TableColumn("Von") { e in Text(e.actor) }.width(90)
            TableColumn("Grund") { e in Text(e.reason ?? "").lineLimit(1) }
            TableColumn("") { e in
                if e.undoneBy != nil { Text("rückgängig").font(.caption).foregroundStyle(.secondary) }
                else if e.action == "update" || e.action == "delete" || e.action == "create" { Button("Rückgängig") { model.undo(e) } }
            }.width(100)
        }
    }
}


// MARK: - Kurse & Internet

struct MarketSettings: View {
    @Environment(AppModel.self) private var model
    @State private var apiKey = ""

    var body: some View {
        Form {
            Section {
                Text("Das ist die einzige Internetverbindung der App. Gesendet werden ausschliesslich Tickersymbole (z. B. VWRL.SW), ISINs bei der Tickersuche und Währungscodes (z. B. EUR). Keine Kontodaten, keine Beträge, keine Dokumente. Die App darf nur die unten genannten Adressen aufrufen.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Kurse und Wechselkurse automatisch aktualisieren", isOn: Binding(get: { model.settings.marketDataEnabled }, set: { v in
                    var s = model.settings; s.marketDataEnabled = v; model.saveSettings(s)
                }))
                Picker("Aktualisieren alle", selection: Binding(get: { model.settings.marketRefreshIntervalHours }, set: { v in
                    var s = model.settings; s.marketRefreshIntervalHours = v; model.saveSettings(s)
                })) {
                    Text("Stunde").tag(1); Text("4 Stunden").tag(4); Text("12 Stunden").tag(12); Text("24 Stunden").tag(24)
                }
                HStack {
                    Button(model.isRefreshingMarket ? "Wird aktualisiert …" : "Jetzt aktualisieren") { Task { await model.refreshMarketData(manual: true) } }
                        .disabled(model.isRefreshingMarket || !model.settings.marketDataEnabled)
                    Text("Zuletzt: \(model.lastMarketRefreshText)").foregroundStyle(.secondary)
                }
                if let status = model.marketStatus { Text(status).font(.callout) }
                ForEach(model.marketProblems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning) }
            }
            Section("Quellen") {
                Picker("Aktienkurse von", selection: Binding(get: { model.settings.quoteProvider }, set: { v in
                    var s = model.settings; s.quoteProvider = v; model.saveSettings(s)
                })) {
                    ForEach(QuoteProvider.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if model.settings.quoteProvider == .alphaVantage {
                    SecureField("Alpha-Vantage-Schlüssel (wird im Schlüsselbund gespeichert)", text: $apiKey)
                    Button("Schlüssel speichern") { KeychainStore.save(apiKey, for: "alphaVantageKey"); model.infoMessage = "Schlüssel im Schlüsselbund gespeichert." }
                        .disabled(apiKey.isEmpty)
                }
                LabeledContent("Wechselkurse", value: "EZB-Referenzkurse über Frankfurter (ohne Anmeldung)")
                ForEach(MarketHost.allCases, id: \.self) { h in
                    LabeledContent(h.label) { Text(h.rawValue).font(.caption).foregroundStyle(.secondary) }
                }
                Text("Yahoo Finance ist eine frei zugängliche, aber nicht offiziell dokumentierte Schnittstelle; Kurse sind meist rund 15 Minuten verzögert. Fällt sie aus, kannst du auf Alpha Vantage (offiziell, kostenloser Schlüssel) wechseln oder Kurse manuell erfassen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Protokoll der Internetzugriffe") {
                let log = model.externalRequests()
                if log.isEmpty { Text("Noch keine Zugriffe.").foregroundStyle(.secondary) }
                ForEach(log.prefix(60)) { r in
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.at.swissDateTime).font(.caption).monospacedDigit().frame(width: 120, alignment: .leading)
                        VStack(alignment: .leading) {
                            Text(r.purpose).font(.callout)
                            Text("\(r.host)\(r.path)").font(.caption2).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
                        }
                        Spacer()
                        Text(r.status).font(.caption).foregroundStyle(r.status.hasPrefix("HTTP 2") ? Theme.positive : Theme.warning)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { apiKey = KeychainStore.read("alphaVantageKey") ?? "" }
    }
}

/// Qwen3-8B aus der Mitschrift-App mitnutzen – mit Apple Intelligence als Rückfall.
struct QwenSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var testing = false
    @State private var testResult: String?

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = model.settings
        change(&s)
        model.saveSettings(s)
    }

    var body: some View {
        let ai = LocalAI.shared
        Section("Sprachmodell") {
            Toggle("Qwen3-8B verwenden (dasselbe Modell wie die Mitschrift-App)",
                   isOn: Binding(get: { model.settings.qwenEnabled }, set: { v in update { $0.qwenEnabled = v } }))
            switch ai.qwenState {
            case .ready(let url):
                Label("Geladen und bereit – \(url.path)", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(Theme.positive)
            case .found(let url), .loading(let url):
                Label("Gefunden: \(url.path) – wird bei der ersten Frage geladen", systemImage: "externaldrive.fill.badge.checkmark")
                    .font(.caption).foregroundStyle(Theme.positive)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning)
            case .notFound:
                Label("Nicht gefunden. Wähle den Ordner „Qwen3-8B-4bit“ der Mitschrift-App – es wird nichts heruntergeladen.",
                      systemImage: "questionmark.folder").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Ordner wählen …") { pickFolder() }
                if model.settings.qwenModelPath != nil {
                    Button("Automatisch suchen") { update { $0.qwenModelPath = nil } }
                }
                Spacer()
                Button {
                    testing = true
                    testResult = nil
                    Task {
                        if let error = await ai.warmUpQwen() { testResult = error }
                        else {
                            let answer = await ai.complete(system: "Antworte auf Deutsch in einem kurzen Satz.", prompt: "Sag kurz, dass du bereit bist.", maxTokens: 40)
                            testResult = answer.map { "Antwort: \($0)" } ?? "Keine Antwort erhalten."
                        }
                        testing = false
                    }
                } label: {
                    if testing { ProgressView().controlSize(.small) } else { Text("Laden und testen") }
                }
                .disabled(testing || !model.settings.qwenEnabled)
            }
            if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary) }
            Text("Qwen läuft vollständig auf deinem Mac (MLX) und braucht beim Antworten rund 5 GB Arbeitsspeicher. Ist Qwen nicht vorhanden oder antwortet nicht, übernimmt automatisch Apple Intelligence. Das Einlesen von Auszügen nutzt weiterhin Apple Intelligence (geprüfte, strukturierte Ausgabe).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Ordner „Qwen3-8B-4bit“ wählen (oder einen Ordner, der ihn enthält)"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        if panel.runModal() == .OK, let url = panel.url { update { $0.qwenModelPath = url.path } }
    }
}
