import SwiftUI
import UniformTypeIdentifiers
import AppKit
import FinanceCore
import FinanceStore

struct LoansView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Loan?
    @State private var eventFor: Loan?

    func partyName(_ e: EntityRef, external: String) -> String {
        switch e {
        case .person: return external.isEmpty ? "Ich" : external
        case .company(let id): return model.companies.first { $0.id == id }?.name ?? "GmbH"
        }
    }

    var body: some View {
        let positions = model.loanPositions(at: model.today)
        let receivables = positions.filter { $0.loan.creditor.isPerson }
        let payables = positions.filter { $0.loan.debtor.isPerson && $0.loan.externalPartyName.isEmpty && !$0.loan.creditor.isPerson }
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                FlexRow(minItemWidth: 180) {
                    KPI(title: "Offene Forderungen", value: sum(receivables.map(\.outstanding)).compact, detail: "\(receivables.count) Darlehen")
                    KPI(title: "davon gegenüber GmbH", value: sum(receivables.filter { $0.loan.debtor.companyID != nil }.map(\.outstanding)).compact)
                    KPI(title: "Eigene Darlehensschulden", value: sum(payables.map(\.outstanding)).compact)
                    KPI(title: "Aufgelaufene Zinsen (Schätzung)", value: sum(positions.map(\.accruedInterestEstimate)).compact, detail: "30/360, nicht bezahlt")
                }
                HStack {
                    Spacer()
                    Button("Darlehen / Schuldschein erfassen …") {
                        let company = model.primaryCompany
                        editing = Loan(name: "", creditor: .person, debtor: company.map { .company($0.id) } ?? .person,
                                       principal: .zero(model.base), disbursementDate: model.today)
                    }
                }
                if positions.isEmpty {
                    ContentUnavailableView("Keine Darlehen erfasst", systemImage: "doc.text",
                                           description: Text("Schuldscheine zwischen dir und deiner GmbH hier erfassen. Zahlungen in der Durchsicht einem Darlehen zuordnen – Auszahlung, Tilgung und Zinsen werden dann automatisch fortgeschrieben."))
                }
                ForEach(positions, id: \.loan.id) { p in
                    Panel(title: p.loan.name, subtitle: "\(partyName(p.loan.creditor, external: "")) → \(partyName(p.loan.debtor, external: p.loan.externalPartyName)) · \(MoneyFormat.string(p.loan.interestRatePercent)) % p.a.\(p.loan.maturityDate.map { " · fällig \($0.swissFormatted)" } ?? "")") {
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                            GridRow { Text("Ursprünglich").foregroundStyle(.secondary); MoneyText(money: p.loan.principal); Text("Auszahlung").foregroundStyle(.secondary); Text(p.loan.disbursementDate.swissFormatted) }
                            GridRow { Text("Ausbezahlt").foregroundStyle(.secondary); MoneyText(money: p.disbursed); Text("Getilgt").foregroundStyle(.secondary); MoneyText(money: p.repaid) }
                            GridRow { Text("Restbetrag").bold(); MoneyText(money: p.outstanding).bold(); Text("Zinsen bezahlt").foregroundStyle(.secondary); MoneyText(money: p.interestPaid) }
                            GridRow { Text("Zins aufgelaufen (Schätzung)").foregroundStyle(.secondary); MoneyText(money: p.accruedInterestEstimate)
                                      Text("Nächster Termin").foregroundStyle(.secondary)
                                      Text(p.nextScheduled.map { "\($0.dueDate.swissFormatted): \($0.amount.formatted())" } ?? "–") }
                        }
                        if !p.overdueScheduled.isEmpty {
                            Label("Überfällig: " + p.overdueScheduled.map { "\($0.dueDate.swissFormatted) \($0.amount.formatted())" }.joined(separator: ", "),
                                  systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        }
                        let events = model.loanEvents.filter { $0.loanID == p.loan.id }
                        if !events.isEmpty {
                            DisclosureGroup("Zahlungen (\(events.count))") {
                                ForEach(events) { e in
                                    HStack {
                                        Text(e.date.swissFormatted).monospacedDigit()
                                        Text(e.type.label)
                                        if e.transactionID != nil { Image(systemName: "link").help("Mit Buchung verknüpft") }
                                        Text(e.note).font(.caption).foregroundStyle(.secondary)
                                        Spacer()
                                        MoneyText(money: e.amount)
                                        Button(role: .destructive) { model.delete(e, reason: "Darlehensereignis entfernt") } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                                    }
                                }
                            }
                        }
                        HStack {
                            if let doc = model.document(p.loan.documentID) {
                                Button("Schuldschein öffnen") { if let url = model.documentURL(doc) { NSWorkspace.shared.open(url) } }
                            }
                            Spacer()
                            Button("Zahlung erfassen …") { eventFor = p.loan }
                            Button("Bearbeiten …") { editing = p.loan }
                        }
                    }
                }
            }
            .pageLayout()
        }
        .sheet(item: $editing) { LoanEditor(loan: $0) }
        .sheet(item: $eventFor) { LoanEventEditor(loan: $0) }
    }

    private func sum(_ values: [Money]) -> Money {
        values.reduce(MoneyAccumulator(converter: model.converter)) { var a = $0; a.add($1); return a }.total
    }
}

