@testable import iPadLittleHelper
import XCTest

@MainActor
final class KlasseModeTests: XCTestCase {
    private var mock: MockJamf!
    private var defaults: UserDefaults!
    private var folder: URL!
    private var rosterURL: URL!

    override func setUp() async throws {
        mock = MockJamf()
        defaults = UserDefaults(suiteName: "iPadLittleHelperKlasse-\(UUID().uuidString)")
        defaults.set("https://schule.jamfcloud.com", forKey: AppState.Key.jamfURL)
        defaults.set("client", forKey: AppState.Key.clientID)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        rosterURL = folder.appendingPathComponent("7a.csv")
        let csv = "Vorname;Nachname;Klasse\nAnna;Müller;7a\nBen;Schmidt;7a\nCem;Yılmaz;7a\n"
        try Data(csv.utf8).write(to: rosterURL)
        let jamfDevices = (1...2).map {
            JamfDevice(id: "\($0)", name: "iPad", serial: "SER\($0)", managementID: "m\($0)", supervised: true)
        }
        await mock.setUp(devices: jamfDevices)
        await mock.setAttributes([JamfEA(id: "1", name: "Koffer"), JamfEA(id: "2", name: "Gerät", dataType: .integer),
                                  JamfEA(id: "3", name: "Klasse")])
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeState() -> AppState {
        let jamf = mock!
        let connected = (1...2).map { (index: Int) in
            ConnectedDevice(ecid: "e\(index)", serial: "SER\(index)", name: "iPad", locationID: index)
        }
        let state = AppState(defaults: defaults, secrets: MemorySecrets(), makeJamf: { _, _ in jamf },
                             readConnected: { _ in CfgutilService.ReadResult(devices: connected, warnings: [], raw: "") })
        state.mode = .klasse
        state.loadRoster(url: rosterURL)
        return state
    }

    func testStudentsAreAssignedInListOrder() async {
        let state = makeState()
        await state.readDevices()
        XCTAssertEqual(state.config.trimmedKlasse, "7a")
        XCTAssertEqual(state.devices.map { $0.student?.fullName }, ["Anna Müller", "Ben Schmidt"])
        XCTAssertEqual(state.devices.map { state.newName(for: $0) }, ["iPad Anna Müller", "iPad Ben Schmidt"])
    }

    func testRunRenamesSetsUserGroupAndMarksCSV() async throws {
        let state = makeState()
        await state.readDevices()
        state.dryRun = false
        await state.apply()

        let updates = await mock.updates
        let first = try XCTUnwrap(updates["1"])
        XCTAssertEqual(first.name, "iPad Anna Müller")
        XCTAssertEqual(first.realName, "Anna Müller")
        XCTAssertEqual(first.assetTag, "7a")
        XCTAssertEqual(first.attributes.map(\.name), ["Koffer", "Gerät"])
        XCTAssertEqual(first.attributes.map(\.value), ["Physik2", "1"])
        let created = await mock.createdStatic
        XCTAssertEqual(created.first?.name, "Klasse 7a")

        let saved = try Roster.load(url: rosterURL)
        XCTAssertEqual(saved.students.map(\.assignedSerial), ["SER1", "SER2", ""])
        XCTAssertEqual(saved.rows[0][saved.columns.ipadName!], "iPad Anna Müller")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(files.contains { $0.contains("Sicherung") }, "Sicherungskopie fehlt: \(files)")
    }

    func testNextKofferContinuesWithOpenStudents() async {
        let state = makeState()
        await state.readDevices()
        state.dryRun = false
        await state.apply()

        let rerun = makeState()
        await rerun.readDevices()
        XCTAssertEqual(rerun.devices.map { $0.student?.fullName }, ["Anna Müller", "Ben Schmidt"],
                       "Gleiche iPads behalten ihre Schüler")
        XCTAssertEqual(rerun.roster?.assignedCount, 2)
    }

    func testPreviewDoesNotWriteCSV() async throws {
        let state = makeState()
        await state.readDevices()
        state.dryRun = true
        await state.apply()
        XCTAssertEqual(try Roster.load(url: rosterURL).assignedCount, 0)
        let changes = await mock.changeCount
        XCTAssertEqual(changes, 0)
    }

    func testManualStudentChange() async {
        let state = makeState()
        await state.readDevices()
        state.setStudent(2, for: "e1")
        XCTAssertEqual(state.devices.first { $0.id == "e1" }?.student?.vorname, "Cem")
        state.setStudent(1, for: "e1")
        XCTAssertNil(state.devices.first { $0.id == "e2" }?.student, "Ben ist zu e1 gewandert")
    }

    func testModesKeepSeparateSettings() {
        let state = makeState()
        state.config.namePattern = "Schüler {name}"
        state.mode = .koffer
        XCTAssertEqual(state.config.namePattern, "{koffer}-{nr}")
        state.mode = .klasse
        XCTAssertEqual(state.config.namePattern, "Schüler {name}")
    }

    func testOldConfigWithoutNewFieldsStillLoads() throws {
        let old = #"{"koffer":"Bio1","namePattern":"{koffer}-{nr}","enforceName":true}"#
        let config = try JSONDecoder().decode(RunConfig.self, from: Data(old.utf8))
        XCTAssertEqual(config.koffer, "Bio1")
        XCTAssertEqual(config.mode, .koffer)
        XCTAssertEqual(config.groupNamePattern, "Koffer {koffer}")
    }

    func testSmartGroupOnAssetTagNeedsNoAttribute() async {
        let state = makeState()
        await state.readDevices()
        state.config.groupMode = .smartGroup
        let issues = state.validationIssues()
        XCTAssertFalse(issues.contains { $0.text.contains("Kriterium") || $0.text.contains("Kein Attribut") }, "\(issues)")
        state.dryRun = false
        await state.apply()
        let smart = await mock.createdSmart
        XCTAssertEqual(smart, [MockJamf.SmartGroupCall(name: "Klasse 7a", criterion: "Asset Tag", value: "7a")])
    }

    func testStudentPlaceholders() {
        let student = Student(id: 0, vorname: "Anna Lena", nachname: "Müller", klasse: "", benutzer: "a.mueller")
        let context = DeviceContext(slot: 7, serial: "S", student: student)
        var config = RunConfig.klasseDefault
        config.klasse = "8b"
        XCTAssertEqual(config.render("{name} {klasse} {benutzer} {nr}", context), "Anna Lena Müller 8b a.mueller 07")
    }
}
