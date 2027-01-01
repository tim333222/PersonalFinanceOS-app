# Benutzerhandbuch

## 1. Erste Schritte

1. **Konten anlegen** (Konten & Liquidität › Konto hinzufügen): Privatkonto, Sparkonto, Kreditkarte,
   Saxo-Depot (Typ „Wertschriftendepot“), frankly/Pilla (Typ „Säule 3a“). Die **IBAN** eintragen – damit werden
   Auszüge und Überweisungen zwischen deinen Konten automatisch erkannt.
2. **GmbH erfassen** (GmbH › GmbH erfassen) inkl. Erkennungsbegriffen (z. B. Firmenname), dann die GmbH-Konten
   mit Inhaber „GmbH“ anlegen.
3. **Darlehen/Schuldscheine erfassen** (Darlehen & Schuldscheine).
4. **Einstellungen › Planung** prüfen: Einkommen, Sparziele. **Einstellungen › Säule 3a**: Maximalbetrag für das
   laufende Jahr kontrollieren und jedes Jahr nachtragen.
5. **Dokumente importieren.**

## 2. Ohne Dokument erfassen: Geschenke, Bargeld, Sachwerte

Oben rechts in jedem Bereich: **Erfassen** (Tastenkürzel ⌘N für Geschenke).

| Vorlage | Wofür | Wirkung |
|---|---|---|
| **Geschenk erhalten** | Geldgeschenk, Erbschaft, Verkauf, Rückzahlung von Freunden | Einnahme, aber als *ausserordentlich* separat ausgewiesen – verfälscht weder Durchschnittslohn noch nachhaltige Sparquote |
| **Einnahme** | z. B. bar bezahlter Nebenverdienst | normale Einnahme |
| **Ausgabe** | Barzahlungen oder Ausgaben ohne Auszug, optional mit Leistungszeitraum | Ausgabe in der gewählten Kategorie |
| **Bargeld abheben / einzahlen** | Geld zwischen Bank und Portemonnaie | interner Transfer, keine Ausgabe |
| **Sachwert erhalten** | geschenkter Gegenstand mit Wert (Uhr, Velo …) | erhöht das Vermögen, ist kein Einkommen |

Fehlt noch ein Bargeldkonto, legt die App es automatisch an. Geschenke an andere erfasst du als Ausgabe in der
Kategorie „Geschenke an andere“.

## 3. Dokumente importieren (vollautomatisch)

Alle Dokumente einfach in den Bereich **Dokumentenimport** ziehen – auch viele auf einmal und gemischt.
Die App erledigt den Rest selbst:

| Dokument | Was automatisch passiert |
|---|---|
| Kontoauszug (PDF/CSV/Excel) | Bank und IBAN erkennen → Konto finden oder anlegen → Buchungen übernehmen, Saldo abgleichen |
| Kreditkartenrechnung (z. B. Swisscard, Viseca) | Karte an den Endziffern erkennen → Kreditkartenkonto finden oder anlegen → Einkäufe als Ausgaben, Zahlungen als Ausgleich |
| Depotauszug / Positionsexport (z. B. Saxo) | Depot anlegen bzw. finden → Positionen und Kurse übernehmen → Ticker per ISIN suchen → Live-Kurse |
| Vorsorgeauszug (z. B. frankly, Pilla) | Säule-3a-Konto anlegen bzw. finden → Guthaben per Stichtag übernehmen |
| GmbH-Abschluss | GmbH erkennen bzw. anlegen → Bilanz- und Erfolgszahlen übernehmen, Eigenkapital abgleichen |
| Schuldschein / Darlehensvertrag | Betrag, Zinssatz und Datum erkennen → Darlehen an die GmbH erfassen |
| E-Steuerauszug (eCH-0196, z. B. Saxo, UBS, PostFinance) | Barcodes lesen → Depot per 31.12. abgleichen → Dividenden und Zinsen (brutto, Verrechnungssteuer, Quellensteuer) erfassen → Werte für die Steuererklärung unter **Steuern** |

