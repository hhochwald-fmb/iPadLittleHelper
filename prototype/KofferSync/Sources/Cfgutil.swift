import Foundation

enum CfgutilError: LocalizedError {
    case notFound
    case failed(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "cfgutil wurde nicht gefunden. In Apple Configurator: Menü „Apple Configurator“ › „Automation Tools installieren …“ – oder den Pfad in den Einstellungen eintragen."
        case .failed(let s):
            return "cfgutil-Fehler: \(s)"
        case .parse(let s):
            return "cfgutil-Ausgabe nicht lesbar: \(s)"
        }
    }
}

struct ConnectedDevice {
    let ecid: String
    var serial: String
    var name: String
    var locationID: Int?
}

enum Cfgutil {
    static let candidates = [
        "/usr/local/bin/cfgutil",
        "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil",
        "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil",
        "/opt/homebrew/bin/cfgutil",
    ]

    static func path(custom: String) -> String? {
        let fm = FileManager.default
        let c = custom.trimmingCharacters(in: .whitespaces)
        if !c.isEmpty, fm.isExecutableFile(atPath: c) { return c }
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Letzte Rohausgaben, zur Fehlersuche
    static var lastRaw = ""

    static func run(_ exe: String, _ args: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let out = Pipe()
                let err = Pipe()
                p.standardOutput = out
                p.standardError = err
                do { try p.run() } catch {
                    cont.resume(throwing: error)
                    return
                }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let errData = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus != 0 && data.isEmpty {
                    let msg = String(data: errData, encoding: .utf8) ?? "Exit-Code \(p.terminationStatus)"
                    cont.resume(throwing: CfgutilError.failed(msg))
                } else {
                    cont.resume(returning: data)
                }
            }
        }
    }

    /// cfgutil --format JSON liefert {"Command": …, "Output": {"<ECID>": {…}}, "Devices": [...]}
    static func outputDict(_ data: Data) throws -> [String: [String: Any]] {
        lastRaw += (String(data: data, encoding: .utf8) ?? "") + "\n"
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CfgutilError.parse("kein JSON-Objekt")
        }
        if let type = obj["Type"] as? String, type.lowercased() == "error" {
            throw CfgutilError.failed((obj["Message"] as? String) ?? "unbekannter Fehler")
        }
        guard let output = obj["Output"] as? [String: Any] else { return [:] }
        var result: [String: [String: Any]] = [:]
        for (key, value) in output {
            if let d = value as? [String: Any] { result[key] = d }
        }
        return result
    }

    static func connectedDevices(custom: String) async throws -> [ConnectedDevice] {
        guard let exe = path(custom: custom) else { throw CfgutilError.notFound }
        lastRaw = ""
        let list = try outputDict(try await run(exe, ["--format", "JSON", "list"]))
        if list.isEmpty { return [] }
        var props: [String: [String: Any]]
        do {
            props = try outputDict(try await run(exe, ["--format", "JSON", "--foreach", "get", "serialNumber", "name"]))
        } catch {
            props = try outputDict(try await run(exe, ["--format", "JSON", "--foreach", "get", "serialNumber"]))
        }

        var devices: [ConnectedDevice] = []
        for (ecid, info) in list {
            let p = props[ecid] ?? [:]
            let serial = (p["serialNumber"] as? String) ?? (info["serialNumber"] as? String) ?? ""
            let name = (p["name"] as? String) ?? (info["name"] as? String) ?? ""
            let loc = intValue(info["locationID"]) ?? intValue(p["locationID"])
            devices.append(ConnectedDevice(ecid: ecid, serial: serial, name: name, locationID: loc))
        }
        return devices
    }

    static func intValue(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String {
            if s.lowercased().hasPrefix("0x") { return Int(s.dropFirst(2), radix: 16) }
            return Int(s)
        }
        return nil
    }
}
