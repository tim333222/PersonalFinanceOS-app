import SwiftUI
import AppKit
import FinanceCore
import FinanceStore

/// Selbsttest der Einrichtung mit eigenen Konten (Wegwerf-Datenbank, erfundene Testdaten – nie die echte Datenbank).
/// Prüft Ende-zu-Ende: Konten anlegen → Auszüge einlesen → richtiges Konto, Umbuchungen erkannt.
extension UISelfTest {

    static func setupScenario(snapshotFolder: URL) async -> (lines: [String], failures: Int) {
        var lines: [String] = []
        var failures = 0
        func check(_ ok: Bool, _ text: String) {
            if !ok { failures += 1 }
            lines.append("\(ok ? "OK    " : "FEHLER") \(text)")
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pfos-setup-\(UUID().uuidString)")
        let root = fm.temporaryDirectory.appendingPathComponent("pfos-setup-db-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let repo = try? FinanceRepository(rootDirectory: root) else { return (["FEHLER: Datenbank"], 1) }
        defer { repo.db.close(); try? fm.removeItem(at: root); try? fm.removeItem(at: dir) }
        try? repo.seedDefaultsIfNeeded()
        let model = AppModel(repository: repo)
        var st = model.settings
        st.marketDataEnabled = false
        st.aiImportEnabled = false
        st.ownerName = "Tim Muster"
        st.onboardingCompleted = false
        var profile = st.setupProfile ?? SetupProfile()
        profile.step = 1
        st.setupProfile = profile
        try? repo.save(st)
        model.reload()

        // 1. Eigene Konten anlegen (wie in der Einrichtung)
        var d1 = AccountDraft(type: .checking, bank: "UBS")
        d1.iban = "CH93 0076 2011 6238 5295 7"
        let privat = model.saveOwnAccount(d1)
        let spar = model.saveOwnAccount(AccountDraft(type: .savings, bank: "UBS"))
        var d3 = AccountDraft(type: .creditCard, bank: "Viseca", name: "Visa Gold")
        d3.cardLast4 = "1111"
        d3.nameEdited = true
        let gold = model.saveOwnAccount(d3)
        var d4 = AccountDraft(type: .creditCard, bank: "Viseca", name: "Mastercard Silber")
        d4.cardLast4 = "2222"
        d4.nameEdited = true
        let silber = model.saveOwnAccount(d4)
        let saxo = model.saveOwnAccount(AccountDraft(type: .brokerage, bank: "Saxo"))
        check(model.accounts.count == 5, "5 eigene Konten angelegt (\(model.accounts.map(\.name).joined(separator: ", ")))")
        check(privat?.name == "UBS Privatkonto" && spar?.name == "UBS Sparkonto" && saxo?.name == "Saxo Depot", "Namensvorschläge aus Bank + Kontoart")
        let instNames = model.institutions.map { TextNormalizer.normalize($0.name) }
        check(Set(instNames).count == instNames.count && ["UBS", "VISECA", "SAXO"].allSatisfy(instNames.contains),
              "Institute UBS, Viseca, Saxo je einmal (\(model.institutions.map(\.name).joined(separator: ", ")))")

        // Testbilder der Einrichtung
        let size = NSSize(width: 1120, height: 900)
        try? SnapshotRenderer.capture(SetupWizardView(initialStep: 0).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                      size: size, appearance: .aqua)?
            .write(to: snapshotFolder.appendingPathComponent("einrichtung-willkommen.png"))
        try? SnapshotRenderer.capture(SetupWizardView(initialStep: 1).environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                      size: size, appearance: .aqua)?
            .write(to: snapshotFolder.appendingPathComponent("einrichtung-konten.png"))
        var formDraft = AccountDraft(type: .creditCard, bank: "Swisscard")
        formDraft.cardLast4 = "1004"
        formDraft.name = formDraft.suggestedName
        try? SnapshotRenderer.capture(AccountDraftForm(draft: .constant(formDraft), onSave: {}, onCancel: {})
                                        .padding(24).frame(width: 860).background(Theme.page)
                                        .environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                      size: NSSize(width: 860, height: 560), appearance: .aqua)?
            .write(to: snapshotFolder.appendingPathComponent("einrichtung-konto-formular.png"))

        // 2. Privatkonto-Auszug (mit IBAN): Umbuchung aufs Sparkonto, Kartenabrechnung, Geld an sich selbst
        let privatFile = dir.appendingPathComponent("UBS_Privatkonto_November.txt")
        try? """
        UBS Switzerland AG
        Kontoauszug 01.11.2026 - 30.11.2026
        IBAN CH93 0076 2011 6238 5295 7
        Saldovortrag 5'000.00
        02.11.2026 Lohn November Arbeitgeber AG 4'800.00 9'800.00
        03.11.2026 Kontoübertrag auf Sparkonto 1'000.00 8'800.00
        20.11.2026 Viseca Card Services Rechnung Karte XXXX 1111 812.40 7'987.60
        22.11.2026 TWINT Senden an Tim Muster 300.00 7'687.60
        Schlusssaldo 7'687.60
        """.write(to: privatFile, atomically: true, encoding: .utf8)
        await model.autoImport([privatFile], refreshMarket: false)
        let r1 = model.importRecords.first { $0.fileName == "UBS_Privatkonto_November.txt" }
        check(r1?.accountID == privat?.id, "Privatkonto-Auszug → „UBS Privatkonto“ (\(r1?.accountID.flatMap { model.account($0)?.name } ?? "–"))")
        func find(_ s: String) -> Transaction? { model.transactions.first { $0.displayText.contains(s) } }
        let toSaving = find("Sparkonto")
        check(toSaving?.kind == .internalTransfer && toSaving?.linkedAccountID == spar?.id,
              "„Kontoübertrag auf Sparkonto“ → Umbuchung aufs Sparkonto (\(toSaving?.kind.label ?? "–"))")
        let card = find("Viseca")
        check(card?.kind == .creditCardSettlement && card?.linkedAccountID == gold?.id,
              "Viseca-Abbuchung Karte ··1111 → Kreditkarte „Visa Gold“, nicht „Mastercard Silber“ (\(card?.linkedAccountID.flatMap { model.account($0)?.name } ?? "keine Karte"))")
        let toSelf = find("Tim Muster")
        check(toSelf?.kind == .internalTransfer, "TWINT an Tim Muster (eigener Name) → Umbuchung, keine Ausgabe (\(toSelf?.kind.label ?? "–"))")
        let salary = find("Lohn")
        check(salary?.kind == .income, "Lohn bleibt Einnahme (\(salary?.kind.label ?? "–"))")

        // 3. Sparkonto-Auszug ohne IBAN: Zuordnung über den Kontonamen im Kopf, nicht über „vom Privatkonto“ in den Buchungen
        let sparFile = dir.appendingPathComponent("UBS_Sparkonto_November.txt")
        try? """
        UBS Switzerland AG
        Kontoauszug Sparkonto 01.11.2026 - 30.11.2026
        Saldovortrag 10'000.00
        03.11.2026 Kontoübertrag vom Privatkonto 1'000.00 11'000.00
        30.11.2026 Zinsgutschrift 2.50 11'002.50
        Schlusssaldo 11'002.50
        """.write(to: sparFile, atomically: true, encoding: .utf8)
        await model.autoImport([sparFile], refreshMarket: false)
        let r2 = model.importRecords.first { $0.fileName == "UBS_Sparkonto_November.txt" }
        check(r2?.accountID == spar?.id, "Sparkonto-Auszug ohne IBAN → „UBS Sparkonto“ (\(r2?.accountID.flatMap { model.account($0)?.name } ?? "–"))")
        check(model.accounts.count == 5, "Kein zusätzliches Konto angelegt (\(model.accounts.count))")
        let fromPrivat = model.transactions.first { $0.accountID == spar?.id && $0.displayText.contains("Privatkonto") }
        check(fromPrivat?.kind == .internalTransfer, "„Kontoübertrag vom Privatkonto“ → Umbuchung (\(fromPrivat?.kind.label ?? "–"))")
        _ = silber

        // 3b. Saxo-Depot mit Positionen und Liquidität in CHF, USD und EUR
        check(saxo?.extraCurrencies == ["EUR", "USD"], "Saxo-Depot: Hauptwährung CHF, weitere Währungen EUR/USD (\(saxo?.allCurrencies.joined(separator: "/") ?? "–"))")
        let saxoFile = dir.appendingPathComponent("Saxo_Kontoauszug_November.txt")
        try? """
        Saxo Bank (Schweiz) AG
        Kontoauszug per 30.11.2026   Basiswährung: CHF
        Aktien
        Instrument            Instrument     Menge   Umrechnungskurs   Eröffnungskurs/-   Aktueller Preis   Kursänderung in %   Marktwert
        Alcon Inc. (ISIN:
                              CHF            5       1.00000           64.40000           64.04000          -0.56 %       320.20
        CH0432492467)
        BP Plc (ISIN: GB0007980591)   EUR   20   0.91747   6.51900   6.82900   4.76 %   125.31
        NVIDIA Corp. (ISIN:
                              USD            3       0.84711          165.76000          156.67000          -5.48 %       398.15
        US67066G1040)
        Kontostand CHF   1'250.40
        Kontostand USD   500.00
        Kontostand EUR   200.00   0.93500   187.00
        """.write(to: saxoFile, atomically: true, encoding: .utf8)
        await model.autoImport([saxoFile], refreshMarket: false)
        let r3 = model.importRecords.first { $0.fileName == "Saxo_Kontoauszug_November.txt" }
        check(r3?.accountID == saxo?.id, "Saxo-Auszug → „Saxo Depot“ (\(r3?.accountID.flatMap { model.account($0)?.name } ?? "–"))")
        let snap = model.positionSnapshots.filter { $0.accountID == saxo?.id }.max { $0.date < $1.date }
        let names = snap?.positions.map(\.name) ?? []
        lines.append("    Saxo-Positionen: " + (snap?.positions.map { "\($0.name) \($0.marketValue.formatted())" }.joined(separator: " · ") ?? "keine"))
        check(names.contains("Alcon Inc.") && names.contains("BP Plc") && names.contains("NVIDIA Corp."), "Alle 3 Saxo-Positionen erkannt (umbrochene ISIN, EUR, USD)")
        check(snap?.positions.contains { $0.name == "Liquidität USD" && $0.marketValue == .init(minorUnits: 50000, currency: "USD") } == true,
              "USD-Liquidität bleibt in USD (nicht zu CHF addiert)")
        check(snap?.positions.contains { $0.name == "Liquidität" && $0.marketValue == .chf(Decimal(string: "1437.40")!) } == true,
              "CHF-Liquidität inkl. EUR-Gegenwert: CHF 1'437.40")

        // 3c. Revolut (englisches Format, Gebührenspalten, Aufladung per eigener Karte ··1111)
        let revolut = model.saveOwnAccount(AccountDraft(type: .checking, bank: "Revolut", name: "Revolut"))
        let revFile = dir.appendingPathComponent("Revolut_CHF_Statement_November.txt")
        try? """
        Revolut Bank UAB
        CHF Statement
        Generated on 3 December 2026
        Opening balance 0.35 CHF
        Date   Description   Type   Amount   Balance
        Nov 1, 2026   Top-up by *1111   Top up   150.00 CHF   150.35 CHF   0.00 CHF   0.00 CHF   0.00 CHF
        Nov 2, 2026   Migros   Merchant   -12.75 CHF   137.60 CHF   0.00 CHF   0.00 CHF   0.00 CHF
        Nov 2, 2026   Southern Railway   Merchant   -23.57 CHF   114.03 CHF   0.00 CHF   0.00 CHF   0.00 CHF
        Nov 6, 2026   NS   Merchant   -17.97 CHF   96.06 CHF   0.00 CHF   0.00 CHF   0.00 CHF
        Closing balance 96.06 CHF
        """.write(to: revFile, atomically: true, encoding: .utf8)
        await model.autoImport([revFile], refreshMarket: false)
        let r4 = model.importRecords.first { $0.fileName == "Revolut_CHF_Statement_November.txt" }
        check(r4?.accountID == revolut?.id, "Revolut-Auszug → „Revolut“ (\(r4?.accountID.flatMap { model.account($0)?.name } ?? "–"))")
        let revTx = model.transactions.filter { $0.accountID == revolut?.id }.sorted { $0.bookingDate < $1.bookingDate }
        check(revTx.count == 4, "Revolut: 4 Buchungen gelesen (\(revTx.count))")
        let top = revTx.first { $0.displayText.contains("Top-up") }
        check(top?.kind == .internalTransfer && top?.amount == .chf(150) && top?.linkedAccountID == gold?.id,
              "Aufladung per Karte ··1111 → Umbuchung von „Visa Gold“, keine Einnahme (\(top?.kind.label ?? "–"))")
        let ns = revTx.first { $0.displayText.hasPrefix("NS") }
        check(ns?.categoryID == "oev", "NS (niederländische Bahn) → Öffentlicher Verkehr (\(ns?.categoryID ?? "–"))")

        // 4. Abstimmung: beide Auszüge sind in sich stimmig
        let gaps = model.balanceGaps(around: YearMonth(2026, 11))
        check(gaps.isEmpty, "Abstimmung Auszug ↔ Buchungen ohne Differenz (\(gaps.count))")
        // 4b. Monats-Fahrplan auf der Startseite
        let flow = model.monthFlow
        lines.append("    Fahrplan \(flow.month.displayName): fällig=\(flow.isDue), nächster Schritt=\(flow.next.map { "\($0)" } ?? "keiner"), fehlend: \(flow.missing.map(\.name).joined(separator: ", "))")
        check(!flow.isDue || flow.next == .documents, "Fahrplan: zuerst fehlende Auszüge (Karten, Depot)")
        // Stand für November 2026 (Monat der Testauszüge) – unabhängig davon, welcher Monat beim Testlauf fällig ist
        let novMissing = model.coverage(for: YearMonth(2026, 11)).filter { MonthProgress.requiresStatement($0.account) && !$0.complete }.map(\.account.id)
        check(novMissing.contains { $0 == gold?.id } && !novMissing.contains { $0 == privat?.id },
              "Fahrplan November: „Visa Gold“ fehlt, „UBS Privatkonto“ vollständig")
        try? SnapshotRenderer.capture(ScrollView { MonthFlowCard().padding(24) }.frame(width: 1120).background(Theme.page)
                                        .environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                      size: NSSize(width: 1120, height: 420), appearance: .aqua)?
            .write(to: snapshotFolder.appendingPathComponent("start-fahrplan.png"))
        try? SnapshotRenderer.capture(ScrollView { MonthFlowCard().padding(24) }.frame(width: 1120).background(Theme.page)
                                        .environment(model).environment(\.locale, Locale(identifier: "de_CH")),
                                      size: NSSize(width: 1120, height: 420), appearance: .darkAqua)?
            .write(to: snapshotFolder.appendingPathComponent("start-fahrplan-dunkel.png"))

        // 5. Doppelt angelegtes Konto zusammenführen
        if let target = gold {
            let dup = Account(name: "Viseca Kreditkarte ··1111", type: .creditCard)
            try? repo.save(dup)
            try? repo.updateTransaction(Transaction(accountID: dup.id, bookingDate: LocalDate(iso: "2026-11-15")!, amount: .chf(-42), counterparty: "Coop", purpose: "Coop Basel"), reason: "Selbsttest")
            model.reload()
            model.mergeAccount(dup, into: target)
            let movedOK = model.transactions.contains { $0.accountID == target.id && $0.counterparty == "Coop" }
            let archived = model.accounts.first { $0.id == dup.id }?.isArchived == true
            check(movedOK && archived, "Doppeltes Konto zusammengeführt: Buchung übernommen, altes Konto archiviert")
        }
        // 6. Startmonat November: Oktober-Buchung zählt nirgends, bleibt aber im Kontostand
        if let p = privat {
            let balanceBefore = model.balances(at: model.today).first { $0.account.id == p.id }?.balance
            let october = Transaction(accountID: p.id, bookingDate: LocalDate(iso: "2026-10-15")!, amount: .chf(-99), counterparty: "Alte Buchung", purpose: "Oktober")
            try? repo.updateTransaction(october, reason: "Selbsttest")
            var st2 = model.settings
            st2.trackingStart = YearMonth(2026, 11)
            try? repo.save(st2)
            model.reload()
            check(!model.transactions.contains { $0.id == october.id } && model.allTransactions.contains { $0.id == october.id },
                  "Startmonat November: Oktober-Buchung gespeichert, aber nicht angezeigt/gezählt")
            check(!model.reviewQueue.contains { $0.id == october.id }, "Oktober-Buchung nicht in der Durchsicht")
            let balanceAfter = model.balances(at: model.today).first { $0.account.id == p.id }?.balance
            check(balanceBefore == balanceAfter, "Kontostand unverändert (Stand aus Auszug, Oktober vor dem Auszug) – \(balanceAfter?.formatted() ?? "–")")
            check(model.firstDataMonth.map { $0 >= YearMonth(2026, 11) } ?? true, "Auswertungen beginnen frühestens im November")
        }
        for t in model.transactions.sorted(by: { $0.bookingDate < $1.bookingDate }) {
            lines.append("    \(t.bookingDate.swissFormatted) \(model.account(t.accountID)?.name ?? "?") · \(t.displayText) \(t.amount.formatted()) → \(t.kind.label)")
        }
        return (lines, failures)
    }
}
