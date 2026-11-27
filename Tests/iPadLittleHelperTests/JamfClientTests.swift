@testable import iPadLittleHelper
import XCTest

/// Fängt alle Anfragen ab und beantwortet sie aus `handler`.
final class MockURLProtocol: URLProtocol {
    struct Reply {
        var status = 200
        var body = Data()
    }

    nonisolated(unsafe) static var handler: ((URLRequest) -> Reply)?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var recorded = request
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            recorded.httpBody = Self.read(stream)
        }
        Self.requests.append(recorded)
        let reply = Self.handler?(recorded) ?? Reply(status: 500)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

final class JamfClientTests: XCTestCase {
    private var client: JamfClient!

    override func setUpWithError() throws {
        MockURLProtocol.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        client = try JamfClient(url: "schule.jamfcloud.com/", clientID: "id", clientSecret: "geheim&1",
                                session: URLSession(configuration: configuration))
    }

    private func respond(_ routes: [String: (Int, String)]) {
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path == "/api/oauth/token" {
                return .init(body: Data(#"{"access_token":"tok","expires_in":1199}"#.utf8))
            }
            let key = "\(request.httpMethod ?? "GET") \(path)"
            guard let (status, body) = routes[key] else { return .init(status: 404) }
            return .init(status: status, body: Data(body.utf8))
        }
    }

    private func lastRequest(_ method: String, _ path: String) -> URLRequest? {
        MockURLProtocol.requests.last { $0.httpMethod == method && $0.url?.path == path }
    }

    private func jsonBody(_ request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testRejectsMissingConfig() {
        XCTAssertThrowsError(try JamfClient(url: "", clientID: "x", clientSecret: "y"))
        XCTAssertThrowsError(try JamfClient(url: "https://a", clientID: " ", clientSecret: "y"))
        XCTAssertThrowsError(try JamfClient(url: "https://a", credentials: .account(username: "u", password: "")))
    }

    func testTokenRequestAndBearer() async throws {
        respond(["GET /api/v1/jamf-pro-version": (200, #"{"version":"11.34.0"}"#)])
        let version = try await client.version()
        XCTAssertEqual(version, "11.34.0")

        let token = try XCTUnwrap(lastRequest("POST", "/api/oauth/token"))
        XCTAssertEqual(token.url?.host, "schule.jamfcloud.com")
        let form = try XCTUnwrap(token.httpBody).utf8Text
        XCTAssertTrue(form.contains("client_secret=geheim%261"))
        XCTAssertTrue(form.contains("grant_type=client_credentials"))
        XCTAssertEqual(lastRequest("GET", "/api/v1/jamf-pro-version")?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    }

    func testTokenIsReused() async throws {
        respond(["GET /api/v1/jamf-pro-version": (200, #"{"version":"1"}"#)])
        _ = try await client.version()
        _ = try await client.version()
        XCTAssertEqual(MockURLProtocol.requests.filter { $0.url?.path == "/api/oauth/token" }.count, 1)
    }

    func testAccountLoginUsesBasicAuth() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let accountClient = try JamfClient(url: "https://jamf.schule.de:8443",
                                           credentials: .account(username: "kollege", password: "pw:1"),
                                           session: URLSession(configuration: configuration))
        MockURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/v1/auth/token":
                return .init(body: Data(#"{"token":"acc","expires":"2099-01-01T00:00:00.000Z"}"#.utf8))
            case "/api/v1/jamf-pro-version":
                return .init(body: Data(#"{"version":"11.34.0"}"#.utf8))
            default:
                return .init(status: 404)
            }
        }
        _ = try await accountClient.version()
        _ = try await accountClient.version()

        let tokenRequests = MockURLProtocol.requests.filter { $0.url?.path == "/api/v1/auth/token" }
        XCTAssertEqual(tokenRequests.count, 1, "Token wird wiederverwendet")
        XCTAssertEqual(tokenRequests.first?.url?.port, 8443)
        XCTAssertEqual(tokenRequests.first?.value(forHTTPHeaderField: "Authorization"),
                       "Basic " + Data("kollege:pw:1".utf8).base64EncodedString())
        XCTAssertEqual(lastRequest("GET", "/api/v1/jamf-pro-version")?.value(forHTTPHeaderField: "Authorization"), "Bearer acc")
    }

    func testAccountLoginFailureExplainsSSO() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let accountClient = try JamfClient(url: "https://jamf.schule.de", credentials: .account(username: "a", password: "b"),
                                           session: URLSession(configuration: configuration))
        MockURLProtocol.handler = { _ in .init(status: 401) }
        do {
            _ = try await accountClient.version()
            XCTFail("Anmeldefehler erwartet")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("lokalen Jamf-Konto"), error.localizedDescription)
        }
    }

    func testTokenParsing() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let (token, expiry) = try JamfClient.parseToken(["token": "t", "expires": "2026-11-27T08:30:00.123Z"], now: now)
        XCTAssertEqual(token, "t")
        XCTAssertEqual(expiry, JamfClient.parseDate("2026-11-27T08:29:00.123Z"))
        let (_, fallback) = try JamfClient.parseToken(["token": "t"], now: now)
        XCTAssertEqual(fallback, now.addingTimeInterval(20 * 60 - 60))
        let (_, client) = try JamfClient.parseToken(["access_token": "c", "expires_in": 1199], now: now)
        XCTAssertEqual(client, now.addingTimeInterval(1169))
        XCTAssertThrowsError(try JamfClient.parseToken([:]))
    }

    func testFindDevice() async throws {
        let body = """
        {"totalCount":1,"results":[{"mobileDeviceId":"42","deviceType":"iOS",
          "general":{"displayName":"iPad alt","managementId":"m-42","supervised":true},
          "hardware":{"serialNumber":"DMPAAA111"},"security":{"activationLockEnabled":true}}]}
        """
        respond(["GET /api/v2/mobile-devices/detail": (200, body)])
        let device = try await client.findDevice(serial: "DMPAAA111")
        XCTAssertEqual(device, JamfDevice(id: "42", name: "iPad alt", serial: "DMPAAA111", managementID: "m-42",
                                          supervised: true, activationLock: true))

        let query = try XCTUnwrap(lastRequest("GET", "/api/v2/mobile-devices/detail")?.url?.query)
        XCTAssertTrue(query.contains("filter=serialNumber%3D%3D%22DMPAAA111%22"), query)
        XCTAssertTrue(query.contains("section=HARDWARE"))
        XCTAssertTrue(query.contains("section=SECURITY"))
    }

    func testFindDeviceNotFound() async throws {
        respond(["GET /api/v2/mobile-devices/detail": (200, #"{"totalCount":0,"results":[]}"#)])
        let device = try await client.findDevice(serial: "NOPE")
        XCTAssertNil(device)
    }

    func testExtensionAttributesWithPopup() async throws {
        let body = """
        {"totalCount":2,"results":[
          {"id":"1","name":"Koffer","dataType":"STRING","inputType":"POPUP","popupMenuChoices":["Physik1","Physik2"]},
          {"id":"2","name":"Gerät","dataType":"INTEGER","inputType":"TEXT"}]}
        """
        respond(["GET /api/v1/mobile-device-extension-attributes": (200, body)])
        let attributes = try await client.extensionAttributes()
        XCTAssertEqual(attributes, [
            JamfEA(id: "2", name: "Gerät", dataType: .integer),
            JamfEA(id: "1", name: "Koffer", dataType: .string, popupChoices: ["Physik1", "Physik2"])
        ])
    }

    func testGroups() async throws {
        let body = #"[{"id":7,"name":"Koffer Physik2","isSmartGroup":false},{"id":8,"name":"Alle","isSmartGroup":true}]"#
        respond(["GET /api/v2/mobile-device-groups": (200, body)])
        let groups = try await client.groups()
        XCTAssertEqual(groups, [JamfGroup(id: "8", name: "Alle", isSmart: true),
                                JamfGroup(id: "7", name: "Koffer Physik2", isSmart: false)])
    }

    func testUpdateDeviceBody() async throws {
        respond(["PATCH /api/v2/mobile-devices/42": (200, "{}")])
        let update = DeviceUpdate(name: "Physik2-05", enforceName: true, assetTag: "P2-05",
                                  attributes: [.init(id: "1", name: "Koffer", type: .string, value: "Physik2")])
        try await client.updateDevice(id: "42", update: update)

        let body = try jsonBody(lastRequest("PATCH", "/api/v2/mobile-devices/42"))
        XCTAssertEqual(body["name"] as? String, "Physik2-05")
        XCTAssertEqual(body["enforceName"] as? Bool, true)
        XCTAssertEqual(body["assetTag"] as? String, "P2-05")
        let attributes = try XCTUnwrap(body["updatedExtensionAttributes"] as? [[String: Any]])
        XCTAssertEqual(attributes.first?["id"] as? String, "1")
        XCTAssertEqual(attributes.first?["type"] as? String, "STRING")
        XCTAssertEqual(attributes.first?["value"] as? [String], ["Physik2"])
    }

    func testUpdateDeviceSetsLocation() async throws {
        respond(["PATCH /api/v2/mobile-devices/42": (200, "{}")])
        let update = DeviceUpdate(name: "iPad Anna Müller", enforceName: true, assetTag: nil, attributes: [],
                                  realName: "Anna Müller", username: "a.mueller")
        try await client.updateDevice(id: "42", update: update)
        let body = try jsonBody(lastRequest("PATCH", "/api/v2/mobile-devices/42"))
        XCTAssertEqual(body["location"] as? [String: String], ["realName": "Anna Müller", "username": "a.mueller"])
        XCTAssertNil(body["assetTag"])
        XCTAssertNil(body["updatedExtensionAttributes"])
    }

    func testDeviceNameCommand() async throws {
        respond(["POST /api/v2/mdm/commands": (201, #"[{"id":"c1","href":"/x"}]"#)])
        try await client.sendDeviceName(managementID: "m-42", name: "Physik2-05")
        let body = try jsonBody(lastRequest("POST", "/api/v2/mdm/commands"))
        XCTAssertEqual((body["clientData"] as? [[String: String]])?.first?["managementId"], "m-42")
        let command = try XCTUnwrap(body["commandData"] as? [String: String])
        XCTAssertEqual(command, ["commandType": "SETTINGS", "deviceName": "Physik2-05"])
    }

    func testDeleteDeviceUsesClassicAPI() async throws {
        respond(["DELETE /JSSResource/mobiledevices/id/42": (200, "<mobile_device><id>42</id></mobile_device>")])
        try await client.deleteDevice(id: "42")
        let request = try XCTUnwrap(lastRequest("DELETE", "/JSSResource/mobiledevices/id/42"))
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    }

    func testDeleteRejectsNonNumericID() async {
        do {
            try await client.deleteDevice(id: "../groups")
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertTrue(MockURLProtocol.requests.isEmpty)
        }
    }

    func testInventoryUpdateIsClassicXML() async throws {
        respond(["POST /JSSResource/mobiledevicecommands/command": (201, "")])
        try await client.sendInventoryUpdate(deviceIDs: ["1", "2"])
        let request = try XCTUnwrap(lastRequest("POST", "/JSSResource/mobiledevicecommands/command"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/xml")
        let xml = try XCTUnwrap(request.httpBody).utf8Text
        XCTAssertTrue(xml.contains("<command>UpdateInventory</command>"))
        XCTAssertTrue(xml.contains("<mobile_device><id>1</id></mobile_device><mobile_device><id>2</id></mobile_device>"))
    }

    func testCreateStaticGroupWithAssignments() async throws {
        respond(["POST /api/v2/mobile-device-groups/static-groups": (201, #"{"id":"12","href":"/x"}"#)])
        let id = try await client.createStaticGroup(name: "Koffer Physik2", deviceIDs: ["1", "2"])
        XCTAssertEqual(id, "12")
        let body = try jsonBody(lastRequest("POST", "/api/v2/mobile-device-groups/static-groups"))
        XCTAssertEqual(body["groupName"] as? String, "Koffer Physik2")
        let assignments = try XCTUnwrap(body["assignments"] as? [[String: Any]])
        XCTAssertEqual(assignments.map { $0["mobileDeviceId"] as? String }, ["1", "2"])
        XCTAssertEqual(assignments.first?["selected"] as? Bool, true)
    }

    func testCreateSmartGroupCriteria() async throws {
        respond(["POST /api/v2/mobile-device-groups/smart-groups": (201, #"{"id":"13","href":"/x"}"#)])
        let id = try await client.createSmartGroup(name: "Koffer Physik2", criterion: "Koffer", value: "Physik2")
        XCTAssertEqual(id, "13")
        let body = try jsonBody(lastRequest("POST", "/api/v2/mobile-device-groups/smart-groups"))
        let criterion = try XCTUnwrap((body["criteria"] as? [[String: Any]])?.first)
        XCTAssertEqual(criterion["name"] as? String, "Koffer")
        XCTAssertEqual(criterion["searchType"] as? String, "is")
        XCTAssertEqual(criterion["value"] as? String, "Physik2")
        XCTAssertEqual(criterion["andOr"] as? String, "and")
        XCTAssertEqual(criterion["priority"] as? Int, 0)
    }

    func testErrorMessagesAreGerman() async {
        let body = #"{"httpStatus":403,"errors":[{"code":"INVALID_PRIVILEGE","description":"Forbidden"}]}"#
        respond(["GET /api/v1/jamf-pro-version": (403, body)])
        do {
            _ = try await client.version()
            XCTFail("403 erwartet")
        } catch {
            XCTAssertEqual((error as? JamfError)?.statusCode, 403)
            XCTAssertTrue(error.localizedDescription.contains("fehlt ein Recht"))
            XCTAssertTrue(error.localizedDescription.contains("Forbidden"))
        }
    }

    func testWrongSecretGives401Hint() async {
        MockURLProtocol.handler = { _ in .init(status: 401, body: Data(#"{"error":"invalid_client"}"#.utf8)) }
        do {
            _ = try await client.version()
            XCTFail("401 erwartet")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Client-ID und Client-Secret prüfen"), error.localizedDescription)
        }
    }

    func testDeviceParsesExtensionAttributes() throws {
        let result: [String: Any] = [
            "mobileDeviceId": "5", "general": ["displayName": "5a Tufan"], "hardware": ["serialNumber": "ABC"],
            "extensionAttributes": [["id": "3", "name": "Nutzungstyp", "type": "STRING", "value": ["s"]],
                                    ["id": "4", "name": "Jahrgang", "type": "INTEGER", "value": []]]
        ]
        let device = try JamfClient.device(from: result, serial: "ABC")
        XCTAssertEqual(device.value(of: "Nutzungstyp"), "s")
        XCTAssertEqual(device.value(of: "Jahrgang"), "")
        XCTAssertEqual(device.attributes.last?.attribute.dataType, .integer)
    }
}
