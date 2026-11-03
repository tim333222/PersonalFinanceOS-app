# Architektur

## Grundsätze

1. **Keine Netzwerkfunktion.** Kein Modul verwendet Netzwerk-APIs. Durchgesetzt auf drei Ebenen:
   im Code (`PrivacyGuardTests` durchsucht alle Quellen), im Build (Sandbox-Entitlements ohne Netzwerkrecht)
   und im Bundle (`scripts/verify-no-network.sh` prüft Entitlements und gelinkte Frameworks).
2. **Korrektheit vor Funktionsumfang.** Alle Finanzberechnungen sind reine Funktionen in `FinanceCore`,
   ohne UI und Datenbank, und vollständig testbar.
3. **Nichts geht verloren.** Originaldaten sind unveränderlich, jede Änderung ist protokolliert und umkehrbar.
4. **Bei Unsicherheit fragen.** Niedrige Sicherheit führt nie zu einer stillen Zuordnung.

## Module

```
FinanceApp (SwiftUI)
   │  AppModel (@Observable, @MainActor) – einzige Brücke zwischen UI und Logik
   ├── FinanceImport   Dokumente lesen (PDFKit, Vision-OCR, XLSX, CSV, TXT) → DocumentAnalysis
   ├── FinanceStore    SQLite, Repository, Audit/Undo, Backup, Export
   └── FinanceCore     Domäne + alle Berechnungen + Parser (kein I/O)
```

### FinanceCore

| Bereich | Typen | Aufgabe |
|---|---|---|
| Kalender | `LocalDate`, `YearMonth`, `ServicePeriod` | Tagesgenaue Daten ohne Zeitzone, Leistungszeiträume mit Monatsgewichten |
| Geld | `Money`, `CurrencyConverter`, `MoneyAccumulator` | Ganzzahl-Rappen, exakte Verteilung (grösste Reste), Umrechnung nur mit erfassten Kursen |
| Domäne | `Models.swift`, `AppSettings` | Konten, Buchungen, Kategorien, Budget, Darlehen, Wertschriften, GmbH |
| Zeitliche Zuordnung | `AccrualEngine` | Cashflow-Monat vs. wirtschaftliche Monatsanteile, Vorauszahlungen, Rechnungsabgrenzung |
| Auswertung | `CashflowAnalyzer`, `IncomeNormalizer` | Monatsübersicht beider Perspektiven, Sparquote, 13. Monatslohn |
| Duplikate/Transfers | `DuplicateDetector`, `TransferMatcher` | Mehrfachmengen-Duplikaterkennung, Gegenbuchungen zwischen eigenen Konten |
| Klassifizierung | `TransactionClassifier`, `RuleLearner`, `MerchantKnowledgeBase`, `PeriodExtractor` | Vorschläge mit Sicherheit, Begründung, Rückfragen; Lernen aus Bestätigungen |
| Vermögen | `BalanceEngine`, `LoanLedger`, `NetWorthCalculator` | Saldi aus Ständen + Buchungen, Darlehensregister, privat/GmbH/konsolidiert |
| Anlagen | `PortfolioEngine`, `PerformanceEngine`, `Pillar3aEngine` | Durchschnittskosten, Modified Dietz, 3a-Jahresbeträge gegen Maximalbetrag |
| Planung | `BudgetEngine`, `ForecastEngine`, `RecurringDetector`, `ReminderEngine` | Budget mit Versionen, Prognosen mit bearbeitbaren Annahmen, Erinnerungen |
| Parser | `CSVParser`, `TabularImporter`, `StatementTextParser`, `CompanyStatementExtractor`, `ValuationExtractor`, `PositionImporter`, `ImportPlanner` | Rohdaten → geprüfte Importvorschläge |

### FinanceStore

- `SQLiteDatabase`: dünne Schicht über der System-SQLite (WAL, `synchronous=FULL`, `secure_delete`).
- `FinanceRepository`: generische Entitäten (JSON-Payload je Typ), Buchungen in eigener Tabelle mit
  Indexspalten, unveränderliche Originaldaten, Audit-Log mit Rückgängig, FTS5-Volltextsuche (Fallback LIKE),
  Ablage der Originaldokumente nach SHA-256 (Ordnerrechte 0700).
- `BackupService`: Online-Backup der Datenbank + Dokumente + Manifest mit Prüfsummen; Wiederherstellung legt
  den aktuellen Stand vorher als Sicherheitskopie ab.
- `ExportService`: CSV (UTF-8 mit BOM, Semikolon), XLSX (Office Open XML), vollständiger JSON-Export.

### FinanceImport

`DocumentReader` liest Dateien lokal; `DocumentAnalyzer` erkennt den Dokumentzweck (Kontoauszug,
Positionsauszug, Vermögensauszug, GmbH-Abschluss, Archiv), ordnet über die IBAN das Konto zu und wendet
gespeicherte Importprofile an. Die Analyse läuft im Hintergrund (`Task.detached`), damit OCR die UI nicht blockiert.

## Importablauf

```
Datei ─► DocumentReader ─► DocumentAnalysis ─► ImportPlanner ─► Vorschau (Benutzer) ─► commitImport (atomar)
          (PDF/OCR/XLSX)    (Zweck, Konto,      (Klassifizierung,   (übernehmen/        (Dokument, Batch,
                             Spalten, Abstim-    Duplikate,          auslassen,          Buchungen, Original-
                             mung)               Transfers)          Profil speichern)   daten, Saldo, Audit)
```

Die Abstimmung (`Reconciliation`) prüft bei PDF-Auszügen, ob die Summe aller erkannten Buchungen exakt der
Differenz zwischen Anfangs- und Schlusssaldo entspricht. Weicht sie ab, wird der Import deutlich als unsicher markiert.

## Vermeidung von Doppelzählungen

| Situation | Regel |
|---|---|
| Kreditkarte | Einzelkäufe auf dem Kartenkonto sind Ausgaben; Abbuchung auf der Bank und Zahlungseingang auf der Karte sind `creditCardSettlement` (neutral). |
| Transfer eigene Konten | Beide Seiten `internalTransfer`/`pillar3aContribution`/`investmentTransfer` und gegenseitig verknüpft. 3a wird nur einmal gezählt. |
| Darlehen an GmbH | Privat: Bank −, Forderung + (aus Darlehensregister). GmbH: Bank +, Verbindlichkeit +. Keine Konsumausgabe. |
| Beteiligung | Separat ausgewiesen, nie automatisch im privaten Nettovermögen. |
| Konsolidierung | Privates Nettovermögen (ohne Beteiligung) + Eigenkapital GmbH × Anteil; Forderung gegen Gesellschafterdarlehen eliminiert, zeitliche Differenz ausgewiesen. |
| Depotwertänderung | Anlageerfolg = Endwert − Anfangswert − Nettoeinzahlungen; nie Einkommen. |
