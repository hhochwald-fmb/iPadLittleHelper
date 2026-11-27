@testable import iPadLittleHelper
import XCTest

final class CSVTests: XCTestCase {
    func testQuotedFieldsAndLineBreaks() {
        let text = "a;\"b;c\";\"d \"\"x\"\"\"\r\n1;2;3\n\n4;;6\r\n"
        XCTAssertEqual(CSV.parse(text, delimiter: ";"), [["a", "b;c", "d \"x\""], ["1", "2", "3"], ["4", "", "6"]])
    }

    func testDelimiterDetection() {
        XCTAssertEqual(CSV.detectDelimiter("Vorname;Nachname;Klasse\nA;B;C"), ";")
        XCTAssertEqual(CSV.detectDelimiter("Vorname,Nachname\nA,B"), ",")
        XCTAssertEqual(CSV.detectDelimiter("Vorname\tNachname"), "\t")
    }

    func testDecodesBOMAndWindows1252() {
        XCTAssertEqual(CSV.decode(Data([0xEF, 0xBB, 0xBF]) + Data("Jürgen".utf8)), "Jürgen")
        let latin = "Jürgen Müller".data(using: .windowsCP1252)!
        XCTAssertEqual(CSV.decode(latin), "Jürgen Müller")
    }

    func testFormatQuotesWhenNeeded() {
        XCTAssertEqual(CSV.format([["a", "b;c", "d\"e"]], delimiter: ";"), "a;\"b;c\";\"d\"\"e\"\r\n")
    }
}

final class RosterTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/tmp/test.csv")

    func testSeparateNameColumns() throws {
        let roster = try Roster.parse("Nachname;Vorname;Klasse\nMüller;Anna;7a\nSchmidt;Ben;7a\n;;\n", url: url)
        XCTAssertEqual(roster.students.map(\.fullName), ["Anna Müller", "Ben Schmidt"])
        XCTAssertEqual(roster.commonKlasse, "7a")
        XCTAssertEqual(roster.assignedCount, 0)
    }

    func testVornameAndNameColumn() throws {
        let roster = try Roster.parse("Vorname,Name,Benutzername\nAnna,Müller,a.mueller\n", url: url)
        XCTAssertEqual(roster.students.first?.nachname, "Müller")
        XCTAssertEqual(roster.students.first?.benutzer, "a.mueller")
    }

    func testFullNameColumn() throws {
        let roster = try Roster.parse("Schüler;Klasse\n\"Müller, Anna\";7b\nBen Carl Schmidt;7b\n", url: url)
        XCTAssertEqual(roster.students.map(\.vorname), ["Anna", "Ben Carl"])
        XCTAssertEqual(roster.students.map(\.nachname), ["Müller", "Schmidt"])
    }

    func testMissingNameColumnThrows() {
        XCTAssertThrowsError(try Roster.parse("Klasse;Raum\n7a;101\n", url: url))
    }

    func testExistingAssignmentsAreRead() throws {
        let roster = try Roster.parse("Vorname;Nachname;iPad-Seriennummer\nAnna;Müller;SER1\nBen;Schmidt;\n", url: url)
        XCTAssertEqual(roster.students.map(\.isAssigned), [true, false])
    }

    func testMarkAddsColumnsAndKeepsData() throws {
        var roster = try Roster.parse("Vorname;Nachname;Notiz\nAnna;Müller;x\nBen;Schmidt;y\n", url: url)
        roster.mark(.init(studentID: 1, serial: "SER9", ipadName: "iPad Ben Schmidt", koffer: "Physik2", slot: 3),
                    date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(roster.header, ["Vorname", "Nachname", "Notiz", "iPad-Name", "iPad-Seriennummer", "Koffer", "Fach", "Zugewiesen am"])
        XCTAssertEqual(Array(roster.rows[1].prefix(7)), ["Ben", "Schmidt", "y", "iPad Ben Schmidt", "SER9", "Physik2", "3"])
        XCTAssertEqual(roster.rows[0][4], "")
        XCTAssertTrue(roster.students[1].isAssigned)

        let reparsed = try Roster.parse(String(roster.csvText.dropFirst()), url: url)
        XCTAssertEqual(reparsed.students[1].assignedSerial, "SER9")
        XCTAssertEqual(reparsed.columns, roster.columns)
    }

    func testSaveWritesFileAndBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("7a.csv")
        try Data("Vorname;Nachname\nAnna;Müller\n".utf8).write(to: file)

        var roster = try Roster.load(url: file)
        roster.mark(.init(studentID: 0, serial: "SER1", ipadName: "iPad Anna Müller", koffer: "P2", slot: 1))
        let backup = try XCTUnwrap(roster.save(backup: true))

        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "Vorname;Nachname\nAnna;Müller\n")
        XCTAssertEqual(try Roster.load(url: file).students.first?.assignedSerial, "SER1")
    }
}

final class StudentAssignerTests: XCTestCase {
    private func device(_ slot: Int, serial: String) -> Device {
        Device(id: "e\(slot)", serial: serial, deviceName: "iPad", locationID: slot, slot: slot)
    }

    private let students = [
        Student(id: 0, vorname: "Anna", nachname: "A"),
        Student(id: 1, vorname: "Ben", nachname: "B", assignedSerial: "OLD"),
        Student(id: 2, vorname: "Cem", nachname: "C"),
        Student(id: 3, vorname: "Dana", nachname: "D")
    ]

    func testCSVOrderSkipsAlreadyAssigned() {
        let result = StudentAssigner.assign(devices: [device(2, serial: "S2"), device(1, serial: "S1")], students: students)
        XCTAssertEqual(result["e1"]?.vorname, "Anna")
        XCTAssertEqual(result["e2"]?.vorname, "Cem")
    }

    func testDeviceKeepsItsStudent() {
        let result = StudentAssigner.assign(devices: [device(1, serial: "S1"), device(2, serial: "old")], students: students)
        XCTAssertEqual(result["e2"]?.vorname, "Ben")
        XCTAssertEqual(result["e1"]?.vorname, "Anna")
    }

    func testMoreDevicesThanStudents() {
        let devices = (1...5).map { device($0, serial: "S\($0)") }
        let result = StudentAssigner.assign(devices: devices, students: students)
        XCTAssertEqual(result.count, 3)
        XCTAssertNil(result["e4"])
    }

    func testDevicesWithoutSerialGetNoStudent() {
        let result = StudentAssigner.assign(devices: [device(1, serial: ""), device(2, serial: "S2")], students: students)
        XCTAssertNil(result["e1"])
        XCTAssertEqual(result["e2"]?.vorname, "Anna")
    }
}
