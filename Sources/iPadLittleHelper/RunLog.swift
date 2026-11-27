import Foundation

struct LogEntry: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let text: String

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var line: String { "\(Self.formatter.string(from: date))  \(text)" }
}

/// Schreibt jeden echten Lauf als Datei nach ~/Library/Logs/iPadLittleHelper/,
/// damit sich später nachvollziehen lässt, welches iPad wann wie benannt wurde.
final class RunLogFile {
    let url: URL
    private let handle: FileHandle
    private static let lineFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/iPadLittleHelper", isDirectory: true)
    }

    init(koffer: String, directory: URL = RunLogFile.directory, date: Date = Date()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let safeKoffer = koffer.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        url = directory.appendingPathComponent("\(stamp.string(from: date))_\(safeKoffer.isEmpty ? "Koffer" : safeKoffer).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ entry: LogEntry) {
        let line = "\(Self.lineFormatter.string(from: entry.date))  \(entry.text)\n"
        handle.write(Data(line.utf8))
    }

    func close() {
        try? handle.close()
    }
}
