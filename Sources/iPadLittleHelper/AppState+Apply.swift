import Foundation

extension AppState {
    /// Prüft, zeigt bei „Nur Vorschau“ den Plan im Protokoll oder übernimmt alles in Jamf.
    func apply() async {
        guard !busy else { return }
        if mode == .aussortieren {
            await retire()
            return
        }
        busy = true
        defer { busy = false }

        let issues = validationIssues()
        let errors = issues.filter { $0.severity == .error }
        guard errors.isEmpty else {
            logLine("Nicht übernommen – bitte zuerst korrigieren:")
            errors.forEach { logLine("⛔️ \($0.text)") }
            return
        }
        issues.filter { $0.severity == .warning }.forEach { logLine("⚠️ \($0.text)") }

        if dryRun {
            await preview()
        } else {
            await run()
        }
    }

    /// Zusammenfassung für den Bestätigungsdialog
    var applySummary: String {
        let ready = readyDevices
        var lines: [String] = []
        if let first = ready.first, let last = ready.last {
            let range = ready.count == 1 ? newName(for: first) : "\(newName(for: first)) … \(newName(for: last))"
            lines.append("\(ready.count) iPads werden umbenannt: \(range)" + (config.enforceName ? " (Name erzwingen)" : ""))
        }
        if mode == .klasse, config.setUserName { lines.append("Schüler wird in Jamf als Benutzer eingetragen.") }
        if mode == .klasse, roster != nil { lines.append("Die Zuweisungen werden in die Schülerliste geschrieben.") }
        let attributes = config.activeRules.map { "\($0.attributeName) = \($0.valuePattern)" }
        lines.append(attributes.isEmpty ? "Keine Attribute." : "Attribute: " + attributes.joined(separator: ", "))
        if config.setAssetTag { lines.append("Asset Tag: \(config.assetTagPattern)") }
        lines.append(groupSummary)
        if config.wallpaper.enabled {
            lines.append("Hintergrundbild (\(config.wallpaper.screen.title)) mit „\(config.wallpaper.textPattern)“ per USB.")
        }
        let skipped = devices.count - ready.count
        if skipped > 0 { lines.append("\(skipped) iPad(s) werden übersprungen (keine Seriennummer, nicht in Jamf oder kein Schüler).") }
        return lines.joined(separator: "\n")
    }

    var groupSummary: String {
        switch config.groupMode {
        case .keine: return "Gruppe: keine Änderung."
        case .staticGroup: return "Statische Gruppe: „\(config.groupName)“ (wird bei Bedarf angelegt)."
        case .smartGroup:
            return "Smart Group: „\(config.groupName)“ mit \(config.smartAttribute) ist „\(config.smartValue)“ (wird bei Bedarf angelegt)."
        }
    }

    func attributeUpdates(for device: Device) -> [DeviceUpdate.Attribute] {
        config.attributes(device.context).compactMap { value in
            guard let attribute = attribute(named: value.name) else { return nil }
            return DeviceUpdate.Attribute(id: attribute.id, name: attribute.name, type: attribute.dataType, value: value.value)
        }
    }

    private func summary(for device: Device) -> String {
        let attributes = config.attributes(device.context)
            .map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
        let tag = config.assetTag(device.context).map { ", Asset Tag \($0)" } ?? ""
        let user = mode == .klasse && config.setUserName ? (device.student.map { ", Benutzer \($0.fullName)" } ?? "") : ""
        return "Fach \(device.slot): \(device.serial) → „\(newName(for: device))“\(tag)\(user)"
            + (attributes.isEmpty ? "" : ", \(attributes)")
    }

    // MARK: Vorschau

    private func preview() async {
        logLine("— VORSCHAU (in Jamf wird nichts geändert) —")
        for device in devices.sorted(by: { $0.slot < $1.slot }) {
            if !isIncluded(device) {
                logLine("[Vorschau] Fach \(device.slot): übersprungen – von Hand ausgeschlossen.")
            } else if !device.hasSerial {
                logLine("[Vorschau] Fach \(device.slot): übersprungen – Seriennummer fehlt.")
            } else if mode == .klasse && device.student == nil {
                logLine("[Vorschau] Fach \(device.slot): übersprungen – kein Schüler zugeordnet.")
            } else if device.jamf == nil {
                logLine("[Vorschau] \(summary(for: device)) – übersprungen, nicht in Jamf.")
            } else {
                logLine("[Vorschau] " + summary(for: device))
                update(device.id) { $0.status = .vorschau; $0.message = "→ \(newName(for: device))" }
            }
        }
        await previewGroup()
        previewWallpapers(readyDevices.filter { $0.jamf != nil })
        if config.sendInventoryUpdate {
            logLine("[Vorschau] Danach Inventar-Update an \(readyDevices.count) iPads.")
        }
        logLine("— Vorschau fertig. „Nur Vorschau“ ausschalten, um zu übernehmen. —")
    }