Spätere Dokumente landen automatisch beim richtigen Konto (über IBAN, Kartenendziffern, Depot- oder
Vertragsnummer). Bereits importierte Dateien und doppelte Buchungen werden erkannt und übersprungen.

**Gründlich gegenlesen (lokale KI):** Ist Qwen (aus der Mitschrift-App) oder Apple Intelligence vorhanden, liest die KI
jeden PDF-Auszug ein zweites Mal – Buchung für Buchung und Position für Position – und vergleicht mit den Regeln.
Stimmen beide überein, ist die Buchung bestätigt. Weichen sie ab (Betrag, Belastung/Gutschrift, Datum, fehlende oder
zusätzliche Buchung, Stückzahl), kommt die Buchung mit Begründung ins Review-Center. Geht die Saldo-Abstimmung des
Auszugs mit den Regeln auf, sind deren Beträge rechnerisch belegt; die Abweichung wird dann nur vermerkt. Das dauert
je nach Umfang einige Minuten (Fortschritt unten im Fenster) und lässt sich unter Einstellungen › KI › Import abschalten.

**Was trotzdem zur Prüfung kommt:** nur Buchungen, deren Einordnung unsicher ist (z. B. unbekannter Empfänger).
Sie liegen im Review-Center und zählen erst nach deiner Bestätigung – so gelangt nichts Falsches in deine Zahlen.

**Falls die App sich irrt:** Im Verlauf hat jede Import-Karte ein Menü (…) mit „Anderem Konto zuordnen“
(die App merkt sich die Korrektur für künftige Dokumente) und „Import rückgängig machen“. „Warum so erkannt?“
zeigt die Gründe der Zuordnung. Für Spezialfälle gibt es „Manuell zuordnen“.

## 4. Review-Center

Buchungen mit niedriger Sicherheit landen hier und zählen **erst nach deiner Bestätigung**. Du legst fest:

- **Art** (Ausgabe, Rückerstattung, Transfer, Darlehen, 3a, Depot …) und **Kategorie**
- **Kostenart**: einmalig, monatlich oder Vorauszahlung – bei Vorauszahlungen Beginn und Ende des
  Leistungszeitraums (die Vorschau zeigt den Betrag je Monat)
- **Monat**: Zahlungsmonat oder nächster Monat (z. B. Miete im Voraus)
- **Privat oder GmbH**, bei Darlehensbuchungen das **Darlehen** (Auszahlung/Tilgung/Zins wird automatisch fortgeschrieben)
- **Für ähnliche Buchungen merken**: die App lernt; nach zwei gleichen Bestätigungen gilt hohe Sicherheit.
  **Immer so zuordnen** fixiert die Regel. Händler, die du für verschiedene Zwecke nutzt, werden weiterhin nachgefragt.

Der Reiter „Mit Hinweis zugeordnet“ zeigt Zuordnungen mittlerer Sicherheit zur Kontrolle.

## 5. Zwei Perspektiven: Cashflow und wirtschaftlich

- **Cashflow**: wann das Geld das Konto verlässt.
- **Wirtschaftlich**: zu welchem Monat die Ausgabe gehört. Eine Jahresprämie von CHF 1'200 belastet jeden Monat
  mit CHF 100; die Dezember-Miete, im November bezahlt, belastet den Dezember.

Budget, Sparquote und Kategorien rechnen wirtschaftlich; unter „Einnahmen & Ausgaben“ kannst du umschalten.

## 6. Budget

**Ändern:** Auf eine Kachel klicken – rechts öffnen sich die Details. Betrag eingeben und wählen, wofür er gilt:
„Nur Dezember“ (z. B. Geburtstag), „Ab Dezember“ (dauerhaft) oder „Zeitraum“ (von … bis …, danach automatisch wieder
wie vorher). Die Vorschau sagt, was danach gilt. „Ø“ übernimmt den Durchschnitt der letzten drei Monate, „Wie Vormonat“
den Betrag des Vormonats. Jede Änderung lässt sich oben mit **Rückgängig** zurücknehmen.

