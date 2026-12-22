import SwiftUI
import FinanceCore

/// Der Coach – als schwebende Leiste unten auf jeder Seite. Wünsche → Vorschlag, Fragen → Antwort,
/// ✨ → Einschätzung des Monats. Eine KI, ein Gespräch (dasselbe wie auf der Seite „Coach“).
struct CoachDock: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var loadingBrief = false
    @FocusState private var focused: Bool

    var body: some View {
        let ai = LocalAI.shared
        VStack(spacing: 10) {
            if let proposal = model.coachProposal {
                CoachProposalCard(proposal: proposal)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let panel = model.dockPanel {
                Group {
                    switch panel {
                    case .brief: briefPanel
                    case .answer: answerPanel
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        model.coachProposal = nil
                        model.dockPanel = model.dockPanel == .brief ? nil : .brief
                    }
                } label: {
                    Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(LinearGradient(colors: [Theme.brand, Theme.gold], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Einschätzung des Monats und Beispiele")
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain).font(.body)
                    .focused($focused)
                    .onSubmit(send)
                if model.coachBusy || model.aiBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(ai.availability.isAvailable ? (ai.qwenUsable ? "Qwen" : "Apple") : "ohne KI")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        .help(ai.availability.isAvailable ? "Läuft lokal: \(ai.backendName)" : ai.availability.message)
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 26)) }
                        .buttonStyle(.plain).foregroundStyle(Theme.brand)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if model.coachProposal != nil || model.dockPanel != nil {
                    Button { withAnimation(.easeOut(duration: 0.2)) { model.coachProposal = nil; model.dockPanel = nil } } label: {
                        Image(systemName: "chevron.down.circle.fill").font(.system(size: 22))
                    }
                    .buttonStyle(.plain).foregroundStyle(.tertiary).help("Einklappen")
                }
            }
            .padding(.leading, 8).padding(.trailing, 10).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(focused ? Theme.brand.opacity(0.5) : Theme.cardBorder))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        }
        .frame(maxWidth: 820)
        .padding(.horizontal, 24).padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: model.coachProposal?.id)
        .animation(.easeOut(duration: 0.2), value: model.dockPanel)
    }

    private var placeholder: String {
        model.selection == .budget
            ? "Frag den Coach – z. B. „ab Mai verdiene ich weniger“ oder „bis Juni 3'000 sparen“"
            : "Frag den Coach – z. B. „Wie viel habe ich für Restaurants ausgegeben?“"
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.cardBorder))
            .shadow(color: .black.opacity(0.1), radius: 14, y: 4)
    }

    private var briefPanel: some View {
        panel {
            HStack {
                Text(model.selection == .budget ? "Einschätzung Budget" : "Dein Monat in Kürze").font(.headline)
                Spacer()
                Button { Task { loadingBrief = true; await model.loadDockBrief(force: true); loadingBrief = false } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless).disabled(loadingBrief || !model.aiReady)
            }
            if let brief = model.dockBriefText {
                ScrollView { Text(LocalizedStringKey(brief)).font(.callout).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 260)
            } else if loadingBrief {
                Label("Schaue mir deinen Monat an …", systemImage: "hourglass").foregroundStyle(.secondary)
            } else if !model.aiReady {
                Text("Die Einschätzung braucht die lokale KI (Einstellungen › KI). Wünsche wie „bis Juni 3'000 sparen“ rechnet der Coach auch ohne.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text("Probier zum Beispiel").font(.caption).foregroundStyle(.secondary)
            WrapLayout(spacing: 6, lineSpacing: 6) {
                ForEach(model.coachExamples, id: \.self) { example in
                    Button { text = example; send() } label: {
                        Text(example).font(.caption).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.subtle, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: model.selection) {
            guard model.aiReady, model.dockBriefText == nil else { return }
            loadingBrief = true
            await model.loadDockBrief()
            loadingBrief = false
        }
    }

    private var answerPanel: some View {
        panel {
            let pair = lastExchange
            if let q = pair.question {
                Text(q).font(.callout.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2)
            }
            if model.aiBusy && pair.answer == nil {
                Label("Denkt nach – lokal auf deinem Mac …", systemImage: "hourglass").foregroundStyle(.secondary)
            } else if let a = pair.answer {
                ScrollView { Text(LocalizedStringKey(a)).font(.callout).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(maxHeight: 300)
            }
            HStack {
                Spacer()
                Button("Im Gespräch weiter") { model.dockPanel = nil; model.selection = .assistant }.buttonStyle(.link).font(.caption)
            }
        }
    }

    /// Letzte Frage und – falls schon da – die Antwort darauf.
    private var lastExchange: (question: String?, answer: String?) {
        guard let lastUser = model.chat.lastIndex(where: \.fromUser) else { return (nil, nil) }
        let answer = model.chat.indices.contains(lastUser + 1) ? model.chat[lastUser + 1].text : nil
        return (model.chat[lastUser].text, answer)
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty, !model.coachBusy, !model.aiBusy else { return }
        text = ""
        Task { await model.coachSend(t) }
    }
}
