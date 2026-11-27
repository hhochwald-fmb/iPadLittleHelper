import AppKit
import Foundation
import UniformTypeIdentifiers

extension AppState {
    // MARK: Schülerliste laden

    func chooseRoster() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText, .text]
        panel.message = "Schülerliste als CSV wählen (Spalten z. B. Vorname; Nachname; Klasse)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadRoster(url: url)
    }

    func loadRoster(url: URL) {
        do {
            let loaded = try Roster.load(url: url)
            roster = loaded
            defaults.set(url.path, forKey: Key.rosterPath)
            if let klasse = loaded.commonKlasse { klasseConfig.klasse = klasse }
            logLine("Schülerliste „\(url.lastPathComponent)“: \(loaded.students.count) Schüler, "
                    + "\(loaded.assignedCount) haben schon ein iPad.")
            logRosterColumns(loaded)
            assignStudents()
        } catch {
            logLine("Schülerliste laden fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    private func logRosterColumns(_ roster: Roster) {
        let columns = roster.columns
        var found: [String] = []
        if let index = columns.vorname { found.append("Vorname = „\(roster.header[index])“") }
        if let index = columns.nachname { found.append("Nachname = „\(roster.header[index])“") }
        if let index = columns.fullName { found.append("Name = „\(roster.header[index])“") }
        if let index = columns.klasse { found.append("Klasse = „\(roster.header[index])“") }
        if let index = columns.benutzer { found.append("Benutzername = „\(roster.header[index])“") }
        logLine("Erkannte Spalten: " + found.joined(separator: ", "))
    }

    /// Lädt beim Start die zuletzt verwendete Schülerliste wieder.
    func reopenRoster() {
        guard let path = defaults.string(forKey: Key.rosterPath), FileManager.default.fileExists(atPath: path) else { return }
        loadRoster(url: URL(fileURLWithPath: path))
    }

    func closeRoster() {
        roster = nil
        defaults.removeObject(forKey: Key.rosterPath)
        for index in devices.indices { devices[index].student = nil }
    }

    // MARK: Zuordnung

    /// Verteilt die Schüler auf die iPads (siehe `StudentAssigner`).
    func assignStudents() {
        guard let roster else { return }
        let mapping = StudentAssigner.assign(devices: devices, students: roster.students)
        for index in devices.indices { devices[index].student = mapping[devices[index].id] }
        guard !devices.isEmpty else { return }
        let open = roster.students.filter { !$0.isAssigned }.count
        logLine("Schüler zugeordnet: \(mapping.count) iPads, \(open) Schüler ohne iPad in der Liste.")
    }

    /// Schüler, die in der Auswahl für ein iPad angeboten werden
    func selectableStudents(for device: Device) -> [Student] {
        guard let roster else { return [] }
        let usedElsewhere = Set(devices.filter { $0.id != device.id }.compactMap { $0.student?.id })
        return roster.students.filter { student in
            !usedElsewhere.contains(student.id)
                && (!student.isAssigned || student.assignedSerial.caseInsensitiveCompare(device.serial) == .orderedSame
                    || student.id == device.student?.id)
        }
    }

    func setStudent(_ studentID: Int?, for deviceID: String) {
        let student = studentID.flatMap { id in roster?.students.first { $0.id == id } }
        for index in devices.indices where devices[index].id != deviceID && devices[index].student?.id == studentID {
            devices[index].student = nil
        }
        update(deviceID) { $0.student = student }
    }

    // MARK: Zuweisungen in die CSV schreiben

    /// Trägt die erfolgreich bearbeiteten iPads in die Schülerliste ein und speichert sie (mit Sicherungskopie).
    func markRoster(_ done: [Device]) {
        guard var updated = roster else { return }
        let assignments = done.compactMap { device -> Roster.Assignment? in
            guard let student = device.student else { return nil }
            return Roster.Assignment(studentID: student.id, serial: device.serial, ipadName: newName(for: device),
                                     koffer: config.trimmedKoffer, slot: device.slot)
        }
        guard !assignments.isEmpty else { return }
        assignments.forEach { updated.mark($0) }
        do {
            let backup = try updated.save(backup: true)
            roster = updated
            for index in devices.indices {
                guard let id = devices[index].student?.id else { continue }
                devices[index].student = updated.students.first { $0.id == id }
            }
            logLine("✓ \(assignments.count) Zuweisungen in „\(updated.url.lastPathComponent)“ eingetragen.")
            if let backup { logLine("Sicherungskopie der Schülerliste: \(backup.lastPathComponent)") }
        } catch {
            logLine("⚠️ Schülerliste konnte nicht gespeichert werden: \(error.localizedDescription). "
                    + "Ist die Datei noch in Excel geöffnet?")
        }
    }
}
