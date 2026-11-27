@testable import iPadLittleHelper
import XCTest

final class ValidatorTests: XCTestCase {
    private let attributes = [
        JamfEA(id: "1", name: "Koffer", popupChoices: ["Physik1", "Physik2"]),
        JamfEA(id: "2", name: "Gerät", dataType: .integer)
    ]

    private func makeDevice(_ slot: Int, serial: String? = nil, inJamf: Bool = true) -> Device {
        let serial = serial ?? "SER\(slot)"
        let jamf = inJamf ? JamfDevice(id: "\(slot)", name: "iPad", serial: serial, managementID: nil, supervised: true) : nil
        return Device(id: "ecid\(slot)", serial: serial, deviceName: "iPad", locationID: slot, slot: slot, jamf: jamf)
    }

    private func errors(_ config: RunConfig = RunConfig(), devices: [Device]? = nil, jamf: [JamfEA]? = nil) -> [String] {
        Validator(config: config, devices: devices ?? [makeDevice(1), makeDevice(2)], jamfAttributes: jamf ?? attributes).errors
    }

    func testValidDefaultConfig() {
        XCTAssertEqual(errors(), [])
    }

    func testEmptyKoffer() {
        var config = RunConfig()
        config.koffer = " "
        XCTAssertTrue(errors(config, jamf: []).contains("Das Kofferkürzel fehlt."))
    }

    func testDuplicateAndZeroSlots() {
        let result = errors(devices: [makeDevice(1), makeDevice(1, serial: "B"), makeDevice(0)])
        XCTAssertTrue(result.contains { $0.hasPrefix("Fachnummer doppelt") })
        XCTAssertTrue(result.contains("Fachnummer 0 ist nicht erlaubt."))
    }

    func testDuplicateNames() {
        var config = RunConfig()
        config.namePattern = "{koffer}"
        XCTAssertTrue(errors(config).contains { $0.hasPrefix("Das Namensschema erzeugt doppelte Namen") })
    }

    func testUnknownAttribute() {
        var config = RunConfig()
        config.rules.append(AttributeRule(attributeName: "Raum", valuePattern: "R1"))
        XCTAssertTrue(errors(config).contains("Das Attribut „Raum“ gibt es in Jamf nicht."))
    }

    func testUnknownAttributeIsNotCheckedWithoutJamfList() {
        var config = RunConfig()
        config.rules.append(AttributeRule(attributeName: "Raum", valuePattern: "R1"))
        XCTAssertEqual(errors(config, jamf: []), [])
    }

    func testInvalidPopupValue() {
        var config = RunConfig()
        config.koffer = "Chemie1"
        config.groupMode = .keine
        XCTAssertTrue(errors(config).contains { $0.hasPrefix("Ungültiger Wert für „Koffer“: Chemie1") })
    }

    func testIntegerAttributeNeedsNumber() {
        var config = RunConfig()
        config.rules[1].valuePattern = "Nr {nr1}"
        XCTAssertTrue(errors(config).contains { $0.hasPrefix("„Gerät“ erwartet eine Zahl") })
    }

    func testGroupNameMustNotUseDevicePlaceholders() {
        var config = RunConfig()
        config.groupNamePattern = "Koffer {nr}"
        XCTAssertTrue(errors(config).contains { $0.hasPrefix("Im Gruppennamen") })
    }

    func testSmartGroupCriterionMustExist() {
        var config = RunConfig()
        config.groupMode = .smartGroup
        config.smartAttribute = "Raum"
        XCTAssertTrue(errors(config).contains("Das Smart-Group-Kriterium „Raum“ gibt es in Jamf nicht."))
    }

    func testSmartGroupWithoutMatchingRuleIsOnlyWarning() {
        var config = RunConfig()
        config.groupMode = .smartGroup
        config.rules = [AttributeRule(attributeName: "Gerät", valuePattern: "{nr1}")]
        let issues = Validator(config: config, devices: [makeDevice(1)], jamfAttributes: attributes).issues()
        XCTAssertTrue(issues.contains { $0.severity == .warning && $0.text.contains("Kein Attribut setzt „Koffer“") })
        XCTAssertFalse(issues.contains { $0.severity == .error })
    }

    func testDevicesWithoutSerialOrJamfAreWarnings() {
        let devices = [makeDevice(1), makeDevice(2, serial: ""), makeDevice(3, inJamf: false)]
        let issues = Validator(config: RunConfig(), devices: devices, jamfAttributes: attributes).issues()
        XCTAssertEqual(issues.filter { $0.severity == .warning }.count, 2)
        XCTAssertFalse(issues.contains { $0.severity == .error })
    }
}
