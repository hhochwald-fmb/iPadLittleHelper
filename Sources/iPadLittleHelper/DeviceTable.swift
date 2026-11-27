import SwiftUI

extension DeviceStatus {
    var symbol: String {
        switch self {
        case .neu: return "circle.dotted"
        case .gesperrt: return "lock.fill"
        case .gefunden: return "checkmark.circle"
        case .fehlt: return "questionmark.circle"
        case .laeuft: return "arrow.triangle.2.circlepath"
        case .vorschau: return "eye"
        case .fertig: return "checkmark.seal.fill"
        case .fehler: return "exclamationmark.triangle.fill"
        }
    }

    /// grau = neu, blau = gefunden/Vorschau, orange = nicht in Jamf, grün = fertig, rot = Fehler
    var color: Color {
        switch self {
        case .neu, .laeuft: return .secondary
        case .gefunden, .vorschau: return .blue
        case .fehlt, .gesperrt: return .orange
        case .fertig: return .green
        case .fehler: return .red
        }
    }
}

struct DeviceTable: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if state.devices.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "ipad.landscape").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("Koffer anschließen und „iPads einlesen“ klicken (⌘R).")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                table
                Text("Der neue Name erscheint auf dem iPad erst, wenn es online ist und den Befehl von Jamf abgeholt hat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
        }
    }

    @ViewBuilder private var table: some View {
        if state.mode == .klasse {
            KlasseTable()
        } else if state.mode == .aussortieren {
            RetireTable()
        } else {
            kofferTable
        }
    }

    private var kofferTable: some View {
        Table(state.devices) {
            TableColumn("") { device in
                IncludeToggle(device: device)
            }
            .width(24)
            TableColumn("Fach") { device in
                SlotField(device: device)
            }
            .width(50)
            TableColumn("Seriennummer") { device in
                Text(device.hasSerial ? device.serial : "?")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            .width(min: 110, ideal: 130)
            TableColumn("Name am iPad") { device in
                Text(device.deviceName)
            }
            TableColumn("Jamf") { device in
                Text(device.jamf.map { "ID \($0.id)" } ?? "—")
                    .foregroundStyle(device.jamf == nil ? .secondary : .primary)
            }
            .width(70)
            TableColumn("Neuer Name") { device in
                Text(device.hasSerial ? state.newName(for: device) : "–").bold()
            }
            TableColumn("Attribute in Jamf") { device in
                AttributeValuesCell(device: device)
            }
            .width(min: 100, ideal: 170)
            TableColumn("Status") { device in
                StatusCell(device: device)
            }
            .width(min: 180, ideal: 280)
        }
    }
}

struct SlotField: View {
    @EnvironmentObject var state: AppState
    let device: Device

    var body: some View {
        TextField("", value: Binding(get: { device.slot }, set: { state.setSlot($0, for: device.id) }),
                  format: .number)
            .multilineTextAlignment(.center)
    }
}

struct StatusCell: View {
    let device: Device

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: device.status.symbol).foregroundStyle(device.status.color)
            Text(device.message.isEmpty ? device.status.rawValue : device.message)
                .lineLimit(2)
                .help(device.message)
        }
    }
}

/// Klassen-Modus: statt „Name am iPad“ steht der zugeordnete Schüler in der Tabelle
struct KlasseTable: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Table(state.devices) {
            TableColumn("") { device in
                IncludeToggle(device: device)
            }
            .width(24)
            TableColumn("Fach") { device in
                SlotField(device: device)
            }
            .width(50)
            TableColumn("Seriennummer") { device in
                Text(device.hasSerial ? device.serial : "?")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            .width(min: 110, ideal: 130)
            TableColumn("Schüler") { device in
                StudentPicker(device: device)
            }
            .width(min: 150, ideal: 190)
            TableColumn("Jamf") { device in
                Text(device.jamf.map { "ID \($0.id)" } ?? "—")
                    .foregroundStyle(device.jamf == nil ? .secondary : .primary)
            }
            .width(70)
            TableColumn("Neuer Name") { device in
                Text(state.newName(for: device).isEmpty ? "–" : state.newName(for: device)).bold()
            }
            TableColumn("Attribute in Jamf") { device in
                AttributeValuesCell(device: device)
            }
            .width(min: 100, ideal: 170)
            TableColumn("Status") { device in
                StatusCell(device: device)
            }
            .width(min: 180, ideal: 260)
        }
    }
}

struct StudentPicker: View {
    @EnvironmentObject var state: AppState
    let device: Device

    var body: some View {
        if state.roster == nil {
            Text("keine Liste").foregroundStyle(.secondary)
        } else if !device.hasSerial {
            Text("–").foregroundStyle(.secondary)
        } else {
            Picker("", selection: Binding(get: { device.student?.id }, set: { state.setStudent($0, for: device.id) })) {
                Text("– kein Schüler –").tag(Int?.none)
                ForEach(state.selectableStudents(for: device)) { student in
                    Text(student.fullName).tag(Int?.some(student.id))
                }
            }
            .labelsHidden()
        }
    }
}

/// Aktuelle Werte der Extension Attributes in Jamf, z. B. „Nutzungstyp: s“
struct AttributeValuesCell: View {
    @EnvironmentObject var state: AppState
    let device: Device

    var body: some View {
        let text = state.currentAttributes(of: device)
        Text(text.isEmpty ? "–" : text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .help(device.jamf?.attributes.map { "\($0.attribute.name): \($0.value)" }.joined(separator: "\n") ?? "")
    }
}

/// Häkchen pro Zeile: ausgeschaltet bleibt das iPad bei allen Aktionen außen vor
struct IncludeToggle: View {
    @EnvironmentObject var state: AppState
    let device: Device

    var body: some View {
        Toggle("", isOn: Binding(get: { state.isIncluded(device) }, set: { state.setIncluded($0, for: device.id) }))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .help(state.isIncluded(device) ? "Ausschalten, um dieses iPad auszulassen" : "Dieses iPad wird ausgelassen")
    }
}
