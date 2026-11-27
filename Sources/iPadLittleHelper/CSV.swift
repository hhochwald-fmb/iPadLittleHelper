import Foundation

/// Liest und schreibt CSV-Dateien, wie Excel und Schulverwaltungsprogramme sie erzeugen:
/// Semikolon, Komma oder Tab als Trenner, Felder in Anführungszeichen, UTF-8 oder Windows-1252.
enum CSV {
    static func decode(_ data: Data) -> String {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        if let text = String(bytes: bytes, encoding: .windowsCP1252) { return text }
        return String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    /// Der Trenner, der in der Kopfzeile am häufigsten vorkommt
    static func detectDelimiter(_ text: String) -> Character {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        let candidates: [Character] = [";", ",", "\t"]
        return candidates.max { lhs, rhs in
            firstLine.filter { $0 == lhs }.count < firstLine.filter { $0 == rhs }.count
        } ?? ";"
    }

    static func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(text).makeIterator()
        var pending: Character?

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while let char = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if char == "\"" {
                    let next = iterator.next()
                    if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                } else {
                    field.append(char)
                }
            } else if char == "\"" && field.isEmpty {
                inQuotes = true
            } else if char == delimiter {
                endField()
            } else if char == "\n" || char == "\r\n" {
                endRow()
            } else if char == "\r" {
                let next = iterator.next()
                if next != "\n" { pending = next }
                endRow()
            } else {
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    static func format(_ rows: [[String]], delimiter: Character) -> String {
        rows.map { row in
            row.map { field in
                guard field.contains(where: { $0 == delimiter || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            .joined(separator: String(delimiter))
        }
        .joined(separator: "\r\n") + "\r\n"
    }
}
