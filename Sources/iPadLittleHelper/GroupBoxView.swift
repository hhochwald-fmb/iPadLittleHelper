import SwiftUI

struct GroupBoxView: View {
    @EnvironmentObject var state: AppState

    private var matchingGroups: [JamfGroup] {
        state.jamfGroups.filter { $0.isSmart == (state.config.groupMode == .smartGroup) }
    }

    var body: some View {
        GroupBox("Gruppe") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $state.config.groupMode) {
                    ForEach(GroupMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if state.config.groupMode != .keine {
                    LabeledRow("Name") {
                        HStack(spacing: 4) {
                            TextField("Koffer {koffer}", text: $state.config.groupNamePattern)
                            existingGroupsMenu
                        }
                    }
                }
                modeDetails
                Toggle("Danach Inventar-Update anstoßen", isOn: $state.config.sendInventoryUpdate)
                    .help("Damit Jamf die neuen Werte schneller sieht und Smart Groups früher greifen.")
            }
            .padding(6)
        }
    }

    private var existingGroupsMenu: some View {
        Menu {
            ForEach(matchingGroups) { group in
                Button(group.name) { state.config.groupNamePattern = group.name }
            }
        } label: {
            Image(systemName: "list.bullet")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(matchingGroups.isEmpty)
        .help("Bestehende Gruppe auswählen")
    }

    @ViewBuilder private var modeDetails: some View {
        switch state.config.groupMode {
        case .keine:
            hint("Es wird keine Gruppe verändert.")
        case .staticGroup:
            hint("Die iPads kommen in diese Gruppe. Gibt es sie noch nicht, wird sie angelegt.")
        case .smartGroup:
            LabeledRow("Kriterium") {
                CriterionField(selection: $state.config.smartAttribute)
            }
            LabeledRow("ist") {
                HStack(spacing: 4) {
                    TextField("{koffer}", text: $state.config.smartValuePattern)
                    PopupChoiceMenu(attribute: state.attribute(named: state.config.smartAttribute),
                                    value: $state.config.smartValuePattern)
                }
            }
            hint("Gibt es die Smart Group noch nicht, wird sie mit diesem Kriterium angelegt. "
                 + "Eine vorhandene Smart Group bleibt unverändert, ihr Kriterium muss dann selbst passen.")
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// Kriterium für die Smart Group: eingebaute Felder wie „Asset Tag“ oder ein Extension Attribute
struct CriterionField: View {
    @EnvironmentObject var state: AppState
    @Binding var selection: String

    private var isKnown: Bool {
        JamfCriteria.isBuiltIn(selection) || state.attribute(named: selection) != nil
    }

    var body: some View {
        Picker("", selection: $selection) {
            Text("–").tag("")
            if !selection.isEmpty && !isKnown {
                Text(state.jamfAttributes.isEmpty ? selection : "\(selection) (fehlt in Jamf)").tag(selection)
            }
            Section("Jamf-Felder") {
                ForEach(JamfCriteria.builtIn, id: \.self) { Text($0).tag($0) }
            }
            if !state.jamfAttributes.isEmpty {
                Section("Extension Attributes") {
                    ForEach(state.jamfAttributes) { Text($0.name).tag($0.name) }
                }
            }
        }
        .labelsHidden()
    }
}
