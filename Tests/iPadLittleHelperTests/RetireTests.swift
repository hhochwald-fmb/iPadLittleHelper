@testable import iPadLittleHelper
import XCTest

final class RetirePlanTests: XCTestCase {
    private func device(_ slot: Int, serial: String = "S", jamf: Bool = true, lock: Bool? = false) -> Device {
        let record = jamf ? JamfDevice(id: "\(slot)", name: "Alt \(slot)", serial: serial, managementID: nil,
                                       supervised: true, activationLock: lock) : nil
        return Device(id: "e\(slot)", serial: serial, deviceName: "iPad", locationID: slot, slot: slot, jamf: record)
    }

    func testDeleteOnly() {
        let plan = RetirePlan(devices: [device(1), device(2, jamf: false)], erase: false)
        XCTAssertEqual(plan.deleteCount, 1)
        XCTAssertEqual(plan.eraseCount, 0)
        XCTAssertEqual(plan.skipped.map(\.id), ["e2"])
    }

    func testEraseIncludesDevicesNotInJamf() {
        let plan = RetirePlan(devices: [device(1), device(2, jamf: false)], erase: true)
        XCTAssertEqual(plan.eraseCount, 2)
        XCTAssertEqual(plan.deleteCount, 1)
        XCTAssertTrue(plan.skipped.isEmpty)
    }

    func testActivationLockAndMissingSerialAreSkipped() {
        let plan = RetirePlan(devices: [device(1, lock: true), device(2, serial: ""), device(3)], erase: true)
        XCTAssertEqual(plan.active.map(\.id), ["e3"])
        XCTAssertTrue(plan.skipped[0].actionText.contains("Aktivierungssperre"))
        XCTAssertTrue(plan.skipped[1].actionText.contains("Seriennummer"))
    }

    func testEraseResultParsing() throws {
        let json = #"{"Command":"erase","Type":"CommandOutput","Devices":["0x1","0x2"],"Output":{"0x1":{}},"#
            + #""Errors":{"0x2":{"Message":"Device is locked"}}}"#
        let result = try CfgutilService.eraseResult(from: Data(json.utf8), requested: ["0x1", "0x2"])
        XCTAssertEqual(result.erased, ["0x1"])
        XCTAssertEqual(result.errors["0x2"], "Device is locked")
    }
}

@MainActor
final class RetireFlowTests: XCTestCase {
    private var mock: MockJamf!
    private var erased: [[String]] = []

    override func setUp() async throws {
        mock = MockJamf()
        erased = []
    }

    private func makeState(eraseErrors: [String: String] = [:], lockedSerial: String? = nil) async -> AppState {
        let jamfDevices = (1...3).map {
            JamfDevice(id: "\($0)", name: "Alt \($0)", serial: "SER\($0)", managementID: nil,
                       supervised: true, activationLock: "SER\($0)" == lockedSerial)
        }
        await mock.setUp(devices: jamfDevices)
        let defaults = UserDefaults(suiteName: "iPadLittleHelperRetire-\(UUID().uuidString)")!
        defaults.set("https://jamf.schule.de", forKey: AppState.Key.jamfURL)
        defaults.set("client", forKey: AppState.Key.clientID)
        let connected = (1...3).map { (index: Int) in
            ConnectedDevice(ecid: "e\(index)", serial: "SER\(index)", name: "iPad", locationID: index)
        }
        let jamf = mock!
        let state = AppState(defaults: defaults, secrets: MemorySecrets(), makeJamf: { _, _ in jamf },
                             readConnected: { _ in CfgutilService.ReadResult(devices: connected, warnings: [], raw: "") },
                             eraseConnected: { [weak self] _, ecids in
                                 self?.erased.append(ecids)
                                 let succeeded = Set(ecids.filter { eraseErrors[$0] == nil })
                                 return CfgutilService.EraseResult(erased: succeeded, errors: eraseErrors, raw: "")
                             })
        state.mode = .aussortieren
        await state.readDevices()
        return state
    }

    func testPreviewDeletesNothing() async {
        let state = await makeState()
        state.retireErase = true
        state.dryRun = true
        await state.apply()
        let deleted = await mock.deleted
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(erased, [])
        XCTAssertTrue(state.devices.allSatisfy { $0.status == .vorschau })
    }

    func testDeleteWithoutErase() async {
        let state = await makeState()
        state.dryRun = false
        await state.retire()
        let deleted = await mock.deleted
        XCTAssertEqual(deleted, ["1", "2", "3"])
        XCTAssertEqual(erased, [])
        XCTAssertTrue(state.devices.allSatisfy { $0.status == .fertig })
    }

    func testEraseThenDeleteSkipsFailedErase() async {
        let state = await makeState(eraseErrors: ["e2": "Device is locked"])
        state.retireErase = true
        state.dryRun = false
        await state.retire()
        XCTAssertEqual(erased, [["e1", "e2", "e3"]])
        let deleted = await mock.deleted
        XCTAssertEqual(deleted, ["1", "3"], "Nicht zurückgesetztes iPad bleibt in Jamf")
        XCTAssertEqual(state.devices.map(\.status), [.fertig, .fehler, .fertig])
    }

    func testActivationLockedDeviceIsLeftAlone() async {
        let state = await makeState(lockedSerial: "SER2")
        state.retireErase = true
        state.dryRun = false
        await state.retire()
        XCTAssertEqual(erased, [["e1", "e3"]])
        let deleted = await mock.deleted
        XCTAssertEqual(deleted, ["1", "3"])
    }

    func testRetireModeDoesNotRename() async {
        let state = await makeState()
        state.dryRun = false
        await state.apply()
        let updates = await mock.updates
        XCTAssertTrue(updates.isEmpty)
        XCTAssertEqual(state.newName(for: state.devices[0]), "")
    }
}
