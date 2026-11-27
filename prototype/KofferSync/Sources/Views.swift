import SwiftUI

@main
struct KofferSyncApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("KofferSync") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 1150, minHeight: 700)
        }
        Settings {
            SettingsView()
                .environmentObject(state)
                .frame(width: 540)
        }
    }
}

// MARK: - Hauptfenster

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var confirmApply = false
    @State private var showSettings = false

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                ConfigPanel(showSettings: $showSettings)
                    .padding(14)
            }
            .frame(width: 390)
            Divider()
            VStack(spacing: 0) {
                actionBar.padding(10)
                Divider()
                DeviceTable()
                Divider()
                LogView().frame(height: 170)
            }
        }
        .sheet(isPresented: $showSettings) {
            VStack(spacing: 0) {
                SettingsView()
                HStack {
                    Spacer()
                    Button("Fertig") { showSettings = false }.keyboardShortcut(.defaultAction)
                }
                .padding()
            }
            .frame(width: 540)
            .environmentObject(state)
        }
        .confirmationDialog("Änderungen in Jamf übernehmen?", isPresented: $confirmApply) {
            Button("Übernehmen") { Task { await state.apply() } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(state.jamfReadyCount) iPads werden in Jamf umbenannt, Attribute gesetzt und der Gruppe „\(Pattern.render(state.groupNamePattern, koffer: state.koffer, slot: 0, serial: ""))“ zugeordnet.")
        }
        .onAppear {
            if state.jamfURL.isEmpty { showSettings = true }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                Task { await state.readDevices() }
            } label: {
                Label("iPads einlesen", systemImage: "cable.connector")
            }
            .keyboardShortcut("r")

            Button("In Jamf suchen") { Task { await state.lookup() } }
                .disabled(state.devices.isEmpty)

            Menu("Fächer") {
                Button("Aktuelle Fach-Zuordnung merken") { state.rememberSlots() }
                    .disabled(state.devices.isEmpty)
                Button("Gemerkte Zuordnung löschen") { state.forgetSlots() }
            }
            .frame(width: 90)

            Button("CSV …") { state.exportCSV() }
                .disabled(state.devices.isEmpty)

            Spacer()

            if state.busy { ProgressView().controlSize(.small) }

            Toggle("Nur Vorschau", isOn: $state.dryRun)
                .toggleStyle(.switch)

            Button {
                if state.dryRun { Task { await state.apply() } } else { confirmApply = true }
            } label: {
                Label(state.dryRun ? "Vorschau" : "In Jamf übernehmen",
                      systemImage: state.dryRun ? "eye" : "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(state.dryRun ? .blue : .green)
            .disabled(state.busy || state.jamfReadyCount == 0)
        }
    }
}

// MARK: - Linke Spalte

struct ConfigPanel: View {
    @EnvironmentObject var state: AppState
    @Binding var showSettings: Bool

    private var example: String {
        Pattern.render(state.namePattern, koffer: state.koffer, slot: 5, serial: "DMPX12345")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("KofferSync").font(.title2.bold())
                Spacer()
                Button {
                    showSettings = true
                } label: {
                    Label("Jamf", systemImage: "gearshape")
                }
            }

