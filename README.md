# Personal Finance OS

Lokale Finanzzentrale für macOS: Konten, Kreditkarten, Budget, Investments, Säule 3a, eigene GmbH und
Darlehen – mit intelligentem Dokumentenimport, Review-Center und lückenlosem Änderungsprotokoll.

**Datenschutz:** Die App hat keine Netzwerkfunktionen und keine Anbindung an Banken, Broker oder Kursdienste.
Alle Daten kommen aus Dokumenten, die du selbst importierst, oder aus manueller Eingabe. PDF-Text und
Texterkennung (OCR) laufen lokal über PDFKit und Vision. Die gebaute App läuft in der macOS-Sandbox
**ohne** Netzwerkrecht – macOS selbst verhindert also jede Verbindung.

## Voraussetzungen

- macOS 14 (Sonoma) oder neuer
- Xcode 15 oder neuer (oder die Xcode Command Line Tools mit Swift 5.9+)

## Installation

```bash
cd PersonalFinanceOS
swift test                 # Tests ausführen
./scripts/build-app.sh     # baut build/Personal Finance OS.app (mit Sandbox)
```

Danach `build/Personal Finance OS.app` in den Ordner **Programme** ziehen. Beim ersten Start: Rechtsklick →
**Öffnen** (die App ist nur lokal ad-hoc signiert, nicht von Apple notarisiert).

Zum Entwickeln: `swift run PersonalFinanceOS` oder `Package.swift` in Xcode öffnen und das Schema
`PersonalFinanceOS` starten.

> Hinweis: Der Code wurde ohne Compiler erstellt. Vor der ersten Nutzung mit Claude Code kompilieren und
> testen lassen – siehe `CLAUDE.md`.

## Build über GitHub (ohne Xcode auf dem eigenen Mac)

1. Auf GitHub ein **privates** Repository anlegen und den Projektordner hochladen (`git push`).
2. Der Workflow `.github/workflows/build.yml` startet automatisch auf einer macOS-Maschine:
   Build → Tests → App mit Sandbox → Prüfung auf Netzwerkfreiheit.
3. Im Reiter **Actions** den Lauf öffnen. Grün: unter **Artifacts** `PersonalFinanceOS-app` herunterladen.
   Rot: Artefakt `build-protokolle` herunterladen und die Fehler beheben (lassen).
4. ZIP entpacken, App in **Programme** ziehen und einmalig die Download-Markierung entfernen
   (die App ist nur ad-hoc signiert, nicht notarisiert):
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Personal Finance OS.app"
   ```

Im Repository liegt nur Quellcode. Die `.gitignore` schliesst Datenbanken, PDFs, CSV/Excel-Dateien und Backups aus –
trotzdem nie Kontoauszüge in den Projektordner legen.

## Dokumentation

- `docs/HANDBUCH.md` – Benutzerhandbuch
- `docs/ARCHITEKTUR.md` – Aufbau, Module, Datenschutzkonzept
- `docs/DATENMODELL.md` – Tabellen, Entitäten, Rechenregeln
- `docs/STATUS.md` – Umsetzungsstand, bekannte Grenzen, offene Punkte
- `CLAUDE.md` – Anweisungen für die Weiterentwicklung mit Claude Code

## Datenablage und Backup

Datenbank und Originaldokumente liegen lokal unter
`~/Library/Containers/ch.local.personalfinanceos/Data/Library/Application Support/PersonalFinanceOS/`
(Sandbox-App). Backups erstellst du unter **Einstellungen › Daten & Backup** in einen Ordner deiner Wahl
(z. B. externe SSD). Jedes Backup enthält ein Manifest mit Prüfsummen und wird nach dem Erstellen automatisch
geprüft. Empfehlung: FileVault aktivieren.
