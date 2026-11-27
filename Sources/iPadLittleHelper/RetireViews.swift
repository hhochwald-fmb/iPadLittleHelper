import SwiftUI

/// Linke Spalte im Modus „Aussortieren“
struct RetireBox: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GroupBox("Alte iPads aussortieren") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Koffer mit den alten iPads anschließen und „iPads einlesen“ klicken. "
                     + "Die App sucht sie in Jamf und löscht sie dort auf Knopfdruck.")
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Zusätzlich zurücksetzen (alle Inhalte und Einstellungen löschen)", isOn: $state.retireErase)
                    .help("Setzt die iPads direkt über USB zurück, bevor sie aus Jamf gelöscht werden.")
                planSummary
                ModelSelection()
                warnings
            }
            .padding(6)
        }
    }

    private var planSummary: some View {
        let plan = state.retirePlan
        return VStack(alignment: .leading, spacing: 2) {
            if state.devices.isEmpty {
                Text("Noch keine iPads eingelesen.").foregroundStyle(.secondary)
            } else {
                if state.retireErase { Text("Zurücksetzen: \(plan.eraseCount) iPads") }
                Text("Aus Jamf löschen: \(plan.deleteCount) iPads")
                if !plan.skipped.isEmpty {
                    Text("Übersprungen: \(plan.skipped.count) iPads (Grund in der Tabelle)").foregroundStyle(.orange)
                }
            }
        }
        .font(.callout)
    }

    private var warnings: some View {
        VStack(alignment: .leading, spacing: 6) {
            warning("Löschen in Jamf und Zurücksetzen lassen sich nicht rückgängig machen. Erst die Vorschau prüfen.")
            warning("iPads mit Aktivierungssperre werden übersprungen. Sonst wären sie nach dem Zurücksetzen gesperrt.")
            warning("Sind die iPads in Apple School Manager der automatischen Registrierung zugewiesen, dort vorher "
                    + "freigeben. Sonst melden sie sich nach dem Zurücksetzen wieder bei Jamf an.")
            warning("Vor dem Löschen speichert die App eine Liste der iPads unter ~/Library/Logs/iPadLittleHelper/.")
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        .font(.caption)
    }
}

/// Tabelle im Modus „Aussortieren“: was mit jedem iPad passiert
struct RetireTable: View {
    @EnvironmentObject var state: AppState

    private var plans: [String: RetirePlan.Item] {
        Dictionary(uniqueKeysWithValues: state.retirePlan.items.map { ($0.id, $0) })
    }

    var body: some View {
        let plans = plans
        Table(state.devices) {
            TableColumn("") { device in IncludeToggle(device: device) }
                .width(24)
            TableColumn("Fach") { device in Text("\(device.slot)") }
                .width(40)
            TableColumn("Seriennummer") { device in
                Text(device.hasSerial ? device.serial : "?")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            .width(min: 110, ideal: 130)
            TableColumn("Name in Jamf") { device in
                Text(device.jamf.map { "\($0.name) (ID \($0.id))" } ?? "nicht in Jamf")
                    .foregroundStyle(device.jamf == nil ? .secondary : .primary)
            }
            TableColumn("Modell") { device in
                Text(device.jamf?.model ?? "–")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .width(min: 110, ideal: 170)
            TableColumn("Aktivierungssperre") { device in
                activationLock(device)
            }
            .width(120)
            TableColumn("Plan") { device in
                Text(plans[device.id]?.actionText ?? "–")
                    .foregroundStyle(plans[device.id]?.isSkipped == true ? .orange : .primary)
                    .lineLimit(2)
            }
            .width(min: 180, ideal: 240)
            TableColumn("Status") { device in
                StatusCell(device: device)
            }
            .width(min: 140, ideal: 200)
        }
    }

    @ViewBuilder private func activationLock(_ device: Device) -> some View {
        switch device.jamf?.activationLock {
        case .some(true): Label("aktiv", systemImage: "lock.fill").foregroundStyle(.red)
        case .some(false): Text("aus").foregroundStyle(.secondary)
        case .none: Text("unbekannt").foregroundStyle(.secondary)
        }
    }
}

/// Bestätigung: „LÖSCHEN“ muss eingetippt werden
struct RetireConfirmSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""

    private static let keyword = "LÖSCHEN"
    private var confirmed: Bool { confirmation.trimmingCharacters(in: .whitespaces).uppercased() == Self.keyword }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("iPads wirklich aussortieren?", systemImage: "exclamationmark.octagon.fill")
                .font(.title2.bold())
                .foregroundStyle(.red)
            Text(state.retireSummary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Zum Bestätigen „\(Self.keyword)“ eintippen:")
            TextField(Self.keyword, text: $confirmation)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if confirmed { start() } }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Aussortieren", role: .destructive) { start() }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(!confirmed)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func start() {
        dismiss()
        Task { await state.retire() }
    }
}

/// Ganze Modelle ein- oder ausschließen, z. B. die zwei iPads 8. Generation in einem Koffer mit 6. Generation
struct ModelSelection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let models = state.deviceModels
        if models.count > 1 || state.excludedCount > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Modelle im Koffer").font(.callout.bold())
                ForEach(models, id: \.model) { entry in
                    Toggle("\(entry.count)× \(entry.model)", isOn: Binding(
                        get: { state.isModelIncluded(entry.model) },
                        set: { state.setModel(entry.model, included: $0) }))
                    .toggleStyle(.checkbox)
                }
                if state.excludedCount > 0 {
                    HStack {
                        Text("\(state.excludedCount) iPad(s) ausgeschlossen").foregroundStyle(.orange)
                        Button("Alle wieder einschließen") { state.excludedIDs.removeAll() }
                            .buttonStyle(.link)
                    }
                    .font(.caption)
                }
            }
        }
    }
}