**Alle Beträge auf einmal:** Menü ⋯ › „Alle Beträge bearbeiten“ – ebenfalls mit Gültigkeit, dazu **Schnell ausfüllen**
(wie Vormonat budgetiert, wie Vormonat ausgegeben, Durchschnitt 3 Monate; nur flexible Posten, nie unter realistische
Untergrenzen wie CHF 250 für Lebensmittel).

**Sonderbudgets:** „Sonderbudget“ oben oder in den Details einer Kategorie. Ein Betrag für einen Zweck in einem
Zeitraum, z. B. „London CHF 1'000, Januar bis April, Ferien“. Er kommt zum normalen Budget dazu, wird auf die Monate
verteilt (CHF 250 pro Monat) und angespart – das Geld vom Januar ist im April noch da. Am Ende fragt der
Monatsabschluss, was mit dem Rest passiert (zurück ins allgemeine Budget oder im Folgemonat noch verfügbar), sofern du
das nicht schon beim Anlegen festgelegt hast. Vorzeitig beenden, um einen Monat verlängern oder löschen über ⋯ auf der
Karte. „Noch frei“ und „pro Tag“ zählen Geld in Sonderbudgets nicht als Alltagsgeld.

**Geld verschieben:** In den Details „Geld verschieben …“ – z. B. CHF 50 von Restaurants zu Lebensmitteln, nur in
diesem Monat. **Einnahmen** für einzelne Monate (Studium, Teilzeit, Ferienjob) änderst du mit einem Klick auf
„Einkommen … pro Monat“ unter dem Balken.

**Jahresplan:** zeigt zwölf Monate auf einen Blick – mit Plänen des Coachs, Zeiträumen, Sonderbudgets, Einnahmen,
Sparen und dem freien Betrag. Ein Klick auf einen Betrag öffnet den Monat.

**Coach:** „Ich werde Januar bis April 3'300 verdienen, will nur 1'300 ausgeben, Sonderbudget London 1'000 …“ – der
Coach rechnet einen Plan, du kannst im Gespräch anpassen („London 800“, „Parkplatz 0“) und mit „übernehmen“ umsetzen.
Der Plan gilt nur im Zeitraum; „Plan aufheben“ stellt alles wieder her.

Das Monatsbudget ist versioniert: Änderungen gelten ab dem gewählten Monat, frühere Monate bleiben unverändert.
Überschreitungen reduzieren dein Sparziel **nicht** automatisch – die App zeigt, welche Kategorien darüber
liegen und wie viel vom Puffer übrig bleibt.

Hinweis zur Startkonfiguration: Die Budgetpositionen ergeben CHF 3'947 (nicht CHF 3'847); der rechnerische Puffer
beträgt damit CHF 203. Die App weist darauf hin, bis du Positionen oder Ziele angepasst hast.

## 7. Vermögen, GmbH, Darlehen

- **Privates Nettovermögen** = Vermögenswerte − Verbindlichkeiten, inkl. Forderungen gegenüber der GmbH.
- **Beteiligungswert** der GmbH wird separat gezeigt (Buchwert oder deine Schätzung – Schätzungen sind gekennzeichnet).
- **Konsolidiert** werden Forderung und Gesellschafterdarlehen gegeneinander eliminiert. Liegt dein Darlehen nach
  dem letzten Bilanzstichtag, erscheint eine „zeitliche Abgrenzung“ – mit einem Zwischenabschluss verschwindet sie.

## 6a. Monats- und Jahresabschluss

**Monat nachvollziehen** (im Abschluss Schritt „Bilanz“ oder im Budget „Nachvollziehen“): Geldfluss Einnahmen − Ausgaben =
Gespart (davon Säule 3a, Depot, auf den Konten), Ausgaben je Kategorie mit verfügbar/ausgegeben/Rest – jede Zeile klappt bis
zur einzelnen Buchung auf –, Einnahmen mit Steuerpflicht, jedes Konto mit Anfang + Eingänge − Ausgänge = Ende, und was nicht
zählt (Umbuchungen, Kartenzahlungen, Säule 3a, Depot, ungeprüfte Buchungen). Ein Klick öffnet die passenden Buchungen.

