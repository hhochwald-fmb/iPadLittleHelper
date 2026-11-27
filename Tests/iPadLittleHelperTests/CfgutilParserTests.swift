@testable import iPadLittleHelper
import XCTest

final class CfgutilParserTests: XCTestCase {
    private let listJSON = """
    {"Command":"list","Type":"CommandOutput","Devices":["0x1A","0x2B","0x3C"],
     "Output":{
       "0x1A":{"ECID":"0x1A","UDID":"u1","name":"iPad","deviceType":"iPad13,18","locationID":"0x14100000"},
       "0x2B":{"ECID":"0x2B","UDID":"u2","name":"iPad","deviceType":"iPad13,18","locationID":336592896},
       "0x3C":{"ECID":"0x3C","UDID":"u3","name":"iPad","deviceType":"iPad13,18"}
     }}
    """

    private let getJSON = """
    {"Command":"get","Type":"CommandOutput","Devices":["0x1A","0x2B","0x3C"],
     "Output":{
       "0x1A":{"serialNumber":"DMPAAA111","name":"Schüler-iPad"},
       "0x2B":{"serialNumber":"DMPBBB222","name":"iPad"},
       "Errors":{"0x3C":{"Message":"The device is locked.","Code":-402653052}}
     }}
    """

    func testParseList() throws {
        let output = try CfgutilParser.parse(Data(listJSON.utf8))
        XCTAssertEqual(Set(output.entries.keys), ["0x1A", "0x2B", "0x3C"])
        XCTAssertTrue(output.warnings.isEmpty)
    }

    func testMergeListAndProperties() throws {
        let list = try CfgutilParser.parse(Data(listJSON.utf8))
        let props = try CfgutilParser.parse(Data(getJSON.utf8))
        let devices = Dictionary(uniqueKeysWithValues: CfgutilParser.merge(list: list, properties: props).map { ($0.ecid, $0) })

        XCTAssertEqual(devices["0x1A"]?.serial, "DMPAAA111")
        XCTAssertEqual(devices["0x1A"]?.name, "Schüler-iPad")
        XCTAssertEqual(devices["0x1A"]?.locationID, 0x14100000)
        XCTAssertEqual(devices["0x2B"]?.locationID, 336_592_896)
        XCTAssertEqual(devices["0x3C"]?.serial, "")
        XCTAssertNil(devices["0x3C"]?.locationID)
        XCTAssertEqual(devices["0x3C"]?.error, "The device is locked.")
    }

    func testTopLevelErrorsAreRead() throws {
        let json = """
        {"Command":"get","Type":"CommandOutput","Devices":["0x1A"],"Output":{},
         "Errors":{"0x1A":"Pairing required"}}
        """
        let output = try CfgutilParser.parse(Data(json.utf8))
        XCTAssertEqual(output.errors["0x1A"], "Pairing required")
        XCTAssertNotNil(output.entries["0x1A"], "Geräte aus „Devices“ ohne Output werden trotzdem aufgeführt")
    }

    func testEmptyList() throws {
        let output = try CfgutilParser.parse(Data(#"{"Command":"list","Output":{},"Type":"CommandOutput","Devices":[]}"#.utf8))
        XCTAssertTrue(output.entries.isEmpty)
    }

    func testErrorType() {
        let json = #"{"Type":"Error","Message":"No devices found"}"#
        XCTAssertThrowsError(try CfgutilParser.parse(Data(json.utf8))) { error in
            XCTAssertEqual(error as? CfgutilError, .failed("No devices found"))
        }
    }

    func testPlainTextErrorIsReported() {
        XCTAssertThrowsError(try CfgutilParser.parse(Data("cfgutil: error: no devices found".utf8))) { error in
            XCTAssertEqual(error as? CfgutilError, .failed("cfgutil: error: no devices found"))
        }
    }

    func testEmptyOutputThrows() {
        XCTAssertThrowsError(try CfgutilParser.parse(Data()))
    }

    func testUnknownStructureProducesWarnings() throws {
        let json = #"{"Type":"CommandOutput","Output":["unexpected"],"Extra":1}"#
        let output = try CfgutilParser.parse(Data(json.utf8))
        XCTAssertTrue(output.entries.isEmpty)
        XCTAssertEqual(output.warnings.count, 2)
    }

    func testIntValue() {
        XCTAssertEqual(CfgutilParser.intValue("0x10"), 16)
        XCTAssertEqual(CfgutilParser.intValue("42"), 42)
        XCTAssertEqual(CfgutilParser.intValue(NSNumber(value: 7)), 7)
        XCTAssertNil(CfgutilParser.intValue("abc"))
        XCTAssertNil(CfgutilParser.intValue(nil))
    }
}
