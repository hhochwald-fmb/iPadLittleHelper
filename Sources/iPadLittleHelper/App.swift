import SwiftUI

@main
struct IPadLittleHelperApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("iPadLittleHelper") {
            ContentView()
                .environmentObject(state)
                .frame(minWidth: 1150, minHeight: 700)
        }
        .commands { AppCommands(state: state) }

        Settings {
            SettingsView()
                .environmentObject(state)
                .frame(minWidth: 560, idealWidth: 560, maxWidth: 560, minHeight: 320, idealHeight: 680)
        }

        Window("iPadLittleHelper-Hilfe", id: HelpView.windowID) {
            HelpView()
                .frame(minWidth: 560, minHeight: 600)
        }
        .defaultSize(width: 640, height: 720)
    }
}

struct AppCommands: Commands {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            Button("Konfiguration exportieren …") { state.exportConfig() }
            Button("Konfiguration importieren …") { state.importConfig() }
            Divider()
            Button("CSV exportieren …") { state.exportCSV() }
                .disabled(state.devices.isEmpty)
            Button("Protokoll speichern …") { state.saveLog() }
        }
        CommandGroup(replacing: .help) {
            Button("iPadLittleHelper-Hilfe") { openWindow(id: HelpView.windowID) }
                .keyboardShortcut("?", modifiers: .command)
        }
    }
}
