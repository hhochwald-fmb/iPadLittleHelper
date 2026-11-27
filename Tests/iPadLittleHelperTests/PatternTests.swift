@testable import iPadLittleHelper
import XCTest

final class PatternTests: XCTestCase {
    func testAllPlaceholders() {
        let result = Pattern.render("{koffer}-{nr} / {nr1} / {serial}", koffer: "Physik2", slot: 5, serial: "DMP123")
        XCTAssertEqual(result, "Physik2-05 / 5 / DMP123")
    }

    func testTwoDigitSlotsStayTwoDigits() {
        XCTAssertEqual(Pattern.render("{nr}", koffer: "", slot: 16, serial: ""), "16")
        XCTAssertEqual(Pattern.render("{nr1}", koffer: "", slot: 16, serial: ""), "16")
    }

    func testKofferAndResultAreTrimmed() {
        XCTAssertEqual(Pattern.render(" {koffer}-{nr} ", koffer: " Chemie1 ", slot: 1, serial: ""), "Chemie1-01")
    }

    func testRepeatedPlaceholder() {
        XCTAssertEqual(Pattern.render("{nr}{nr}", koffer: "", slot: 3, serial: ""), "0303")
    }

    func testDevicePlaceholderDetection() {
        XCTAssertTrue(Pattern.usesDevicePlaceholders("Koffer {nr}"))
        XCTAssertTrue(Pattern.usesDevicePlaceholders("{serial}"))
        XCTAssertFalse(Pattern.usesDevicePlaceholders("Koffer {koffer}"))
    }

    func testRunConfigDefaults() {
        let config = RunConfig()
        XCTAssertEqual(config.name(slot: 5, serial: "X"), "Physik2-05")
        XCTAssertEqual(config.groupName, "Koffer Physik2")
        XCTAssertEqual(config.attributes(slot: 5, serial: "X"), [
            AttributeValue(name: "Koffer", value: "Physik2"),
            AttributeValue(name: "Gerät", value: "5")
        ])
        XCTAssertNil(config.assetTag(DeviceContext(slot: 5, serial: "X")))
    }

    func testRulesWithoutNameAreIgnored() {
        var config = RunConfig()
        config.rules.append(AttributeRule(attributeName: "  ", valuePattern: "{koffer}"))
        XCTAssertEqual(config.activeRules.count, 2)
    }

    func testRunConfigRoundTrip() throws {
        var config = RunConfig()
        config.koffer = "Bio3"
        config.groupMode = .smartGroup
        let decoded = try JSONDecoder().decode(RunConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded, config)
    }
}
