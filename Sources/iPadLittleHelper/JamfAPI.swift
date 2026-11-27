import Foundation

/// Wie sich die App bei Jamf anmeldet
enum AuthMethod: String, CaseIterable, Identifiable, Codable {
    /// API-Client mit Client-ID und Client-Secret (empfohlen)
    case apiClient
    /// Lokales Jamf-Konto mit Benutzername und Passwort (wie „The MUT“)
    case account
    var id: String { rawValue }
}

enum JamfCredentials: Equatable, Sendable {
    case apiClient(id: String, secret: String)
    case account(username: String, password: String)

    var method: AuthMethod {
        switch self {
        case .apiClient: return .apiClient
        case .account: return .account
        }
    }

    var isComplete: Bool {
        switch self {
        case let .apiClient(id, secret):
            return !id.trimmingCharacters(in: .whitespaces).isEmpty && !secret.isEmpty
        case let .account(username, password):
            return !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
        }
    }
}

/// Was pro Gerät in Jamf geändert wird (ein einziger PATCH)
struct DeviceUpdate: Equatable, Sendable {
    struct Attribute: Equatable, Sendable {
        let id: String
        let name: String
        let type: JamfEA.DataType
        let value: String
    }

    var name: String
    var enforceName: Bool
    var assetTag: String?
    var attributes: [Attribute]
    /// „Benutzer und Standort“: vollständiger Name und ggf. Benutzername
    var realName: String?
    var username: String?
}

/// Alle Jamf-Aufrufe der App. `JamfClient` spricht mit dem Server, in Tests kommt ein Mock zum Einsatz.
protocol JamfAPI: Sendable {
    func version() async throws -> String
    func authInfo() async throws -> JamfAuthInfo
    func findDevice(serial: String) async throws -> JamfDevice?
    func extensionAttributes() async throws -> [JamfEA]
    func groups() async throws -> [JamfGroup]
    func updateDevice(id: String, update: DeviceUpdate) async throws
    func sendDeviceName(managementID: String, name: String) async throws
    func sendInventoryUpdate(deviceIDs: [String]) async throws
    func createStaticGroup(name: String, deviceIDs: [String]) async throws -> String
    func addToStaticGroup(groupID: String, groupName: String, deviceIDs: [String]) async throws
    func createSmartGroup(name: String, criterion: String, value: String) async throws -> String
    func deleteDevice(id: String) async throws
}

enum JamfError: LocalizedError, Equatable {
    case config(String)
    case login(AuthMethod, String)
    case http(Int, String)
    case network(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .config(let text):
            return text
        case let .login(method, detail):
            let base = method == .apiClient
                ? "Anmeldung fehlgeschlagen – Client-ID und Client-Secret prüfen. Ist der API-Client in Jamf aktiviert?"
                : "Anmeldung fehlgeschlagen – Benutzername und Passwort prüfen. Es geht nur mit einem lokalen Jamf-Konto, "
                    + "nicht mit einer SSO-Anmeldung."
            return detail.isEmpty ? base : "\(base) (\(detail))"
        case .http(let code, let detail):
            let base = Self.hint(for: code)
            return detail.isEmpty ? base : "\(base) – \(detail)"
        case .network(let text):
            return "Jamf ist nicht erreichbar: \(text)"
        case .parse(let text):
            return "Antwort von Jamf nicht lesbar: \(text)"
        }
    }

    var statusCode: Int? {
        if case .http(let code, _) = self { return code }
        return nil
    }

    static func hint(for code: Int) -> String {
        switch code {
        case 400: return "Jamf lehnt die Anfrage ab (HTTP 400)"
        case 401: return "Anmeldung fehlgeschlagen – Client-ID und Client-Secret prüfen (HTTP 401)"
        case 403: return "Dem API-Client fehlt ein Recht (HTTP 403) – siehe Hilfe › Benötigte Jamf-Rechte"
        case 404: return "Nicht gefunden (HTTP 404)"
        case 409: return "Konflikt – z. B. ungültiger Wert für ein Pop-up-Attribut (HTTP 409)"
        case 422: return "Ungültige Daten – z. B. Name schon vergeben oder ungültiger Wert (HTTP 422)"
        case 500...599: return "Fehler auf dem Jamf-Server (HTTP \(code))"
        default: return "HTTP \(code)"
        }
    }

    /// Macht aus einer Fehlerantwort (JSON der Jamf Pro API oder HTML der Classic API) einen kurzen Text.
    static func detail(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errors = object["errors"] as? [[String: Any]] {
            let texts = errors.compactMap { error -> String? in
                let description = (error["description"] as? String) ?? (error["code"] as? String)
                guard let description else { return nil }
                if let field = error["field"] as? String, !field.isEmpty { return "\(field): \(description)" }
                return description
            }
            if !texts.isEmpty { return texts.joined(separator: "; ") }
        }
        let text = data.utf8Text
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(250))
    }
}
