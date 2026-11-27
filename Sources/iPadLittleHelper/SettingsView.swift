import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    private var cfgutilFound: String? { CfgutilService.path(custom: state.cfgutilPath) }

    var body: some View {
        Form {
            Section("Jamf Pro") {
                TextField("Jamf-URL", text: $state.jamfURL, prompt: Text("https://schule.jamfcloud.com"))
                Picker("Anmeldung", selection: $state.authMethod) {
                    Text("API-Client (empfohlen)").tag(AuthMethod.apiClient)
                    Text("Benutzername und Passwort").tag(AuthMethod.account)
                }
                credentialFields
                HStack {
                    Button("Verbindung testen") { Task { await state.testConnection() } }
                        .disabled(state.busy)
                    Text(state.connectionInfo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                credentialHint
            }
            PrivilegeSection()
            Section("Apple Configurator") {
                TextField("Pfad zu cfgutil", text: $state.cfgutilPath, prompt: Text("automatisch suchen"))
                Label(cfgutilFound.map { "Gefunden: \($0)" } ?? "cfgutil nicht gefunden – in Apple Configurator "
                      + "„Automation Tools installieren …“ wählen.",
                      systemImage: cfgutilFound == nil ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(cfgutilFound == nil ? .red : .secondary)
                TextField("Betreuungszertifikat (DER)", text: $state.supervisionCertificate, prompt: Text("optional"))
                TextField("Privater Schlüssel (DER)", text: $state.supervisionKey, prompt: Text("optional"))
                Text("Nur nötig, falls cfgutil das Hintergrundbild verweigert: die Betreuungsidentität eurer Organisation, "
                     + "als Zertifikat und Schlüssel im DER-Format. Ohne Angabe nutzt cfgutil, was in Apple Configurator hinterlegt ist.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { state.saveSecret() }
    }

    @ViewBuilder private var credentialFields: some View {
        switch state.authMethod {
        case .apiClient:
            TextField("Client-ID", text: $state.clientID)
            SecureField("Client-Secret", text: $state.clientSecret)
                .onSubmit { state.saveSecret() }
        case .account:
            TextField("Benutzername", text: $state.username)
            SecureField("Passwort", text: $state.password)
                .onSubmit { state.saveSecret() }
        }
    }

    private var credentialHint: some View {
        HStack(alignment: .firstTextBaseline) {
            switch state.authMethod {
            case .apiClient:
                Text("API-Client anlegen: Jamf Pro › Einstellungen › System › API-Rollen und -Clients. "
                     + "Das Client-Secret liegt im Schlüsselbund.")
            case .account:
                Text("Nur mit einem lokalen Jamf-Konto, nicht mit SSO-Anmeldung (wie bei „The MUT“). "
                     + "Die App darf genau das, was das Konto darf. Änderungen erscheinen in Jamf unter diesem Konto. "
                     + "Das Passwort liegt im Schlüsselbund.")
            }
            Button("Benötigte Rechte …") { openWindow(id: HelpView.windowID) }
                .buttonStyle(.link)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
