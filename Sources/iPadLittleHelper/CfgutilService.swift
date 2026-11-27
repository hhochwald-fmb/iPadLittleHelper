import Foundation

/// Findet cfgutil und ruft es als Prozess auf.
enum CfgutilService {
    static let candidates = [
        "/usr/local/bin/cfgutil",
        "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil",
        "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil",
        "/opt/homebrew/bin/cfgutil"
    ]

    static func path(custom: String) -> String? {
        let fileManager = FileManager.default
        let trimmed = custom.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            return fileManager.isExecutableFile(atPath: trimmed) ? trimmed : nil
        }
        return candidates.first { fileManager.isExecutableFile(atPath: $0) }
    }

    struct ReadResult {
        var devices: [ConnectedDevice]
        var warnings: [String]
        /// Rohausgaben zur Fehlersuche
        var raw: String
    }

    /// Liest alle angeschlossenen Geräte mit Seriennummer, Name und USB-Position.
    static func connectedDevices(custom: String) async throws -> ReadResult {
        guard let exe = path(custom: custom) else { throw CfgutilError.notFound }
        let listData = try await ProcessRunner.run(exe, ["--format", "JSON", "list"])
        var raw = listData.utf8Text
        let list = try CfgutilParser.parse(listData)
        guard !list.entries.isEmpty else { return ReadResult(devices: [], warnings: list.warnings, raw: raw) }

        let propsData: Data
        do {
            propsData = try await ProcessRunner.run(exe, ["--format", "JSON", "--foreach", "get", "serialNumber", "name"])
        } catch let error as CfgutilError where error != .timeout {
            propsData = try await ProcessRunner.run(exe, ["--format", "JSON", "--foreach", "get", "serialNumber"])
        }
        raw += "\n" + propsData.utf8Text
        let props = try CfgutilParser.parse(propsData)
        let devices = CfgutilParser.merge(list: list, properties: props)
        return ReadResult(devices: devices, warnings: list.warnings + props.warnings, raw: raw)
    }

    /// Nur die ECIDs der angeschlossenen Geräte, für das automatische Neu-Einlesen
    static func connectedECIDs(custom: String) async throws -> Set<String> {
        guard let exe = path(custom: custom) else { throw CfgutilError.notFound }
        let data = try await ProcessRunner.run(exe, ["--format", "JSON", "list"], timeout: 20)
        return Set(try CfgutilParser.parse(data).entries.keys)
    }
}

/// Startet einen Prozess, liest stdout und stderr parallel und bricht nach einem Timeout ab.
enum ProcessRunner {
    private final class Collected: @unchecked Sendable {
        var out = Data()
        var err = Data()
        var timedOut = false
    }

    static func run(_ exe: String, _ args: [String], timeout: TimeInterval = 90) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runBlocking(exe, args, timeout: timeout) })
            }
        }
    }

    private static func runBlocking(_ exe: String, _ args: [String], timeout: TimeInterval) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        try process.run()

        let collected = Collected()
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) {
            collected.out = outPipe.fileHandleForReading.readDataToEndOfFile()
        }
        DispatchQueue.global().async(group: readers) {
            collected.err = errPipe.fileHandleForReading.readDataToEndOfFile()
        }
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                collected.timedOut = true
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        readers.wait()

        if collected.timedOut { throw CfgutilError.timeout }
        let hasOutput = !collected.out.isEmpty
        if process.terminationStatus != 0 && !hasOutput {
            let message = collected.err.utf8Text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CfgutilError.failed(message.isEmpty ? "Exit-Code \(process.terminationStatus)" : message)
        }
        return collected.out
    }
}

extension CfgutilService {
    struct EraseResult {
        /// ECIDs, die cfgutil erfolgreich zurückgesetzt hat
        var erased: Set<String>
        /// ECID → Fehlermeldung
        var errors: [String: String]
        var raw: String
    }

    /// Setzt die angegebenen Geräte über USB zurück (alle Inhalte und Einstellungen löschen).
    static func erase(custom: String, ecids: [String]) async throws -> EraseResult {
        guard let exe = path(custom: custom) else { throw CfgutilError.notFound }
        guard !ecids.isEmpty else { return EraseResult(erased: [], errors: [:], raw: "") }
        let args = ["--format", "JSON"] + ecids.flatMap { ["-e", $0] } + ["erase"]
        let data = try await ProcessRunner.run(exe, args, timeout: 1800)
        return try eraseResult(from: data, requested: ecids)
    }

    /// Ein Gerät gilt als zurückgesetzt, wenn cfgutil dafür keinen Fehler meldet.
    static func eraseResult(from data: Data, requested: [String]) throws -> EraseResult {
        let output = try CfgutilParser.parse(data)
        let erased = Set(requested.filter { output.errors[$0] == nil })
        return EraseResult(erased: erased, errors: output.errors, raw: data.utf8Text)
    }
}

extension CfgutilService {
    /// Setzt das Hintergrundbild eines einzelnen iPads über USB (nur betreute iPads).
    static func setWallpaper(custom: String, ecid: String, image: URL, screen: WallpaperScreen,
                             identity: SupervisionIdentity?) async throws {
        guard let exe = path(custom: custom) else { throw CfgutilError.notFound }
        var args = ["--format", "JSON", "-e", ecid]
        if let identity { args += ["-C", identity.certificate, "-K", identity.privateKey] }
        args += ["wallpaper", "-s", screen.rawValue, image.path]
        let data = try await ProcessRunner.run(exe, args, timeout: 180)
        if let message = try wallpaperError(from: data, ecid: ecid) { throw CfgutilError.failed(message) }
    }

    /// Fehlermeldung für das Gerät aus der JSON-Ausgabe; leere Ausgabe gilt als Erfolg.
    static func wallpaperError(from data: Data, ecid: String) throws -> String? {
        let output: CfgutilOutput
        do {
            output = try CfgutilParser.parse(data)
        } catch CfgutilError.parse {
            return nil
        }
        return output.errors[ecid] ?? (output.errors.count == 1 ? output.errors.values.first : nil)
    }
}