**Entscheiden:** Übersicht „überzogen / übrig / unter dem Strich“. Für jeden überzogenen Topf – oder für alle auf einmal:
*mitnehmen* (der nächste Monat startet mit dem Defizit), *mit freien Resten verrechnen* (grösstes Defizit zuerst, nur Reste,
die sonst verfallen; angesparte Rückstellungen bleiben unangetastet), *Schwamm drüber* (aus dem Ersparten gedeckt, Topf
startet bei null), aus einem Geschenk oder von einer bestimmten Kategorie. „Warum? Buchungen zeigen“ erklärt das Defizit.
Reste: verfallen lassen (bleibt gespart), in den nächsten Monat übertragen oder künftig immer ansparen.

**Jahresabschluss** (im Dezember-Abschluss als eigener Schritt und jederzeit unter **Jahr & Planung**): Jahresrückblick
(Einnahmen, Ausgaben, Sparquote, Nettovermögen, bester/schwächster Monat, wohin das Geld ging), Töpfe ins neue Jahr mit
„Schwamm drüber – neu starten“, **Startguthaben** für den Januar (zuerst Defizite, der Rest anteilig auf die variablen
Töpfe; Notgroschen von drei Monatsausgaben wird angezeigt) und **Überschuss anlegen – was wäre, wenn?**: Beträge für Säule 3a,
Depot und Sparkonto, deine Renditeannahmen, Wert nach 5–30 Jahren, Steuerersparnis der Säule 3a (mit deinem Steuerprofil)
und Warnungen (3a-Höchstbetrag, Liquidität). Renditen sind deine Annahmen – keine Anlageempfehlung.

## 7a. Steuern (Prognose für deinen Wohnort)

Der Bereich **Steuern** schätzt Kantons-, Gemeinde-, Kirchen-, Vermögens- und Bundessteuer für das laufende Jahr –
mit den Tarifen des Kantons Aargau und des Bundes und den Steuerfüssen deiner Gemeinde (Standard: Aarau).

- **Grundlage:** gebuchter Lohn bisher plus Einkommensplan für die übrigen Monate, Nebenerwerb, Zinsen und Dividenden
  (brutto aus dem E-Steuerauszug, sonst gebucht), Säule 3a (einbezahlt plus Plan), Vermögen ohne Säule 3a/Freizügigkeit.
  Abzüge (Berufskosten, Versicherungen, 3a, Fahrkosten, Verpflegung) rechnet die App selbst.
- **Mit jeder Einnahme genauer:** Die Prognose folgt jeder neuen Buchung. „Steuer auf jeder Einnahme“ zeigt, wie viel
  einer Einnahme ungefähr an Steuern geht (Grenzsteuersatz), und der Hinweis oben, wie viel bis heute zurückgelegt sein sollte.
- **Steuerpflichtig oder steuerfrei:** Jede Einnahme ist automatisch eingeordnet – Lohn, Nebenerwerb, Taggelder, Renten,
  Zinsen und Dividenden sind steuerpflichtig; Geschenke, Geld von der Familie (z. B. TWINT von Mama), Unterstützungen,
  Stipendien, Militärsold, Rückzahlungen und private Verkäufe sind steuerfrei. Unklare Fälle (z. B. Geld von einer
  Privatperson) sind mit „?“ markiert. Ein Klick auf den Status ändert ihn („Steuerpflichtig“, „Steuerfrei“ oder
  „Automatisch“); dasselbe geht in der Buchung unter „Für die Steuern“. Geplante Einnahmen im Einkommensplan (z. B.
  monatliche Unterstützung der Eltern) lassen sich ebenfalls als steuerfrei markieren. Nur steuerpflichtige Einnahmen
  zählen für die Prognose.
- **Steuerfreie Beträge:** bis zu welchem Nettolohn keine Einkommenssteuer anfällt (Kanton/Gemeinde und Bund, mit deinen
  Abzügen), Freibetrag der Vermögenssteuer, Summe der steuerfreien Einnahmen.
