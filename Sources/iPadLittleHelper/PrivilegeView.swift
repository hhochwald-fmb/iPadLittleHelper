import SwiftUI

/// Zeigt nach „Verbindung testen“, welche benötigten Rechte der Zugang hat.
struct PrivilegeSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let report = state.privilegeReport {
            Section("Rechte des Zugangs") {
                Text(header(report.info))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(report.lines, id: \.self) { line in
                    PrivilegeRow(line: line)
                }
                if !report.missing.isEmpty && !report.relatedGranted.isEmpty {
                    DisclosureGroup("Vorhandene Rechte zu Mobilgeräten (\(report.relatedGranted.count))") {
                        Text(report.relatedGranted.joined(separator: "\n"))
                            .font(.caption)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                }
            }
        } else if let error = state.privilegeError {
            Section("Rechte des Zugangs") {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func header(_ info: JamfAuthInfo) -> String {
        var parts = [info.username.isEmpty ? nil : "Konto \(info.username)",
                     info.privilegeSet.isEmpty ? nil : "Rechtesatz \(info.privilegeSet)",
                     info.accessLevel.isEmpty ? nil : "Zugriff \(info.accessLevel)"].compactMap { $0 }
        if parts.isEmpty { parts = ["Angemeldet"] }
        return parts.joined(separator: " · ")
    }
}

private struct PrivilegeRow: View {
    let line: PrivilegeReport.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: line.granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(line.granted ? .green : .red)
            VStack(alignment: .leading, spacing: 1) {
                Text(line.privilege.name)
                Text(line.privilege.purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
