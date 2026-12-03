import SwiftUI
import FinanceCore

extension AppModel {
    /// Buchung aufteilen (oder Aufteilung aufheben mit `nil`). Die Teile zählen im Budget je für sich;
    /// Kontostand und Originaldaten bleiben unverändert. Keine Regel lernen – eine Sammelzahlung ist kein Muster.
    func applySplit(_ t: Transaction, splits: [TransactionSplit]?) {
        guard let repo else { return }
        var u = t
        if let splits, TransactionSplitter.validate(t, splits: splits) == nil {
            u.splits = splits
            // Für Listen: Art und Kategorie des grössten Teils; die Auswertungen rechnen mit den Teilen.
            let largest = splits.max { $0.amount.magnitude < $1.amount.magnitude }
            u.kind = largest?.kind ?? t.kind
            u.categoryID = largest?.categoryID
            u.reviewStatus = .confirmed
            u.confidence = .high
            u.openQuestions = []
        } else {
            u.splits = nil
        }
        let reason = u.splits == nil ? "Aufteilung aufgehoben"
            : "Aufgeteilt in \(splits?.count ?? 0) Teile: " + (splits ?? []).map { "\(categoryName($0.categoryID)) \($0.amount.magnitude.formatted())" }.joined(separator: ", ")
        do {
            try repo.updateTransaction(u, reason: reason)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }
}

/// Eine Buchung auf mehrere Kategorien verteilen – z. B. eine E-Banking-Sammelzahlung (Miete, Krankenkasse, Steuern an einem Tag).
struct SplitSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let transaction: Transaction

    struct Row: Identifiable {
        let id: UUID
        var amount: Money   // immer positiv in der Eingabe
        var kind: TransactionKind
        var categoryID: String?
        var note: String
        var refresh = UUID()
    }
    @State private var rows: [Row] = []

    private var sign: Int64 { transaction.amount.isNegative ? -1 : 1 }
    private var currency: String { transaction.amount.currency }
    private var splits: [TransactionSplit] {
        rows.map { TransactionSplit(id: $0.id, amount: Money(minorUnits: $0.amount.minorUnits * sign, currency: currency),
                                    kind: $0.kind, categoryID: $0.categoryID, note: $0.note.trimmingCharacters(in: .whitespaces)) }
    }
    private var rest: Money { TransactionSplitter.remainder(of: transaction, splits: splits).magnitude }
    private var problem: String? {
        if let p = TransactionSplitter.validate(transaction, splits: splits) { return p }
        if rows.contains(where: { needsCategory($0.kind) && $0.categoryID == nil }) { return "Bitte für jeden Teil eine Kategorie wählen." }
        return nil
    }
    private var kinds: [TransactionKind] {
        transaction.amount.isNegative
            ? [.expense, .pillar3aContribution, .investmentTransfer, .internalTransfer, .tax, .personalAdvance]
            : [.income, .refund, .internalTransfer, .personalAdvanceRepaid]
    }

    private func needsCategory(_ k: TransactionKind) -> Bool { [.expense, .income, .refund, .tax].contains(k) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Buchung aufteilen").font(.title2.bold())
                Text("\(transaction.displayText) · \(transaction.bookingDate.swissFormatted) · \(transaction.amount.magnitude.formatted())")
                    .foregroundStyle(.secondary).lineLimit(2)
                Text("Für Sammelzahlungen (z. B. mehrere E-Banking-Zahlungen an einem Tag) oder Einkäufe mit verschiedenen Kategorien. Jeder Teil zählt im Budget für sich; der Kontostand bleibt gleich.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
            Divider()
            ScrollView {
                VStack(spacing: 8) {
                    ForEach($rows) { $row in
                        HStack(spacing: 10) {
                            MoneyField(title: "Betrag", money: $row.amount).frame(width: 140).id(row.refresh)
                            Picker("", selection: $row.kind) {
                                ForEach(kinds, id: \.self) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().frame(width: 170)
                            if needsCategory(row.kind) {
                                CategoryPicker(title: "", categories: model.categories.filter { $0.isIncome == (row.kind == .income) || row.kind == .refund },
                                               selection: $row.categoryID, noneLabel: "Kategorie wählen …")
                                    .labelsHidden().frame(width: 220)
                            } else {
                                Text("zählt nicht als Ausgabe").font(.caption).foregroundStyle(.secondary).frame(width: 220, alignment: .leading)
                            }
                            TextField("Notiz (z. B. Miete Dezember)", text: $row.note).textFieldStyle(.roundedBorder)
                            Button { rows.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).disabled(rows.count <= 2).help("Teil entfernen")
                        }
                    }
                    HStack {
                        Button { addRow() } label: { Label("Teil hinzufügen", systemImage: "plus.circle") }
                        if !rest.isZero, let last = rows.indices.last {
                            Button("Rest \(rest.formatted()) in letzten Teil") {
                                let current = splits
                                let missing = TransactionSplitter.remainder(of: transaction, splits: current)
                                rows[last].amount = Money(minorUnits: rows[last].amount.minorUnits + missing.minorUnits * sign, currency: currency)
                                rows[last].refresh = UUID()
                            }
                        }
                        Spacer()
                    }
                    .buttonStyle(.link)
                    .padding(.top, 4)
                }
                .padding(22)
            }
            Divider()
            HStack(spacing: 12) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning)
                } else {
                    Label("Teile ergeben genau \(transaction.amount.magnitude.formatted())", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(Theme.positive)
                }
                Spacer()
                if transaction.splits != nil {
                    Button("Aufteilung aufheben", role: .destructive) { model.applySplit(transaction, splits: nil); dismiss() }
                }
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aufteilen") { model.applySplit(transaction, splits: splits); dismiss() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(problem != nil)
            }
            .padding(14)
        }
        .frame(width: 900, height: 520)
        .onAppear(perform: load)
    }

    private func load() {
        let source = transaction.splits ?? TransactionSplitter.evenParts(of: transaction, count: 2,
                                                                          kind: transaction.amount.isNegative ? .expense : .income)
        rows = source.enumerated().map { i, s in
            Row(id: s.id, amount: s.amount.magnitude, kind: s.kind,
                categoryID: s.categoryID ?? (i == 0 && transaction.splits == nil ? transaction.categoryID : nil), note: s.note)
        }
    }

    private func addRow() {
        rows.append(Row(id: UUID(), amount: rest, kind: transaction.amount.isNegative ? .expense : .income, categoryID: nil, note: ""))
    }
}
