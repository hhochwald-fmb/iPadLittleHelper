# iPadLittleHelper

Du schließt einen iPad-Koffer an den Mac an. iPadLittleHelper liest die Seriennummern über Apple Configurator aus und richtet die iPads in Jamf Pro ein:

- Gerätename nach Schema, z. B. `Physik2-05`, auf Wunsch mit „Name erzwingen“
- Extension Attributes, z. B. `Koffer = Physik2` und `Gerät = 5` (Pop-up-Werte werden vorher geprüft)
- optional Asset Tag
- Aufnahme in eine **statische Gruppe**, die bei Bedarf angelegt wird, **oder** eine **Smart Group** über ein Attribut
- CSV-Export (Fach, Seriennummer, Name, Koffer, Jamf-ID) für Etiketten oder Inventarlisten
- Logdatei für jeden echten Lauf unter `~/Library/Logs/iPadLittleHelper/`

## Download

Fertige, von Apple notarisierte App: **[iPadLittleHelper.dmg (neueste Version)](https://github.com/hhochwald-fmb/iPadLittleHelper/releases/latest/download/iPadLittleHelper.dmg)**

DMG öffnen, iPadLittleHelper nach „Programme“ ziehen, starten. Voraussetzungen: macOS 13 oder neuer,
[Apple Configurator](https://apps.apple.com/app/apple-configurator/id1037126344) mit „Automation Tools installieren …“
und Zugangsdaten für Jamf Pro (API-Client oder lokales Konto, siehe unten).

## Bauen

Voraussetzung: Command Line Tools (`xcode-select --install`) oder Xcode.

```bash
./build.sh          # erzeugt build/iPadLittleHelper.app (Universal, ad-hoc signiert)
swift test          # Unit-Tests (braucht Xcode)
open Package.swift  # in Xcode öffnen
```

Das App-Icon liegt fertig in `Resources/AppIcon.icns`. Nach einer Änderung an `AppIcon.jpg` neu erzeugen mit `./scripts/make-icon.sh`.

Die App nach `/Programme` ziehen und beim ersten Start mit Rechtsklick › Öffnen starten, weil sie nur lokal signiert ist. Für eine Developer-ID-Signatur: `SIGN_ID="Developer ID Application: …" ./build.sh`.

## Weitergeben (signiert und notarisiert)

`./scripts/release.sh` baut die App mit „Developer ID Application“, lässt App und DMG von Apple notarisieren
und legt `build/release/iPadLittleHelper-<Version>.dmg` ab. Es nutzt das Schlüsselbund-Profil „Totalreflexion“
von `notarytool`. Vor einer neuen Weitergabe `CFBundleShortVersionString` in `Info.plist` erhöhen.

## cfgutil installieren

Apple Configurator öffnen und im Menü **Apple Configurator › Automation Tools installieren …** wählen. Die App findet `cfgutil` auch direkt im Programmpaket von Apple Configurator. Ein eigener Pfad lässt sich in den Einstellungen eintragen.

## API-Client in Jamf anlegen

Jamf Pro › **Einstellungen › System › API-Rollen und -Clients**. API-Rolle mit diesen Rechten anlegen (Bezeichnungen können je nach Jamf-Version leicht abweichen):

| Bereich | Rechte |
|---|---|
| Mobile Devices | Read, Update |
| Benutzer (nur Klassen-Modus) | Assign Users to Mobile Devices |
| Mobile Devices (nur Aussortieren) | Delete |
| Mobile Device Extension Attributes | Read |
| Static Mobile Device Groups | Create, Read, Update |
| Smart Mobile Device Groups | Create, Read |
| Remote-Befehle | Send Mobile Device Set Device Name Command, Send Inventory Requests to Mobile Devices |
| Jamf Pro API | View MDM command information in Jamf Pro API |

Dann einen **API-Client** mit dieser Rolle anlegen, aktivieren und ein Client-Secret erzeugen. URL, Client-ID und Secret in den Einstellungen eintragen und **Verbindung testen** klicken. Das Secret liegt im Schlüsselbund.

### Alternative: Benutzername und Passwort

Wer keinen API-Client anlegen darf, kann in den Einstellungen unter **Anmeldung** auf **Benutzername und Passwort** umstellen (wie bei „The MUT“). Das funktioniert nur mit einem **lokalen Jamf-Konto**, nicht mit einer SSO-Anmeldung (z. B. über `us.auth.jamf.com`). Die App darf dann genau das, was das Konto darf, und alle Änderungen erscheinen in Jamf unter diesem Konto. Das Passwort liegt im Schlüsselbund. Technisch: `POST /api/v1/auth/token` mit Basic Auth.

## Ablauf pro Koffer

1. iPads wie gewohnt in Jamf einschreiben. Sie müssen in Jamf schon auftauchen.
2. Koffer anschließen, iPads entsperren, **iPads einlesen** (⌘R). Die App sucht die Geräte gleich in Jamf.
3. **Fachnummern** prüfen. Stimmt die Reihenfolge nicht, einmal in der Tabelle korrigieren und **Fächer › Aktuelle Fach-Zuordnung merken** wählen.
4. **Kürzel** eintragen und Namensschema, Attribute und Gruppe prüfen.
5. **Nur Vorschau** anlassen und **Vorschau** klicken. Das Protokoll zeigt, was passieren würde.
6. Vorschau ausschalten und **In Jamf übernehmen** klicken.

Platzhalter: `{koffer}`, `{nr}` (01, 02 …), `{nr1}` (1, 2 …), `{serial}`

Die Konfiguration (ohne Secret) lässt sich über **Ablage › Konfiguration exportieren/importieren** an Kollegen weitergeben.

## Klasse zuweisen (Schüler-iPads)

Oben im Fenster auf **Klasse zuweisen** umschalten. Der Modus hat eigene Einstellungen, der Koffer-Modus bleibt unverändert.

1. **CSV laden …**: eine Schülerliste mit den Spalten `Vorname` und `Nachname` (oder `Name`, auch „Müller, Anna“). Optional `Klasse` und `Benutzername`. Trenner `;`, `,` oder Tab, UTF-8 oder Excel-Format.
2. **iPads einlesen**: Schüler ohne iPad bekommen die Fächer in der Reihenfolge der Liste. In der Spalte **Schüler** lässt sich das ändern.
3. Vorschau, dann **In Jamf übernehmen**. Pro iPad werden gesetzt:
   - Name, z. B. `iPad Anna Müller` (Schema `iPad {vorname} {nachname}`)
   - Asset Tag = Klasse, z. B. `7a` (Schema `{klasse}`)
   - Extension Attributes (Standard `Koffer`, `Gerät`)
   - unter „Benutzer und Standort“ der vollständige Name und ggf. Benutzername
   - statische Gruppe `Klasse {klasse}`, oder als Smart Group „Asset Tag ist 7a“
4. Die App schreibt `iPad-Name`, `iPad-Seriennummer`, `Koffer`, `Fach` und `Zugewiesen am` in die CSV. Vorher legt sie daneben eine Sicherungskopie an.

Beim nächsten Koffer geht es automatisch mit den Schülern weiter, die noch kein iPad haben. Wird derselbe Koffer erneut eingelesen, behalten die iPads ihre Schüler.

## Hintergrundbild mit Name oder Nummer

Im Bereich **Hintergrundbild** ein Grundbild wählen und den Text festlegen, z. B. `{ipadname}` (neuer iPad-Name),
`Fach {nr1}` oder im Klassen-Modus `iPad von {vorname}`. Position, Größe und Farbe sind einstellbar, die Vorschau
zeigt das Ergebnis. Beim Übernehmen erzeugt die App pro iPad ein eigenes Bild und setzt es mit
`cfgutil -e <ECID> wallpaper -s lock|home|both <bild.png>`. „Nur Bilder setzen“ macht das ohne Jamf.

Geht nur bei **betreuten** iPads. Verweigert cfgutil das Bild, braucht es die Betreuungsidentität der Organisation
(Einstellungen › Apple Configurator: Zertifikat und Schlüssel im DER-Format, an cfgutil als `-C`/`-K`).

## Alte iPads aussortieren

Oben auf **Aussortieren** umschalten, den Koffer mit den alten iPads anschließen und **iPads einlesen**.

- Die App sucht jedes iPad in Jamf und zeigt in der Tabelle, was passiert.
- Optional **Zusätzlich zurücksetzen**: Die iPads werden direkt über USB mit `cfgutil erase` zurückgesetzt (alle Inhalte und Einstellungen löschen). Erst danach werden sie aus Jamf gelöscht. Schlägt das Zurücksetzen fehl, bleibt das iPad in Jamf.
- iPads mit **Aktivierungssperre** (laut Jamf) werden übersprungen. Sonst wären sie nach dem Zurücksetzen gesperrt, und ohne Jamf-Eintrag kommt man nicht mehr an den Freigabecode.
- Zum Bestätigen muss man `LÖSCHEN` eintippen. Vorher speichert die App eine Liste der iPads unter `~/Library/Logs/iPadLittleHelper/…_Aussortiert.csv`.
- Sind die iPads in Apple School Manager der automatischen Registrierung zugewiesen, dort vorher freigeben. Sonst melden sie sich nach dem Zurücksetzen wieder bei Jamf an.

## Jamf-Endpunkte

Geprüft gegen die Jamf-Pro-API-Doku 11.34 (November 2026):

| Zweck | Endpunkt |
|---|---|
| Anmelden | `POST /api/oauth/token` (API-Client) bzw. `POST /api/v1/auth/token` (Benutzerkonto) |
| Version | `GET /api/v1/jamf-pro-version` |
| Gerät per Seriennummer | `GET /api/v2/mobile-devices/detail?filter=serialNumber=="…"` |
| Extension Attributes inkl. Pop-up-Werte | `GET /api/v1/mobile-device-extension-attributes` |
| Name, „Name erzwingen“, Asset Tag, Attribute, Benutzer | `PATCH /api/v2/mobile-devices/{id}` (`location.realName`, `location.username`) |
| Umbenennen auf dem iPad | `POST /api/v2/mdm/commands` (SETTINGS, deviceName) |
| Gruppen auflisten | `GET /api/v2/mobile-device-groups` |
| Statische Gruppe anlegen / ergänzen | `POST`/`PATCH /api/v2/mobile-device-groups/static-groups` |
| Smart Group anlegen | `POST /api/v2/mobile-device-groups/smart-groups` |
| Gerät löschen | `DELETE /JSSResource/mobiledevices/id/{id}` (Classic – die Jamf Pro API hat keinen DELETE) |
| Inventar-Update | `POST /JSSResource/mobiledevicecommands/command` (Classic, UpdateInventory – laut Jamf veraltet, aber ohne modernen Ersatz) |

## Gut zu wissen

- Umbenennen geht nur bei **betreuten** iPads. Das iPad übernimmt den Namen, sobald es online ist. Mit „Name erzwingen“ setzt Jamf ihn bei jedem Kontakt wieder.
- Fehler bei einem iPad brechen den Lauf nicht ab. Der Status steht in der Tabelle, Details im Protokoll.

## Lizenz

GPL-3, siehe [LICENSE.md](LICENSE.md).