struct LoanEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var loan: Loan
    @State private var newDue = LocalDate.today()
    @State private var newAmount = Money.zero()
    @State private var newIsInterest = false

    var parties: [(String, EntityRef)] {
        [("Ich (privat)", EntityRef.person)] + model.companies.map { ("GmbH: \($0.name)", EntityRef.company($0.id)) }
    }

    var body: some View {
        Form {
            TextField("Bezeichnung (z. B. Schuldschein 2026)", text: $loan.name)
            Picker("Gläubiger", selection: $loan.creditor) { ForEach(parties, id: \.1) { Text($0.0).tag($0.1) } }
            Picker("Schuldner", selection: $loan.debtor) { ForEach(parties, id: \.1) { Text($0.0).tag($0.1) } }
            TextField("Externe Gegenpartei (falls weder ich noch GmbH)", text: $loan.externalPartyName)
            MoneyField(title: "Darlehensbetrag", money: $loan.principal)
            LocalDatePicker(title: "Auszahlungsdatum", date: $loan.disbursementDate)
            DecimalField(title: "Zinssatz", value: $loan.interestRatePercent, suffix: "% p.a.")
            OptionalLocalDatePicker(title: "Laufzeit bis", date: $loan.maturityDate)
            Toggle("Schuldschein", isOn: $loan.isPromissoryNote)
            Picker("Dokument", selection: $loan.documentID) {
                Text("Keines").tag(UUID?.none)
                ForEach(model.documents) { Text($0.fileName).tag(UUID?.some($0.id)) }
            }
            Section("Rückzahlungs- und Zinstermine") {
                ForEach(loan.schedule) { item in
                    HStack {
                        Text(item.dueDate.swissFormatted)
                        Text(item.isInterest ? "Zins" : "Tilgung")
                        Spacer()
                        MoneyText(money: item.amount)
                        Button(role: .destructive) { loan.schedule.removeAll { $0.id == item.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    LocalDatePicker(title: "Termin", date: $newDue)
                    MoneyField(title: "Betrag", money: $newAmount).frame(width: 160)
                    Toggle("Zins", isOn: $newIsInterest)
                    Button("Hinzufügen") {
                        loan.schedule.append(ScheduledRepayment(dueDate: newDue, amount: newAmount, isInterest: newIsInterest))
                        loan.schedule.sort { $0.dueDate < $1.dueDate }
                    }.disabled(newAmount.isZero)
                }
            }
            TextField("Notizen", text: $loan.notes, axis: .vertical)
            HStack {
                Button("Abbrechen") { dismiss() }
                if model.loans.contains(where: { $0.id == loan.id }) {
                    Button("Löschen", role: .destructive) { model.delete(loan, reason: "Darlehen gelöscht"); dismiss() }
                }
                Spacer()
                Button("Speichern") { model.save(loan, reason: "Darlehen gespeichert"); dismiss() }
                    .disabled(loan.name.isEmpty || loan.principal.isZero || loan.creditor == loan.debtor && loan.externalPartyName.isEmpty)
            }
        }
        .formStyle(.grouped).frame(width: 620, height: 720).padding()
    }
}

struct LoanEventEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let loan: Loan
    @State private var type: LoanEventType = .repayment
    @State private var date = LocalDate.today()
    @State private var amount = Money.zero()
    @State private var scheduleID: UUID?
    @State private var note = ""

    var body: some View {
        Form {
            Picker("Art", selection: $type) { ForEach(LoanEventType.allCases, id: \.self) { Text($0.label).tag($0) } }
            LocalDatePicker(title: "Datum", date: $date)
            MoneyField(title: "Betrag", money: $amount)
            Picker("Erfüllt Termin", selection: $scheduleID) {
                Text("Keinen").tag(UUID?.none)
                ForEach(loan.schedule) { Text("\($0.dueDate.swissFormatted) \($0.amount.formatted())").tag(UUID?.some($0.id)) }
            }
            TextField("Notiz", text: $note)
            Text("Tipp: Zahlungen aus Kontoauszügen besser in der Durchsicht dem Darlehen zuordnen – dann ist die Buchung verknüpft.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Abbrechen") { dismiss() }
                Spacer()
                Button("Speichern") {
                    model.save(LoanEvent(loanID: loan.id, date: date, type: type, amount: Money(minorUnits: amount.minorUnits, currency: loan.principal.currency),
                                         scheduledRepaymentID: scheduleID, note: note), reason: "Darlehensereignis erfasst")
                    dismiss()
                }.disabled(amount.isZero)
            }
        }
        .formStyle(.grouped).frame(width: 480).padding()
    }
}
