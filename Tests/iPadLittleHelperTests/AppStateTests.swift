@testable import iPadLittleHelper
import XCTest

/// Jamf-Ersatz, der alle Aufrufe mitschreibt
actor MockJamf: JamfAPI {
    struct SmartGroupCall: Equatable {
        let name: String
        let criterion: String
        let value: String
    }

    var devices: [String: JamfDevice] = [:]
    var attributes = [JamfEA(id: "1", name: "Koffer"), JamfEA(id: "2", name: "Gerät", dataType: .integer)]
    var existingGroups: [JamfGroup] = []
    var failingUpdates: Set<String> = []
    var failBulkGroupAdd = false

    private(set) var updates: [String: DeviceUpdate] = [:]
    private(set) var renameCommands: [String] = []
    private(set) var inventoryUpdates: [[String]] = []
    private(set) var createdStatic: [(name: String, ids: [String])] = []
    private(set) var addedToGroup: [[String]] = []
    private(set) var createdSmart: [SmartGroupCall] = []
    private(set) var deleted: [String] = []

    func setUp(devices: [JamfDevice], groups: [JamfGroup] = [], failing: Set<String> = [], failBulk: Bool = false) {
        self.devices = Dictionary(uniqueKeysWithValues: devices.map { ($0.serial, $0) })
        existingGroups = groups
        failingUpdates = failing
        failBulkGroupAdd = failBulk
    }

    func setAttributes(_ list: [JamfEA]) { attributes = list }

    var auth = JamfAuthInfo(username: "api", authType: "CLIENT_CREDENTIALS", privilegeSet: "CUSTOM",
                            accessLevel: "FullAccess", privileges: ["Read Mobile Devices"])
    func authInfo() async throws -> JamfAuthInfo { auth }

    var changeCount: Int {
        deleted.count + updates.count + renameCommands.count + createdStatic.count + createdSmart.count + addedToGroup.count
    }

    func version() async throws -> String { "11.34.0" }
    func findDevice(serial: String) async throws -> JamfDevice? { devices[serial] }
    var denyAttributes = false
    func setDenyAttributes(_ deny: Bool) { denyAttributes = deny }
    func extensionAttributes() async throws -> [JamfEA] {
        if denyAttributes { throw JamfError.http(403, "Forbidden") }
        return attributes
    }
    func groups() async throws -> [JamfGroup] { existingGroups }

    func updateDevice(id: String, update: DeviceUpdate) async throws {
        if failingUpdates.contains(id) { throw JamfError.http(422, "invalid") }
        updates[id] = update
    }

    func sendDeviceName(managementID: String, name: String) async throws { renameCommands.append(name) }
    func sendInventoryUpdate(deviceIDs: [String]) async throws { inventoryUpdates.append(deviceIDs) }

    func createStaticGroup(name: String, deviceIDs: [String]) async throws -> String {
        createdStatic.append((name, deviceIDs))
        existingGroups.append(JamfGroup(id: "99", name: name, isSmart: false))
        return "99"
    }

    func addToStaticGroup(groupID: String, groupName: String, deviceIDs: [String]) async throws {
        if failBulkGroupAdd && deviceIDs.count > 1 { throw JamfError.http(400, "already member") }
        addedToGroup.append(deviceIDs)
    }

    func deleteDevice(id: String) async throws { deleted.append(id) }

    func createSmartGroup(name: String, criterion: String, value: String) async throws -> String {
        createdSmart.append(SmartGroupCall(name: name, criterion: criterion, value: value))
        return "100"
    }
}

struct MemorySecrets: SecretStore {
    func read(account: String) -> String { "secret" }
    func write(_ value: String, account: String) -> String? { nil }
}

