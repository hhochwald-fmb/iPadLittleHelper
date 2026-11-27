import SwiftUI

/// Klassen-Modus: Schülerliste laden und Stand der Zuweisung anzeigen
struct RosterBox: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GroupBox("Schülerliste") {
            VStack(alignment: .leading, spacing: 8) {
                if let roster = state.roster {
                    HStack {
                        Image(systemName: "doc.text")
                        Text(roster.url.lastPathComponent).bold().lineLimit(1).truncationMode(.middle)
                    }
                    Text("\(roster.students.count) Schüler · \(roster.assignedCount) mit iPad · "
                         + "\(roster.students.count - roster.assignedCount) offen")
                        .font(.caption)
                    if roster.assignedCount == roster.students.count && !roster.students.isEmpty {
                        Label("Alle Schüler haben ein iPad.", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                HStack {
                    Button(state.roster == nil ? "CSV laden …" : "Andere CSV …") { state.chooseRoster() }
                    if let roster = state.roster {
                        Button("Neu laden") { state.loadRoster(url: roster.url) }
                        Button("Neu verteilen") { state.assignStudents() }
                            .disabled(state.devices.isEmpty)
                            .help("Ordnet die iPads wieder in der Reihenfolge der Liste zu")
                        Spacer()
                        Button {
                            state.closeRoster()
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Schülerliste schließen")
                    }
                }
                Text("Spalten: Vorname und Nachname (oder Name), optional Klasse und Benutzername. "
                     + "Schüler ohne iPad bekommen die Fächer der Reihe nach. Nach dem Übernehmen "
                     + "wird die Zuweisung in die Datei geschrieben (mit Sicherungskopie).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
    }
}
