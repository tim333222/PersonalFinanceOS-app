import SwiftUI
import FinanceCore

/// Steuern: Prognose für den Wohnort (Standard Aarau) aus den Daten der App, Anteil jeder Einnahme,
/// 3a-Tipp und die eingelesenen E-Steuerauszüge. Alles wird lokal gerechnet.
struct TaxView: View {
    @Environment(AppModel.self) private var model
    @State private var year = LocalDate.today().year
    @State private var editingProfile = false

    var body: some View {
        let basis = model.taxBasis(year: year)
        let r = SwissTax.estimate(basis.input)
        let profile = model.settings.taxProfile
        let prepaid = profile.prepaid[String(year)] ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                PageHero(label: basis.isProjection ? "Geschätzte Steuern \(String(year)) (hochgerechnet)" : "Geschätzte Steuern \(String(year))",
                         value: Money(r.total, currency: model.base).formatted(fractionDigits: 0)) {
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        HeroChip("≈ \(Money(r.total / 12, currency: model.base).formatted(fractionDigits: 0)) pro Monat zurücklegen", "calendar", Theme.brand)
                        HeroChip("Grenzsteuersatz \(percent(SwissTax.marginalRate(basis.input)))", "chart.line.uptrend.xyaxis", .secondary)
                        HeroChip("\(profile.municipality) · \(profile.status == .single ? "alleinstehend" : "verheiratet")\(profile.children > 0 ? " · \(profile.children) Kind\(profile.children == 1 ? "" : "er")" : "")",
                                 "house", .secondary) { editingProfile = true }
                        if prepaid > 0 {
                            HeroChip("bezahlt \(Money(prepaid, currency: model.base).formatted(fractionDigits: 0)) · offen \(Money(r.total - prepaid, currency: model.base).formatted(fractionDigits: 0))", "checkmark.circle", Theme.positive)
                        }
                    }
                    SplitBar(items: [.init(id: "Kanton", value: r.cantonTax.doubleValue, color: Theme.brand),
                                     .init(id: "Gemeinde", value: r.municipalTax.doubleValue, color: Theme.brand.opacity(0.6)),
                                     .init(id: "Kirche", value: r.churchTax.doubleValue, color: Theme.gold),
                                     .init(id: "Bund", value: r.federalTax.doubleValue, color: Color.indigo.opacity(0.7)),
                                     .init(id: "Vermögen", value: r.wealthTax.doubleValue, color: Theme.gold.opacity(0.6))])
                        .padding(.top, 6)
                }
                if basis.isProjection {
                    let due = TaxForecast.reserveDue(total: r.total, month: model.today.month)
                    Banner(text: "Bis Ende \(YearMonth.germanMonthNames[model.today.month - 1]) sollten für \(String(year)) etwa \(Money(due, currency: model.base).formatted(fractionDigits: 0)) zurückgelegt sein. Die Prognose wird mit jeder neuen Einnahme genauer.",
                           icon: "lightbulb", tint: Theme.gold)
                }
                FlexRow(minItemWidth: 380) {
                    breakdown(r)
                    basisPanel(basis, r)
                }
                tipPanel(basis)
                incomesPanel
                statementsPanel
                Text("Schätzung mit den Tarifen von Kanton Aargau und Bund \(String(year)) und den Steuerfüssen \(profile.usesDefaultMunicipality ? "von Aarau" : "aus deinen Angaben") (Kanton \(fmt(r.rates.canton)) %, Gemeinde \(fmt(r.rates.municipality)) %, Kirche \(fmt(r.rates.church)) %). Massgebend ist die Veranlagung des Steueramts. Alles wird auf diesem Mac gerechnet.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .pageLayout()
        }
        .sheet(isPresented: $editingProfile) { TaxProfileEditor(year: year) }
    }

    private var header: some View {
        HStack {
            Picker("Steuerjahr", selection: $year) {
                ForEach([model.today.year - 1, model.today.year, model.today.year + 1], id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            Spacer()
            Button { editingProfile = true } label: { Label("Angaben & Steuerfüsse", systemImage: "slider.horizontal.3") }
        }
    }

    private func breakdown(_ r: SwissTax.Result) -> some View {
        Panel(title: "So setzt sich die Steuer zusammen", subtitle: "einfache Kantonssteuer \(Money(r.simpleIncomeTax, currency: model.base).formatted(fractionDigits: 0)) × Steuerfüsse") {
            VStack(spacing: 8) {
                row("Kanton Aargau (\(fmt(r.rates.canton)) %)", r.cantonTax)
                row("Gemeinde (\(fmt(r.rates.municipality)) %)", r.municipalTax)
                if r.churchTax > 0 { row("Kirche (\(fmt(r.rates.church)) %)", r.churchTax) }
                row("Direkte Bundessteuer", r.federalTax)
                row("Vermögenssteuer", r.wealthTax, note: r.taxableWealth > 0 ? "steuerbar \(Money(r.taxableWealth, currency: model.base).formatted(fractionDigits: 0))" : "unter dem Freibetrag")
                Divider()
                row("Total", r.total, bold: true)
                HStack {
                    Text("Steuerbares Einkommen").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Kanton \(Money(r.taxableIncomeCanton, currency: model.base).formatted(fractionDigits: 0)) · Bund \(Money(r.taxableIncomeFederal, currency: model.base).formatted(fractionDigits: 0))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }

    private func basisPanel(_ basis: AppModel.TaxBasis, _ r: SwissTax.Result) -> some View {
        Panel(title: "Grundlage", subtitle: basis.isProjection ? "Bisherige Buchungen plus Plan für die übrigen Monate" : "Gebuchte Werte des Jahres") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(basis.lines.enumerated()), id: \.offset) { _, line in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(line.label).font(.callout)
                            Spacer()
                            Text(line.value.formatted(fractionDigits: 0)).font(.callout.weight(.medium)).monospacedDigit()
                        }
                        Text(line.note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("Abzüge Kanton").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(r.deductions.enumerated()), id: \.offset) { _, d in
                    HStack {
                        Text(d.0).font(.caption)
                        Spacer()
                        Text("− " + Money(d.1, currency: model.base).formatted(fractionDigits: 0)).font(.caption).monospacedDigit()
                    }
                }
            }
        }
    }

    @ViewBuilder private func tipPanel(_ basis: AppModel.TaxBasis) -> some View {
        let o = TaxForecast.pillar3aOpportunity(basis.input)
        if o.room > 0, o.saving >= 50 {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled").font(.title2).foregroundStyle(Theme.positive)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Säule 3a: noch \(Money(o.room, currency: model.base).formatted(fractionDigits: 0)) möglich").font(.headline)
                    Text("Bis Ende \(String(basis.input.year)) einbezahlt spart das rund \(Money(o.saving, currency: model.base).formatted(fractionDigits: 0)) Steuern.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .card()
        }
    }

    private var incomesPanel: some View {
        let incomes = model.transactions.filter { $0.bookingDate.year == year && $0.amount.isPositive && $0.scope.isPerson
            && [TransactionKind.income, .dividendReceived, .loanInterestReceived].contains($0.kind) }
            .sorted { $0.bookingDate > $1.bookingDate }
        let rate = SwissTax.marginalRate(model.taxBasis(year: year).input)
        return Panel(title: "Steuer auf jeder Einnahme", subtitle: "Grenzsteuersatz \(percent(rate)) – so viel jeder zusätzlichen Einnahme geht ungefähr an Steuern") {
            if incomes.isEmpty {
                Text("Noch keine Einnahmen \(String(year)) gebucht.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(incomes.prefix(12)) { t in
                        HStack(spacing: 10) {
                            Text(t.bookingDate.swissFormatted).font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 74, alignment: .leading)
                            Text(t.counterparty.isEmpty ? t.purpose : t.counterparty).font(.callout).lineLimit(1)
                            Spacer()
                            Text(t.amount.formatted(fractionDigits: 0)).font(.callout).monospacedDigit()
                            Text("Steuer ≈ \(Money(t.amount.decimalValue * rate, currency: t.amount.currency).formatted(fractionDigits: 0))")
                                .font(.caption.weight(.medium)).foregroundStyle(Theme.warning).monospacedDigit().frame(width: 130, alignment: .trailing)
                        }
                    }
                    if incomes.count > 12 { Text("… und \(incomes.count - 12) weitere").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var statementsPanel: some View {
        let list = model.taxStatements.filter { $0.taxYear == year || $0.taxYear == year - 1 }
        return Panel(title: "E-Steuerauszüge", subtitle: "Aus den Barcodes der Bank gelesen und geprüft – für die Steuererklärung") {
            if list.isEmpty {
                Text("Noch kein E-Steuerauszug eingelesen. Den Auszug deiner Bank (z. B. Saxo: Posteingang, ab Februar) einfach unter „Belege einlesen“ hineinziehen.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(list) { rec in
                        if let t = rec.statement { TaxStatementCard(record: rec, statement: t) }
                    }
                }
            }
        }
    }

    private func row(_ label: String, _ value: Decimal, note: String? = nil, bold: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(bold ? .callout.weight(.bold) : .callout)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(Money(value, currency: model.base).formatted()).font(bold ? .callout.weight(.bold) : .callout).monospacedDigit()
        }
    }

    private func percent(_ d: Decimal) -> String { "\(MoneyFormat.string(d * 100, fractionDigits: 1)) %" }
    private func fmt(_ d: Decimal) -> String { MoneyFormat.string(d, fractionDigits: d == d.rounded0 ? 0 : 2) }
}

private extension Decimal {
    var rounded0: Decimal {
        var x = self
        var r = Decimal()
        NSDecimalRound(&r, &x, 0, .plain)
        return r
    }
}

/// Ein E-Steuerauszug: Werte für die Steuererklärung, Wertschriften und Abgleich.
struct TaxStatementCard: View {
    @Environment(AppModel.self) private var model
    let record: TaxStatementRecord
    let statement: TaxStatement
    @State private var expanded = false

    var body: some View {
        let t = statement
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "doc.text.magnifyingglass").foregroundStyle(Theme.brand)
                Text("\(t.institution) · Steuerjahr \(String(t.taxPeriod))").font(.headline)
                Spacer()
                Text(record.source).font(.caption).foregroundStyle(.secondary)
            }
            FlexRow(minItemWidth: 170) {
                KPI(title: "Steuerwert (Vermögen)", value: chf(t.totalTaxValue))
                KPI(title: "Erträge mit VST (A)", value: chf(t.totalGrossRevenueA))
                KPI(title: "Erträge ohne VST (B)", value: chf(t.totalGrossRevenueB))
                KPI(title: "Verrechnungssteuer zurück", value: chf(t.totalWithHoldingTaxClaim))
                if t.totalNonRecoverableTax > 0 { KPI(title: "Quellensteuer anrechenbar (DA-1)", value: chf(t.totalNonRecoverableTax)) }
                if t.totalAdditionalWithHoldingTaxUSA > 0 { KPI(title: "Rückbehalt USA", value: chf(t.totalAdditionalWithHoldingTaxUSA)) }
            }
            ForEach(record.comparison, id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(line.contains("weicht") || line.hasPrefix("•") ? Theme.warning : .secondary)
            }
            let warnings = TaxStatementCheck.check(t).filter { $0.level == .warning }
            if warnings.isEmpty {
                Label("In sich geprüft: Summen, Bestände und Verrechnungssteuer stimmen.", systemImage: "checkmark.seal.fill")
                    .font(.caption).foregroundStyle(Theme.positive)
            } else {
                WarningList(warnings: warnings.map(\.text))
            }
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(t.allSecurities.enumerated()), id: \.offset) { _, s in
                        let income = s.payments.reduce(Decimal(0)) { $0 + $1.gross }
                        HStack {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(s.name).font(.callout).lineLimit(1)
                                Text([s.isin, s.valorNumber.map { "Valor \($0)" }].compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(s.taxValue?.quantity.map { MoneyFormat.string($0, fractionDigits: 0) } ?? "–").font(.callout).monospacedDigit().frame(width: 60, alignment: .trailing)
                            Text(s.taxValue?.value.map(chf) ?? "nicht bestimmbar").font(.callout).monospacedDigit().frame(width: 110, alignment: .trailing)
                            Text(income > 0 ? "Ertrag \(chf(income))" : "").font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 120, alignment: .trailing)
                        }
                    }
                    ForEach(Array(t.bankAccounts.enumerated()), id: \.offset) { _, a in
                        HStack {
                            Text(a.name).font(.callout)
                            Text(a.iban ?? a.number ?? "").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text(a.taxValue?.value.map(chf) ?? "–").font(.callout).monospacedDigit()
                        }
                    }
                    if !t.expenses.isEmpty {
                        Text("Spesen: " + t.expenses.map { "\($0.name) \(chf($0.expenses))" }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("\(t.allSecurities.count) Wertschriften, \(t.bankAccounts.count) Konten").font(.callout)
            }
        }
        .padding(14)
        .background(Theme.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func chf(_ d: Decimal) -> String { Money(d, currency: "CHF").formatted() }
}

/// Angaben für die Steuerprognose: Wohnort, Zivilstand, Konfession, Abzüge, Steuerfüsse.
struct TaxProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let year: Int
    @State private var p = TaxProfile()
    @State private var rates = SwissTax.Rates(canton: 0, municipality: 0, church: 0)
    @State private var commute = Money.zero()
    @State private var other = Money.zero()
    @State private var prepaid = Money.zero()
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("Wohnort und Person") {
                    TextField("Gemeinde", text: $p.municipality)
                    LabeledContent("Kanton") { Text("Aargau (AG)").foregroundStyle(.secondary) }
                    Picker("Zivilstand", selection: $p.status) {
                        ForEach(SwissTax.CivilStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Stepper("Kinder: \(p.children)", value: $p.children, in: 0...9)
                    Picker("Kirchensteuer", selection: $p.confession) {
                        ForEach(SwissTax.Confession.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Pensionskasse (2. Säule) vorhanden", isOn: $p.hasPensionFund)
                }
                Section("Abzüge pro Jahr") {
                    LabeledContent("Fahrkosten Arbeitsweg") { MoneyField(title: "", money: $commute).frame(width: 140) }
                    Toggle("Auswärtige Verpflegung (Pauschale CHF 3'200)", isOn: $p.mealsAway)
                    LabeledContent("Weitere Abzüge") { MoneyField(title: "", money: $other).frame(width: 140) }
                    Text("Berufskosten (3 %, 2'000–4'000), Versicherungsabzug und Säule 3a rechnet die App selbst.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Steuerfüsse \(String(year)) in %") {
                    LabeledContent("Kanton (inkl. Zuschlag)") { DecimalField(title: "", value: $rates.canton, suffix: "%").frame(width: 120) }
                    LabeledContent("Gemeinde") { DecimalField(title: "", value: $rates.municipality, suffix: "%").frame(width: 120) }
                    LabeledContent("Kirche") { DecimalField(title: "", value: $rates.church, suffix: "%").frame(width: 120) }
                    Button("Werte für Aarau \(String(year)) verwenden") {
                        rates = SwissTax.defaultRates(year: year, confession: p.confession)
                    }
                    .buttonStyle(.link)
                    Text(year >= 2027 ? "Aarau 2027: Kanton 94 % + 3 % Zuschlag, Gemeinde 96 %. Ein allfälliger Finanzausgleichs-Zuschlag des Kantons war noch nicht bekannt." :
                            "Aarau 2026: Kanton 100 % + 3 % Zuschlag, Gemeinde 96 %; Kirche reformiert 15 %, katholisch 19 %, christkatholisch 25 %.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Bereits bezahlt \(String(year))") {
                    LabeledContent("Vorauszahlungen / Raten") { MoneyField(title: "", money: $prepaid).frame(width: 140) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    var profile = p
                    profile.commutePerYear = commute.decimalValue
                    profile.otherDeductions = other.decimalValue
                    profile.prepaid[String(year)] = prepaid.decimalValue
                    let standard = SwissTax.defaultRates(year: year, confession: profile.confession)
                    if rates == standard || !profile.usesDefaultMunicipality && rates.total == 0 { profile.rateOverrides.removeValue(forKey: String(year)) }
                    else { profile.rateOverrides[String(year)] = rates }
                    model.saveTaxProfile(profile)
                    dismiss()
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 700)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            p = model.settings.taxProfile
            rates = p.rates(year: year)
            commute = Money(p.commutePerYear, currency: model.base)
            other = Money(p.otherDeductions, currency: model.base)
            prepaid = Money(p.prepaid[String(year)] ?? 0, currency: model.base)
        }
        .onChange(of: p.confession) { _, c in
            // Kirchensteuerfuss folgt der Konfession, solange die Aarauer Werte gelten
            if p.usesDefaultMunicipality { rates.church = SwissTax.defaultRates(year: year, confession: c).church }
        }
    }
}
