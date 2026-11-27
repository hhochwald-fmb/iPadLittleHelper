import Foundation

enum CfgutilError: LocalizedError, Equatable {
    case notFound
    case failed(String)
    case timeout
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "cfgutil wurde nicht gefunden. In Apple Configurator: Menü „Apple Configurator“ › "
                + "„Automation Tools installieren …“ – oder den Pfad in den Einstellungen eintragen."
        case .failed(let text):
            return "cfgutil meldet: \(text)"
        case .timeout:
            return "cfgutil antwortet nicht. Koffer kurz abziehen, wieder anschließen und erneut einlesen."
        case .parse(let text):
            return "cfgutil-Ausgabe nicht lesbar: \(text)"
        }
    }
}

/// Ein Gerät, wie cfgutil es meldet
struct ConnectedDevice: Hashable {
    let ecid: String
    var serial: String = ""
    var name: String = ""
    var locationID: Int?
    /// Fehlermeldung von cfgutil für genau dieses Gerät, z. B. bei gesperrten iPads
    var error: String?
}

/// Das Ergebnis eines cfgutil-Aufrufs mit `--format JSON`
struct CfgutilOutput {
    /// ECID → Eigenschaften
    var entries: [String: [String: Any]] = [:]
    /// ECID → Fehlermeldung
    var errors: [String: String] = [:]
    /// Auffälligkeiten in der Ausgabe, landen im Protokoll
    var warnings: [String] = []
}

/// Liest die JSON-Ausgabe von cfgutil. Erwartet ungefähr
/// `{"Command": "list", "Type": "CommandOutput", "Output": {"<ECID>": {…}}, "Devices": [...]}`,
/// verlässt sich aber nicht darauf: Unbekanntes wird als Warnung gemeldet.
enum CfgutilParser {
    static func parse(_ data: Data) throws -> CfgutilOutput {
        let text = data.utf8Text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CfgutilError.parse("leere Ausgabe") }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            throw CfgutilError.failed(String(text.prefix(300)))
        }

        if let type = root["Type"] as? String, type.lowercased() == "error" {
            throw CfgutilError.failed(message(from: root) ?? "unbekannter Fehler")
        }

        var output = CfgutilOutput()
        readOutput(root["Output"], into: &output)
        readErrors(root["Errors"], into: &output)

        for ecid in (root["Devices"] as? [Any] ?? []).compactMap(stringValue) where output.entries[ecid] == nil {
            output.entries[ecid] = [:]
        }

        let known: Set<String> = ["Command", "Type", "Output", "Devices", "Errors"]
        let unknown = root.keys.filter { !known.contains($0) }.sorted()
        if !unknown.isEmpty {
            output.warnings.append("cfgutil: unbekannte Felder \(unknown.joined(separator: ", "))")
        }
        return output
    }

    private static func readOutput(_ value: Any?, into output: inout CfgutilOutput) {
        guard let value else {
            output.warnings.append("cfgutil: Feld „Output“ fehlt")
            return
        }
        guard let dict = value as? [String: Any] else {
            output.warnings.append("cfgutil: „Output“ hat ein unerwartetes Format: \(String(describing: value).prefix(200))")
            return
        }
        for (key, entry) in dict {
            if key == "Errors" {
                readErrors(entry, into: &output)
            } else if let properties = entry as? [String: Any] {
                output.entries[key] = properties
            } else {
                output.warnings.append("cfgutil: unerwarteter Eintrag „\(key)“: \(String(describing: entry).prefix(120))")
            }
        }
    }

    private static func readErrors(_ value: Any?, into output: inout CfgutilOutput) {
        guard let dict = value as? [String: Any] else { return }
        for (ecid, entry) in dict {
            if let text = entry as? String {
                output.errors[ecid] = text
            } else if let info = entry as? [String: Any] {
                output.errors[ecid] = message(from: info) ?? String(describing: info).prefix(200).description
            }
        }
    }

    private static func message(from dict: [String: Any]) -> String? {
        for key in ["Message", "message", "LocalizedDescription", "Description", "Error"] {
            if let text = dict[key] as? String, !text.isEmpty { return text }
        }
        return nil
    }

    /// Führt `list` und `get serialNumber name` zusammen.
    static func merge(list: CfgutilOutput, properties: CfgutilOutput) -> [ConnectedDevice] {
        let ecids = Set(list.entries.keys).union(properties.entries.keys).union(properties.errors.keys)
        return ecids.map { ecid in
            let info = list.entries[ecid] ?? [:]
            let props = properties.entries[ecid] ?? [:]
            return ConnectedDevice(
                ecid: ecid,
                serial: stringValue(props["serialNumber"]) ?? stringValue(info["serialNumber"]) ?? "",
                name: stringValue(props["name"]) ?? stringValue(info["name"]) ?? "",
                locationID: intValue(info["locationID"]) ?? intValue(props["locationID"]),
                error: properties.errors[ecid] ?? list.errors[ecid]
            )
        }
    }

    static func stringValue(_ value: Any?) -> String? {
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        guard let text = stringValue(value) else { return nil }
        if text.lowercased().hasPrefix("0x") { return Int(text.dropFirst(2), radix: 16) }
        return Int(text)
    }
}

extension Data {
    /// UTF-8-Text, ungültige Bytes ergeben einen leeren Text
    var utf8Text: String { String(bytes: self, encoding: .utf8) ?? "" }
}
