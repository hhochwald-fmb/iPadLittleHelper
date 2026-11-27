import Foundation

/// Ein Schüler aus der CSV-Liste
struct Student: Identifiable, Hashable {
    /// Zeilennummer in der CSV (ohne Kopfzeile), bleibt beim Zurückschreiben gleich
    let id: Int
    var vorname: String
    var nachname: String
    var klasse: String = ""
    var benutzer: String = ""
    /// Seriennummer des iPads, das schon zugewiesen wurde (aus der Spalte „iPad-Seriennummer“)
    var assignedSerial: String = ""

    var fullName: String { "\(vorname) \(nachname)".trimmingCharacters(in: .whitespaces) }
    var isAssigned: Bool { !assignedSerial.isEmpty }
}

enum RosterError: LocalizedError {
    case empty
    case noNameColumn([String])

    var errorDescription: String? {
        switch self {
        case .empty:
            return "Die CSV-Datei ist leer."
        case .noNameColumn(let header):
            return "In der CSV fehlt eine Spalte „Vorname“ und „Nachname“ (oder „Name“). "
                + "Gefundene Spalten: \(header.joined(separator: ", "))"
        }
    }
}

/// Die geladene Schülerliste. Kennt die Original-Datei und schreibt Zuweisungen dort hinein.
struct Roster {
    struct Columns: Equatable {
        var vorname: Int?
        var nachname: Int?
        var fullName: Int?
        var klasse: Int?
        var benutzer: Int?
        var ipadName: Int?
        var ipadSerial: Int?
        var koffer: Int?
        var fach: Int?
        var datum: Int?
    }

    static let markHeaders = (name: "iPad-Name", serial: "iPad-Seriennummer", koffer: "Koffer", fach: "Fach", datum: "Zugewiesen am")

    var url: URL
    var delimiter: Character
    var header: [String]
    var rows: [[String]]
    var columns: Columns
    var students: [Student]

    var assignedCount: Int { students.filter(\.isAssigned).count }

    // MARK: Lesen

    static func load(url: URL) throws -> Roster {
        try parse(CSV.decode(Data(contentsOf: url)), url: url)
    }

    static func parse(_ text: String, url: URL) throws -> Roster {
        let delimiter = CSV.detectDelimiter(text)
        var table = CSV.parse(text, delimiter: delimiter)
        guard !table.isEmpty else { throw RosterError.empty }
        let header = table.removeFirst().map { $0.trimmingCharacters(in: .whitespaces) }
        let columns = detectColumns(header)
        guard columns.vorname != nil || columns.nachname != nil || columns.fullName != nil else {
            throw RosterError.noNameColumn(header)
        }
        let rows = table.map { $0 + Array(repeating: "", count: max(0, header.count - $0.count)) }
        var roster = Roster(url: url, delimiter: delimiter, header: header, rows: rows, columns: columns, students: [])
        roster.students = rows.indices.compactMap { roster.student(at: $0) }
        return roster
    }

