import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Geführte Einrichtung: Konten → Einnahmen → Fixkosten → Ziele → berechnetes Budget → Belege → Start.
struct SetupWizardView: View {
    @Environment(AppModel.self) private var model
    @State private var profile = SetupProfile()
    @State private var step = 0
    @State private var loaded = false
    /// Fester Startschritt (nur für Testbilder).
    private let fixedStep: Int?

    init(initialStep: Int? = nil) {
        fixedStep = initialStep
        _step = State(initialValue: initialStep ?? 0)
    }
    @State private var budgetEdits: [String: Money] = [:]
    @State private var ownerName = ""
    @State private var firstMonth = YearMonth.current().previous

    static let steps = ["Willkommen", "Konten", "Einnahmen", "Fixkosten", "Ziele", "Budget", "Belege", "Start"]

    var proposal: BudgetProposal {
        var p = BudgetPlanner.propose(profile, month: model.today.yearMonth)
        for i in p.lines.indices { if let edit = budgetEdits[p.lines[i].categoryID] { p.lines[i].amount = edit } }
        return p
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case 0: welcome
                    case 1: accountsStep
                    case 2: income
                    case 3: fixedCosts
                    case 4: goals
                    case 5: budget
                    case 6: documents
                    default: finish
                    }
                }
                .padding(32)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .background(Theme.page)
        .onAppear {
            guard !loaded else { return }
            profile = model.setupDraft
            step = fixedStep ?? min(profile.step, 6)
            ownerName = model.settings.ownerName
            firstMonth = model.settings.trackingStart ?? model.today.yearMonth.previous
            loaded = true
        }
    }

    // MARK: Kopf und Fuss

    private var header: some View {
        HStack(spacing: 14) {
            BrandMark().frame(width: 34, height: 34)
            Text("Einrichtung").font(.title3.weight(.semibold))
            Spacer()
            HStack(spacing: 6) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, title in
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().fill(i < step ? Theme.brand : (i == step ? Theme.brand : Theme.subtle)).frame(width: 22, height: 22)
                            if i < step {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            } else {
                                Text("\(i + 1)").font(.caption2.weight(.bold)).foregroundStyle(i == step ? Color.white : Color.secondary)
                            }
                        }
                        if i == step { Text(title).font(.callout.weight(.semibold)) }
                    }
                    if i < Self.steps.count - 1 { Rectangle().fill(i < step ? Theme.brand : Theme.cardBorder).frame(width: 18, height: 2) }
                }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
    }

    private var footer: some View {
        HStack {
            if step > 0 && step < 7 { Button("Zurück") { go(step - 1) }.keyboardShortcut(.cancelAction) }
            Spacer()
            if step == 1 && model.accounts.isEmpty {
                Button("Konten später anlegen") { go(2) }.buttonStyle(.link)
                    .help("Konten entstehen dann beim Einlesen der Auszüge – mit eigenen Konten erkennt die App aber mehr")
            }
            if step == 6 {
                Button("Ohne Belege fortfahren") { go(7) }.buttonStyle(.link)
                    .help("Du kannst Belege jederzeit später unter „Belege einlesen“ oder per Drag & Drop ins Fenster einfügen")
            }
            Button(nextTitle) { next() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canContinue)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
    }

    private var nextTitle: String {
        switch step {
        case 0: return "Los geht’s"
        case 1: return model.accounts.isEmpty ? "Zuerst ein Konto anlegen" : "Weiter"
        case 5: return "Budget übernehmen"
        case 6: return model.accounts.isEmpty ? "Zuerst Belege einfügen" : "Weiter"
        case 7: return "Zur Übersicht"
        default: return "Weiter"
        }
    }

    private var canContinue: Bool {
        switch step {
        case 1: return !model.accounts.isEmpty
        case 2: return profile.budgetableIncome.isPositive
        case 5: return proposal.warnings.isEmpty || proposal.variableAvailable.isPositive
        case 6: return !model.accounts.isEmpty && model.importInProgress.isEmpty
        default: return true
        }
    }

    private func next() {
        switch step {
        case 0:
            saveOwnerName()
            go(1)
        case 5: model.applySetup(profile, proposal: proposal); go(6)
        case 7: model.finishSetup()
        default: go(step + 1)
        }
    }

    private func go(_ s: Int) {
        withAnimation(.easeOut(duration: 0.2)) { step = s }
        profile.step = s
        model.saveSetupDraft(profile)
    }

    // MARK: Schritte

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Willkommen bei Finance OS").font(.system(size: 32, weight: .bold))
            Text("In wenigen Minuten legst du deine Konten an und erstellst dein Budget. Danach fügst du deine Auszüge ein – die App ordnet sie deinen Konten zu, erkennt Umbuchungen zwischen ihnen und lernt mit jeder Bestätigung dazu.")
                .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            FlexRow(minItemWidth: 340) {
                infoTile("building.columns", "1. Deine Konten", "Konten, Karten, Depot, 3a – mit deinen Namen")
                infoTile("banknote", "2. Einnahmen & Fixkosten", "Lohn, 13. Monatslohn, Miete, Krankenkasse …")
                infoTile("target", "3. Deine Ziele", "Sparen, Säule 3a, Wünsche, Prioritäten")
                infoTile("doc.viewfinder", "4. Belege", "Auszüge einfügen – auch Scans")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Wie heisst du?").font(.headline)
                TextField("Vor- und Nachname", text: $ownerName).textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                Text("So erkennt die App Überweisungen an dich selbst (z. B. aufs Konto bei einer anderen Bank) und zählt sie nicht als Ausgabe.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider().padding(.vertical, 6)
                Text("Mit welchem Monat beginnst du?").font(.headline)
                Picker("", selection: $firstMonth) {
                    ForEach((0...12).map { model.today.yearMonth.adding(-$0) }, id: \.self) { m in
                        Text(m == model.today.yearMonth.previous ? "\(m.displayName) – letzter abgeschlossener Monat (empfohlen)" : m.displayName).tag(m)
                    }
                }
                .labelsHidden().frame(maxWidth: 420)
                Text("Ab diesem Monat gilt alles: Budget, Monatsabschluss und Überträge. Füge danach alle Auszüge dieses Monats ein – Reste und Überzüge gehen beim Abschluss in den nächsten Monat. Ältere Buchungen zählen nicht.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
            Label("Alles bleibt auf diesem Mac. Du kannst jede Angabe später ändern.", systemImage: "lock.shield.fill")
                .foregroundStyle(Theme.brand)
        }
    }

    private var accountsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Deine Konten", "Lege jedes Konto, jede Karte, dein Depot und deine Säule 3a an – mit dem Namen, den du ihnen gibst. Daran erkennt die App, zu welchem Konto ein Auszug gehört und wann Geld nur zwischen deinen Konten wandert.")
            OwnAccountsEditor()
            Label("Je mehr du angibst (Kartenziffern, IBAN, Erkennungswörter), desto sicherer ordnet die App zu. Alles lässt sich später unter Konten ändern.",
                  systemImage: "lightbulb")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveOwnerName() {
        let name = ownerName.trimmingCharacters(in: .whitespaces)
        var s = model.settings
        s.ownerName = name
        s.trackingStart = firstMonth
        s.envelopeStart = firstMonth
        guard s != model.settings else { return }
        model.saveSettings(s)
    }

    private var income: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Was verdienst du?", "Gib deinen Lohn so ein, wie er auf dem Konto ankommt (netto).")
            Form {
                Section("Hauptjob") {
                    LabeledContent("Nettolohn pro Auszahlung") { InlineMoneyField(value: profile.salaryPerPayment, width: 140) { profile.salaryPerPayment = $0 } }
                    Picker("Anzahl Löhne pro Jahr", selection: $profile.salaryPayments) {
                        Text("12").tag(12); Text("13 (mit 13. Monatslohn)").tag(13); Text("14").tag(14)
                    }.pickerStyle(.segmented)
                    if profile.salaryPayments > 12 {
                        Picker("13. Monatslohn kommt im", selection: $profile.thirteenthMonth) {
                            ForEach(1...12, id: \.self) { Text(YearMonth.germanMonthNames[$0 - 1]).tag($0) }
                        }
                    }
                }
                Section("Nebenverdienst (optional)") {
                    LabeledContent("Brutto pro Monat") { InlineMoneyField(value: profile.sideIncomeGross, width: 140) { profile.sideIncomeGross = $0 } }
                    if profile.sideIncomeGross.isPositive {
                        LabeledContent("Reserve für AHV/Steuern") {
                            HStack {
                                Slider(value: Binding(get: { profile.sideIncomeReservePercent.doubleValue }, set: { profile.sideIncomeReservePercent = Decimal(Int($0)) }),
                                       in: 0...50, step: 5).frame(width: 200)
                                Text("\(MoneyFormat.string(profile.sideIncomeReservePercent, fractionDigits: 0)) % = \(profile.sideIncomeReserve.formatted())")
                                    .monospacedDigit().frame(width: 170, alignment: .trailing)
                            }
                        }
                    }
                }
                Section("Weitere regelmässige Einnahmen (optional)") {
                    LabeledContent("pro Monat") { InlineMoneyField(value: profile.otherIncome, width: 140) { profile.otherIncome = $0 } }
                }
            }
            .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 420)
            summaryBar([("Budgetierbar pro Monat", profile.budgetableIncome),
                        ("davon Lohn (inkl. Anteil 13.)", profile.normalizedSalary)])
        }
    }

    private var fixedCosts: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Welche Fixkosten hast du?", "Einschalten, was auf dich zutrifft, und Betrag eintragen. Jährliche Rechnungen werden automatisch auf 12 Monate verteilt.")
            VStack(spacing: 0) {
                ForEach(profile.fixedCosts) { item in
                    let cost = safeBinding($profile.fixedCosts, item)
                    HStack(spacing: 12) {
                        Toggle("", isOn: cost.isActive).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        TextField("Bezeichnung", text: cost.name).textFieldStyle(.plain).foregroundStyle(item.isActive ? .primary : .secondary)
                        Spacer()
                        if item.isActive {
                            InlineMoneyField(value: item.amount, width: 110) { cost.wrappedValue.amount = $0 }
                            Picker("", selection: cost.interval) {
                                ForEach(CostInterval.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.labelsHidden().frame(width: 120)
                            Text(item.interval == .monthly ? "" : "= \(item.monthly.formatted()) / Mt.").font(.caption).foregroundStyle(.secondary).frame(width: 130, alignment: .trailing)
                        }
                    }
                    .padding(.vertical, 8).padding(.horizontal, 14)
                    Divider()
                }
                Button {
                    profile.fixedCosts.append(FixedCost(name: "Weitere Fixkosten", categoryID: "sonstiges", isActive: true))
                } label: { Label("Eigene Fixkosten hinzufügen", systemImage: "plus.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(Theme.brand).padding(12)
            }
            .card()
            summaryBar([("Fixkosten pro Monat", profile.fixedMonthlyTotal),
                        ("verbleiben vom Einkommen", profile.budgetableIncome - profile.fixedMonthlyTotal)])
        }
    }

    private var goals: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Was möchtest du erreichen?", "Sparen hat Vorrang: Zuerst wird gespart, dann wird der Rest für den Alltag verteilt.")
            Form {
                Section("Freies Sparen") {
                    Picker("Sparziel als", selection: $profile.savingsIsPercent) { Text("Betrag").tag(false); Text("Prozent des Einkommens").tag(true) }
                        .pickerStyle(.segmented)
                    if profile.savingsIsPercent {
                        LabeledContent("Anteil") {
                            HStack {
                                Slider(value: Binding(get: { profile.savingsPercent.doubleValue }, set: { profile.savingsPercent = Decimal(Int($0)) }), in: 0...50, step: 1).frame(width: 220)
                                Text("\(MoneyFormat.string(profile.savingsPercent, fractionDigits: 0)) % = \(profile.freeSavingMonthly.formatted())").monospacedDigit().frame(width: 180, alignment: .trailing)
                            }
                        }
                    } else {
                        LabeledContent("pro Monat") { InlineMoneyField(value: profile.savingsAmount, width: 140) { profile.savingsAmount = $0 } }
                    }
                }
                Section("Säule 3a") {
                    LabeledContent("Einzahlung pro Monat") { InlineMoneyField(value: profile.pillar3aMonthly, width: 140) { profile.pillar3aMonthly = $0 } }
                    if let limit = model.settings.pillar3aLimit(for: model.today.year) {
                        Button("Maximum ausschöpfen (\(limit.formatted()) / Jahr = \(limit.multiplied(by: 1 / Decimal(12)).formatted()) / Mt.)") {
                            profile.pillar3aMonthly = limit.multiplied(by: 1 / Decimal(12))
                        }.buttonStyle(.link)
                    }
                }
                Section("Puffer für Unvorhergesehenes") {
                    LabeledContent("Anteil vom Einkommen") {
                        HStack {
                            Slider(value: Binding(get: { profile.bufferPercent.doubleValue }, set: { profile.bufferPercent = Decimal(Int($0)) }), in: 0...15, step: 1).frame(width: 220)
                            Text("\(MoneyFormat.string(profile.bufferPercent, fractionDigits: 0)) %").monospacedDigit().frame(width: 60, alignment: .trailing)
                        }
                    }
                }
                Section("Was ist dir im Alltag wichtig?") {
                    ForEach(BudgetPlanner.variableShares, id: \.categoryID) { item in
                        Picker(model.categoryName(item.categoryID), selection: Binding(get: { profile.priorities[item.categoryID] ?? .normal },
                                                                                        set: { profile.priorities[item.categoryID] = $0 })) {
                            ForEach(Priority.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                }
                Section("Sparwünsche (optional)") {
                    ForEach(profile.wishes) { item in
                        let wish = safeBinding($profile.wishes, item)
                        HStack {
                            TextField("Wunsch", text: wish.name)
                            InlineMoneyField(value: item.amount, width: 110) { wish.wrappedValue.amount = $0 }
                            Picker("bis", selection: wish.targetMonth) {
                                ForEach(1...36, id: \.self) { o in let m = model.today.yearMonth.adding(o); Text(m.displayName).tag(m) }
                            }.frame(width: 200)
                            Text("\(item.monthlySaving(from: model.today.yearMonth).formatted()) / Mt.").font(.caption).foregroundStyle(.secondary)
                            Button(role: .destructive) { profile.wishes.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                    }
                    Button {
                        profile.wishes.append(Wish(name: "Ferien", amount: .chf(2000), targetMonth: model.today.yearMonth.adding(8)))
                    } label: { Label("Wunsch hinzufügen (z. B. Ferien, neues Velo)", systemImage: "plus.circle.fill") }
                    .buttonStyle(.link)
                }
            }
            .formStyle(.grouped).scrollDisabled(true).frame(minHeight: 900)
        }
    }

    private var budget: some View {
        let p = proposal
        let assigned = p.totalBudget + p.freeSaving
        let unassigned = p.income - assigned
        return VStack(alignment: .leading, spacing: 16) {
            stepTitle("Dein Budget", "So verteilt sich dein Einkommen. Jeder Betrag lässt sich anklicken und anpassen.")
            WarningList(warnings: p.warnings)
            FlexRow(minItemWidth: 180) {
                KPI(title: "Einkommen", value: p.income.compact, icon: "arrow.down.circle")
                KPI(title: "Fixkosten", value: p.fixedTotal.compact, icon: "house")
                KPI(title: "Sparen (frei + 3a)", value: (p.freeSaving + p.pillar3a).compact,
                    detail: p.plannedSavingsRate.map { "Sparquote \($0.percentString())" }, icon: "banknote")
                KPI(title: "Puffer", value: unassigned.compact, detail: "nicht verplant", warning: unassigned.isNegative, icon: "lifepreserver")
            }
            Panel(title: "Monatsbudget", subtitle: "Fixkosten aus deinen Angaben, Alltagsausgaben nach deinen Prioritäten verteilt") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(p.lines) { line in
                        GridRow {
                            Text(model.categoryName(line.categoryID))
                            Text(line.note).font(.caption).foregroundStyle(.secondary)
                            InlineMoneyField(value: line.amount, width: 110) { budgetEdits[line.categoryID] = $0 }
                        }
                    }
                    Divider().gridCellColumns(3)
                    GridRow {
                        Text("Freies Sparen").bold(); Text("Sparziel").font(.caption).foregroundStyle(.secondary)
                        MoneyText(money: p.freeSaving).bold()
                    }
                    GridRow {
                        Text("Puffer").bold(); Text("Rest für Unvorhergesehenes").font(.caption).foregroundStyle(.secondary)
                        MoneyText(money: unassigned, colored: unassigned.isNegative).bold()
                    }
                }
                if !budgetEdits.isEmpty {
                    Button("Berechnete Werte wiederherstellen") { budgetEdits = [:] }.buttonStyle(.link)
                }
            }
        }
    }

    private var documents: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepTitle("Füge alle Auszüge für \((model.settings.trackingStart ?? firstMonth).displayName) ein",
                      "Von jedem Konto, jeder Karte, Depot und 3a – PDFs, Scans und Exporte funktionieren. Danach gehst du die Buchungen kurz durch und schliesst \(YearMonth.germanMonthNames[(model.settings.trackingStart ?? firstMonth).month - 1]) ab; Reste und Überzüge gehen in den nächsten Monat.")
            AutoDropZone(targeted: false) { pickFiles() }
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            if let url { Task { @MainActor in model.enqueueImport([url]) } }
                        }
                    }
                    return true
                }
            Panel(title: "Checkliste", subtitle: "Hakt sich automatisch ab, sobald ein Auszug für das Konto erkannt wurde") {
              let mine = model.accounts.filter { !$0.isArchived }
              if !mine.isEmpty {
                ForEach(mine) { a in
                    checklistRow(a.name, a.type.label + (model.accountHasData(a) ? " – Auszug erkannt" : " – Auszug einfügen"),
                                 done: model.accountHasData(a), required: a.type == .checking)
                }
              } else {
                checklistRow("Lohn-/Privatkonto", "Kontoauszug als PDF oder CSV", done: has(.checking), required: true)
                checklistRow("Kreditkarte(n)", "z. B. Swisscard-, Viseca-Monatsrechnung", done: has(.creditCard))
                checklistRow("Sparkonto", "optional", done: has(.savings))
                checklistRow("Depot", "z. B. Saxo, Yuh, Swissquote – Depot- oder Positionsauszug", done: has(.brokerage))
                checklistRow("Säule 3a", "z. B. frankly, Pilla, VIAC – Vermögensausweis", done: has(.pillar3a))
                checklistRow("GmbH", "Jahresrechnung, Schuldschein – optional", done: !model.statements.isEmpty || !model.loans.isEmpty)
              }
            }
            if !model.importInProgress.isEmpty {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Wird gelesen: \(model.importInProgress.joined(separator: ", "))") }
            }
            ForEach(model.importRecords.prefix(6)) { ImportRecordCard(record: $0) }
        }
    }

    private var finish: some View {
        let reviewCount = model.reviewQueue.count
        return VStack(alignment: .leading, spacing: 18) {
            Text("Alles bereit").font(.system(size: 32, weight: .bold))
            FlexRow(minItemWidth: 180) {
                KPI(title: "Konten", value: "\(model.accounts.filter { !$0.isArchived }.count)", icon: "building.columns")
                KPI(title: "Buchungen übernommen", value: "\(model.transactions.count)", icon: "list.bullet.rectangle")
                KPI(title: "Monatsbudget", value: Money.sum(BudgetEngine.activeLines(model.budgetLines, in: model.today.yearMonth).map(\.monthlyAmount)).compact, icon: "chart.bar.doc.horizontal")
                KPI(title: "Zu prüfen", value: "\(reviewCount)", warning: reviewCount > 0, icon: "checkmark.seal")
            }
            Text(reviewCount > 0
                 ? "\(reviewCount) Buchungen konnte die App nicht sicher einordnen. Bestätige sie in der Durchsicht – sie zählen erst danach. Die App lernt dabei für künftige Belege."
                 : "Alle Buchungen sind eingeordnet. Weitere Belege fügst du jederzeit unter „Belege einlesen“ oder per Drag & Drop ins Fenster ein.")
                .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Bausteine

    private func has(_ type: AccountType) -> Bool { model.accounts.contains { $0.type == type } }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = FileDialogs.importTypes
        if panel.runModal() == .OK { model.enqueueImport(panel.urls) }
    }

    private func stepTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 26, weight: .bold))
            Text(subtitle).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func infoTile(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Theme.brand)
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .card()
    }

    private func summaryBar(_ items: [(String, Money)]) -> some View {
        HStack(spacing: 28) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).font(.callout).foregroundStyle(.white.opacity(0.85))
                    Text(item.1.formatted()).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.white)
                }
            }
            Spacer()
        }
        .padding(18)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.39, blue: 0.36), Color(red: 0.03, green: 0.17, blue: 0.18)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func checklistRow(_ title: String, _ hint: String, done: Bool, required: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18)).foregroundStyle(done ? Theme.positive : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title + (required ? "" : "")).font(.callout.weight(.medium))
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if required && !done { Text("wichtig").font(.caption.weight(.semibold)).foregroundStyle(Theme.warning) }
        }
        .padding(.vertical, 3)
    }
}
