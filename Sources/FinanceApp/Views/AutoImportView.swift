import SwiftUI
import AppKit
import UniformTypeIdentifiers
import FinanceCore
import FinanceStore

/// Automatischer Dokumentimport: Dateien ablegen – Erkennung, Kontozuordnung und Übernahme laufen selbständig.
struct ImportView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var dropTargeted = false
    @State private var showManual = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                AutoDropZone(targeted: dropTargeted, compact: !model.importRecords.isEmpty) { showPicker = true }
                    .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                        loadURLs(providers) { model.enqueueImport($0) }
                        return true
                    }
                if !model.importInProgress.isEmpty {
                    Panel(title: "Wird verarbeitet") {
                        ForEach(model.importInProgress, id: \.self) { name in
                            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(name) }
                        }
                    }
                }
                if model.importRecords.isEmpty {
                    HowItWorks()
                } else {
                    HStack {
                        Text("Verlauf").font(.title3.weight(.semibold))
                        Spacer()
                        Button("Manuell zuordnen (Spezialfälle) …") { showManual = true }.buttonStyle(.link)
                    }
                    ForEach(model.importRecords) { record in ImportRecordCard(record: record) }
                }
            }
            .pageLayout()
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: FileDialogs.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.enqueueImport(urls) }
        }
        .sheet(isPresented: $showManual) {
            VStack(spacing: 0) {
                HStack {
                    Text("Manuell zuordnen").font(.headline)
                    Spacer()
                    Button("Schliessen") { showManual = false }.keyboardShortcut(.cancelAction)
                }
                .padding(14)
                Divider()
                ManualImportView()
            }
            .frame(width: 1180, height: 800)
        }
    }

    private func loadURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    if let url { urls.append(url) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { completion(urls) }
    }
}

struct AutoDropZone: View {
    let targeted: Bool
    var compact = false
    let choose: () -> Void

    var body: some View {
        VStack(spacing: compact ? 10 : 16) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: compact ? 30 : 46))
                .foregroundStyle(Theme.brand)
            Text(compact ? "Weitere Dokumente hierher ziehen" : "Alle Finanzdokumente hierher ziehen")
                .font(.system(size: compact ? 17 : 22, weight: .semibold))
            if !compact {
                Text("Kontoauszüge, Kreditkartenrechnungen, Depot- und 3a-Auszüge, GmbH-Abschlüsse, Schuldscheine – auch mehrere auf einmal.\nDie App erkennt Institut und Dokumentart, legt fehlende Konten selbst an und übernimmt alles automatisch.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            Button("Dateien auswählen …", action: choose).buttonStyle(.borderedProminent).controlSize(compact ? .regular : .large)
        }
        .padding(compact ? 22 : 44)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(targeted ? Theme.subtle : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .foregroundStyle(targeted ? Theme.brand : Theme.cardBorder))
    }
}

struct HowItWorks: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.gap) {
            step("doc.viewfinder", "Erkennen", "Institut (z. B. Swisscard, Saxo, frankly, Pilla, UBS) und Dokumentart werden aus dem Inhalt gelesen – lokal, auch bei Scans.")
            step("building.columns", "Konto zuordnen", "Bekannte Konten werden über IBAN, Kartenendziffern oder Depotnummer wiedererkannt. Neue Konten legt die App selbst an.")
            step("checkmark.seal", "Übernehmen", "Buchungen, Positionen und Stände werden übernommen, Duplikate übersprungen. Nur Unklares landet im Review-Center.")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Theme.brand)
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

struct ImportRecordCard: View {
    @Environment(AppModel.self) private var model
    let record: ImportRecord
    @State private var showReasons = false

    private var title: String {
        if let id = record.accountID, let a = model.account(id) { return a.name }
        if record.statementID != nil { return model.primaryCompany?.name ?? "GmbH-Abschluss" }
        if record.loanID != nil { return model.loans.first { $0.id == record.loanID }?.name ?? "Darlehen" }
        return record.institutionName ?? record.fileName
    }

    private var tint: Color {
        if record.undone { return .secondary }
        if record.confidence == .low || record.toReview > 0 { return Theme.warning }
        return Theme.brand
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: record.kind.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(title).font(.headline).strikethrough(record.undone)
                    if record.accountCreated && !record.undone { chip("Neues Konto angelegt", Theme.brand) }
                    if record.aiAssisted == true && !record.undone { chip("✦ mit lokaler KI gelesen", .purple) }
                    if record.undone { chip("Rückgängig gemacht", .secondary) }
                }
                Text("\(record.kind.label) · \(record.fileName) · \(record.date.swissDateTime)")
                    .font(.caption).foregroundStyle(.secondary)
                if !record.undone {
                    HStack(spacing: 8) {
                        if record.imported > 0 { chip("\(record.imported) übernommen", Theme.positive) }
                        if record.skippedDuplicates > 0 { chip("\(record.skippedDuplicates) Duplikate übersprungen", .secondary) }
                        if record.toReview > 0 {
                            Button {
                                if let b = record.batchID { model.openWalkthrough(batches: [b], title: record.fileName) } else { model.selection = .review }
                            } label: { chip("\(record.toReview) zu prüfen →", Theme.warning) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                ForEach(record.notices, id: \.self) { note in
                    Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !record.reasons.isEmpty {
                    DisclosureGroup("Warum so erkannt?", isExpanded: $showReasons) {
                        ForEach(record.reasons, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                }
            }
            Spacer(minLength: 8)
            if !record.undone { actions }
        }
        .card(highlighted: !record.undone && (record.confidence == .low || record.toReview > 0))
        .opacity(record.undone ? 0.6 : 1)
    }

    private var actions: some View {
        Menu {
            if record.accountID != nil {
                Button("Konto anzeigen") { model.selection = record.kind == .depotStatement ? .investments : (record.kind == .pillar3aStatement ? .pillar3a : .accounts) }
                Menu("Anderem Konto zuordnen") {
                    let type = record.kind.accountType
                    ForEach(model.accounts.filter { $0.id != record.accountID && (type == nil || $0.type == type) }) { a in
                        Button(a.name) { model.reassignImport(record, to: a.id) }
                    }
                }
            }
            if let batch = record.batchID {
                Button("Buchungen durchgehen …") { model.openWalkthrough(batches: [batch], title: record.fileName) }
                Button("Buchungen anzeigen") { model.selection = .transactions }
            }
            if let doc = model.document(record.documentID) {
                Button("Dokument öffnen") { if let url = model.documentURL(doc) { NSWorkspace.shared.open(url) } }
            }
            if model.aiImportActive && record.documentID != nil {
                Button("Mit lokaler KI neu einlesen") { model.reimportWithAI(record) }
            }
            Divider()
            Button("Import rückgängig machen", role: .destructive) { model.undoImport(record) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 18))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.13), in: Capsule())
            .foregroundStyle(color)
    }
}
