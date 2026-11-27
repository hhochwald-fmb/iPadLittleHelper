import SwiftUI

struct ConfigPanel: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("iPadLittleHelper").font(.title2.bold())
                Spacer()
                Button {
                    openWindow(id: HelpView.windowID)
                } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.borderless)
                .help("Hilfe")
                Button {
                    state.showSettings = true
                } label: {
                    Label("Einstellungen", systemImage: "gearshape")
                }
            }
            Picker("", selection: $state.mode) {
                ForEach(RunMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if state.mode == .aussortieren {
                RetireBox()
            } else {
                if state.mode == .klasse { RosterBox() }
                KofferBox()
                AttributesBox()
                GroupBoxView()
                WallpaperBox()
            }
            Toggle("Automatisch neu einlesen, wenn iPads an- oder abgesteckt werden", isOn: $state.autoRefresh)
                .font(.caption)
            if state.mode != .aussortieren {
                Text(placeholderHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension RunMode {
    var title: String {
        switch self {
        case .koffer: return "Koffer einrichten"
        case .klasse: return "Klasse zuweisen"
        case .aussortieren: return "Aussortieren"
        }
    }
}

extension ConfigPanel {
    private var placeholderHint: String {
        let base = "Platzhalter: {koffer}  {nr} = 01, 02 …  {nr1} = 1, 2 …  {serial}"
        return state.mode == .klasse ? base + "\n{vorname}  {nachname}  {name} = Vor- und Nachname  {klasse}  {benutzer}" : base
    }
}

struct KofferBox: View {
    @EnvironmentObject var state: AppState

    private var example: String {
        let student = state.mode == .klasse ? Student(id: -1, vorname: "Anna", nachname: "Muster", klasse: "7a") : nil
        return state.config.name(DeviceContext(slot: 5, serial: "DMPX12345", student: student))
    }

    var body: some View {
        GroupBox(state.mode == .klasse ? "Klasse und Koffer" : "Koffer") {
            VStack(alignment: .leading, spacing: 8) {
                if state.mode == .klasse {
                    LabeledRow("Klasse") {
                        TextField("z. B. 7a", text: $state.config.klasse)
                    }
                }
                LabeledRow(state.mode == .klasse ? "Koffer" : "Kürzel") {
                    TextField("z. B. Physik2", text: $state.config.koffer)
                }
                LabeledRow("Name") {
                    TextField("{koffer}-{nr}", text: $state.config.namePattern)
                }
                Text("Beispiel Fach 5: **\(example.isEmpty ? "–" : example)**")
                    .font(.caption)
                Toggle("Gerätenamen erzwingen", isOn: $state.config.enforceName)
                    .help("Jamf setzt den Namen bei jedem Kontakt wieder, falls jemand ihn am iPad ändert.")
                if state.mode == .klasse {
                    Toggle("Schüler in Jamf als Benutzer eintragen", isOn: $state.config.setUserName)
                        .help("Setzt unter „Benutzer und Standort“ den vollständigen Namen "
                              + "(und den Benutzernamen, falls die Liste einen hat).")
                }
                Toggle("Asset Tag setzen", isOn: $state.config.setAssetTag)
                if state.config.setAssetTag {
                    LabeledRow("Asset Tag") {
                        TextField("{koffer}-{nr}", text: $state.config.assetTagPattern)
                    }
                }
            }
            .padding(6)
        }
    }
}

struct AttributesBox: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GroupBox("Extension Attributes") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach($state.config.rules) { $rule in
                    RuleRow(rule: $rule) {
                        let id = rule.id
                        DispatchQueue.main.async { state.config.rules.removeAll { $0.id == id } }
                    }
                }
                if state.attributesUnreadable {
                    Text(state.jamfAttributes.isEmpty
                         ? "Kein Leserecht für die Attributliste: Die Attribute kommen aus den iPad-Daten, also erst iPads einlesen."
                         : "Attribute aus den iPad-Daten übernommen. Pop-up-Werte genau wie in Jamf schreiben.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button {
                        state.config.rules.append(AttributeRule(attributeName: "", valuePattern: "{koffer}"))
                    } label: {
                        Label("Attribut", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button("Aus Jamf laden") { Task { await state.reloadLists() } }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .disabled(state.busy)
                }
            }
            .padding(6)
        }
    }
}

struct RuleRow: View {
    @EnvironmentObject var state: AppState
    @Binding var rule: AttributeRule
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            AttributeField(selection: $rule.attributeName)
                .frame(width: 140)
            TextField("Wert", text: $rule.valuePattern)
            PopupChoiceMenu(attribute: state.attribute(named: rule.attributeName), value: $rule.valuePattern)
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Attribut entfernen")
        }
    }
}

/// Bei Pop-up-Attributen: Auswahl der in Jamf erlaubten Werte
struct PopupChoiceMenu: View {
    let attribute: JamfEA?
    @Binding var value: String

    var body: some View {
        if let attribute, attribute.isPopup {
            Menu {
                ForEach(attribute.popupChoices, id: \.self) { choice in
                    Button(choice) { value = choice }
                }
            } label: {
                Image(systemName: "chevron.down.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Erlaubte Werte: \(attribute.popupChoices.joined(separator: ", "))")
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
                if !selection.isEmpty && state.attribute(named: selection) == nil {
                    Text("\(selection) (fehlt in Jamf)").tag(selection)
                }
                ForEach(state.jamfAttributes) { attribute in
                    Text(attribute.isPopup ? "\(attribute.name) (Pop-up)" : attribute.name).tag(attribute.name)
                }
            }
            .labelsHidden()
        }
    }
}
