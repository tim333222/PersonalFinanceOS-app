import Foundation
import FinanceLLM

/// CI: Prüft das fertige App-Paket mit einem kleinen Qwen3-Modell (MLX, Metal-Bibliothek im Paket, Laden aus Ordner, Antworten).
/// Aufruf: `PersonalFinanceOS --qwen-selftest <Modellordner> <Berichtsdatei>` – verwendet keine Finanzdaten.
enum QwenSelfTest {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--qwen-selftest"), i + 2 < args.count else { return false }
        let folder = args[i + 1], report = URL(fileURLWithPath: args[i + 2])
        final class Box: @unchecked Sendable { var lines: [String] = [] }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            var lines: [String] = []
            defer { box.lines = lines; done.signal() }
            let start = Date()
            let engine = QwenEngine()
            lines.append("Modellordner gültig: \(QwenEngine.isModelFolder(URL(fileURLWithPath: folder)))")
            if let error = await engine.prepare(override: folder) {
                lines.append("FEHLER \(error)")
            } else {
                lines.append(String(format: "Geladen in %.1f s", Date().timeIntervalSince(start)))
                let t0 = Date()
                let answer = await engine.respond(
                    system: "Antworte NUR mit einem JSON-Objekt mit den Feldern \"sparziel\" (Zahl) und \"zielMonat\" (1-12).",
                    prompt: "Ich will bis Juni 3000 Franken sparen.", maxTokens: 80, temperature: 0.1)
                lines.append(String(format: "Antwort in %.1f s: %@", Date().timeIntervalSince(t0), answer ?? "–"))
                lines.append("JSON erkannt: \(answer.flatMap { QwenEngine.jsonObject(in: $0) } != nil)")
                lines.append((answer?.isEmpty == false) ? "QWEN-SELBSTTEST: BESTANDEN" : "QWEN-SELBSTTEST: FEHLER (keine Antwort)")
            }
        }
        done.wait()
        let lines = box.lines
        try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
        return true
    }
}
