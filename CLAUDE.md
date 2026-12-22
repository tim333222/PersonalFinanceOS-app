# CLAUDE.md – Arbeitsanweisungen für Claude Code

Native macOS-Finanzzentrale (Swift 5.9+, SwiftUI, macOS 14+). Swift Package. Einzige externe Abhängigkeit: `mlx-swift-lm`/`mlx-swift`
im Modul `FinanceLLM` (Qwen3-8B lokal, geteilt mit der Mitschrift-App; Entscheid des Auftraggebers 12/2026). Sonst keine.
UI-Sprache: Deutsch (Schweiz) – immer „ss“, nie „ß“; Beträge als `CHF 1'234.50`.

## ⚠️ Ausgangslage – zuerst lesen

Der Code baut auf GitHub Actions (`macos-15`) fehlerfrei; alle Tests und der UI-Selbsttest sind grün.
Noch nicht automatisiert geprüft: Excel-Import/-Export innerhalb der Sandbox und Import echter Bank-PDFs.

### Erste Aufgaben in dieser Reihenfolge

1. `swift build` → alle Fehler beheben. Fachlogik dabei **nicht** inhaltlich ändern, nur Syntax/Typen.
   Reihenfolge: `FinanceCore` → `FinanceStore` → `FinanceImport` → `FinanceApp`
   (`swift build --target FinanceCore` usw.).
2. `swift test` → alle Tests grün. Schlägt ein Fachtest fehl: zuerst prüfen, ob der **Test** die Anforderung
   korrekt abbildet (siehe Kommentare mit Bezug auf die Anforderungen), erst dann die Logik ändern.
   Die Tests in `MandatoryScenarioTests.swift` sind verbindliche Anforderungen des Auftraggebers.
3. `swift run PersonalFinanceOS` → jeden der 15 Bereiche öffnen; Import einer CSV, eines PDFs (Text) und eines
   gescannten PDFs (OCR) durchspielen; Review-Center bestätigen; Backup erstellen und prüfen.
4. `./scripts/build-app.sh` → App-Bundle mit Sandbox. Dann **in der Sandbox** prüfen:
   - XLSX-Import (startet `/usr/bin/unzip` als Kindprozess) und XLSX-Export (`/usr/bin/zip`).
     Falls die Sandbox das blockiert: ZIP-Lesen/Schreiben nativ implementieren (Stored/Deflate via
     `Compression`-Framework) statt Kindprozess – **nicht** die Sandbox entfernen.
   - Dateiauswahl, Drag & Drop, Backup in gewählten Ordner, Wiederherstellung.
   - `./scripts/verify-no-network.sh` muss bestehen.

### Build über GitHub Actions

`.github/workflows/build.yml` baut und testet auf `macos-15`. Schlägt der Lauf fehl, liegt `build.log` /
`test.log` als Artefakt `build-protokolle` bereit. Mit der GitHub CLI: `gh run list`, `gh run view --log-failed`.
Fehler lokal beheben, pushen, erneut prüfen, bis der Lauf grün ist.

### Sichtprüfung und Bedienungstest im CI

- `PersonalFinanceOS --render-snapshots <ordner>` rendert alle Bereiche (hell/dunkel) als PNG mit Wegwerf-Testdaten
  (`SnapshotFixture`). Ergebnis liegt im Branch `ci-logs` unter `snapshots/`.
- `PersonalFinanceOS --ui-selftest <datei>` startet die App normal, klickt Einträge der Seitenleiste an und prüft den
  Bereichswechsel in beide Richtungen. **Pflichtschritt im CI** – schlägt fehl, wenn nicht „ERGEBNIS: BESTANDEN“.
- Beide Modi verwenden nie die echte Datenbank.
- Wichtig für SwiftUI-Listen: Einträge brauchen ein `.tag(...)` vom exakt gleichen Typ wie die Auswahl, und die
  Seitenleiste muss die Auswahl im `body` lesen, damit sie Änderungen am Modell beobachtet.

## Unverhandelbare Regeln

