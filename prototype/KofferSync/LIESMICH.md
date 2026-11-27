# KofferSync

Du schließt einen iPad-Koffer an den Mac an. KofferSync liest die Seriennummern über Apple Configurator aus und richtet die iPads in Jamf Pro ein:

- Gerätename nach Schema, z. B. `Physik2-05`, auf Wunsch mit „Name erzwingen“
- Extension Attributes, z. B. `Koffer = Physik2` und `Gerät = 5`
- optional Asset Tag
- Aufnahme in eine **statische Gruppe**, die bei Bedarf angelegt wird
- **oder** eine **Smart Group** über ein Attribut, die einmalig angelegt wird. Danach landen die iPads automatisch darin.
- CSV-Export (Fach, Seriennummer, Name) für Etiketten oder Inventarlisten

## 1. Bauen

Voraussetzung ist Xcode oder die Command Line Tools (`xcode-select --install`).

```bash
cd KofferSync
chmod +x build.sh
./build.sh
```

Danach liegt die App unter `build/KofferSync.app`. Zieh sie nach `/Programme`. Beim ersten Start öffnest du sie mit Rechtsklick › Öffnen, weil sie nur lokal signiert ist.

## 2. cfgutil installieren

Öffne Apple Configurator und wähle im Menü **Apple Configurator › Automation Tools installieren …**. KofferSync findet `cfgutil` dann von allein. Alternativ trägst du den Pfad in den Einstellungen ein.

## 3. API-Client in Jamf anlegen

Gehe in Jamf Pro zu **Einstellungen › System › API-Rollen und -Clients**.

**API-Rolle „KofferSync“** mit diesen Rechten (die Bezeichnungen können je nach Jamf-Version leicht abweichen):

| Bereich | Rechte |
|---|---|
| Mobile Devices | Read, Update |
| Mobile Device Extension Attributes | Read |
| Static Mobile Device Groups | Create, Read, Update |
| Smart Mobile Device Groups | Create, Read |
| Remote-Befehle | Send Mobile Device Set Device Name Command, Send Inventory Requests to Mobile Devices |

Lege dann einen **API-Client** mit dieser Rolle an, aktiviere ihn und erzeuge ein Client-Secret. Trag URL, Client-ID und Secret in KofferSync unter „Jamf“ ein und klick auf **Verbindung testen**. Das Secret liegt im Schlüsselbund.

## 4. Ablauf pro Koffer

1. Bereite die iPads wie gewohnt mit Apple Configurator vor bzw. schreib sie in Jamf ein. Sie müssen in Jamf schon auftauchen.
2. Schließ den Koffer an und klick in KofferSync auf **iPads einlesen** (⌘R). Die App sucht die Geräte gleich in Jamf.
3. Prüf die **Fachnummern**. Sie werden zuerst nach USB-Position vergeben. Stimmt die Reihenfolge nicht mit den Fächern überein, korrigierst du sie einmal in der Tabelle und wählst **Fächer › Aktuelle Fach-Zuordnung merken**. Ab dann stimmt es bei jedem Koffer mit derselben Hub-Verkabelung automatisch.
4. Trag das **Kürzel** ein (z. B. `Physik2`) und prüf Namensschema, Attribute und Gruppe.
5. Lass **Nur Vorschau** an und klick auf **Vorschau**. Im Protokoll steht dann genau, was passieren würde.
6. Schalte die Vorschau aus und klick auf **In Jamf übernehmen**.

Platzhalter: `{koffer}`, `{nr}` (01, 02 …), `{nr1}` (1, 2 …), `{serial}`

## Gut zu wissen

- Umbenennen läuft über einen MDM-Befehl. Das iPad übernimmt den Namen erst, wenn es im WLAN ist. Mit „Name erzwingen“ setzt Jamf den Namen auch später immer wieder durch.
- Ist ein Extension Attribute in Jamf ein **Pop-up-Menü**, muss der Wert exakt einer der Optionen entsprechen. Sonst meldet Jamf einen Fehler (HTTP 409).
- **Smart oder statisch?** Mit dem Attribut `Koffer` reicht eine Smart Group „Koffer = Physik2“ pro Koffer. Tauschst du ein iPad aus, landet das neue automatisch richtig, sobald es das Attribut hat.
- Wenn etwas nicht klappt, kannst du den Protokolltext markieren und kopieren.
