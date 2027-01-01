# Umsetzungsstand

Stand: 2. Januar 2027 · Version 2.3 (im CI gebaut und getestet).
Vorher: 2.2 (Steuerpflicht je Einnahme, Freibeträge, Abzüge).

## Version 2.3 – Abschluss nachvollziehbar, Jahresabschluss, Überschuss planen

Anforderung (2.1.2027): „Der Abschluss muss übersichtlicher sein – ich muss alle Transaktionen besser nachvollziehen können …
Jahresabschluss z. B. Schwamm drüber, heilen, entscheiden, wie viel vom Überschuss ich ins neue Jahr mitnehme … Investments
planen (Effekt, wenn ich den Überschuss in Säule 3a, Saxo stecke) – die ultimative Finanzapp.“

- **Monat nachvollziehen** (`MonthTraceView`, auch als Fenster aus dem Budget): Geldfluss, Ausgaben je Kategorie (verfügbar,
  ausgegeben, Rest) aufklappbar bis zur Buchung, Einnahmen mit Steuerpflicht, Kontobewegungen (Anfang + Eingänge − Ausgänge
  = Ende, Abweichung durch Auszugsstand ausgewiesen), nicht gezählte Flüsse und ungeprüfte Buchungen, jeweils mit Sprung in die
  gefilterte Buchungsliste.
- **Entscheiden neu**: Kennzahlen überzogen/übrig/unter dem Strich, Sammelaktionen („Mit Resten verrechnen“, „Schwamm
  drüber“, „Alles mitnehmen“), je Topf Wahl mit Wirkungssatz und „Warum? Buchungen zeigen“. Verrechnen automatisch über
  `ClosingPlanner.offset` (grösstes Defizit zuerst, nur Reste, die sonst verfallen). Reste mit klarer Dreifach-Wahl.
- **Jahresabschluss** (`YearClosingView`, Dezember-Abschluss Schritt „Jahr“ und Seite **Jahr & Planung**): Rückblick
  (`ClosingPlanner.review`), Chart gespart je Monat, Kategorien, Töpfe ins neue Jahr mit „Schwamm drüber – neu starten“,
  Startguthaben (`ClosingPlanner.distributeStart`: erst Defizite, Rest anteilig), Notgroschen. `AppSettings.closedYears`.
- **Überschuss planen** (`SurplusPlanner`): Säule 3a, Depot, Sparkonto mit eigenen Renditeannahmen (Standard: bestätigte
  Annahme „Neutral“, sonst 0 %), Wert über 5–30 Jahre, Steuerersparnis 3a über `SwissTax` (3a-Spielraum beachtet),
  Gesamteffekt, Warnungen; Plan gespeichert in `AppSettings.surplusPlan` (tolerant).
- Eingabefelder für Beträge übernehmen jetzt auch Werte aus Schnellwahl-Knöpfen.

## Version 2.2 – Steuerpflicht je Einnahme, Freibeträge und alle üblichen Abzüge

Anforderung (1.1.2027): „Es muss auch Steuerfreibeträge auf Einkommen einrechnen + mir erlauben, bei Einnahmen zu sagen,
ob steuerpflichtig oder nicht (wenn z. B. Mutter Geld schickt, ist das ja nicht einkommensteuerpflichtig).“

- **Steuerpflicht je Einnahme** (`TaxableIncome`, FinanceCore): Lohn, Nebenerwerb, Zinsen/Dividenden, Ersatzeinkommen
  (Taggelder, Arbeitslosenentschädigung, Erwerbsersatz) und Renten steuerpflichtig; Geschenke, Erbschaften, Geld von der
  Familie, Unterstützungen, Stipendien, Sold, Rückzahlungen/Rückerstattungen, private Verkäufe steuerfrei (Art. 24 DBG,
  Wegleitung AG). Geld von Privatpersonen: steuerfrei, zur Bestätigung markiert; unbekannte übrige Einnahmen: vorsichtig
  steuerpflichtig, markiert. Kurze Stichworte nur als ganzes Wort (z. B. „ALV“ ≠ „Alvaro“).
- **Festlegen durch den Benutzer**: `Transaction.taxTreatment` (tolerant, ältere Daten bleiben lesbar) über die Seite
  Steuern (Status-Menü je Einnahme, Filter „Zu prüfen“) oder die Buchungsdetails („Für die Steuern“), mit Audit-Trail.
  Geplante Einnahmen des Einkommensplans können als steuerfrei markiert werden (`TaxProfile.taxFreePlanLines`).
- **Prognose nur mit steuerpflichtigen Einnahmen**, getrennt nach Lohn, Nebenerwerb, übrigen Einkünften und Erträgen;
  steuerfreie Summe separat ausgewiesen. Import-Hinweis nennt steuerfrei erkannte Einnahmen.
