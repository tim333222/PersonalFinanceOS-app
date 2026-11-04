import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Charts
import FinanceCore
import FinanceStore

struct CompanyView: View {
    @Environment(AppModel.self) private var model
    @State private var editingCompany: CompanyProfile?
    @State private var editingStatement: CompanyStatement?
    @State private var showValuation = false

    var body: some View {
        Group {
            if let company = model.primaryCompany {
                content(company)
            } else {
                ContentUnavailableView {
                    Label("Noch keine GmbH erfasst", systemImage: "briefcase")
                } description: {
                    Text("Die GmbH wird separat geführt. Darlehen zwischen dir und der GmbH werden privat als Forderung und in der GmbH als Verbindlichkeit gezeigt – konsolidiert ohne Doppelzählung.")
                } actions: {
                    Button("GmbH erfassen") { editingCompany = CompanyProfile(name: "") }
                }
            }
        }
        .sheet(item: $editingCompany) { CompanyEditor(company: $0) }
        .sheet(item: $editingStatement) { st in StatementSheet(statement: st) }
        .sheet(isPresented: $showValuation) { ValuationEditor() }
    }

    private func content(_ company: CompanyProfile) -> some View {
        let statements = model.statements.filter { $0.companyID == company.id }
        let companyNW = model.companyNetWorth()
        let personal = model.personalNetWorth(at: model.today)
        let consolidated = model.consolidated(at: model.today)
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(company.name).font(.title2.bold())
                        Text("\(company.legalForm) · Beteiligung \(MoneyFormat.string(company.ownershipPercent, fractionDigits: 0)) %").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Bearbeiten …") { editingCompany = company }
                    Button("Abschluss manuell erfassen …") {
                        let y = model.today.year - 1
                        editingStatement = CompanyStatement(companyID: company.id, periodStart: LocalDate(year: y, month: 1, day: 1)!,
                                                            periodEnd: LocalDate(year: y, month: 12, day: 31)!)
                    }
                    Button("Abschluss importieren") { model.selection = .importDocs }
                }
                if let c = companyNW {
                    let st = c.statement
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        KPI(title: "Flüssige Mittel", value: st.cash.compact, detail: "per \(st.periodEnd.swissFormatted)\(st.isInterim ? " (Zwischenabschluss)" : "")")
                        KPI(title: "Forderungen", value: st.receivables.compact)
                        KPI(title: "Anlagevermögen", value: st.fixedAssets.compact)
                        KPI(title: "Eigenkapital (Buchwert)", value: c.bookEquity.compact, warning: c.bookEquity.isNegative)
                        KPI(title: "Fremdkapital Dritte", value: c.liabilitiesThirdParty.compact)
                        KPI(title: "Schuld gegenüber dir", value: c.shareholderLoansPerStatement.compact,
                            detail: "Register: \(c.shareholderLoansPerRegister.compact)", warning: c.shareholderLoansPerStatement != c.shareholderLoansPerRegister)
                        KPI(title: "Umsatz", value: st.revenue.compact, detail: "Betriebsergebnis \(st.operatingResult.compact)")
                        KPI(title: "Jahresergebnis", value: st.netIncome.compact, warning: st.netIncome.isNegative)
                    }
                    WarningList(warnings: c.warnings)
                } else {
                    Text("Noch kein Abschluss erfasst.").foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: Theme.gap) {
                    Panel(title: "Beteiligungswert", subtitle: "Separat ausgewiesen, nie automatisch im privaten Nettovermögen") {
                        if let v = personal.participationValue {
                            HStack {
                                Text(personal.participationMethod?.label ?? "")
                                Spacer()
                                MoneyText(money: v).bold()
                            }
                            if personal.participationIsEstimate {
                                Label("Schätzung – kein verbindlicher steuerlicher oder rechtlicher Wert.", systemImage: "info.circle").foregroundStyle(Theme.warning)
                            }
                        }
                        Picker("Bevorzugte Methode", selection: Binding(get: { model.settings.preferredValuationMethod }, set: { m in
                            var s = model.settings; s.preferredValuationMethod = m; model.saveSettings(s)
                        })) {
                            ForEach(ValuationMethod.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        ForEach(model.valuations.filter { $0.companyID == company.id }.reversed()) { v in
                            HStack {
                                Text(v.date.swissFormatted).monospacedDigit()
                                Text(v.method.label).font(.caption)
                                if v.isEstimate { Text("Schätzung").font(.caption2).foregroundStyle(Theme.warning) }
                                Spacer()
                                MoneyText(money: v.value)
                                Button(role: .destructive) { model.delete(v, reason: "Bewertung entfernt") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                            }
                            if !v.rationale.isEmpty { Text(v.rationale).font(.caption).foregroundStyle(.secondary) }
                        }
                        Button("Bewertung erfassen …") { showValuation = true }
                    }
                    Panel(title: "Privat und GmbH zusammen", subtitle: "Konsolidiert, Gesellschafterdarlehen eliminiert") {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            GridRow { Text("Privates Nettovermögen").foregroundStyle(.secondary); MoneyText(money: personal.netWorth) }
                            GridRow { Text("davon Forderung gegenüber GmbH").foregroundStyle(.secondary); MoneyText(money: personal.receivablesFromCompany) }
                            GridRow { Text("Eliminiert").foregroundStyle(.secondary); MoneyText(money: -consolidated.eliminatedIntercompany) }
                            GridRow { Text("Aktiven konsolidiert").foregroundStyle(.secondary); MoneyText(money: consolidated.grossAssets) }
                            GridRow { Text("Schulden konsolidiert").foregroundStyle(.secondary); MoneyText(money: -consolidated.grossLiabilities) }
                            Divider()
                            GridRow { Text("Konsolidiertes Nettovermögen").bold(); MoneyText(money: consolidated.netWorth).bold() }
                        }
                        Text(consolidated.explanation).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if statements.count >= 2 {
                    Panel(title: "Entwicklung der GmbH") {
                        Chart {
                            ForEach(statements) { st in
                                LineMark(x: .value("Stichtag", st.periodEnd.date()), y: .value("CHF", st.computedEquity.doubleValue)).foregroundStyle(by: .value("Grösse", "Eigenkapital"))
                                LineMark(x: .value("Stichtag", st.periodEnd.date()), y: .value("CHF", st.revenue.doubleValue)).foregroundStyle(by: .value("Grösse", "Umsatz"))
                                LineMark(x: .value("Stichtag", st.periodEnd.date()), y: .value("CHF", st.netIncome.doubleValue)).foregroundStyle(by: .value("Grösse", "Jahresergebnis"))
                            }
                        }
            .chartForegroundStyleScale(range: Theme.chart)
                        .frame(height: 220)
                    }
                }
                Panel(title: "Abschlüsse") {
                    ForEach(statements.reversed()) { st in
                        HStack {
                            Text("\(st.periodStart.swissFormatted)–\(st.periodEnd.swissFormatted)").monospacedDigit()
                            if st.isInterim { Text("Zwischenabschluss").font(.caption).foregroundStyle(.secondary) }
                            if let doc = model.document(st.documentID) { Text(doc.fileName).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text("EK \(st.computedEquity.compact)").monospacedDigit()
                            Button("Bearbeiten") { editingStatement = st }
                            Button(role: .destructive) { model.delete(st, reason: "Abschluss entfernt") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                    }
                }
                let year = model.today.year
                let companyMonths = YearMonth.range(YearMonth(year, 1), model.today.yearMonth).map { model.monthSummary($0, scope: .company(company.id)) }
                Panel(title: "Buchungen auf GmbH-Konten \(String(year))", subtitle: "Aus importierten GmbH-Kontoauszügen") {
                    HStack {
                        KPI(title: "Ertrag", value: Money.sum(companyMonths.map(\.incomeEconomic), currency: model.base).compact)
                        KPI(title: "Aufwand", value: Money.sum(companyMonths.map(\.expensesEconomic), currency: model.base).compact)
                    }
                }
            }
            .pageLayout()
        }
    }
}

struct StatementSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var statement: CompanyStatement

    var body: some View {
        VStack {
            CompanyStatementForm(statement: $statement)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") { model.commitCompanyStatement(nil, statement: statement); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding().frame(width: 600, height: 720)
    }
}

struct CompanyEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var company: CompanyProfile
    @State private var keywords = ""

    var body: some View {
        Form {
            TextField("Name", text: $company.name)
            TextField("Rechtsform", text: $company.legalForm)
            DecimalField(title: "Beteiligung", value: $company.ownershipPercent, suffix: "%")
            TextField("Erkennungsbegriffe für Zahlungen (Komma-getrennt)", text: $keywords)
            Text("Zahlungen mit diesen Begriffen werden als Geldfluss zwischen dir und der GmbH erkannt und immer im Review-Center nachgefragt.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    var c = company
                    c.matchKeywords = keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    model.save(c, reason: "GmbH gespeichert")
                    dismiss()
                }.disabled(company.name.isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 520).padding()
        .onAppear { keywords = company.matchKeywords.joined(separator: ", ") }
    }
}

struct ValuationEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var method: ValuationMethod = .manualEstimate
    @State private var date = LocalDate.today()
    @State private var value = Money.zero()
    @State private var multiple: Decimal = 5
    @State private var rationale = ""
    @State private var key = UUID()

    var body: some View {
        let netIncome = model.latestStatement()?.netIncome ?? .zero()
        Form {
            Picker("Methode", selection: $method) {
                ForEach(ValuationMethod.allCases.filter { $0 != .bookValue }, id: \.self) { Text($0.label).tag($0) }
            }
            LocalDatePicker(title: "Bewertungsstichtag", date: $date)
            if method == .earningsMultiple {
                DecimalField(title: "Multiplikator auf Jahresgewinn", value: $multiple, suffix: "×")
                Button("Berechnen: \(netIncome.formatted()) × Multiplikator") { value = netIncome.multiplied(by: multiple); key = UUID() }
            }
            MoneyField(title: "Wert (100 %)", money: $value).id(key)
            TextField("Begründung / Annahmen", text: $rationale, axis: .vertical)
            Label("Wird als Schätzung gekennzeichnet und nur separat ausgewiesen.", systemImage: "info.circle").font(.caption)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    guard let company = model.primaryCompany else { return }
                    model.save(CompanyValuation(companyID: company.id, date: date, method: method, value: value,
                                                multiple: method == .earningsMultiple ? multiple : nil, rationale: rationale), reason: "Bewertung erfasst")
                    dismiss()
                }.disabled(value.isZero)
            }
        }
        .formStyle(.grouped).frame(width: 520).padding()
    }
}
