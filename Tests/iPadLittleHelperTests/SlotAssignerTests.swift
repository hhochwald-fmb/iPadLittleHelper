@testable import iPadLittleHelper
import XCTest

final class SlotAssignerTests: XCTestCase {
    private func device(_ ecid: String, loc: Int?, serial: String = "") -> ConnectedDevice {
        ConnectedDevice(ecid: ecid, serial: serial, name: "iPad", locationID: loc)
    }

    func testNumbersByLocationWithoutMemory() {
        let devices = [device("c", loc: 300), device("a", loc: 100), device("b", loc: 200)]
        XCTAssertEqual(SlotAssigner.assign(devices, remembered: [:]), ["a": 1, "b": 2, "c": 3])
    }

    func testRememberedSlotsWinAndOthersFillGaps() {
        let devices = [device("a", loc: 100), device("b", loc: 200), device("c", loc: 300)]
        let slots = SlotAssigner.assign(devices, remembered: ["300": 1, "100": 3])
        XCTAssertEqual(slots, ["c": 1, "a": 3, "b": 2])
    }

    func testDevicesWithoutLocationGoLast() {
        let devices = [device("x", loc: nil, serial: "S1"), device("a", loc: 100)]
        XCTAssertEqual(SlotAssigner.assign(devices, remembered: [:]), ["a": 1, "x": 2])
    }

    func testDuplicateRememberedSlotIsOnlyUsedOnce() {
        let devices = [device("a", loc: 100), device("b", loc: 200)]
        let slots = SlotAssigner.assign(devices, remembered: ["100": 4, "200": 4])
        XCTAssertEqual(slots["a"], 4)
        XCTAssertEqual(slots["b"], 1)
    }

    func testInvalidRememberedSlotIsIgnored() {
        let slots = SlotAssigner.assign([device("a", loc: 100)], remembered: ["100": 0])
        XCTAssertEqual(slots["a"], 1)
    }

    func testFullCaseIsSixteenUniqueSlots() {
        let devices = (1...16).map { device("e\($0)", loc: 1000 - $0) }
        let slots = SlotAssigner.assign(devices, remembered: [:])
        XCTAssertEqual(Set(slots.values), Set(1...16))
        XCTAssertEqual(slots["e16"], 1)
    }

    func testRememberedCount() {
        let devices = [device("a", loc: 100), device("b", loc: 200), device("c", loc: nil)]
        XCTAssertEqual(SlotAssigner.rememberedCount(devices, remembered: ["100": 1]), 1)
    }
}
