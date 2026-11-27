import XCTest
@testable import iPadLittleHelper

final class PrivilegeTests: XCTestCase {
    private let sample = """
    {"account":{"id":"3","username":"kollege","privilegeSet":"CUSTOM","accessLevel":"FullAccess",
      "privilegesBySite":{"-1":["Read Mobile Devices","Update Mobile Devices"],"1":["Delete Mobile Devices"]}},
     "accountGroups":[{"privileges":["read mobile device extension attributes"]}],
     "sites":[],"authenticationType":"JSS"}
    """

    func testParseUnionsSitesAndGroups() throws {
        let info = try JamfAuthInfo.parse(Data(sample.utf8))
        XCTAssertEqual(info.username, "kollege")
        XCTAssertEqual(info.authType, "JSS")
        XCTAssertEqual(info.privileges.count, 4)
        XCTAssertFalse(info.isAdministrator)
    }

    func testReportMatchesCaseInsensitive() throws {
        let report = PrivilegeReport(info: try JamfAuthInfo.parse(Data(sample.utf8)))
        let granted = Set(report.lines.filter(\.granted).map(\.privilege.name))
        XCTAssertEqual(granted, ["Read Mobile Devices", "Update Mobile Devices", "Delete Mobile Devices",
                                 "Read Mobile Device Extension Attributes"])
        XCTAssertEqual(report.missing.count, RequiredPrivilege.all.count - 4)
        XCTAssertTrue(report.summary.contains("es fehlen"))
    }

    func testAdministratorHasEverything() {
        let info = JamfAuthInfo(username: "admin", authType: "JSS", privilegeSet: "ADMINISTRATOR",
                                accessLevel: "FullAccess", privileges: [])
        XCTAssertTrue(PrivilegeReport(info: info).missing.isEmpty)
    }

    @MainActor
    func testConnectionTestFillsReport() async {
        let mock = MockJamf()
        let state = AppState(defaults: UserDefaults(suiteName: "PrivilegeTests-\(UUID())")!, secrets: MemorySecrets(),
                             makeJamf: { _, _ in mock })
        state.jamfURL = "https://schule.jamfcloud.com"
        state.clientID = "id"
        await state.testConnection()
        XCTAssertEqual(state.privilegeReport?.lines.filter(\.granted).count, 1)
        XCTAssertNil(state.privilegeError)
    }

    @MainActor
    func testMissingAttributeRightStillLoadsGroupsAndBlocksRules() async {
        let mock = MockJamf()
        await mock.setUp(devices: [], groups: [JamfGroup(id: "1", name: "Koffer A", isSmart: false)])
        await mock.setDenyAttributes(true)
        let state = AppState(defaults: UserDefaults(suiteName: "PrivilegeTests-\(UUID())")!, secrets: MemorySecrets(),
                             makeJamf: { _, _ in mock })
        state.jamfURL = "https://schule.jamfcloud.com"
        state.clientID = "id"
        await state.testConnection()
        XCTAssertTrue(state.attributesUnreadable)
        XCTAssertEqual(state.jamfGroups.count, 1)
        XCTAssertTrue(state.connectionInfo.hasPrefix("Verbunden"))

        var config = RunConfig()
        config.koffer = "Physik2"
        let blocked = Validator(config: config, devices: [], jamfAttributes: [], attributesUnreadable: true).errors
        XCTAssertEqual(config.activeRules.isEmpty, blocked.allSatisfy { !$0.contains("Read Mobile Device Extension") })
        config.rules = []
        XCTAssertTrue(Validator(config: config, devices: [], jamfAttributes: [], attributesUnreadable: true).errors.isEmpty)
    }
}