- **Freibeträge und Abzüge** (`SwissTax`): Nebenerwerbspauschale 20 % (800–2'400), Weiterbildung/Studium (AG 18'000,
  Bund 13'000/13'100), Spenden (ab 100, max. 20 %), Krankheitskosten über 5 % Selbstbehalt, Kinderbetreuung
  (AG 25'000, Bund 25'800/25'900 je Kind), Unterstützungsabzug (AG 2'600, Bund 6'800 + 700 Versicherung), Einkauf
  Pensionskasse, Schuldzinsen (max. Vermögensertrag + 50'000, aus dem E-Steuerauszug automatisch). Der zusätzliche
  Sozialabzug für tiefe Einkommen (AG bis 2026) richtet sich jetzt nach dem Reineinkommen vor den Sozialabzügen.
  Abzüge Kanton und Bund getrennt angezeigt. „Steuerfrei bis Nettolohn …“ (`taxFreeSalaryLimit`) für Kanton und Bund.
- Quellen: ESTV Rundschreiben kalte Progression 2027 (Abzüge DBG 2026/2027), ESTV Steuerbuch Kanton Aargau,
  Wegleitung zur Steuererklärung 2025 Kanton Aargau, Merkblatt Weiterbildungskosten AG 2026.

## Version 2.1 – Auszüge fehlerfrei einlesen, E-Steuerauszug, Steuerprognose, Touch ID

Anforderung (1.1.2027): „Komplett richtig alle Auszüge einlesen … eTax auslesen von Saxo, Kreditkartenabrechnungen …
alles besser prüfen (idealerweise mit KI – also Qwen) und wirklich jede einzelne Position perfekt analysieren – lieber
geht es ein paar Minuten und ist dafür fehlerfrei.“ Dazu: Steuerprognose je Wohnort (Aarau) mit jeder Einnahme,
einfacheres Design, 100 % Privatsphäre, Sperre mit Fingerabdruck.

- **E-Steuerauszug (eCH-0196)** lesen (`ETaxReader`, FinanceImport): PDF417-Barcodes der Barcode-Seiten mit Vision,
  Macro-PDF417 zusammensetzen (`PDF417Macro`, FinanceCore: Text-/Byte-/Zahlen-Modus, Segmentnummer, Datei-ID,
  Abschlusszeichen, Reihenfolge egal), zlib entpacken (Adler-32 geprüft), XML lesen (`TaxStatementParser`, Versionen 1.x
  und 2.x). Eingebettete XML-Anhänge werden zuerst verwendet. In sich geprüft (`TaxStatementCheck`): Summen je Wertschrift
  und Konto, Total = Konten + Wertschriften, Bestand Anfang + Mutationen = Ende, Verrechnungssteuer 35 %.
- **Import des E-Steuerauszugs** (`TaxImport`): Depot finden oder anlegen, Bestand per 31.12. mit dem Positionsstand
  der App vergleichen (Abweichungen je Wertschrift) oder – falls keiner da – übernehmen; Konten über IBAN zuordnen
  (Saldo per 31.12.); Dividenden und Zinsen netto als Einnahmen (brutto, Verrechnungssteuer, Quellensteuer, Rückbehalt USA
  in der Begründung), bereits gebuchte Dividenden werden erkannt (±7 Tage, ±3 %) und nicht doppelt erfasst.
  Testdokument: fiktives Beispiel des Projekts OpenSteuerauszug (MIT-Lizenz) in `Tests/FinanceImportTests/Fixtures`.
- **Steuern** (neuer Bereich, Gruppe Vermögen): Prognose Kanton Aargau + Gemeinde (Standard Aarau) + Kirche + Bund +
  Vermögenssteuer (`SwissTax`, FinanceCore; Tarife 2026 und 2027 inkl. Tarif B, Steuerfüsse Aarau, Abzüge, Teilbesteuerung
  qualifizierter Dividenden ist vorbereitet). Grundlage aus den Buchungen plus Plan für die übrigen Monate (`taxBasis`),
  Rücklage pro Monat, Grenzsteuersatz, „Steuer auf jeder Einnahme“, 3a-Tipp mit Ersparnis, E-Steuerauszüge mit Werten
  für die Steuererklärung. Angaben & Steuerfüsse je Jahr im `TaxProfile` (tolerant gespeichert in `AppSettings`).
- **Jede Buchung gegenlesen** (`ImportCrossCheck`, FinanceCore): Die lokale KI (Qwen3-8B zuerst, Apple Intelligence als
  Rückfall) liest jeden PDF-Auszug ein zweites Mal (JSON, `AIJSONReader`, jede Zahl muss wörtlich im Dokument stehen).
  Vergleich Buchung für Buchung: bestätigt / andere Richtung / anderer Betrag / anderes Datum / nicht gefunden / nur von
  der KI gefunden. Abweichungen kommen mit Begründung ins Review-Center (`needsReview`, zählen nicht); geht die
  Saldo-Abstimmung mit den Regeln auf, werden sie nur vermerkt. Depotauszüge: jede Position (Stückzahl, Wert).
  Fortschritt je Abschnitt im Fenster. Einstellung „Gründlich gegenlesen“ (Einstellungen › KI › Import, Standard ein).
  Der KI-Import funktioniert jetzt auch nur mit Qwen (vorher nur mit Apple Intelligence).
- **Kartenabrechnungen robuster**: Cembra (Spalten Einkaufs-Datum/Verbucht am/Gutschrift/Belastung, Fremdwährungszeile),
  Viseca (Gutschrift mit nachgestelltem Minus), Swisscard CSV (Debit/Credit-Spalte, „Pending“, italienisch „Valuta“ =
  Währung), UBS CSV (Belastung/Gutschrift in Abrechnungswährung), PostFinance CSV mit Vorspann, Viseca CSV (autorisierte
  Vormerkungen übersprungen), viele französische/italienische/englische Spaltennamen.
- **Saxo-Portfoliobericht** im aktuellen Layout (Nicht realisierter G/V, Marktwert %) getestet.
- **Sperre mit Touch ID** (`AppLock`): beim Öffnen, nach 5 Minuten im Hintergrund, bei Bildschirmschlaf; macOS prüft,
  die App speichert nichts. Abschaltbar unter Einstellungen › Daten & Backup. Nie im Selbsttest/beim Rendern.

Privatsphäre: alles lokal; kein neuer Netzwerkzugriff (Tarife und Steuerfüsse sind in der App hinterlegt).

## Version 2.0 – Budget neu gebaut

Anforderung (26.12.2026): „Es muss besser alles angepasst werden können, die Budgets einfacher, Sonderbudgets als Option,
die auslaufen … alle bekannten Budget-App-Funktionen und noch viel mehr.“

- **Jede Änderung mit klarer Gültigkeit** (`BudgetLineEditor`, FinanceCore): „nur diesen Monat“, „ab diesem Monat“ oder
  „Zeitraum von … bis …“. Zeitraum-Zeilen (`BudgetLine.kind = .period`, tolerant: ältere Zeilen = normal) haben im Zeitraum
  Vorrang, danach gilt automatisch wieder das normale Budget. Eine dauerhafte Änderung lässt spätere Zeiträume (z. B. einen
  Plan) stehen. Eine einzige, getestete Stelle für Budget-Seite, „Alle Beträge“, Coach, Limit und Pläne.
- **Rückgängig** für jede Budgetänderung (Leiste oben auf der Budget-Seite).
- **Sonderbudgets als eigene Schicht** (`BudgetSpecial`, gespeichert in `AppSettings.budgetSpecials`, tolerant): Betrag für
  einen Zweck in einem Zeitraum (z. B. London CHF 1'000, Januar–April, Kategorie Ferien). Kommt zum normalen Budget dazu,
  wird frankengenau auf die Monate verteilt, spart im Zeitraum an und läuft am Ende aus. Rest-Regel je Sonderbudget:
  zurück ins allgemeine Budget, im Folgemonat noch verfügbar oder im Monatsabschluss fragen. Anlegen, bearbeiten,
  vorzeitig beenden, verlängern, löschen – auf der Budget-Seite und in der Kategorie.
- **Monatsabschluss**: endende Sonderbudgets mit Rest und Wahl je Sonderbudget; Pläne werden damit abgeschlossen.
- **Coach-Pläne** legen Sonderbudgets an (statt sie in die Budgetzeilen einzurechnen); laufende Posten nur im Zeitraum.
  Umstellung bestehender Pläne aus 0.56–0.58 einmalig beim Start (`migrateBudgetTwoOnce`).
- **Geld verschieben** zwischen Kategorien (nur im Monat), **Einnahmen je Monat oder Zeitraum** direkt in der Budget-Leiste.
- **Alle Beträge bearbeiten** mit Gültigkeit und **„Schnell ausfüllen“** (`BudgetQuickFill`: wie Vormonat budgetiert, wie
  Vormonat ausgegeben, Durchschnitt 3 Monate – aufgerundet, nie unter die realistische Untergrenze; nur flexible Posten).
- **Jahresplan** (`BudgetYearPlan`): zwölf Monate auf einen Blick mit Zeiträumen, Sonderbudgets, Einnahmen, Sparen und
  freiem Betrag; Klick öffnet den Monat mit der Kategorie.
- Kategorie-Details: Betrag mit Gültigkeit und Vorschau, Ø und „wie Vormonat“, Verlauf (6 Monate Budget vs. Ausgaben),
  Sonderbudgets der Kategorie, „Budget entfernen“ nur im Monat oder ab Monat. Kacheln zeigen Sonderbudget und Zeitraum an.
- UI-Selbsttest prüft Gültigkeiten, Rückgängig, Sonderbudget (Verteilen, Ansparen, Rest-Regel, vorzeitig beenden),
  Geld verschieben und Einnahmen je Monat in der laufenden App.

## Version 0.58 – Pläne werden verlässlich übernommen

- Zeitraum-Pläne lassen sich immer übernehmen (bei unerreichbarem Wunschbetrag als „Trotzdem übernehmen“ mit realistischen
  Beträgen); im Gespräch genügt „übernehmen“ / „ja, so umsetzen“ (`BudgetIntentParser.isAcceptance`).
- Nach dem Übernehmen springt die Budget-Seite in den ersten Plan-Monat und bestätigt, was gesetzt wurde; Monate im Plan
  zeigen „Plan … aktiv“ mit „Plan aufheben“.
- Jeder Plan protokolliert angelegte und veränderte Budgetzeilen (`SpecialBudgetPlan.createdLineIDs/originalLines`, tolerant
  dekodiert): ein neuer Plan im selben Zeitraum ersetzt den alten (vorher blieb z. B. der Mai aus „Januar–Mai“ stehen),
  „Plan aufheben“ stellt das Budget wieder her. Zeilen, die im Zeitraum beginnen, überdecken den Plan nicht mehr.
- Defizite aus dem Vormonat werden im Vorschlag genannt; „sauber starten“ deckt sie beim Übernehmen aus der Reserve.

## Version 0.57 – Realistische Schweizer Untergrenzen

- `SwissLivingCosts` (FinanceCore): Untergrenzen pro Person, sparsam statt Sozialhilfe-Niveau (Lebensmittel 250, Arzt 20,
  Strom/Serafe/Haushalt 40, Handy 30, Kleidung 30); Ferien, Geschenke, Ausgang, Restaurants, Abos dürfen bis null;
  Steuern/Versicherungen/Gebühren nie automatisch. Anhaltspunkte: Budgetberatung Schweiz 2025/26 (Einzelperson, Studierende).
- Kürzen in Stufen (`SwissLivingCosts.cut`): zuerst Freizeit/Ferien, dann Übriges (höchstens halbieren), Grundbedarf zuletzt –
  in Sparziel-Planer, Zeitraum-Plan, Ausgabenlimit und „Grundlegendes“. Reicht es realistisch nicht, sagt die App das
  („mindestens CHF … laufend“) statt CHF 45 Lebensmittel zu planen. Vorgaben unter dem Minimum gelten, mit Hinweis.
- Lernende Vorschläge senken nie unter das Minimum; die KI kennt die Regel für ihre Erklärungen.

## Version 0.56 – Sonderbudgets mit Ende, Gespräch ohne Ausreisser

- Antworten auf einen Vorschlag ändern nur, was die Regeln sicher verstehen; die KI ändert im Gespräch keine Zahlen mehr
  (vorher: „Ende April … zurück ins allg.“ → erfundenes Sparziel, Limit, fix/flexibel-Listen). Zustimmung („perfekt“) ändert nichts.
  Im Zeitraum-Plan gelten Termine/Ziele aus Antworten nicht.
- Regel für den Rest (`SpecialLeftoverPolicy`: fragen / zurück ins allgemeine Budget / behalten) aus „wenn in den Sonderbudgets
  etwas übrig bleibt, zurück ins Budget“.
- `SpecialBudgetPlan` (AppSettings.specialPlans): beim Übernehmen gespeichert, Ansparen der Sonderbudget-Kategorien im Zeitraum
  eingeschaltet (Geld vom Januar ist im April noch da). Im Monatsabschluss des letzten Monats: Übersicht je Kategorie und
  Entscheid; „zurück“ bucht den Rest (höchstens den Sonderbetrag) als Gegenbuchung im Folgemonat aus.
- Budget-Seite zeigt laufende Sonderbudgets („Ferien noch …“).

## Version 0.55 – Zeitraum-Pläne mit Sonderbudgets

- Parser: Zeitraum („Januar bis Mai“, `periodFrom/To`), genannte Monatszahl („in diesen 4 Monaten“), Einnahmen im Zeitraum
  („3300 CHF Einnahmen“ – kein Sparziel mehr), „nur 1'300 ausgeben“ als Limit, Sonderbudgets („fürs Auto 800“, „für London 1'000
  (Ferien)“ → `SpecialBudget` mit Kategorie: Reise-Stichwort → Ferien, Auto → Wartung, sonst Sonstiges).
- `PeriodPlanner` (FinanceCore): pro Monat Einnahmen − laufende Ausgaben (aufs Limit, Fixkosten bleiben) − Sonderbudgets
  (gleichmässig verteilt) = Sparen; prüft Monatszahl und genannten Sparbetrag („deine 1'200 passen zu 4 Monaten“).
- Übernehmen: Budgetzeilen nur für den Zeitraum (`validTo`), Einkommen für den Zeitraum (`AppSettings.incomePeriods`,
  `BudgetEngine.report(incomeOverride:)`). Danach gilt wieder das bisherige Budget.
- KI ergänzt Wünsche nur noch, wenn die Regeln nichts verstanden haben (vorher verfälschte sie klare Angaben).

## Version 0.54 – Mit dem Coach hin und her schreiben, Budget nach Vorgaben

- Parser: Beträge je Kategorie („Restaurants 300“, „150 für Ausgang“, „Lebensmittel auf 450“) und „Grundlegendes 2'000“
  (`BudgetIntent.categoryAmounts`/`basicsTotal`); „ich verdiene 5'000“ = Einkommen ab sofort. Sparsätze bleiben Sparziele.
- `BudgetComposer` (FinanceCore): Vorgaben setzen und sperren, Grundbedarf anteilig auf „Grundlegendes“, Rest über den Planer
  (Sparziel bzw. Einkommen); Änderungen immer gegenüber dem heutigen Budget.
- Gespräch: Ist ein Vorschlag offen, geht jede Eingabe als Antwort darauf (`replyToCoach`): Anpassung über
  `BudgetIntent.updated(with:)` („Ausgang lieber 200“, „nur 800 sparen“, „bis August“), Fragen beantwortet die KI aus den Zahlen
  des Vorschlags. Verlauf in der Vorschlagskarte, Vorgaben mit 📌.

## Version 0.53 – Abstimmung verständlich, Revolut ausstehend/storniert

- PDF-Text: Abschnitte „Ausstehend vom …“, „Rückgängig gemacht vom …“, „Pending/Reverted from …“ werden nicht als Buchungen
  übernommen (Hinweis beim Import); regulärer Abschnitt („Kontotransaktionen vom …“) beendet das Überspringen.
- Abstimmung (`BalanceGapCard`): Rechnung in drei Zeilen, Erklärung in Alltagssprache, Hinweis „Konto kann nicht ins Minus“,
  Buchungen mit genau dem Differenzbetrag (`BalanceContinuity.candidates`) zum Entfernen, Sprung in die Buchungsliste mit
  Konto- und Datumsfilter (`transactionFilterRequest`).

## Version 0.52 – Monatskarte verlässlich

- Regeln des Monats-Fahrplans als `MonthProgress` (FinanceCore, `Release052Tests`): laufender Monat ist nie „abgeschlossen“,
  braucht keine Auszüge (Belege/Abschliessen „später“, Fortschritt nur über mögliche Schritte); fällig ist der älteste
  nicht abgeschlossene Monat seit Start, ab dem 28. auch der laufende.
- Abschlüsse je Monat (`AppSettings.closedMonths`, tolerant dekodiert); einmalige Übernahme aus `lastCheckInMonth`, wobei
  ein zu früh abgeschlossener laufender Monat nicht zählt. Abschluss zurücknehmen per Rechtsklick; ⇧⌘M nur, wenn fällig.
- Depot/3a: Auszug freiwillig (ausser Rhythmus gesetzt); Auszugsleiste erst nach Monatsende.
- Abstimmung: mit denselben Buchungen wie die Kontostände (inkl. Kartenzahlung), mit ≥2 Auszügen ohne manuelle Stände,
  Differenz „ist erklärt“ markierbar (`acceptedBalanceGaps`); Karte nennt Konto, Datum und Betrag.

## Version 0.51 – Buchungen, Anlagen, Coach schliessen

- Buchungen (vorher „Transaktionen“): Liste nach Tagen gruppiert (Tagessumme, „Heute/Gestern“), Kategorie-Symbol, Händler gross,
  Kategorie · Konto darunter, Betrag rechts; Schnellfilter Alle/Ausgaben/Einnahmen/Zu prüfen, Sortierung, Summen Ein-/Ausgaben,
  Kontextmenü Aufteilen/Verteilen. Ersetzt die achtspaltige Tabelle.
- Anlagen (vorher „Investments“): Positionen als Kacheln (Wert, Gewinn-Pille, Kurs, Anteil), Gewinn/Verlust je Position als Balken.
- Coach-Fenster: ✕ oben rechts, esc, Klick daneben und Bereichswechsel schliessen es (`dismissDock`); ein offener Vorschlag bleibt
  erhalten und lässt sich über „Vorschlag“ in der Leiste wieder öffnen. Befehlspalette: esc-Knopf und `onExitCommand`.

## Version 0.50 – Befehlspalette, ruhigere Seiten

- ⌘K / „Suchen oder fragen“ oben in der Seitenleiste: `CommandPalette` findet Bereiche, Aktionen, Budget-Kategorien und Buchungen
  (`QuickMatch` in FinanceCore, getestet in `Release050Tests`) und gibt Fragen/Wünsche an den Coach (`askFromPalette` → `coachSend`).
- Seitenleiste: „Coach“ statt „Assistent“, GmbH/Darlehen nur mit Daten (`isSectionInUse`), Budget zeigt, was noch frei ist.
- Gemeinsamer Seitenkopf `PageHero` (grosse Zahl, Chips, Verlauf/Ring) statt KPI-Reihen auf Konten, Anlagen und Säule 3a;
  Aufteilungen als `SplitBar` statt drei Ringdiagrammen; 3a-Maximalbetrag als Fortschrittsring mit Bearbeiten-Popover.

## Version 0.43 – ein Coach für die ganze App

- `CoachDock` auf jeder Seite (ausser Coach, Einstellungen, Import): Vorhaben → Vorschlag (Budget-Planer), Fragen → Antwort aus dem
  gemeinsamen Gespräch (`AppModel.coachSend`, Weiche `BudgetIntentParser.looksLikeQuestion`/`isActionable`), ✨ → Einschätzung
  passend zum Bereich. Alte KI-Karten (`AIBriefCard`, `AIInsightCard`) entfernt; Seite „Coach“ zeigt Qwen/Apple dynamisch.
- Darstellung: „Sicht“-Umschalter bricht nicht mehr um, Einnahmen/Ausgaben erst ab Startmonat, Diagrammfarben aus dem Thema,
  Karten/Abstände/Zahlen einheitlicher.

## Version 0.42 – Budget aufgeräumt, Einkommensänderung, Stabilität Qwen

- Budget-Seite neu gedacht: „Noch frei“ mit Tempo-Kurve (Ist vs. Plan) und Einkommensbalken (Fix · Flexibel · Sparen · frei),
  flexible Kategorien als Kacheln, Fixkosten eingeklappt, Details in der Seitenleiste (Inspector), Coach als schwebende Leiste
  unten (Vorschläge und Einschätzung darüber), Hinweise als Knöpfe im Kopf; Seltenes im Menü „Sparen, Puffer und Hinweise“.
- Coach versteht Einkommensänderungen („ab Mai weniger Einnahmen“, „nur noch 2'900“, „um 600 weniger“), fragt bei fehlendem
  Betrag nach und passt die flexiblen Posten ab dem Monat an (`BudgetGoalPlanner.fitIncome`).
- `QwenEngine`: alle Aufrufe nacheinander (MLX verträgt keine parallelen Berechnungen; Modell wird nie doppelt geladen),
  Fragen des Benutzers vor Hintergrundarbeit.

## Version 0.41 – Qwen3-8B aus der Mitschrift-App

- Neues Modul `FinanceLLM` (mlx-swift-lm 2.31): `QwenEngine` sucht `Qwen3-8B-4bit` an den Ablageorten der Mitschrift-App
  (Caches/Documents/Application Support, auch im App-Container) oder im vom Benutzer gewählten Ordner, lädt nur lokal.
- `LocalAI`: Qwen zuerst (Coach, Assistent, Monatsbrief, Budget-Einschätzung, Kategorien, Wertschriften), Apple Intelligence
  als Rückfall; Auszüge lesen bleibt bei Apple (geführte Ausgabe). Einstellungen › KI: Qwen ein/aus, Ordner wählen, testen.
- Build: Release über `xcodebuild` (Metal-Bibliothek von MLX im Paket), CI prüft das App-Paket mit Qwen3-0.6B.

## Version 0.40 – Budget-Coach, Ziele, verhandelbar/nicht verhandelbar

- `BudgetIntentParser` (regelbasiert, testbar): Sparziel, Termin („bis Juni“, „in 6 Monaten“, „bis 08/2027“, „Ende 2027“),
  Monatsbetrag, bereits gespart, Ausgabenlimit, Zweck, fixe und flexible Kategorien (Synonyme). Die lokale KI ergänzt nur
  fehlende Angaben (`LocalAI.budgetIntent`, geführte Ausgabe) und formuliert eine Erklärung – alle Zahlen rechnet die App.
- `BudgetGoalPlanner`: nötiger Monatsbetrag, Spielraum, anteilige Kürzung nur flexibler Posten bis zur Untergrenze
  (Grundbedarf −20 %, sonst −60 %), ganze Franken; nicht machbar → frühester Termin und erreichbarer Betrag.
- `SavingsTarget` in `AppSettings.savingsTargets`; Sperren je Kategorie in `budgetLockOverrides` (Standard: Fixkosten gesperrt).
  Ausgabenlimit und Planer verwenden dieselben Sperren.
- `BudgetAdvisor`: dauerhaft überzogen → realistischer Betrag; kaum genutzt → freigeben (verwerfbar je Monat).
- Budget-Ansicht: Coach-Eingabe mit Beispielen, Vorschlagskarte (vorher → nachher, Alternativen), Ziele mit Fortschritt,
  „Die App hat dazugelernt“, Planbalken mit Einkommen − Budget − Sparen = frei, Bereiche „Flexibel“/„Nicht verhandelbar“, Schloss je Karte.

## Version 0.36 – Swisscard-Kartenrechnung

- Übersicht „Saldo letzte Rechnung … Neuer Saldo zu unseren Gunsten“ (Beschriftung über Beträgen, Spaltenzuordnung) → Anfangs-/
  Schlusssaldo; Rechnungsperiode mit zweistelligen Jahren; Seitenübertrag/Zwischentotal sind auf Kartenrechnungen keine Salden.
- Fortsetzungszeilen auf Kartenrechnungen begrenzt: Kartenköpfe (maskierte Nummer), Abschnitte, Totale, Cashback-Text werden nicht
  mehr an Käufe gehängt; Fremdwährungszuschlag bleibt beim Kauf.
- Mehrere Karten auf einer Rechnung (`DocumentIdentity.cardLast4s`) – Zuordnung zum Konto, wenn eine davon passt.
- Abstimmung: Buchungen zählen zum Auszug, aus dem sie stammen (Kauf vom 24.10. auf der Rechnung bis 24.11.).
- Durchsicht: „Transfer an Kreditkarte“ auf Bank- und Kartenseite.
- Test mit synthetischer Rechnung im Originallayout (`SwisscardStatementTests`, erfundene Daten).

## Version 0.35 – Ausgabenlimit, Kreditkarten sauber

- `AppSettings.spendingCap` / `budgetAutoAdjust`, `BudgetRebalancer`: neuer oder höherer Posten kürzt die variablen Posten
  anteilig (ganze Franken, nie über dem Limit), Fixkosten nie; Vorschlag mit Vorher/Nachher (`BudgetProposalSheet`),
  „Freies Geld auf Alltag verteilen“. Budget: Planbalken (Fixkosten/Alltag/frei), Herleitung „Budget + Vormonat = verfügbar“.
- `CardPayments`: Abbuchung ↔ Kartengutschrift 1:1 (−5…+25 Tage), Karte über Verknüpfung/Herausgeber/Ziffern; Spiegelung
  für den Kartensaldo nur, solange die Karte die Zahlung noch nicht zeigt.
- Kartenrechnung: Zwischensummen, Mindestzahlung und Seitenüberträge werden übersprungen (`isSummaryLine`);
  „zu Ihren Gunsten“ = Guthaben (positiv), weitere Saldo-Bezeichnungen.

## Version 0.34 – Aufteilen, Kategorie-Buchungen, Belege-Checkliste

- `Transaction.splits` / `TransactionSplitter`: Sammelzahlung auf mehrere Kategorien und Arten (auch 3a/Depot) aufteilen;
  gültig nur bei exakter Summe, sonst zählt die ganze Buchung. Auswertungen zerlegen in Teile, Kontostände nicht.
  Aufteilen in der Durchsicht, im Buchungsdetail und unter der Budgetkategorie (`SplitSheet`).
- `CashflowAnalyzer.categoryItems`: Buchungen unter einer Budgetkategorie mit derselben Rechnung wie das Budget;
  Budgetkarten klappen per Klick auf und zeigen die Buchungen (inkl. Teile, verteilte Anteile, ungeprüfte separat).
- `StatementCoverage`: Auszugsperiode zählt, Kreditkarten-Abrechnung im Monat blockiert nicht, Auszugsintervall je Konto
  (`Account.statementIntervalMonths`), „Keine Bewegungen“ je Konto/Monat (`AppSettings.coverageConfirmed`). Chips im
  Monatsablauf sind Menüs.

## Version 0.33 – Budget nach tatsächlichem Datum, Überträge, Verteilen

- `AppSettings.budgetByActualDate` (Standard an): Budget zählt Buchungen im Monat, in dem sie stattfanden
  (`AccrualEngine.actualDated` entfernt automatische Perioden; manuelle Verteilungen bleiben). Abgrenzungs-Sicht weiter verfügbar.
- `AppSettings.envelopeCarryAll` (Standard an): Rest und Defizit jedes Topfs gehen in den Folgemonat; Ausschalten nie rückwirkend.
- Einrichtung fragt den ersten Monat (Vormonat empfohlen) → `trackingStart` und `envelopeStart`.
- Säule 3a und Depot-Überweisungen aus den Zuordnungen berechnet → auf mehrere Monate verteilbar (Durchsicht, Buchungsdetail,
  Säule-3a-Seite). Investieren (Bank → Saxo) zählt als Sparen, nie als Ausgabe.

## Version 0.32 – Revolut

- `StatementTextParser.normalizeInternationalFormats`: englische/ausgeschriebene Monatsdaten, englische Tausender, Zeilen nur mit
  Währungscodes; leere Gebührenspalten am Zeilenende sind kein Saldo; Beträge ohne Vorzeichen in Auszügen mit Minus = Gutschrift.
- Aufladung per eigener Karte („Top-up by *1411“) = Umbuchung; ÖV im Ausland in der Händlerliste.

## Version 0.31 – KI denkt mit, Budget/Vermögen neu, Anlageklassen, 3a-Fonds

- `AssetClassifier` (Aktie/ETF/Fonds/Obligation/Krypto/Rohstoff/Immobilien, Abschnitte im Auszug); bestehende Wertschriften
  einmalig korrigiert (`AppSettings.completedMigrations`), unklare durch lokale KI.
- Säule 3a: Fonds je Vorsorgekonto wie ein Depot (Positionen, Kurse, Gewinn, Aufteilung).
- Budget: Kopf mit „Noch verfügbar“ und Betrag pro Tag, Kategorien als Karten (Alltag/Fixkosten).
- Vermögen: Kopf mit Verlauf, Zusammensetzung, Veränderung je Konto; Vergleich nie vor Start/erstem Stand.
- Einstellungen nach Themen; Seite „KI & Durchsicht“.
- KI (`AIFeatures.swift`): Vorab-Einordnung unsicherer Buchungen im Hintergrund, Monatsbrief (täglich), Budget-Einschätzung,
  Wertschriften einordnen; Assistent oben in der Seitenleiste.

## Version 0.30 – Startmonat, eigene Kategorien

- **Startmonat** (`AppSettings.trackingStart`): ab diesem Monat gilt alles. `AppModel.transactions` enthält nur Buchungen ab
  Startmonat; `allTransactions` alle (Kontostände, Abstimmung, Duplikatprüfung, Zusammenführen, Umhängen). Monatsauswahl,
  Diagramme und Abschlüsse beginnen beim Startmonat. Beim Update einmalig auf den letzten abgeschlossenen Monat gesetzt.
- **Eigene Kategorien** direkt in der Durchsicht (`CategoryFactory`, `AppModel.createCategory`).
- **Import-Karte**: offene Buchungen live gezählt.

## Version 0.29 – Absturz behoben, Mehrwährungskonten

- Absturz beim Speichern/Abbrechen im Konto-Formular (Binding aus Optional) behoben.
- `Account.extraCurrencies` (optional): Mehrwährungskonten, z. B. Saxo CHF + USD + EUR; Einrichtung und Kontoverwaltung.
- Depotauszug: Liquidität je Währung (`PortfolioParseResult.foreignCash`, Positionen „Liquidität USD“), Fremdwährung mit
  ausgewiesenem Gegenwert wird umgerechnet übernommen; Portfolio führt Cash je Währung.
- Kontowährung eines Dokuments: Basis-/Referenzwährung, sonst häufigste Währung.

## Version 0.28 – im Flow

- **Start** (vorher Dashboard): Monats-Fahrplan `MonthFlowCard` – Belege → Durchsehen → Abstimmen → Abschliessen,
  Fortschrittsring, Stand je Konto, genau ein Knopf „Weiter: …“ (`AppModel.monthFlow`, `performFlowStep`).
  Diagramme unter „Weitere Auswertungen“.
- **Belege überall ablegen** (`acceptsDocumentDrops`) mit Fortschrittsanzeige; danach öffnet sich die Durchsicht.
- **Nach der Durchsicht** führt „Weiter: …“ zum nächsten Monatsschritt.
- **Seitenleiste nach Ablauf**: Heute · Mein Monat · Vermögen · System · Mehr; Namen Start, Belege einlesen, Durchsicht.
- **Durchsicht-Seite**: Start-Karte mit Zeitschätzung, kompakte Liste (Klick öffnet die Durchsicht bei dieser Buchung),
  ausführliche Karten per Schalter.
- **Belege einlesen**: Auszüge des Monats je Konto (vollständig / fehlt).
- Menü: ⌘I Belege einlesen, ⇧⌘R durchsehen, ⇧⌘M Monatsabschluss. Testbilder `start-fahrplan*.png`.

## Version 0.27 – eigene Konten, Saxo, Abstimmung

- **Einrichtung mit eigenen Konten** (neuer Schritt 2 „Deine Konten“): Kontoart, Bank, eigener Name, IBAN,
  letzte 4 Kartenziffern, Erkennungswörter; Vorlagen (UBS Privat/Sparen, Kreditkarte, Neobank, Saxo, 3a, Bargeld);
  Name des Benutzers auf der Willkommensseite. `Account.cardLast4`, `Account.keywords` (optional, tolerant).
- **`OwnAccountRecognizer`**: Auszug → Konto über IBAN, Kartenziffern, Stichwörter, Kontoname im Dokumentkopf,
  Bank + Kontoart; bei Gleichstand kein Raten. Umbuchungen über eigene IBAN im Text, maskierte Kartennummer,
  Stichwörter, Kontoname + Umbuchungswort oder eigenen Namen (Lohn ausgenommen).
- **Kartenabrechnung**: nur bei eindeutigem Hinweis einer Karte zugeordnet (vorher erste Karte).
- **Saxo-Positionen**: ISIN auf umbrochener Namenszeile, Menge × Kurs × Umrechnungskurs = Marktwert in CHF,
  `PositionRecord.valueCurrency`, aktueller Preis statt Eröffnungskurs, unbekannte Börsenkürzel bleiben erhalten.
- **Abstimmung** (`BalanceContinuity`): Saldo früherer Auszug + Buchungen = nächster Auszug, sonst Hinweis auf
  fehlende/doppelte Buchungen im Monatsabschluss (mit „Zweite Buchung entfernen“).
- **TransferMatcher**: sicher erkannte Händler-Buchungen werden nicht mehr mit zufällig gleichen Beträgen verknüpft.
- **Konten zusammenführen** für doppelt angelegte Konten (archiviert, löscht nichts).
- Lokale KI erhält eigene Konten und Namen als Kontext.
- Tests: `SaxoPortfolioTests`, `OwnAccountRecognitionTests`, `BalanceContinuityTests`, `TransferMatcherPrecisionTests`;
  UI-Selbsttest „Einrichtung mit eigenen Konten“ (Ende-zu-Ende) und Testbilder `einrichtung-*.png`.

## Version 0.26

Inhalt:
- **Schweizer Händlerwissen** (`MerchantKnowledgeBase`): rund 450 Marken und 120 Stichwörter mit lesbarem Namen (Coop, Migros, Lidl, Aldi, Denner,
  BestSecret, Zalando, Galaxus, Krankenkassen, Telekom, ÖV, Tankstellen, Abos …). Filialnummern („COOP-4512“, „LIDL0145“)
  und Zahlungsdienste davor (TWINT, PayPal, SumUp …) werden erkannt. Migros Bank ist kein Einkauf.
- **Lernen**: Gemeinsamer Lernschlüssel je Marke für alle Filialen; ähnliche gelernte Händler werden vorgeschlagen;
  Korrekturen in der Transaktionsliste und im Budget lernen mit; Regeln älterer Versionen werden weiter gefunden und
  beim nächsten Lernen übernommen (`RuleLookup`, `legacyMerchantKey`).
- **Durchsicht neu**: jede Buchung wird bestätigt (kein stilles Übernehmen), fünf verständliche Gruppen (Ausgabe,
  Einnahme, Geld zurück, Neutral, Sparen), Kategorien mit Symbolen und Suche, ⏎ bestätigt, ⌘1–9 wählt die Kategorie,
  „Gemerkt: …“ nach jeder Entscheidung, Vorschläge der übrigen Buchungen aktualisieren sich sofort.
- **Neutral für die GmbH**: „Für GmbH bezahlt“ und „Rückerstattung GmbH“ (offene Forderung, zählt nie als Ausgabe/Einnahme).
- **Cashback**: angekündigter/angesammelter Cashback wird ignoriert; die Gutschrift auf einer Abrechnung wird anteilig auf
  alle Käufe dieser Abrechnung verteilt (`CashbackAllocator`, exakt auf den Rappen, wird in jeder Auswertung neu berechnet).
- **Weitere Schweizer Fälle**: Bargeldbezug → Umbuchung aufs Bargeld-Konto; Retouren (Zalando, BestSecret …) auf der
  Kreditkarte sind Rückerstattungen statt Kartenausgleich; Krankenkassen-Rückerstattungen reduzieren die Arztkosten.
- **Einstellungen vereinfacht**: Häufiges oben, Selteneres unter „Erweitert“; Durchsicht ist immer aktiv.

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
6. Split-Buchungen (Spesen-Forderungen gegenüber der GmbH sind seit 0.26 umgesetzt).
7. Datei-Schutz zusätzlich zu FileVault (z. B. verschlüsselte Datenbank mit Schlüssel im Schlüsselbund).