- **Internet nur für öffentliche Kurse und Wechselkurse** – ausschliesslich im Modul `FinanceMarket`.
  Keine Bank-/Broker-APIs, keine Telemetrie, keine Update-Checks. `FinanceMarket` importiert nur Foundation,
  ruft nur Hosts aus `MarketHost` auf und sendet nur validierte Kennungen (Ticker, ISIN, Währung).
  `PrivacyGuardTests` erzwingt das. Kontodaten kommen nur aus importierten Dokumenten oder manueller Eingabe.
  Der Säule-3a-Maximalbetrag wird in den Einstellungen gepflegt (nicht aus dem Internet).
- **Updates dürfen nie Daten verlieren**: Neue Felder in gespeicherten Typen immer mit tolerantem Dekodieren
  (`decodeIfPresent` + Standardwert, siehe `AppSettings`, `FinanceCategory`). Schemaänderungen nur als neue
  Migrationsstufe (`PRAGMA user_version`). Keine Sandbox (ad-hoc-Signatur ändert sich je Build).
- **Geld**: immer `Money` (Ganzzahl in Rappen). Nie `Double` für Berechnungen – `Double` nur für Chart-Darstellung.
  Nie Währungen ohne `CurrencyConverter` addieren. Fehlt ein Kurs: nicht schätzen, sondern als „nicht umrechenbar“ melden.
- **Datum**: immer `LocalDate` / `YearMonth` (ohne Zeitzone). `Date` nur an UI-Grenzen (DatePicker, Charts).
- **Cashflow vs. wirtschaftliche Zuordnung** nie vermischen (`AccrualEngine`).
- **Unsicheres nie stillschweigend übernehmen**: niedrige Sicherheit → `kind = .unclassified`,
  `reviewStatus = .needsReview`; solche Buchungen zählen in keiner Auswertung, bis sie bestätigt sind.
- **Audit-Trail**: Jede Änderung über `FinanceRepository` (nie direkt SQL in Views). Originaldaten
  (`transaction_originals`) und `audit_log` sind per Trigger unveränderlich – Trigger nicht entfernen.
- **Keine Demo-Daten, keine Fake-Buttons, keine Platzhalter-Integrationen.**
- **Lokale KI**: Qwen3-8B (MLX, `FinanceLLM`) zuerst, Apple Intelligence als Rückfall. Qwen lädt nur aus einem Ordner auf dem Mac
  (Mitschrift-App bzw. vom Benutzer gewählt), nie aus dem Internet – erzwungen durch `testLanguageModelLoadsOnlyFromLocalFolder`.
  Zahlen rechnet immer die App; die KI versteht Sätze und formuliert.
- Jede Änderung an Finanzlogik braucht einen Test in `Tests/FinanceCoreTests`.

## Architektur in Kürze

| Modul | Inhalt | darf importieren |
|---|---|---|
| `FinanceCore` | Domänenmodell, alle Berechnungen, Parser (CSV, PDF-Text, GmbH-Abschluss), Klassifizierung | Foundation |
| `FinanceStore` | SQLite (System-Bibliothek), Repository, Audit/Undo, Backup, Export | Core, SQLite3, CryptoKit |
| `FinanceImport` | Dateien lesen: PDFKit, Vision-OCR, XLSX, CSV/TXT → `DocumentAnalysis` | Core, PDFKit, Vision, AppKit |
| `FinanceApp` | SwiftUI, `AppModel` (@Observable) als einzige Brücke zwischen UI und Logik | alle |

Details: `docs/ARCHITEKTUR.md`, Datenmodell: `docs/DATENMODELL.md`, offene Punkte: `docs/STATUS.md`.

## Befehle

```bash
swift build                      # Debug-Build
swift test                       # alle Tests
swift test --filter MandatoryScenarioTests
swift run PersonalFinanceOS      # App starten (ohne Sandbox)
./scripts/build-app.sh           # Release-App nach build/ (xcodebuild – nötig für die Metal-Bibliothek von MLX)
./scripts/verify-no-network.sh   # Bundle prüfen
```

Daten liegen in `~/Library/Application Support/PersonalFinanceOS/` (ohne Sandbox) bzw. im
Sandbox-Container `~/Library/Containers/ch.local.personalfinanceos/Data/Library/Application Support/PersonalFinanceOS/`.
Hinweis: Beim Wechsel zwischen `swift run` und der Sandbox-App sind das zwei verschiedene Datenbestände
(Übertrag über Backup → Wiederherstellen).

## Nächste Ausbauschritte (nach grünem Build)

Siehe `docs/STATUS.md`, Abschnitt „Offene Punkte“, priorisiert.
