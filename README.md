# Personal Finance OS

Lokale Finanzzentrale für macOS: Konten, Kreditkarten, Budget, Investments, Säule 3a, eigene GmbH und
Darlehen – mit intelligentem Dokumentenimport, Review-Center und lückenlosem Änderungsprotokoll.

**Datenschutz:** Alle persönlichen Daten bleiben lokal. Es gibt keine Anbindung an Banken oder Broker –
Kontodaten kommen aus Dokumenten, die du selbst importierst. Die **einzige** Internetverbindung ist der Abruf
öffentlicher Kurse (Yahoo Finance oder Alpha Vantage) und Wechselkurse (EZB über Frankfurter). Dabei werden nur
Tickersymbole, ISINs und Währungscodes gesendet; jeder Zugriff wird protokolliert und ist abschaltbar.
Erzwungen durch Tests: Netzwerkcode existiert nur im Modul `FinanceMarket`, das keinen Zugriff auf deine Daten hat.

## Voraussetzungen

- macOS 14 (Sonoma) oder neuer
- Xcode 15 oder neuer (oder die Xcode Command Line Tools mit Swift 5.9+)

## Installation und Updates

Jede erfolgreiche Version erscheint unter **Releases** im GitHub-Repository als ZIP mit Installationsprogramm:

1. Neuestes Release öffnen, `PersonalFinanceOS-….zip` herunterladen und entpacken.
2. Rechtsklick auf **Installieren.command** → **Öffnen** (einmal bestätigen).
3. Die App wird nach /Programme installiert bzw. ersetzt und gestartet.

**Deine Daten bleiben bei Updates erhalten.** Sie liegen in `~/Library/Application Support/PersonalFinanceOS`,
ausserhalb des Programms. Ein Update ersetzt nur das Programm; vor dem ersten Start einer neuen Version legt
die App automatisch ein geprüftes Backup an (Ordner „Automatische Backups“, die 8 neuesten bleiben).
Daten früherer Versionen (Sandbox-Speicherort) werden beim ersten Start einmalig übernommen.

Selbst bauen: `swift test && ./scripts/build-app.sh` → `build/PersonalFinanceOS-<Version>-build<N>.zip`.

Zum Entwickeln: `swift run PersonalFinanceOS` oder `Package.swift` in Xcode öffnen und das Schema
`PersonalFinanceOS` starten.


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

Datenbank und Originaldokumente liegen lokal unter `~/Library/Application Support/PersonalFinanceOS/`. Backups erstellst du unter **Einstellungen › Daten & Backup** in einen Ordner deiner Wahl
(z. B. externe SSD). Jedes Backup enthält ein Manifest mit Prüfsummen und wird nach dem Erstellen automatisch
geprüft. Empfehlung: FileVault aktivieren.
