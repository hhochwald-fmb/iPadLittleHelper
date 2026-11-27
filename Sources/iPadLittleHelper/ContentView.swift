import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var confirmApply = false
    @State private var confirmRetire = false

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                ConfigPanel().padding(14)
            }
            .frame(width: 400)
            Divider()
            VStack(spacing: 0) {
                ActionBar(confirmApply: $confirmApply, confirmRetire: $confirmRetire).padding(10)
                Divider()
                DeviceTable()
                Divider()
                LogView().frame(height: 190)
            }
        }
        .sheet(isPresented: $state.showSettings) { SettingsSheet() }
        .sheet(isPresented: $confirmRetire) { RetireConfirmSheet() }
        .alert("Änderungen in Jamf übernehmen?", isPresented: $confirmApply) {
            Button("Übernehmen") { Task { await state.apply() } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(state.applySummary)
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            SettingsView()
            HStack {
                Spacer()
                Button("Fertig") {
                    state.saveSecret()
                    state.showSettings = false
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 560)
    }
}

struct ActionBar: View {
    @EnvironmentObject var state: AppState
    @Binding var confirmApply: Bool
    @Binding var confirmRetire: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Task { await state.readDevices() }
            } label: {
                Label("iPads einlesen", systemImage: "cable.connector")
            }
            .keyboardShortcut("r")
            .disabled(state.busy)

            Button("In Jamf suchen") { Task { await state.lookup() } }
                .disabled(state.busy || state.devices.isEmpty)

            Menu("Fächer") {
                Button("Aktuelle Fach-Zuordnung merken") { state.rememberSlots() }
                    .disabled(state.devices.isEmpty)
                Button("Nach Fach sortieren") { state.sortBySlot() }
                    .disabled(state.devices.isEmpty)
                Divider()
                Button("Gemerkte Zuordnung löschen") { state.forgetSlots() }
                    .disabled(state.slotMap.isEmpty)
            }
            .fixedSize()

            Button("CSV …") { state.exportCSV() }
                .disabled(state.devices.isEmpty)

            Spacer()

            if state.busy { ProgressView().controlSize(.small) }

            Toggle("Nur Vorschau", isOn: $state.dryRun)
                .toggleStyle(.switch)

            applyButton
        }
    }

    private var isRetire: Bool { state.mode == .aussortieren }

    private var applyButton: some View {
        Button {
            if state.dryRun {
                Task { await state.apply() }
            } else if isRetire {
                confirmRetire = true
            } else {
                confirmApply = true
            }
        } label: {
            if state.dryRun {
                Label("Vorschau", systemImage: "eye")
            } else if isRetire {
                Label("Aussortieren …", systemImage: "trash.fill")
            } else {
                Label("In Jamf übernehmen", systemImage: "paperplane.fill")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(state.dryRun ? .blue : (isRetire ? .red : .green))
        .disabled(state.busy || applyDisabled)
        .help(state.dryRun ? "Zeigt im Protokoll, was passieren würde" : "Ändert die iPads in Jamf")
    }

    private var applyDisabled: Bool {
        if state.dryRun { return state.devices.isEmpty }
        return isRetire ? state.retirePlan.active.isEmpty : state.readyDevices.isEmpty
    }
}
