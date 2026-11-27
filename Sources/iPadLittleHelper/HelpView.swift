import SwiftUI

/// Die Rechte, die die API-Rolle in Jamf braucht
enum JamfPrivileges {
    static let list: [(area: String, rights: String)] = [
        ("Mobile Devices", "Read, Update"),
        ("Benutzer (nur Klassen-Modus)", "Assign Users to Mobile Devices"),
        ("Mobile Devices (nur Aussortieren)", "Delete"),
        ("Mobile Device Extension Attributes", "Read"),
        ("Static Mobile Device Groups", "Create, Read, Update"),
        ("Smart Mobile Device Groups", "Create, Read"),
        ("Remote-Befehle", "Send Mobile Device Set Device Name Command"),
        ("Remote-Befehle", "Send Inventory Requests to Mobile Devices"),
        ("Jamf Pro API", "View MDM command information in Jamf Pro API")
    ]
}

struct HelpView: View {
    static let windowID = "help"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("iPadLittleHelper").font(.largeTitle.bold())
                Text("Richtet einen iPad-Koffer in Jamf Pro ein: Namen, Attribute und Gruppe in einem Durchgang.")
                    .foregroundStyle(.secondary)
                section("Ablauf pro Koffer", steps)
                section("Klasse zuweisen (Schüler-iPads)", klasseSteps)
                section("Platzhalter", placeholders)
                privileges
                section("Gut zu wissen", notes)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    private let steps = [
        "iPads wie gewohnt in Jamf einschreiben. Sie müssen in Jamf schon auftauchen.",
        "Koffer anschließen, iPads entsperren und „iPads einlesen“ klicken (⌘R).",
        "Fachnummern prüfen. Stimmen sie nicht, einmal in der Tabelle korrigieren und "
            + "„Fächer › Aktuelle Fach-Zuordnung merken“ wählen. Danach passt es bei jedem gleich verkabelten Koffer.",
        "Kürzel eintragen, z. B. Physik2. Namensschema, Attribute und Gruppe prüfen.",
        "Mit „Nur Vorschau“ auf „Vorschau“ klicken. Das Protokoll zeigt, was passieren würde.",
        "„Nur Vorschau“ ausschalten und „In Jamf übernehmen“ klicken."
    ]

    private let klasseSteps = [
        "Oben auf „Klasse zuweisen“ umschalten und „CSV laden …“ klicken.",
        "Die CSV braucht Spalten „Vorname“ und „Nachname“ (oder eine Spalte „Name“). Optional: „Klasse“ und „Benutzername“.",
        "iPads einlesen. Schüler ohne iPad bekommen die Fächer in der Reihenfolge der Liste. "
            + "In der Spalte „Schüler“ lässt sich das ändern.",
        "Vorschau prüfen und übernehmen. Die App benennt die iPads, z. B. „iPad Anna Müller“, setzt die Klasse als Asset Tag, "
            + "die Attribute, den Schüler als Benutzer und die Gruppe „Klasse 7a“.",
        "Danach stehen iPad-Name, Seriennummer, Koffer, Fach und Datum in der CSV. Vorher wird eine Sicherungskopie angelegt.",
        "Beim nächsten Koffer geht es mit den Schülern weiter, die noch kein iPad haben."
    ]

    private let placeholders = [
        "{koffer} – das Kofferkürzel, z. B. Physik2",
        "{nr} – die Fachnummer zweistellig, z. B. 05",
        "{nr1} – die Fachnummer ohne führende Null, z. B. 5",
        "{serial} – die Seriennummer des iPads",
        "{vorname}, {nachname}, {name} – der Schüler (nur im Klassen-Modus)",
        "{klasse} – die Klasse aus der CSV oder aus dem Feld „Klasse“",
        "{benutzer} – der Benutzername aus der CSV"
    ]

    private let notes = [
        "Umbenennen klappt nur bei betreuten iPads. Den neuen Namen zeigt ein iPad erst, wenn es online ist.",
        "„Gerätenamen erzwingen“ sorgt dafür, dass Jamf den Namen immer wieder setzt.",
        "Bei Pop-up-Attributen muss der Wert genau einer der Optionen in Jamf entsprechen. Die App prüft das vor dem Senden.",
        "Hintergrundbild: Die App schreibt den Text (z. B. {ipadname} oder {nr1}) auf das gewählte Bild und setzt es "
            + "per USB über cfgutil. Das geht nur bei betreuten iPads und ist keine Jamf-Einstellung.",
        "Jeder echte Lauf wird als Datei unter ~/Library/Logs/iPadLittleHelper/ gespeichert.",
        "Fehler bei einem iPad brechen den Lauf nicht ab. Der Status steht in der Tabelle."
    ]

    private func section(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title3.bold())
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title == "Ablauf pro Koffer" ? "\(index + 1)." : "•").monospacedDigit()
                    Text(item).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var privileges: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Benötigte Jamf-Rechte").font(.title3.bold())
            Text("Jamf Pro › Einstellungen › System › API-Rollen und -Clients: eine API-Rolle mit diesen Rechten anlegen, "
                 + "dann einen API-Client mit dieser Rolle. Die Bezeichnungen können je nach Jamf-Version leicht abweichen.")
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(Array(JamfPrivileges.list.enumerated()), id: \.offset) { _, entry in
                    GridRow {
                        Text(entry.area).foregroundStyle(.secondary)
                        Text(entry.rights)
                    }
                }
            }
            .padding(.top, 4)
            Text("Anmeldung mit Benutzername und Passwort: Das geht nur mit einem lokalen Jamf-Konto, nicht mit einer "
                 + "SSO-Anmeldung. Das Konto braucht dieselben Rechte (Jamf Pro › Einstellungen › System › "
                 + "Benutzerkonten und -gruppen › Rechte). Änderungen erscheinen in Jamf unter diesem Konto.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }
}
