# Datenmodell

## Tabellen (SQLite, Schema-Version 1)

| Tabelle | Inhalt | Besonderheit |
|---|---|---|
| `entities(kind, id, payload, updated_at)` | Alle Stammdaten als JSON: Konten, Institute, Kategorien, Budgetzeilen, Regeln, Importprofile, Darlehen, Darlehensereignisse, Wertschriften, Depottransaktionen, Kurse, Positionsstände, Saldenstände, GmbH, Abschlüsse, Bewertungen, Erinnerungen, Wechselkurse, Einstellungen | Schemaflexibel; jede Änderung im Audit-Log |
| `transactions` | Buchungen (JSON-Payload + Indexspalten Konto, Datum, Betrag, Art, Kategorie, Status) | Weiches Löschen (`deleted`) |
| `transaction_originals` | Rohdaten der Importzeile + ursprünglicher Vorschlag | **Unveränderlich** (Trigger gegen UPDATE/DELETE) |
| `documents` | Originaldokumente (Name, SHA-256, Ablagepfad, OCR-Flag, extrahierter Text) | SHA-256 eindeutig → gleiche Datei wird erkannt |
| `import_batches` | Ein Eintrag pro Import mit Zusammenfassung | |
| `audit_log` | Vorher/Nachher-JSON, Aktion, Grund, Akteur, Zeitpunkt, `undone_by` | **Nur anfügen** (Trigger); Rückgängig erzeugt neuen Eintrag |
| `search_index` | FTS5 über Buchungstexte, Notizen, Dokumenttext | Fallback auf LIKE, falls FTS5 fehlt |

## Buchung (`Transaction`) – Zeitfelder

| Feld | Bedeutung |
|---|---|
| `transactionDate` | Kauf-/Transaktionsdatum (z. B. Kreditkartenkauf) |
| `bookingDate` | Buchung auf dem Konto |
| `valueDate` | Valuta |
| `paymentDate` | abweichendes Zahlungsdatum (optional) |
| `servicePeriod` | wirtschaftlicher Leistungszeitraum (Miete Dezember, Versicherung 01.01.–31.12.) |
| `budgetMonthOverride` | manueller Budgetmonat, falls kein Leistungszeitraum |

- **Cashflow-Monat** = Monat von `paymentDate ?? bookingDate`.
- **Wirtschaftliche Zuordnung**: Leistungszeitraum → anteilig nach Monatsgewicht (ganze Monate = 1,
  angebrochene = abgedeckte Tage / Monatstage), Rappen exakt verteilt; sonst Budgetmonat; sonst Monat von
  `transactionDate ?? bookingDate`.

## Buchungsarten und Wirkung

| Art | Klasse | zählt als |
|---|---|---|
| `expense`, `tax`, `loanInterestPaid` | Konsum | Ausgabe |
| `refund` | Konsum | reduziert Ausgaben |
| `income`, `loanInterestReceived`, `dividendReceived` | Einkommen | Einnahme |
| `internalTransfer`, `creditCardSettlement` | neutral | nichts |
| `pillar3aContribution`, `investmentTransfer`, `loanGranted`, `loanRepaymentReceived`, `loanTaken`, `loanRepaymentPaid`, `capitalContribution` | Vermögensumschichtung | Sparen/Vermögen, nie Konsum |
| `unclassified` | offen | **wird nicht gezählt**, separat ausgewiesen |

## Prüfstatus

| Status | Sicherheit | Wirkung |
|---|---|---|
| `autoHigh` | hoch | automatisch zugeordnet |
| `autoMedium` | mittel | zugeordnet, sichtbarer Hinweis im Review-Center |
| `needsReview` | niedrig | Art/Kategorie offen, nur Vorschlag gespeichert, zählt nicht |
| `confirmed` | – | vom Benutzer bestätigt |

## Saldo eines Kontos

`Saldo(Stichtag) = letzter bestätigter Stand ≤ Stichtag (Auszug/Bewertung/manuell) + danach gebuchte Transaktionen`.
Ohne Stand wird der Anfangssaldo verwendet; ohne beides wird der Saldo als unvollständig markiert.
Negative Salden sind Verbindlichkeiten (z. B. Kreditkarte).

## Darlehen

`Restbetrag = Auszahlungen (oder Darlehensbetrag, falls keine erfasst) − Tilgungen − Verzichte`.
Aufgelaufener Zins: 30/360 auf den Restbetrag seit letzter Zinszahlung – als Schätzung gekennzeichnet.

## Einstellungen (Auszug)

| Feld | Inhalt |
|---|---|
| `incomePlan` | Einkommenszeilen, Lohnzahlungen pro Jahr (13), Auszahlungsmonat 13. Monatslohn |
| `savingsGoals` | freies Sparen, 3a, Puffer |
| `pillar3aLimits` | Maximalbetrag je Jahr – **manuell gepflegt**, nie aus dem Internet |
| `forecast` | Szenarien (Rendite, Sparfaktor), Basiszeitraum, vom Benutzer bestätigt? |
| `preferredValuationMethod` | Buchwert / manuelle Schätzung / Gewinn-Multiplikator |
| `incomePeriods` | Einnahmen für einzelne Monate oder Zeiträume (überschreibt das normale Einkommen im Budget) |
| `budgetSpecials` | Sonderbudgets (seit 2.0): Name, Kategorie, Gesamtbetrag, von/bis, Rest-Regel, entschieden, Plan |
| `specialPlans` | Zeitraum-Pläne des Coachs mit Protokoll (angelegte/veränderte Budgetzeilen, Sonderbudgets) |

## Budget (seit 2.0)

- **Budgetzeile** (`BudgetLine`): Betrag je Kategorie ab `validFrom`, optional bis `validTo`. `kind = .period` (fehlt bei
  älteren Zeilen = normal) heisst „gilt nur in diesem Zeitraum“: im Zeitraum hat sie Vorrang, danach gilt wieder die
  jüngste normale Zeile. Änderungen nur über `BudgetLineEditor` (nur Monat / ab Monat / Zeitraum).
- **Sonderbudget** (`BudgetSpecial`): kommt zum Budget der Kategorie dazu, Anteil je Monat frankengenau
  (`share(in:)`, Summe = Gesamtbetrag), spart im Zeitraum an. Am Ende entscheidet die Rest-Regel über den Übertrag
  (`EnvelopeEngine.carryOut`): „zurück ins Budget“ verfällt, sonst bleibt der Rest einen Monat verfügbar.
- **Topf** (`EnvelopeLine`): verfügbar = Budget + Sonderbudget + Übertrag + Zuteilungen (inkl. „Geld verschieben“).