    static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "ä", with: "ae")
            .replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue")
            .replacingOccurrences(of: "ß", with: "ss")
            .filter { $0.isLetter || $0.isNumber }
    }

    static func detectColumns(_ header: [String]) -> Columns {
        let names = header.map(normalize)
        func find(_ candidates: [String]) -> Int? {
            for candidate in candidates { if let index = names.firstIndex(of: candidate) { return index } }
            return nil
        }
        var columns = Columns()
        columns.vorname = find(["vorname", "vornamen", "rufname", "firstname", "givenname"])
        columns.nachname = find(["nachname", "familienname", "lastname", "surname", "familyname"])
        if columns.nachname == nil && columns.vorname != nil { columns.nachname = find(["name"]) }
        if columns.vorname == nil && columns.nachname == nil {
            columns.fullName = find(["name", "schueler", "schuelerin", "schuelername", "schuelerinname",
                                     "vollstaendigername", "fullname", "namevorname"])
        }
        columns.klasse = find(["klasse", "klassenname", "class", "lerngruppe", "kurs"])
        columns.benutzer = find(["benutzername", "username", "benutzer", "login", "anmeldename",
                                 "verwalteteappleid", "managedappleid"])
        columns.ipadName = find([normalize(markHeaders.name)])
        columns.ipadSerial = find([normalize(markHeaders.serial)])
        columns.koffer = find([normalize(markHeaders.koffer)])
        columns.fach = find([normalize(markHeaders.fach)])
        columns.datum = find([normalize(markHeaders.datum)])
        return columns
    }

    private func value(_ row: [String], _ column: Int?) -> String {
        guard let column, column < row.count else { return "" }
        return row[column].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func student(at index: Int) -> Student? {
        let row = rows[index]
        var vorname = value(row, columns.vorname)
        var nachname = value(row, columns.nachname)
        if columns.fullName != nil {
            (vorname, nachname) = Self.split(fullName: value(row, columns.fullName))
        }
        guard !(vorname.isEmpty && nachname.isEmpty) else { return nil }
        return Student(id: index, vorname: vorname, nachname: nachname,
                       klasse: value(row, columns.klasse), benutzer: value(row, columns.benutzer),
                       assignedSerial: value(row, columns.ipadSerial))
    }

    /// „Müller, Anna“ oder „Anna Maria Müller“ → (Vorname, Nachname)
    static func split(fullName: String) -> (String, String) {
        let text = fullName.trimmingCharacters(in: .whitespaces)
        if let comma = text.firstIndex(of: ",") {
            let last = text[..<comma].trimmingCharacters(in: .whitespaces)
            let first = text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            return (first, last)
        }
        var parts = text.split(separator: " ").map(String.init)
        guard parts.count > 1 else { return ("", text) }
        let last = parts.removeLast()
        return (parts.joined(separator: " "), last)
    }

    /// Die Klasse, wenn alle Schüler dieselbe haben
    var commonKlasse: String? {
        let values = Set(students.map(\.klasse).filter { !$0.isEmpty })
        return values.count == 1 ? values.first : nil
    }

    // MARK: Markieren und Schreiben

    struct Assignment {
        let studentID: Int
        let serial: String
        let ipadName: String
        let koffer: String
        let slot: Int
    }

    private mutating func column(_ keyPath: WritableKeyPath<Columns, Int?>, title: String) -> Int {
        if let index = columns[keyPath: keyPath] { return index }
        header.append(title)
        for index in rows.indices { rows[index].append("") }
        columns[keyPath: keyPath] = header.count - 1
        return header.count - 1
    }

    mutating func mark(_ assignment: Assignment, date: Date = Date()) {
        guard rows.indices.contains(assignment.studentID) else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        func set(_ keyPath: WritableKeyPath<Columns, Int?>, _ title: String, _ value: String) {
            let index = column(keyPath, title: title)
            rows[assignment.studentID][index] = value
        }
        set(\.ipadName, Self.markHeaders.name, assignment.ipadName)
        set(\.ipadSerial, Self.markHeaders.serial, assignment.serial)
        set(\.koffer, Self.markHeaders.koffer, assignment.koffer)
        set(\.fach, Self.markHeaders.fach, String(assignment.slot))
        set(\.datum, Self.markHeaders.datum, formatter.string(from: date))
        if let position = students.firstIndex(where: { $0.id == assignment.studentID }) {
            students[position].assignedSerial = assignment.serial
        }
    }

    var csvText: String { "\u{FEFF}" + CSV.format([header] + rows, delimiter: delimiter) }

    /// Legt beim ersten Schreiben eine Sicherungskopie neben der Datei an und schreibt dann die ergänzte Liste.
    /// - Returns: die Sicherungskopie, falls eine angelegt wurde
    @discardableResult
    func save(backup: Bool) throws -> URL? {
        var backupURL: URL?
        if backup, FileManager.default.fileExists(atPath: url.path) {
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let name = url.deletingPathExtension().lastPathComponent + " (Sicherung \(stamp.string(from: Date())))"
            let target = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
            try FileManager.default.copyItem(at: url, to: target)
            backupURL = target
        }
        try Data(csvText.utf8).write(to: url, options: .atomic)
        return backupURL
    }
}

/// Ordnet Schüler den iPads zu: Wer schon ein iPad hat, behält es; die übrigen iPads bekommen
/// die nächsten Schüler ohne iPad in der Reihenfolge der CSV.
enum StudentAssigner {
    /// - Returns: Geräte-ID → Schüler
    static func assign(devices: [Device], students: [Student]) -> [String: Student] {
        var result: [String: Student] = [:]
        var taken = Set<Int>()
        let candidates = devices.filter(\.hasSerial).sorted { $0.slot < $1.slot }

        for device in candidates {
            if let student = students.first(where: {
                $0.isAssigned && $0.assignedSerial.caseInsensitiveCompare(device.serial) == .orderedSame && !taken.contains($0.id)
            }) {
                result[device.id] = student
                taken.insert(student.id)
            }
        }
        var queue = students.filter { !$0.isAssigned && !taken.contains($0.id) }.makeIterator()
        for device in candidates where result[device.id] == nil {
            guard let student = queue.next() else { break }
            result[device.id] = student
            taken.insert(student.id)
        }
        return result
    }
}
