import SwiftUI
import AppKit
import LocalAuthentication

/// Sperre mit Touch ID (oder Mac-Passwort): beim Öffnen, nach 5 Minuten im Hintergrund und wenn der Bildschirm schläft.
/// Solange gesperrt, ist vom Inhalt nichts zu sehen. Alles läuft über macOS – die App speichert keine Fingerabdrücke.
@MainActor
@Observable
final class AppLock {
    static let shared = AppLock()

    private(set) var isLocked = false
    private(set) var message: String?
    private(set) var authenticating = false
    @ObservationIgnored private var inactiveSince: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var enabled = false
    static let lockAfter: TimeInterval = 5 * 60

    /// Kann dieser Mac den Benutzer prüfen (Touch ID, Apple Watch oder Passwort)?
    static var canAuthenticate: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    static var biometryName: String {
        let c = LAContext()
        var error: NSError?
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return c.biometryType == .touchID ? "Touch ID" : "Mac-Passwort"
    }

    /// Beim Start: sperren, falls eingeschaltet (nie im Selbsttest oder beim Rendern von Bildern).
    func start(enabled: Bool) {
        self.enabled = enabled && Self.canAuthenticate
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.inactiveSince = Date() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let since = self.inactiveSince, Date().timeIntervalSince(since) > Self.lockAfter { self.lock() }
                self.inactiveSince = nil
                if self.isLocked && !self.authenticating { Task { await self.unlock() } }
            }
        })
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            })
        }
        if self.enabled { isLocked = true }
    }

    func setEnabled(_ on: Bool) {
        enabled = on && Self.canAuthenticate
        if !enabled { isLocked = false }
    }

    func lock() {
        guard enabled else { return }
        isLocked = true
        message = nil
    }

    func unlock() async {
        guard isLocked, !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "deine Finanzdaten anzuzeigen")
            if ok { withAnimation(.easeOut(duration: 0.2)) { isLocked = false }; message = nil }
        } catch {
            message = "Nicht entsperrt. Erneut versuchen mit \(Self.biometryName)."
        }
    }
}

/// Sperrbildschirm: deckt alles ab, bis Touch ID oder das Passwort bestätigt ist.
struct LockScreen: View {
    let lock: AppLock

    var body: some View {
        ZStack {
            Theme.page.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill").font(.system(size: 54)).foregroundStyle(Theme.brand)
                Text("Personal Finance OS ist gesperrt").font(.title2.bold())
                Text("Deine Daten bleiben auf diesem Mac. Entsperren mit \(AppLock.biometryName).")
                    .foregroundStyle(.secondary)
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("Entsperren", systemImage: AppLock.biometryName == "Touch ID" ? "touchid" : "key.fill").padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(lock.authenticating)
                if let m = lock.message { Text(m).font(.callout).foregroundStyle(Theme.warning) }
            }
            .padding(40)
        }
        .task { await lock.unlock() }
    }
}