    private func previewGroup() async {
        guard config.groupMode != .keine else { return }
        var existing: JamfGroup?
        if isConfigured, let client = try? makeClient(), let groups = try? await client.groups() {
            jamfGroups = groups
            existing = groups.first { $0.name == config.groupName }
        }
        let action = existing == nil ? "anlegen" : "ergänzen"
        switch config.groupMode {
        case .keine:
            return
        case .staticGroup:
            logLine("[Vorschau] Statische Gruppe „\(config.groupName)“ \(action): +\(readyDevices.count) iPads")
        case .smartGroup:
            logLine(existing == nil
                    ? "[Vorschau] Smart Group „\(config.groupName)“ anlegen: \(config.smartAttribute) ist „\(config.smartValue)“"
                    : "[Vorschau] Smart Group „\(config.groupName)“ gibt es schon und bleibt unverändert. "
                      + "Passt ihr Kriterium zu „\(config.smartAttribute) ist \(config.smartValue)“?")
        }
    }

    // MARK: Echter Lauf

    private func run() async {
        let client: JamfAPI
        do { client = try makeClient() } catch {
            logLine(error.localizedDescription)
            return
        }
        startRunLog()
        defer { finishRunLog() }
        logLine("Jamf: \(jamfURL) – angemeldet als \(loginDescription)")

        logLine(mode == .klasse
                ? "— Übernehme in Jamf: Klasse \(config.trimmedKlasse), Koffer \(config.trimmedKoffer) —"
                : "— Übernehme in Jamf: Koffer \(config.trimmedKoffer) —")
        var done: [String] = []
        var doneDevices: [Device] = []
        var failed = 0
        for device in readyDevices {
            if let id = await applyDevice(device, client: client) {
                done.append(id)
                doneDevices.append(device)
            } else {
                failed += 1
            }
        }
        if mode == .klasse { markRoster(doneDevices) }

        await applyGroup(client: client, deviceIDs: done)

        if config.sendInventoryUpdate && !done.isEmpty {
            do {
                try await client.sendInventoryUpdate(deviceIDs: done)
                logLine("Inventar-Update an \(done.count) iPads gesendet.")
            } catch {
                logLine("⚠️ Inventar-Update nicht gesendet: \(error.localizedDescription)")
            }
        }
        await applyWallpapers(to: doneDevices)
        let skipped = devices.count - readyDevices.count
        logLine("— Fertig: \(done.count) iPads bearbeitet, \(failed) mit Fehler, \(skipped) übersprungen. —")
        logLine("Hinweis: Den neuen Namen zeigt ein iPad erst, wenn es online ist und den Befehl abgeholt hat.")
    }

    /// - Returns: die Jamf-ID, wenn Name und Attribute gesetzt wurden
    private func applyDevice(_ device: Device, client: JamfAPI) async -> String? {
        guard let jamf = device.jamf else { return nil }
        let name = newName(for: device)
        let student = mode == .klasse && config.setUserName ? device.student : nil
        let change = DeviceUpdate(name: name, enforceName: config.enforceName,
                                  assetTag: config.assetTag(device.context),
                                  attributes: attributeUpdates(for: device),
                                  realName: student?.fullName, username: student?.benutzer)
        update(device.id) { $0.status = .laeuft; $0.message = "" }
        do {
            try await client.updateDevice(id: jamf.id, update: change)
        } catch {
            update(device.id) { $0.status = .fehler; $0.message = error.localizedDescription }
            logLine("✗ Fach \(device.slot) (\(device.serial)): \(error.localizedDescription)")
            return nil
        }

        var note = ""
        if let managementID = jamf.managementID {
            do {
                try await client.sendDeviceName(managementID: managementID, name: name)
            } catch {
                note = " – Umbenennungsbefehl nicht gesendet"
                logLine("⚠️ Fach \(device.slot): Umbenennungsbefehl nicht gesendet (\(error.localizedDescription)). "
                        + "Jamf benennt das iPad trotzdem beim nächsten Kontakt um.")
            }
        }
        update(device.id) {
            $0.status = .fertig
            $0.message = name + note
            $0.jamf?.name = name
        }
        logLine("✓ " + summary(for: device))
        return jamf.id
    }

    func startRunLog(name: String? = nil) {
        do {
            runLog = try RunLogFile(koffer: name ?? config.trimmedKoffer)
        } catch {
            logLine("⚠️ Logdatei konnte nicht angelegt werden: \(error.localizedDescription)")
        }
    }

    func finishRunLog() {
        guard let file = runLog else { return }
        runLog = nil
        file.close()
        logLine("Logdatei: \(file.url.path)")
    }
}
