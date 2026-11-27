import AppKit
import Foundation
import UniformTypeIdentifiers

/// Konfiguration zum Weitergeben an Kollegen – ohne Client-Secret
struct SharedConfig: Codable {
    var jamfURL: String
    var clientID: String
    var cfgutilPath: String
    var config: RunConfig
    var klasseConfig: RunConfig?
    var authMethod: AuthMethod?
    var slotMap: [String: Int]
}

extension AppState {
    // MARK: CSV

    /// UTF-8 mit BOM und Semikolon, damit Excel die Datei richtig öffnet
    func csvText() -> String {
        let withStudent = mode == .klasse
        var csv = "Fach;Seriennummer;Name;Koffer;Jamf-ID" + (withStudent ? ";Schüler;Klasse" : "") + "\r\n"
        for device in devices.sorted(by: { $0.slot < $1.slot }) {
            var fields = [String(device.slot), device.serial, newName(for: device), config.trimmedKoffer, device.jamf?.id ?? ""]
            if withStudent {
                fields += [device.student?.fullName ?? "", device.context.values(koffer: "", klasse: config.klasse)["klasse"] ?? ""]
            }
            csv += fields.map(Self.csvField).joined(separator: ";") + "\r\n"
        }
        return "\u{FEFF}" + csv
    }

    static func csvField(_ text: String) -> String {
        guard text.contains(where: { ";\"\r\n".contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    func exportCSV() {
        guard let url = savePanel(name: "Koffer-\(config.trimmedKoffer).csv", type: .commaSeparatedText) else { return }
        write(csvText(), to: url, what: "CSV")
    }

    // MARK: Protokoll

    var logText: String { log.map(\.line).joined(separator: "\n") }

    func saveLog() {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HH-mm"
        guard let url = savePanel(name: "Protokoll-\(stamp.string(from: Date())).txt", type: .plainText) else { return }
        write(logText + "\n", to: url, what: "Protokoll")
    }

    func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logText, forType: .string)
    }

    // MARK: Konfiguration teilen

    func exportConfig() {
        let shared = SharedConfig(jamfURL: jamfURL, clientID: clientID, cfgutilPath: cfgutilPath,
                                  config: kofferConfig, klasseConfig: klasseConfig, authMethod: authMethod, slotMap: slotMap)
        guard let url = savePanel(name: "iPadLittleHelper-Konfiguration.json", type: .json) else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(shared).write(to: url, options: .atomic)
            logLine("Konfiguration (ohne Secret, Benutzername und Passwort) gespeichert: \(url.path)")
        } catch {
            logLine("Konfiguration speichern fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            load(try JSONDecoder().decode(SharedConfig.self, from: Data(contentsOf: url)))
            logLine("Konfiguration geladen: \(url.lastPathComponent). Zugangsdaten bitte in den Einstellungen eintragen.")
        } catch {
            logLine("Konfiguration laden fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func load(_ shared: SharedConfig) {
        jamfURL = shared.jamfURL
        clientID = shared.clientID
        cfgutilPath = shared.cfgutilPath
        kofferConfig = shared.config
        if let klasse = shared.klasseConfig { klasseConfig = klasse }
        if let method = shared.authMethod { authMethod = method }
        slotMap = shared.slotMap
        jamfAttributes = []
        attributesUnreadable = false
        jamfGroups = []
    }

    // MARK: Hilfen

    private func savePanel(name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func write(_ text: String, to url: URL, what: String) {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            logLine("\(what) gespeichert: \(url.path)")
        } catch {
            logLine("\(what) speichern fehlgeschlagen: \(error.localizedDescription)")
        }
    }
}