- **Abzüge:** Berufskosten, Nebenerwerb (20 %, 800–2'400), Versicherungen, Säule 3a, Kinder- und Unterstützungsabzug rechnet
  die App selbst. Unter „Angaben & Steuerfüsse“ erfasst du Fahrkosten, Verpflegung, Weiterbildung/Studium (Kanton bis
  18'000, Bund bis 13'000/13'100), Krankheitskosten (Teil über 5 %), Spenden (bis 20 %), Einkauf Pensionskasse,
  Schuldzinsen und Kinderbetreuung. Kanton und Bund werden getrennt gezeigt.
- **3a-Tipp:** noch möglicher Betrag und die Steuerersparnis bei Einzahlung bis Ende Jahr.
- **Angaben & Steuerfüsse:** Gemeinde, Zivilstand, Kinder, Kirche, Pensionskasse, Abzüge, Steuerfüsse je Jahr und bereits
  bezahlte Raten. Massgebend ist immer die Veranlagung des Steueramts.
- **E-Steuerauszüge:** Steuerwert, Erträge mit/ohne Verrechnungssteuer, zurückforderbare Verrechnungssteuer,
  anrechenbare Quellensteuer (DA-1) – in sich geprüft (Summen, Bestände) und mit deinem Depot per 31.12. abgeglichen.

## 7b. Sperre mit Touch ID

Die App sperrt sich beim Öffnen, nach 5 Minuten im Hintergrund und wenn der Bildschirm schläft. Entsperren mit
Touch ID (oder dem Mac-Passwort). Fingerabdrücke verwaltet macOS – die App sieht und speichert sie nie.
Abschalten unter Einstellungen › Daten & Backup › Sperre.

## 8. Kurse und Wechselkurse (automatisch)

Kurse deiner Wertschriften und Wechselkurse werden automatisch aus dem Internet aktualisiert – beim Start und
danach regelmässig (Einstellungen › Kurse & Internet), oder mit **Kurse** in der Werkzeugleiste.

- Damit eine Wertschrift automatisch bewertet wird, braucht sie ein **Tickersymbol**. Unter **Investments ›
  Ticker finden** suchst du es per ISIN (z. B. IE00BK5BQT80 → VWRL.SW).
- Depots mit Positionsauszug werden mit den neuen Kursen neu bewertet (Live-Wert) – das Nettovermögen ist damit aktuell.
- Gesendet werden nur Tickersymbole, ISINs und Währungscodes. Jeder Zugriff steht im Protokoll unter
  Einstellungen › Kurse & Internet. Abschalten ist jederzeit möglich; dann gelten Kurse aus Auszügen oder manuelle Werte.
- Ohne Wechselkurs wird ein Fremdwährungsbetrag nicht geschätzt, sondern als „nicht umrechenbar“ gemeldet.

## 9. Prognosen

Grundlage ist dein tatsächlicher durchschnittlicher Sparbetrag. Renditen sind **deine** Annahmen (Start: 0 %).
Unter „Annahmen bearbeiten“ festlegen und bestätigen. Die Liquiditätsprognose berücksichtigt den 13. Monatslohn
als Einmalzahlung.

## 10. Suchen, Ändern, Rückgängig

Im Bereich **Transaktionen** nach Zeitraum, Konto, Bank, Kategorie, Art, Privat/GmbH, Häufigkeit, Vorauszahlung,
Investition, Prüfstatus, Betrag, Währung und Volltext (inkl. Dokumentinhalt) filtern. In der Detailansicht:
Originaldokument öffnen, extrahierte Originaldaten einsehen, Änderungshistorie mit **Rückgängig**.

## 11. Updates installieren

Neues Release herunterladen, entpacken, Rechtsklick auf **Installieren.command** → Öffnen. Deine Daten bleiben
erhalten (sie liegen ausserhalb des Programms), vorher wird automatisch ein Backup erstellt. Die Version siehst du
unten in der Seitenleiste.

## 12. Backup

**Einstellungen › Daten & Backup**: Backup in einen Ordner deiner Wahl, Prüfung, Wiederherstellung (der aktuelle
Stand wird vorher gesichert), vollständiger Export als JSON und Excel.
