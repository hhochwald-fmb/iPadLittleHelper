import Foundation

/// Spricht mit Jamf Pro über einen API-Client (Client Credentials).
///
/// Endpunkte geprüft gegen die Jamf-Pro-API-Doku 11.34 (developer.jamf.com, Stand November 2026):
/// - Geräte: `GET /api/v2/mobile-devices/detail`, `PATCH /api/v2/mobile-devices/{id}`
/// - Attribute: `GET /api/v1/mobile-device-extension-attributes`
/// - Gruppen: `/api/v2/mobile-device-groups` (static-groups, smart-groups)
/// - Umbenennen: `POST /api/v2/mdm/commands` (SETTINGS mit deviceName)
/// - Inventar-Update: nur noch Classic `POST /JSSResource/mobiledevicecommands/command` (veraltet, ohne Ersatz)
/// - Gerät löschen: nur Classic `DELETE /JSSResource/mobiledevices/id/{id}` (die Jamf Pro API hat keinen DELETE)
actor JamfClient: JamfAPI {
    let baseURL: URL
    private let credentials: JamfCredentials
    private let session: URLSession
    private var token: String?
    private var tokenExpiry = Date.distantPast

    init(url: String, credentials: JamfCredentials, session: URLSession = .shared) throws {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.isEmpty && !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard !text.isEmpty, credentials.isComplete else {
            throw JamfError.config(credentials.method == .apiClient
                ? "Bitte zuerst Jamf-URL, Client-ID und Client-Secret in den Einstellungen eintragen."
                : "Bitte zuerst Jamf-URL, Benutzername und Passwort in den Einstellungen eintragen.")
        }
        guard let parsed = URL(string: text), parsed.host != nil else {
            throw JamfError.config("Die Jamf-URL ist ungültig: \(url)")
        }
        self.baseURL = parsed
        switch credentials {
        case let .apiClient(id, secret):
            self.credentials = .apiClient(id: id.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret)
        case let .account(username, password):
            self.credentials = .account(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        }
        self.session = session
    }

    init(url: String, clientID: String, clientSecret: String, session: URLSession = .shared) throws {
        try self.init(url: url, credentials: .apiClient(id: clientID, secret: clientSecret), session: session)
    }

    // MARK: - Abfragen

    func version() async throws -> String {
        let object = try JSON.object(try await send("GET", "/api/v1/jamf-pro-version"))
        return (object["version"] as? String) ?? "?"
    }

    func authInfo() async throws -> JamfAuthInfo {
        try JamfAuthInfo.parse(try await send("GET", "/api/v1/auth"))
    }

    func findDevice(serial: String) async throws -> JamfDevice? {
        let clean = serial.filter { $0.isLetter || $0.isNumber }
        guard !clean.isEmpty else { return nil }
        let query = [
            ("section", "GENERAL"), ("section", "HARDWARE"), ("section", "SECURITY"),
            ("section", "EXTENSION_ATTRIBUTES"),
            ("page-size", "5"), ("filter", "serialNumber==\"\(clean)\"")
        ]
        let object = try JSON.object(try await send("GET", "/api/v2/mobile-devices/detail", query: query))
        let results = object["results"] as? [[String: Any]] ?? []
        let match = results.first { result in
            let found = JSON.string((result["hardware"] as? [String: Any])?["serialNumber"])
            return found?.caseInsensitiveCompare(clean) == .orderedSame
        } ?? results.first
        guard let match else { return nil }
        return try Self.device(from: match, serial: clean)
    }

    static func device(from result: [String: Any], serial: String) throws -> JamfDevice {
        let general = result["general"] as? [String: Any] ?? [:]
        let hardware = result["hardware"] as? [String: Any] ?? [:]
        guard let id = JSON.string(result["mobileDeviceId"]) ?? JSON.string(result["id"]) else {
            throw JamfError.parse("mobileDeviceId fehlt")
        }
        return JamfDevice(
            id: id,
            name: JSON.string(general["displayName"]) ?? JSON.string(result["name"]) ?? "",
            serial: JSON.string(hardware["serialNumber"]) ?? serial,
            managementID: JSON.string(general["managementId"]),
            supervised: general["supervised"] as? Bool,
            activationLock: (result["security"] as? [String: Any])?["activationLockEnabled"] as? Bool,
            model: JSON.string(hardware["model"]),
            attributes: attributeValues(result["extensionAttributes"] as? [[String: Any]]
                                        ?? general["extensionAttributes"] as? [[String: Any]] ?? [])
        )
    }

    static func attributeValues(_ items: [[String: Any]]) -> [JamfAttributeValue] {
        items.compactMap { item in
            guard let id = JSON.string(item["id"]) ?? JSON.string(item["definitionId"]),
                  let name = JSON.string(item["name"]) else { return nil }
            let type = JamfEA.DataType(rawValue: (JSON.string(item["type"]) ?? "").uppercased()) ?? .string
            let values = (item["value"] as? [Any])?.compactMap(JSON.string) ?? [JSON.string(item["value"])].compactMap { $0 }
            return JamfAttributeValue(attribute: JamfEA(id: id, name: name, dataType: type),
                                      value: values.joined(separator: ", "))
        }
    }

    func extensionAttributes() async throws -> [JamfEA] {
        var result: [JamfEA] = []
        var page = 0
        while true {
            let query = [("page", String(page)), ("page-size", "200"), ("sort", "name:asc")]
            let object = try JSON.object(try await send("GET", "/api/v1/mobile-device-extension-attributes", query: query))
            let items = object["results"] as? [[String: Any]] ?? []
            result += items.compactMap(Self.extensionAttribute)
            let total = (object["totalCount"] as? NSNumber)?.intValue ?? result.count
            if items.isEmpty || result.count >= total { break }
            page += 1
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func extensionAttribute(_ item: [String: Any]) -> JamfEA? {
        guard let id = JSON.string(item["id"]), let name = item["name"] as? String else { return nil }
        let isPopup = (item["inputType"] as? String)?.uppercased() == "POPUP"
        return JamfEA(
            id: id,
            name: name,
            dataType: JamfEA.DataType(rawValue: (item["dataType"] as? String)?.uppercased() ?? "") ?? .string,
            popupChoices: isPopup ? (item["popupMenuChoices"] as? [String] ?? []) : []
        )
    }

    func groups() async throws -> [JamfGroup] {
        let any = try JSONSerialization.jsonObject(with: try await send("GET", "/api/v2/mobile-device-groups"))
        let items = (any as? [[String: Any]]) ?? ((any as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        return items.compactMap { item in
            guard let id = JSON.string(item["id"]) ?? JSON.string(item["groupId"]) else { return nil }
            let name = (item["name"] as? String) ?? (item["groupName"] as? String) ?? ""
            let smart = (item["isSmartGroup"] as? Bool) ?? (item["smart"] as? Bool) ?? false
            return JamfGroup(id: id, name: name, isSmart: smart)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Änderungen

    func updateDevice(id: String, update: DeviceUpdate) async throws {
        try await send("PATCH", "/api/v2/mobile-devices/\(Self.segment(id))", json: Self.body(for: update))
    }

    static func body(for update: DeviceUpdate) -> [String: Any] {
        var body: [String: Any] = ["name": update.name, "enforceName": update.enforceName]
        if let tag = update.assetTag { body["assetTag"] = tag }
        var location: [String: String] = [:]
        if let realName = update.realName, !realName.isEmpty { location["realName"] = realName }
        if let username = update.username, !username.isEmpty { location["username"] = username }
        if !location.isEmpty { body["location"] = location }
        if !update.attributes.isEmpty {
            body["updatedExtensionAttributes"] = update.attributes.map {
                ["id": $0.id, "name": $0.name, "type": $0.type.rawValue, "value": [$0.value]] as [String: Any]
            }
        }
        return body
    }

    func sendDeviceName(managementID: String, name: String) async throws {
        let body: [String: Any] = [
            "clientData": [["managementId": managementID]],
            "commandData": ["commandType": "SETTINGS", "deviceName": name]
        ]
        try await send("POST", "/api/v2/mdm/commands", json: body)
    }

    func sendInventoryUpdate(deviceIDs: [String]) async throws {
        guard !deviceIDs.isEmpty else { return }
        let devices = deviceIDs.map { "<mobile_device><id>\(XML.escape($0))</id></mobile_device>" }.joined()
        let body = "<mobile_device_command><general><command>UpdateInventory</command></general>"
            + "<mobile_devices>\(devices)</mobile_devices></mobile_device_command>"
        try await send("POST", "/JSSResource/mobiledevicecommands/command", xml: body)
    }

    func createStaticGroup(name: String, deviceIDs: [String]) async throws -> String {
        let body: [String: Any] = ["groupName": name, "assignments": Self.assignments(deviceIDs)]
        let object = try JSON.object(try await send("POST", "/api/v2/mobile-device-groups/static-groups", json: body))
        guard let id = JSON.string(object["id"]) ?? JSON.string(object["groupId"]) else {
            throw JamfError.parse("ID der neuen Gruppe fehlt")
        }
        return id
    }

    func addToStaticGroup(groupID: String, groupName: String, deviceIDs: [String]) async throws {
        let body: [String: Any] = ["groupName": groupName, "assignments": Self.assignments(deviceIDs)]
        try await send("PATCH", "/api/v2/mobile-device-groups/static-groups/\(Self.segment(groupID))", json: body)
    }

    /// Löscht den Inventareintrag. Die Jamf Pro API kennt dafür keinen Endpunkt, daher Classic API.
    func deleteDevice(id: String) async throws {
        guard Int(id) != nil else { throw JamfError.config("Ungültige Jamf-ID: \(id)") }
        try await send("DELETE", "/JSSResource/mobiledevices/id/\(id)", xml: "")
    }

    static func assignments(_ deviceIDs: [String]) -> [[String: Any]] {
        deviceIDs.map { ["mobileDeviceId": $0, "selected": true] }
    }

    func createSmartGroup(name: String, criterion: String, value: String) async throws -> String {
        let body: [String: Any] = [
            "groupName": name,
            "criteria": [[
                "name": criterion, "priority": 0, "andOr": "and", "searchType": "is",
                "value": value, "openingParen": false, "closingParen": false
            ] as [String: Any]]
        ]
        let object = try JSON.object(try await send("POST", "/api/v2/mobile-device-groups/smart-groups", json: body))
        guard let id = JSON.string(object["id"]) ?? JSON.string(object["groupId"]) else {
            throw JamfError.parse("ID der neuen Smart Group fehlt")
        }
        return id
    }
}

// MARK: - HTTP

extension JamfClient {
    private func bearer() async throws -> String {
        if let token, Date() < tokenExpiry { return token }
        let request = tokenRequest()
        let data: Data
        do {
            data = try await perform(request)
        } catch JamfError.http(let code, let detail) where code == 400 || code == 401 {
            throw JamfError.login(credentials.method, detail)
        }
        let object = try JSON.object(data)
        let (newToken, expiry) = try Self.parseToken(object)
        token = newToken
        tokenExpiry = expiry
        return newToken
    }

    private func tokenRequest() -> URLRequest {
        var request: URLRequest
        switch credentials {
        case let .apiClient(id, secret):
            // Client Credentials: POST /api/oauth/token
            request = URLRequest(url: baseURL.appendingPathComponent("api/oauth/token"))
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let form = [("client_id", id), ("client_secret", secret), ("grant_type", "client_credentials")]
            request.httpBody = Data(form.map { "\($0.0)=\(Self.formEncode($0.1))" }.joined(separator: "&").utf8)
        case let .account(username, password):
            // Lokales Konto: POST /api/v1/auth/token mit Basic Auth
            request = URLRequest(url: baseURL.appendingPathComponent("api/v1/auth/token"))
            let basic = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Liest `{"access_token", "expires_in"}` (API-Client) oder `{"token", "expires"}` (Benutzerkonto).
    static func parseToken(_ object: [String: Any], now: Date = Date()) throws -> (String, Date) {
        if let token = object["access_token"] as? String {
            let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue ?? 60
            return (token, now.addingTimeInterval(max(lifetime - 30, 5)))
        }
        guard let token = object["token"] as? String else { throw JamfError.parse("kein Token in der Antwort") }
        let expires = (object["expires"] as? String).flatMap(parseDate) ?? now.addingTimeInterval(20 * 60)
        return (token, max(expires.addingTimeInterval(-60), now.addingTimeInterval(5)))
    }

    static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    @discardableResult
    private func send(_ method: String, _ path: String, query: [(String, String)] = [],
                      json: [String: Any]? = nil, xml: String? = nil) async throws -> Data {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw JamfError.config("Ungültige Jamf-URL")
        }
        let basePath = components.percentEncodedPath
        components.percentEncodedPath = basePath + path
        if !query.isEmpty {
            components.percentEncodedQuery = query.map { "\(Self.formEncode($0.0))=\(Self.formEncode($0.1))" }
                .joined(separator: "&")
        }
        guard let url = components.url else { throw JamfError.config("Ungültiger Pfad: \(path)") }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
        request.setValue(xml == nil ? "application/json" : "application/xml", forHTTPHeaderField: "Accept")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let xml, !xml.isEmpty {
            request.httpBody = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + xml).utf8)
            request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        }
        do {
            return try await perform(request)
        } catch JamfError.http(401, _) {
            // Token vom Server verworfen: einmal neu anmelden und wiederholen
            token = nil
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            return try await perform(request)
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw JamfError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw JamfError.http(http.statusCode, JamfError.detail(from: data))
        }
        return data
    }

    static func formEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func segment(_ text: String) -> String { formEncode(text) }
}

// MARK: - Hilfen

enum JSON {
    static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JamfError.parse("kein JSON-Objekt")
        }
        return object
    }

    static func string(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}

enum XML {
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