@MainActor
final class AppStateTests: XCTestCase {
    private var mock: MockJamf!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        mock = MockJamf()
        defaults = UserDefaults(suiteName: "iPadLittleHelperTests-\(UUID().uuidString)")
    }

    private func connected(_ count: Int) -> [ConnectedDevice] {
        (1...count).map { ConnectedDevice(ecid: "e\($0)", serial: "SER\($0)", name: "iPad", locationID: 100 * $0) }
    }

    private func makeState(connected devices: [ConnectedDevice]) -> AppState {
        let jamf = mock!
        defaults.set("https://schule.jamfcloud.com", forKey: AppState.Key.jamfURL)
        defaults.set("client", forKey: AppState.Key.clientID)
        return AppState(defaults: defaults, secrets: MemorySecrets(),
                        makeJamf: { _, _ in jamf },
                        readConnected: { _ in CfgutilService.ReadResult(devices: devices, warnings: [], raw: "") })
    }

    private func jamfDevices(_ count: Int) -> [JamfDevice] {
        (1...count).map { JamfDevice(id: "\($0)", name: "iPad", serial: "SER\($0)", managementID: "m\($0)", supervised: true) }
    }

    func testReadAndLookup() async {
        await mock.setUp(devices: jamfDevices(2))
        let state = makeState(connected: connected(3))
        await state.readDevices()
        XCTAssertEqual(state.devices.map(\.slot), [1, 2, 3])
        XCTAssertEqual(state.devices.map(\.status), [.gefunden, .gefunden, .fehlt])
        XCTAssertEqual(state.jamfAttributes.count, 2)
    }

    func testLockedDeviceIsMarked() async {
        var devices = connected(2)
        devices[1].serial = ""
        let state = makeState(connected: devices)
        await state.readDevices()
        XCTAssertEqual(state.devices[1].status, .gesperrt)
        XCTAssertTrue(state.devices[1].message.contains("entsperren"))
    }

    func testRememberedSlotsApplyToNextKoffer() async {
        let state = makeState(connected: connected(3))
        await state.readDevices()
        state.setSlot(3, for: "e1")
        state.setSlot(1, for: "e3")
        state.rememberSlots()
        await state.readDevices()
        XCTAssertEqual(state.devices.first { $0.id == "e1" }?.slot, 3)
        XCTAssertEqual(state.devices.first { $0.id == "e3" }?.slot, 1)
    }

    func testPreviewChangesNothing() async {
        await mock.setUp(devices: jamfDevices(16))
        let state = makeState(connected: connected(16))
        await state.readDevices()
        state.dryRun = true
        await state.apply()
        let changes = await mock.changeCount
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(state.devices.allSatisfy { $0.status == .vorschau })
        XCTAssertEqual(state.log.filter { $0.text.hasPrefix("[Vorschau] Fach") }.count, 16)
    }

    func testRealRunSetsNameAttributesAndGroup() async {
        await mock.setUp(devices: jamfDevices(3))
        let state = makeState(connected: connected(3))
        await state.readDevices()
        state.dryRun = false
        await state.apply()

        let updates = await mock.updates
        XCTAssertEqual(updates["2"]?.name, "Physik2-02")
        XCTAssertEqual(updates["2"]?.enforceName, true)
        XCTAssertEqual(updates["2"]?.attributes.map(\.value), ["Physik2", "2"])
        let renames = await mock.renameCommands
        XCTAssertEqual(renames.count, 3)
        let created = await mock.createdStatic
        XCTAssertEqual(created.first?.name, "Koffer Physik2")
        XCTAssertEqual(created.first?.ids, ["1", "2", "3"])
        let inventory = await mock.inventoryUpdates
        XCTAssertEqual(inventory, [["1", "2", "3"]])
        XCTAssertTrue(state.devices.allSatisfy { $0.status == .fertig })
    }

    func testAttributesComeFromDevicesWithoutListRight() async {
        let koffer = JamfEA(id: "7", name: "Koffer")
        let geraet = JamfEA(id: "8", name: "Gerät", dataType: .integer)
        let devices = jamfDevices(2).map { device -> JamfDevice in
            var copy = device
            copy.attributes = [JamfAttributeValue(attribute: koffer, value: "alt"),
                               JamfAttributeValue(attribute: geraet, value: "")]
            return copy
        }
        await mock.setUp(devices: devices)
        await mock.setDenyAttributes(true)
        let state = makeState(connected: connected(2))
        await state.readDevices()
        XCTAssertTrue(state.attributesUnreadable)
        XCTAssertEqual(state.jamfAttributes.map(\.id), ["8", "7"])
        XCTAssertEqual(state.currentAttributes(of: state.devices[0]), "Koffer: alt · Gerät: –")
        XCTAssertTrue(state.validationIssues().filter { $0.severity == .error }.isEmpty, "\(state.validationIssues())")

        state.dryRun = false
        await state.apply()
        let updates = await mock.updates
        XCTAssertEqual(updates["1"]?.attributes.map(\.id), ["7", "8"])
        XCTAssertEqual(updates["1"]?.attributes.map(\.type), [.string, .integer])
    }

    func testExcludedDeviceIsLeftOut() async {
        await mock.setUp(devices: jamfDevices(3))
        let state = makeState(connected: connected(3))
        await state.readDevices()
        state.setIncluded(false, for: "e2")
        XCTAssertEqual(state.readyDevices.map(\.id), ["e1", "e3"])
        state.dryRun = false
        await state.apply()
        let updates = await mock.updates
        XCTAssertEqual(Set(updates.keys), ["1", "3"])
        XCTAssertEqual(state.retirePlan.items.first { $0.id == "e2" }?.isSkipped, true)
    }

    func testModelSelection() async {
        var devices = jamfDevices(3)
        devices[0].model = "iPad 6th generation"
        devices[1].model = "iPad 6th generation"
        devices[2].model = "iPad 8th generation"
        await mock.setUp(devices: devices)
        let state = makeState(connected: connected(3))
        await state.readDevices()
        XCTAssertEqual(state.deviceModels.map(\.count), [2, 1])
        state.setModel("iPad 8th generation", included: false)
        XCTAssertEqual(state.excludedIDs, ["e3"])
        XCTAssertFalse(state.isModelIncluded("iPad 8th generation"))
        XCTAssertEqual(state.retirePlan.active.map(\.id), ["e1", "e2"])
    }

    func testErrorOnOneDeviceDoesNotStopRun() async {
        await mock.setUp(devices: jamfDevices(3), failing: ["2"])
        let state = makeState(connected: connected(3))
        await state.readDevices()
        state.dryRun = false
        await state.apply()
        XCTAssertEqual(state.devices.map(\.status), [.fertig, .fehler, .fertig])
        let created = await mock.createdStatic
        XCTAssertEqual(created.first?.ids, ["1", "3"])
    }

    func testExistingStaticGroupFallsBackToSingleAdds() async {
        await mock.setUp(devices: jamfDevices(2), groups: [JamfGroup(id: "7", name: "Koffer Physik2", isSmart: false)],
                         failBulk: true)
        let state = makeState(connected: connected(2))
        await state.readDevices()
        state.dryRun = false
        await state.apply()
        let added = await mock.addedToGroup
        XCTAssertEqual(added, [["1"], ["2"]])
    }

    func testSmartGroupIsCreatedOnce() async {
        await mock.setUp(devices: jamfDevices(1))
        let state = makeState(connected: connected(1))
        await state.readDevices()
        state.config.groupMode = .smartGroup
        state.dryRun = false
        await state.apply()
        let smart = await mock.createdSmart
        XCTAssertEqual(smart.count, 1)
        XCTAssertEqual(smart.first?.criterion, "Koffer")
        XCTAssertEqual(smart.first?.value, "Physik2")
    }

    func testValidationErrorBlocksRun() async {
        await mock.setUp(devices: jamfDevices(2))
        let state = makeState(connected: connected(2))
        await state.readDevices()
        state.config.koffer = ""
        state.dryRun = false
        await state.apply()
        let changes = await mock.changeCount
        XCTAssertEqual(changes, 0)
        XCTAssertTrue(state.log.contains { $0.text.contains("Kofferkürzel fehlt") })
    }

    func testCSV() async {
        await mock.setUp(devices: jamfDevices(1))
        let state = makeState(connected: connected(1))
        await state.readDevices()
        XCTAssertEqual(state.csvText(), "\u{FEFF}Fach;Seriennummer;Name;Koffer;Jamf-ID\r\n1;SER1;Physik2-01;Physik2;1\r\n")
    }

    func testAccountLoginIsUsedWhenSelected() {
        var received: JamfCredentials?
        let jamf = mock!
        defaults.set("https://jamf.schule.de", forKey: AppState.Key.jamfURL)
        let state = AppState(defaults: defaults, secrets: MemorySecrets(),
                             makeJamf: { _, credentials in received = credentials; return jamf },
                             readConnected: { _ in CfgutilService.ReadResult(devices: [], warnings: [], raw: "") })
        state.authMethod = .account
        XCTAssertFalse(state.isConfigured, "Benutzername fehlt noch")
        state.username = "kollege"
        XCTAssertTrue(state.isConfigured)
        _ = try? state.makeClient()
        XCTAssertEqual(received, .account(username: "kollege", password: "secret"))
        XCTAssertEqual(state.loginDescription, "Konto kollege")
    }

    func testConfigIsPersisted() {
        let state = makeState(connected: [])
        state.config.koffer = "Bio3"
        let reloaded = makeState(connected: [])
        XCTAssertEqual(reloaded.config.koffer, "Bio3")
    }
}