            GroupBox("Koffer") {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledRow("Kürzel") {
                        TextField("z. B. Physik2", text: $state.koffer)
                    }
                    LabeledRow("Name") {
                        TextField("{koffer}-{nr}", text: $state.namePattern)
                    }
                    Text("Beispiel Fach 5: **\(example)**")
                        .font(.caption)
                    Toggle("Gerätenamen erzwingen", isOn: $state.enforceName)
                    Toggle("Asset Tag setzen", isOn: $state.setAssetTag)
                    if state.setAssetTag {
                        LabeledRow("Asset Tag") {
                            TextField("{koffer}-{nr}", text: $state.assetTagPattern)
                        }
                    }
                }
                .padding(6)
            }

            GroupBox("Extension Attributes") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($state.rules) { $rule in
                        HStack {
                            AttributeField(selection: $rule.attributeName)
                                .frame(width: 140)
                            TextField("Wert", text: $rule.valuePattern)
                            Button {
                                let id = rule.id
                                DispatchQueue.main.async { state.rules.removeAll { $0.id == id } }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        Button {
                            state.rules.append(AttributeRule(attributeName: "", valuePattern: "{koffer}"))
                        } label: {
                            Label("Attribut", systemImage: "plus.circle")
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button("Aus Jamf laden") { Task { await state.reloadLists() } }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                }
                .padding(6)
            }

            GroupBox("Gruppe") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: $state.groupMode) {
                        ForEach(GroupMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if state.groupMode != .keine {
                        LabeledRow("Name") {
                            HStack(spacing: 4) {
                                TextField("Koffer {koffer}", text: $state.groupNamePattern)
                                Menu {
                                    ForEach(state.jamfGroups.filter { $0.isSmart == (state.groupMode == .smartGroup) }) { g in
                                        Button(g.name) { state.groupNamePattern = g.name }
                                    }
                                } label: {
                                    Image(systemName: "list.bullet")
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 28)
                                .disabled(state.jamfGroups.isEmpty)
                            }
                        }
                    }

                    switch state.groupMode {
                    case .keine:
                        Text("Es wird keine Gruppe verändert.").font(.caption).foregroundStyle(.secondary)
                    case .staticGroup:
                        Text("Die iPads werden der statischen Gruppe hinzugefügt. Gibt es sie noch nicht, wird sie angelegt.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .smartGroup:
                        LabeledRow("Kriterium") {
                            AttributeField(selection: $state.smartAttribute)
                        }
                        LabeledRow("ist") {
                            TextField("{koffer}", text: $state.smartValuePattern)
                        }
                        Text("Gibt es die Smart Group noch nicht, wird sie angelegt. Die iPads landen über das Attribut automatisch darin.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Danach Inventar-Update anstoßen", isOn: $state.sendInventoryUpdate)
                }
                .padding(6)
            }

            Text("Platzhalter: {koffer}  {nr} = 01, 02 …  {nr1} = 1, 2 …  {serial}")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct LabeledRow<Content: View>: View {
    let label: String
    let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }
    var body: some View {
        HStack {
            Text(label).frame(width: 72, alignment: .leading)
            content
        }
    }
}

/// Auswahl eines Extension Attributes aus Jamf (oder freie Eingabe, solange nichts geladen ist)
struct AttributeField: View {
    @EnvironmentObject var state: AppState
    @Binding var selection: String

    var body: some View {
        if state.jamfAttributes.isEmpty {
            TextField("Attributname", text: $selection)
        } else {
            Picker("", selection: $selection) {
                Text("–").tag("")
                if !selection.isEmpty && !state.jamfAttributes.contains(where: { $0.name == selection }) {
                    Text("\(selection) (fehlt in Jamf)").tag(selection)
                }
                ForEach(state.jamfAttributes) { ea in
                    Text(ea.name).tag(ea.name)
                }
            }
            .labelsHidden()
        }
    }
}

// MARK: - Tabelle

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
            Table(state.sortedDevices) {
                TableColumn("Fach") { d in
                    TextField("", value: Binding(get: { d.slot }, set: { state.setSlot($0, for: d.id) }),
                              format: .number)
                        .multilineTextAlignment(.center)
                }
                .width(50)
                TableColumn("Seriennummer") { d in
                    Text(d.serial.isEmpty ? "?" : d.serial)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
                .width(min: 110, ideal: 130)
                TableColumn("Name am iPad") { d in
                    Text(d.deviceName)
                }
                TableColumn("Jamf") { d in
                    Text(d.jamfID.map { "ID \($0)" } ?? "—")
                        .foregroundStyle(d.jamfID == nil ? .secondary : .primary)
                }
                .width(70)
                TableColumn("Neuer Name") { d in
                    Text(state.newName(for: d)).bold()
                }
                TableColumn("Status") { d in
                    HStack(spacing: 6) {
                        Image(systemName: d.status.symbol).foregroundStyle(d.status.color)
                        Text(d.message.isEmpty ? d.status.rawValue : d.message)
                            .lineLimit(2)
                            .help(d.message)
                    }
                }
                .width(min: 180, ideal: 260)
            }
        }
    }
}

// MARK: - Protokoll

struct LogView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(state.log.enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id(i)
                    }
                }
                .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onChange(of: state.log.count) { n in
                if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
            }
        }
    }
}

// MARK: - Einstellungen

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            Section("Jamf Pro") {
                TextField("Jamf-URL", text: $state.jamfURL, prompt: Text("https://schule.jamfcloud.com"))
                TextField("Client-ID", text: $state.clientID)
                SecureField("Client-Secret", text: $state.clientSecret)
                HStack {
                    Button("Verbindung testen") { Task { await state.testConnection() } }
                        .disabled(state.busy)
                    Text(state.connectionInfo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text("API-Client in Jamf: Einstellungen › System › API-Rollen und -Clients. Die nötigen Rechte stehen in der LIESMICH-Datei.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Apple Configurator") {
                TextField("Pfad zu cfgutil", text: $state.cfgutilPath, prompt: Text("automatisch suchen"))
                Text("Gefunden: \(Cfgutil.path(custom: state.cfgutilPath) ?? "– nicht gefunden –")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
