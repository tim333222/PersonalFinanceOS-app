# Umsetzungsstand

Stand: November 2026 · Version 0.12 – 86 Tests, UI-Selbsttest (Klicks, Live-Kurse, automatischer Import) grün

## Abgedeckte Anforderungen

| Anforderung | Umsetzung |
|---|---|
| 2 Datenschutz | Keine Netzwerkfunktion; Sandbox ohne Netzwerkrecht; `PrivacyGuardTests`; Prüfskript für das Bundle |
| 3 Dashboard | KPIs, Monatsübersicht, Privat/GmbH, 8 Grafiken mit Zeitraumfilter, Termine |
| Automatischer Import | Institut/Dokumentart/Kennungen erkennen (`DocumentIdentifier`), Konten selbst anlegen und wiedererkennen (`AccountLink`), Verlauf mit Rückgängig/Umhängen (`ImportRecord`) |
| 4 Import | PDF (Text + OCR), CSV, XLSX, TXT, Bilder; Spaltenerkennung, Datums-/Zahlenformate, Importprofile, Abstimmung, Duplikate inkl. Überlappungen |
| 5 Zeitliche Zuordnung | Sechs getrennte Zeitinformationen, Cashflow vs. wirtschaftlich, Vorauszahlungen, Kostenarten, Transfers, Kreditkarten |
| 6 Review-Center | Drei Sicherheitsstufen, Begründungen, Rückfragen, Lernen aus Bestätigungen, gemischte Händler |
| 7 Budget | Startbudget, versionierte Änderungen, Sparziele, Überschreitungsanalyse, 13. Monatslohn |
| 8 Vermögen | Depots, Positionen, Durchschnittskosten, Modified Dietz, Säule 3a mit **manuell gepflegtem** Maximalbetrag |
| 9 GmbH | Abschlüsse, Kennzahlen, Bewertungsmethoden, Darlehensregister, Konsolidierung ohne Doppelzählung |
| 10 Prognosen | Liquidität Monats-/Jahresende, Szenarien 1/5 Jahre mit bearbeitbaren Annahmen |
| 11–12 UI, Suche | 15 Bereiche, Filter, Volltextsuche, Detailansicht mit Herkunft |
| 13 Audit | Unveränderliche Originaldaten, Audit-Log, Rückgängig, Backup/Wiederherstellung, Exporte |
| Erfassen ohne Dokument | Geschenke/ausserordentliche Einnahmen (separat ausgewiesen), Einnahmen, Barausgaben, Bargeld-Transfers, Sachwerte |
| Design | Eigenes Logo und App-Icon, Designsystem (Petrol/Creme/Gold, hell/dunkel), gruppierte Seitenleiste, Willkommensseite |
| 14 Tests | Alle 10 geforderten Bereiche + 7 Pflichtszenarien + Speicher-, Import- und Datenschutztests |

## Bewusste Entscheidungen

- **Keine Bank- oder Broker-APIs** (auch nicht Saxo OpenAPI). **Einzige Ausnahme:** öffentliche Kurse und
  Wechselkurse über das Modul `FinanceMarket` (Yahoo Finance / Alpha Vantage / EZB über Frankfurter).
- **Keine App-Sandbox**, damit Updates (neue ad-hoc-Signatur) die Daten zuverlässig wiederfinden.
- **.xls (altes Excel)** wird nicht gelesen; die Datei in Excel/Numbers als .xlsx oder .csv speichern.
- **Budgetsumme**: Die genannten Positionen ergeben CHF 3'947 statt CHF 3'847. Die App rechnet mit der Summe der
  Positionen und weist auf die Differenz hin.

## Bekannte Grenzen

1. **Erkennung** ist regelbasiert (rund 30 Schweizer Institute). Unbekannte Institute werden über Dokumentart und
   Kennungen trotzdem zugeordnet; der Kontoname ist dann generisch und kann umbenannt werden.
2. **PDF-Kontoauszüge** werden mit einem allgemeinen Parser gelesen (Datum am Zeilenanfang, Beträge am Ende,
   Vorzeichen über Saldoveränderung). Je nach Bank-Layout kann das unvollständig sein; die Abstimmung zeigt das an.
   CSV-Exporte sind zuverlässiger.
2. **Depot-PDFs**: Aus PDFs wird nur der Gesamtwert übernommen, keine Einzelpositionen (dafür Excel/CSV-Export).
3. **Wechselkurse**: je Währung der aktuellste Kurs; historische Umrechnung pro Buchungsdatum fehlt.
8. **Yahoo Finance** ist frei zugänglich, aber nicht offiziell dokumentiert; bei Ausfall auf Alpha Vantage wechseln.
4. **Eine GmbH** in der UI (`primaryCompany`); das Datenmodell unterstützt mehrere.
5. **Aufteilen einer Buchung** auf mehrere Kategorien (Split) ist nicht umgesetzt.
6. **Performance**: Monatsverläufe werden bei jeder Anzeige neu berechnet. Bei vielen Jahren Daten Caching in
   `AppModel` einführen.
7. **Spesen**: Private Zahlungen für die GmbH erzeugen noch keine automatische Forderung gegenüber der GmbH.

## Offene Punkte (priorisiert)

1. Sandbox-Test XLSX-Import/-Export (Kindprozesse `zip`/`unzip`); falls blockiert, ZIP nativ implementieren.
3. Bankspezifische PDF-Parser anhand echter (anonymisierter) Auszüge ergänzen – jeweils mit Test.
4. Caching der Monatsauswertungen und Nettovermögensverläufe.
5. Historische Wechselkurse je Datum.
6. Split-Buchungen und Spesen-Forderungen gegenüber der GmbH.
7. Datei-Schutz zusätzlich zu FileVault (z. B. verschlüsselte Datenbank mit Schlüssel im Schlüsselbund).
