import Foundation
import MLX
import MLXLLM
import MLXLMCommon

/// Qwen3-8B (4-Bit, MLX) – dasselbe Modell, das die Mitschrift-App schon auf dem Mac hat. Kein zweiter Download:
/// Die App liest den vorhandenen Modellordner. Alles läuft lokal; geladen wird nur aus einem Ordner auf diesem Mac,
/// nie aus dem Internet.
public actor QwenEngine {
    public static let shared = QwenEngine()

    public init() {}

    public static let modelFolderName = "Qwen3-8B-4bit"

    public enum State: Sendable, Equatable {
        case notFound
        case found(URL)
        case loading(URL)
        case ready(URL)
        case failed(String)
    }

    private var container: ModelContainer?
    private var loadedFrom: URL?
    private var lastError: String?

    // MLX darf nie zwei Berechnungen gleichzeitig ausführen (sonst Absturz) – und das Modell nur einmal laden
    // (sonst doppelter Speicher). Alle Aufrufe laufen deshalb nacheinander; Fragen des Benutzers vor Hintergrundarbeit.
    private var busy = false
    private var waiting: [(interactive: Bool, continuation: CheckedContinuation<Void, Never>)] = []

    private func acquire(interactive: Bool) async {
        guard busy else { busy = true; return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            if interactive, let i = waiting.firstIndex(where: { !$0.interactive }) {
                waiting.insert((interactive, c), at: i)
            } else {
                waiting.append((interactive, c))
            }
        }
        // Übergabe: `busy` bleibt gesetzt
    }

    private func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().continuation.resume() }
    }

    // MARK: Modell finden

    /// Ist das ein brauchbarer MLX-Modellordner? (config.json, Gewichte, Tokenizer)
    public nonisolated static func isModelFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.appendingPathComponent("config.json").path),
              fm.fileExists(atPath: url.appendingPathComponent("tokenizer.json").path)
                || fm.fileExists(atPath: url.appendingPathComponent("tokenizer_config.json").path),
              let files = try? fm.contentsOfDirectory(atPath: url.path) else { return false }
        return files.contains { $0.hasSuffix(".safetensors") }
    }

    /// Bekannte Ablageorte (Mitschrift-App, MLX Swift, Hugging Face). `override` = vom Benutzer gewählter Ordner.
    public nonisolated static func locateModel(override: String? = nil) -> URL? {
        let fm = FileManager.default
        if let override, !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            if isModelFolder(url) { return url }
            // Gewählt wurde vielleicht ein übergeordneter Ordner
            if let found = search(in: url, depth: 6) { return found }
        }
        let home = fm.homeDirectoryForCurrentUser
        let relative = ["models/mlx-community/\(modelFolderName)", "huggingface/models/mlx-community/\(modelFolderName)"]
        var bases: [URL] = [
            home.appendingPathComponent("Library/Caches"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Library/Application Support")
        ]
        // Mitschrift in der App-Sandbox: eigener Container
        let containers = home.appendingPathComponent("Library/Containers")
        if let entries = try? fm.contentsOfDirectory(atPath: containers.path) {
            for e in entries where e.lowercased().contains("mitschrift") {
                let data = containers.appendingPathComponent(e).appendingPathComponent("Data")
                bases += [data.appendingPathComponent("Library/Caches"), data.appendingPathComponent("Documents"),
                          data.appendingPathComponent("Library/Application Support")]
            }
        }
        for base in bases {
            for r in relative {
                let url = base.appendingPathComponent(r)
                if isModelFolder(url) { return url }
            }
        }
        // Hugging-Face-Cache (snapshots/<hash>)
        let hf = home.appendingPathComponent(".cache/huggingface/hub/models--mlx-community--\(modelFolderName)/snapshots")
        if let snaps = try? fm.contentsOfDirectory(atPath: hf.path) {
            for s in snaps.sorted().reversed() {
                let url = hf.appendingPathComponent(s)
                if isModelFolder(url) { return url }
            }
        }
        // Mitschrift-eigene Ordner durchsuchen
        for base in [home.appendingPathComponent("Library/Application Support/Mitschrift"),
                     home.appendingPathComponent("Library/Application Support/mitschrift")] {
            if let found = search(in: base, depth: 6) { return found }
        }
        return nil
    }

    nonisolated static func search(in root: URL, depth: Int) -> URL? {
        let fm = FileManager.default
        guard depth >= 0, let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles]) else { return nil }
        for e in entries where e.lastPathComponent == modelFolderName && isModelFolder(e) { return e }
        for e in entries where (try? e.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let found = search(in: e, depth: depth - 1) { return found }
        }
        return nil
    }

    // MARK: Laden und Antworten

    public func state(override: String?) -> State {
        if let lastError, container == nil { return .failed(lastError) }
        if let url = loadedFrom, container != nil { return .ready(url) }
        if let url = Self.locateModel(override: override) { return .found(url) }
        return .notFound
    }

    /// Modell laden (einmal, dann im Speicher halten). Gibt den Fehlertext zurück, falls es nicht geht.
    @discardableResult
    public func prepare(override: String?) async -> String? {
        await acquire(interactive: true)
        defer { release() }
        return await load(override: override)
    }

    private func load(override: String?) async -> String? {
        if container != nil { return nil }
        guard let url = Self.locateModel(override: override) else { return "Qwen3-8B wurde auf diesem Mac nicht gefunden." }
        do {
            MLX.GPU.set(cacheLimit: 512 * 1024 * 1024)
            container = try await loadModelContainer(directory: url)
            loadedFrom = url
            lastError = nil
            return nil
        } catch {
            lastError = "Qwen konnte nicht geladen werden: \(error.localizedDescription)"
            return lastError
        }
    }

    /// Eine Antwort erzeugen. nil = Qwen nicht verfügbar oder Fehler (dann übernimmt Apple Intelligence).
    public func respond(system: String, prompt: String, maxTokens: Int = 700, temperature: Float = 0.4,
                        override: String? = nil, interactive: Bool = false) async -> String? {
        await acquire(interactive: interactive)
        defer { release() }
        if container == nil { await load(override: override) }
        guard let container else { return nil }
        let session = ChatSession(container, instructions: system,
                                  generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: temperature),
                                  additionalContext: ["enable_thinking": false])
        do {
            let raw = try await session.respond(to: prompt)
            return Self.clean(raw)
        } catch {
            lastError = "Qwen: \(error.localizedDescription)"
            return nil
        }
    }

    /// Speicher freigeben (z. B. wenn der Benutzer Qwen ausschaltet).
    public func unload() async {
        await acquire(interactive: true)
        defer { release() }
        container = nil
        loadedFrom = nil
        MLX.GPU.clearCache()
    }

    /// Denkblöcke (<think>…</think>) und Leerraum entfernen.
    public nonisolated static func clean(_ text: String) -> String {
        var t = text
        while let start = t.range(of: "<think>") {
            if let end = t.range(of: "</think>", range: start.upperBound..<t.endIndex) {
                t.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                t.removeSubrange(start.lowerBound..<t.endIndex)
            }
        }
        return t.replacingOccurrences(of: "ß", with: "ss").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Erstes JSON-Objekt aus einer Antwort lesen (Modelle setzen gern Text oder ```json drumherum).
    public nonisolated static func jsonObject(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(text[start...end])
        return (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
    }
}
