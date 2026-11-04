import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore
import FinanceMarket

struct SettingsView: View {
    @State private var tab = "plan"

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Planung").tag("plan")
                Text("Säule 3a").tag("3a")
                Text("Kurse & Internet").tag("market")
                Text("Wechselkurse").tag("fx")
                Text("Kategorien").tag("cat")
                Text("Regeln & Profile").tag("rules")
                Text("Daten & Backup").tag("data")
                Text("Änderungsprotokoll").tag("audit")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.pageInset)
            .padding(.vertical, 14)
            Group {
                switch tab {
                case "3a": Pillar3aSettings()
                case "market": MarketSettings()
                case "fx": FXSettings()
                case "cat": CategorySettings()
                case "rules": RuleSettings()
                case "data": DataSettings()
                case "audit": AuditSettings()
                default: PlanSettings()
                }
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - Planung

struct PlanSettings: View {
    @Environment(AppModel.self) private var model
    @State private var s = AppSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Allgemein") {
                TextField("Dein Name", text: $s.ownerName, prompt: Text("für die Erkennung eigener Überweisungen"))
                TextField("Basiswährung", text: $s.baseCurrency)
                Stepper("Toleranz Duplikaterkennung: ±\(s.duplicateDateToleranceDays) Tage", value: $s.duplicateDateToleranceDays, in: 0...10)
                Stepper("Erinnerung vor Verlängerung: \(s.reminderLeadDays) Tage", value: $s.reminderLeadDays, in: 0...120)
            }
            Section("Monatliche Einkommensplanung") {
                ForEach($s.incomePlan.lines) { $line in
                    HStack {
                        TextField("", text: $line.name, prompt: Text("Bezeichnung")).labelsHidden()
                        Picker("", selection: $line.kind) { ForEach(IncomePlanKind.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 230)
                        MoneyField(title: "", money: $line.monthlyAmount).frame(width: 160)
                        Button(role: .destructive) { s.incomePlan.lines.removeAll { $0.id == line.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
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
            Button("Speichern") { model.saveSettings(s) }.keyboardShortcut("s")
        }
        .formStyle(.grouped)
        .onAppear { if !loaded { s = model.settings; loaded = true } }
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
                    let id = TextNormalizer.normalize(newName).lowercased().replacingOccurrences(of: " ", with: "_")
                    guard !id.isEmpty, model.category(id) == nil else { model.errorMessage = "Kategorie existiert bereits oder Name ist leer."; return }
                    model.save(FinanceCategory(id: id, name: newName, group: newGroup, isIncome: newGroup == .einkommen), reason: "Kategorie angelegt")
                    newName = ""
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

    var body: some View {
        Form {
            Section("Gelernte Regeln (\(model.rules.count))") {
                if model.rules.isEmpty { Text("Noch keine Regeln gelernt. Regeln entstehen beim Bestätigen im Review-Center.").foregroundStyle(.secondary) }
                ForEach(model.rules) { r in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(r.merchantKey).bold()
                            Text(r.categoryCounts.sorted { $0.value > $1.value }.map { "\(model.categoryName($0.key)) ×\($0.value)" }.joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if r.pinnedCategoryID != nil { Text("fest").font(.caption).foregroundStyle(.tint) }
                        Toggle("aktiv", isOn: Binding(get: { r.isActive }, set: { var x = r; x.isActive = $0; model.save(x, reason: "Regel geändert") }))
                        Button("Fixierung lösen") { var x = r; x.pinnedCategoryID = nil; x.pinnedKind = nil; model.save(x, reason: "Regel geändert") }
                            .disabled(r.pinnedCategoryID == nil)
                        Button(role: .destructive) { model.delete(r, reason: "Regel gelöscht") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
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

    var body: some View {
        Form {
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
    }
}

struct AuditSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let entries = model.recentAudit()
        Table(entries) {
            TableColumn("Zeit") { e in Text(e.at.formatted(date: .numeric, time: .shortened)).monospacedDigit() }.width(130)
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
                        Text(r.at.formatted(date: .numeric, time: .shortened)).font(.caption).monospacedDigit().frame(width: 120, alignment: .leading)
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
