import SwiftUI
import FinanceCore
import FinanceStore

/// Chat mit der lokalen KI. Antworten beruhen auf den Berechnungen der App, nicht auf Schätzungen des Modells.
struct AssistantView: View {
    @Environment(AppModel.self) private var model
    @State private var input = ""
    @FocusState private var inputFocused: Bool

    static let suggestions = [
        "Wie viel habe ich diesen Monat ausgegeben?",
        "Wo liege ich über Budget?",
        "Wie viel gebe ich im Schnitt für Ausgang aus?",
        "Wie viel habe ich bei Migros ausgegeben?",
        "Wie steht mein Portfolio?",
        "Wo könnte ich am meisten sparen?"
    ]

    var body: some View {
        let availability = LocalAI.shared.availability
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        intro(availability)
                        ForEach(model.chat) { message in bubble(message).id(message.id) }
                        if let proposal = model.coachProposal { CoachProposalCard(proposal: proposal).id("proposal") }
                        if model.aiBusy || model.coachBusy {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Denkt nach – lokal auf deinem Mac …").foregroundStyle(.secondary) }
                                .id("busy")
                        }
                    }
                    .frame(maxWidth: 860, alignment: .leading)
                    .padding(Theme.pageInset)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: model.chat.count) { _, _ in
                    withAnimation { proxy.scrollTo(model.chat.last?.id, anchor: .bottom) }
                }
            }
            Divider()
            HStack(spacing: 10) {
                TextField("Frag etwas oder sag, was du vorhast – z. B. „bis Juni 3'000 sparen“", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .onSubmit { send(input) }
                    .padding(10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(inputFocused ? Theme.brand : Theme.cardBorder))
                Button { send(input) } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 26)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.brand)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || model.aiBusy || model.coachBusy)
                if !model.chat.isEmpty {
                    Button("Neu") { model.chat = []; LocalAI.shared.resetConversation() }.help("Neues Gespräch beginnen")
                }
            }
            .padding(.horizontal, Theme.pageInset).padding(.vertical, 12)
            .background(Theme.page)
        }
    }

    @ViewBuilder private func intro(_ availability: AIAvailability) -> some View {
        if model.chat.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(LinearGradient(colors: [Theme.brand, Theme.brandDeep], startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dein Coach").font(.title2.bold())
                        Text(availability.isAvailable
                             ? "Läuft lokal mit \(LocalAI.shared.backendName). Keine Daten verlassen den Mac."
                             : "Wünsche zum Budget rechnet der Coach auch ohne KI. Für Fragen braucht es die lokale KI.")
                            .foregroundStyle(.secondary)
                    }
                }
                if availability.isAvailable {
                    Text("Vorschläge").font(.headline).padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(Self.suggestions, id: \.self) { q in
                            Button { send(q) } label: {
                                HStack {
                                    Text(q).multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.cardBorder))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("Die Zahlen stammen aus den Berechnungen der App; die KI fasst sie nur in Worte. Bitte wichtige Entscheide trotzdem selbst prüfen.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Banner(text: availability.message, icon: "exclamationmark.circle.fill", tint: Theme.warning,
                           actionTitle: "KI einrichten") { model.selection = .settings }
                    Text("Am besten: Qwen3-8B aus der Mitschrift-App unter Einstellungen › KI & Durchsicht › Sprachmodell wählen. Alternativ Apple Intelligence in den Systemeinstellungen einschalten.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .card()
        }
    }

    private func bubble(_ m: ChatMessage) -> some View {
        HStack {
            if m.fromUser { Spacer(minLength: 80) }
            Text(LocalizedStringKey(m.text))
                .textSelection(.enabled)
                .padding(12)
                .background(m.fromUser ? Theme.brand : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(m.fromUser ? Color.clear : Theme.cardBorder))
                .foregroundStyle(m.fromUser ? Color.white : Color.primary)
            if !m.fromUser { Spacer(minLength: 80) }
        }
    }

    private func send(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !model.aiBusy, !model.coachBusy else { return }
        input = ""
        Task { await model.coachSend(q) }
    }
}

