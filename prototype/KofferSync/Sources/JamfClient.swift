import Foundation

enum JamfError: LocalizedError {
    case config(String)
    case http(Int, String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .config(let s): return s
        case .http(let code, let body):
            let hint: String
            switch code {
            case 401: hint = " (Client-ID/Secret prüfen)"
            case 403: hint = " (dem API-Client fehlt ein Recht)"
            case 404: hint = " (nicht gefunden)"
            case 409: hint = " (Konflikt – z. B. Name schon vergeben oder ungültiger Wert für ein Pop-up-Attribut)"
            default: hint = ""
            }
            let clean = body.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return "HTTP \(code)\(hint): \(clean.prefix(250))"
        case .parse(let s): return "Antwort nicht lesbar: \(s)"
        }
    }
}

/// Spricht mit Jamf Pro über einen API-Client (Client Credentials).
/// Classic API für Gruppen, Attribute und MDM-Befehle, Jamf Pro API für Name + „Name erzwingen“.
actor JamfClient {
    let baseURL: String
    let clientID: String
    let clientSecret: String
    private var token: String?
    private var tokenExpiry = Date.distantPast

    init(url: String, clientID: String, clientSecret: String) throws {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard URL(string: s) != nil, !s.isEmpty,
              !clientID.trimmingCharacters(in: .whitespaces).isEmpty,
              !clientSecret.isEmpty else {
            throw JamfError.config("Bitte zuerst Jamf-URL, Client-ID und Client-Secret in den Einstellungen eintragen.")
        }
        self.baseURL = s
        self.clientID = clientID.trimmingCharacters(in: .whitespaces)
        self.clientSecret = clientSecret
    }

    // MARK: - Grundlagen

    private func bearer() async throws -> String {
        if let t = token, Date() < tokenExpiry { return t }
        guard let url = URL(string: baseURL + "/api/oauth/token") else { throw JamfError.config("Ungültige Jamf-URL") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.form([
            "client_id": clientID,
            "client_secret": clientSecret,
            "grant_type": "client_credentials",
        ]).data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp, data)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = obj["access_token"] as? String else { throw JamfError.parse("Token") }
        let expires = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 60
        token = t
        tokenExpiry = Date().addingTimeInterval(max(expires - 15, 5))
        return t
    }

    private static func form(_ d: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return d.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    private static func check(_ resp: URLResponse, _ data: Data) throws {
        guard let h = resp as? HTTPURLResponse else { return }
        if !(200..<300).contains(h.statusCode) {
            throw JamfError.http(h.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Prozent-Kodierung für ein einzelnes Pfadsegment
    static func seg(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    @discardableResult
    private func send(_ method: String, _ path: String, json: [String: Any]? = nil,
                      xml: String? = nil, accept: String = "application/json") async throws -> Data {
        guard let url = URL(string: baseURL + path) else { throw JamfError.config("Ungültiger Pfad: \(path)") }
        let t = try await bearer()
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let xml {
            req.httpBody = ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + xml).data(using: .utf8)
            req.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp, data)
        return data
    }

    private static func json(_ data: Data) throws -> [String: Any] {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JamfError.parse("kein JSON-Objekt")
        }
        return o
    }

    /// Classic API liefert Listen manchmal als Objekt statt Array
    private static func list(_ any: Any?) -> [[String: Any]] {
        if let a = any as? [[String: Any]] { return a }
        if let d = any as? [String: Any] { return [d] }
        return []
    }

    private static func int(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func idFromXML(_ data: Data) -> Int? {
        guard let s = String(data: data, encoding: .utf8),
              let r = s.range(of: "<id>(\\d+)</id>", options: .regularExpression) else { return nil }
        return Int(s[r].replacingOccurrences(of: "<id>", with: "").replacingOccurrences(of: "</id>", with: ""))
    }

    // MARK: - Abfragen

    func version() async throws -> String {
        let o = try Self.json(try await send("GET", "/api/v1/jamf-pro-version"))
        return (o["version"] as? String) ?? "?"
    }

    func findDevice(serial: String) async throws -> (id: Int, name: String)? {
        do {
            let d = try await send("GET", "/JSSResource/mobiledevices/serialnumber/\(Self.seg(serial))/subset/General")
            let o = try Self.json(d)
            guard let md = o["mobile_device"] as? [String: Any],
                  let g = md["general"] as? [String: Any],
                  let id = Self.int(g["id"]) else { throw JamfError.parse("mobile_device.general.id") }
            let name = (g["name"] as? String) ?? (g["display_name"] as? String) ?? (g["device_name"] as? String) ?? ""
            return (id, name)
        } catch JamfError.http(404, _) {
            return nil
        }
    }

    func groups() async throws -> [JamfGroup] {
        let o = try Self.json(try await send("GET", "/JSSResource/mobiledevicegroups"))
        return Self.list(o["mobile_device_groups"]).compactMap { g in
            guard let id = Self.int(g["id"]) else { return nil }
            let smart = (g["is_smart"] as? Bool) ?? ((g["is_smart"] as? String) == "true")
            return JamfGroup(id: id, name: (g["name"] as? String) ?? "", isSmart: smart)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func extensionAttributes() async throws -> [JamfEA] {
        let o = try Self.json(try await send("GET", "/JSSResource/mobiledeviceextensionattributes"))
        return Self.list(o["mobile_device_extension_attributes"]).compactMap { e in
            guard let id = Self.int(e["id"]) else { return nil }
            return JamfEA(id: id, name: (e["name"] as? String) ?? "")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Änderungen

    /// Asset Tag und Extension Attributes (Classic API)
    func updateInventory(id: Int, assetTag: String?, attributes: [(id: Int?, name: String, value: String)]) async throws {
        var body = "<mobile_device>"
        if let assetTag {
            body += "<general><asset_tag>\(Self.xml(assetTag))</asset_tag></general>"
        }
        if !attributes.isEmpty {
            body += "<extension_attributes>"
            for a in attributes {
                body += "<extension_attribute>"
                if let eid = a.id { body += "<id>\(eid)</id>" }
                body += "<name>\(Self.xml(a.name))</name><value>\(Self.xml(a.value))</value></extension_attribute>"
            }
            body += "</extension_attributes>"
        }
        body += "</mobile_device>"
        try await send("PUT", "/JSSResource/mobiledevices/id/\(id)", xml: body, accept: "application/xml")
    }

    /// Name in Jamf + „Gerätenamen erzwingen“ (Jamf Pro API v2)
    func setName(id: Int, name: String, enforce: Bool) async throws {
        try await send("PATCH", "/api/v2/mobile-devices/\(id)", json: ["name": name, "enforceName": enforce])
    }

    /// MDM-Befehl, damit das iPad den Namen sofort übernimmt
    func sendDeviceName(id: Int, name: String) async throws {
        try await send("POST", "/JSSResource/mobiledevicecommands/command/DeviceName/\(Self.seg(name))/id/\(id)",
                       accept: "application/xml")
    }

    func sendUpdateInventory(id: Int) async throws {
        try await send("POST", "/JSSResource/mobiledevicecommands/command/UpdateInventory/id/\(id)",
                       accept: "application/xml")
    }

    func createStaticGroup(name: String) async throws -> Int {
        let body = "<mobile_device_group><name>\(Self.xml(name))</name><is_smart>false</is_smart></mobile_device_group>"
        let d = try await send("POST", "/JSSResource/mobiledevicegroups/id/0", xml: body, accept: "application/xml")
        guard let id = Self.idFromXML(d) else { throw JamfError.parse("ID der neuen Gruppe") }
        return id
    }

    func createSmartGroup(name: String, attribute: String, value: String) async throws -> Int {
        let body = """
        <mobile_device_group><name>\(Self.xml(name))</name><is_smart>true</is_smart>\
        <criteria><criterion><name>\(Self.xml(attribute))</name><priority>0</priority>\
        <and_or>and</and_or><search_type>is</search_type><value>\(Self.xml(value))</value>\
        </criterion></criteria></mobile_device_group>
        """
        let d = try await send("POST", "/JSSResource/mobiledevicegroups/id/0", xml: body, accept: "application/xml")
        guard let id = Self.idFromXML(d) else { throw JamfError.parse("ID der neuen Gruppe") }
        return id
    }

    func addToStaticGroup(groupID: Int, deviceIDs: [Int]) async throws {
        let items = deviceIDs.map { "<mobile_device><id>\($0)</id></mobile_device>" }.joined()
        let body = "<mobile_device_group><mobile_device_additions>\(items)</mobile_device_additions></mobile_device_group>"
        try await send("PUT", "/JSSResource/mobiledevicegroups/id/\(groupID)", xml: body, accept: "application/xml")
    }
}
