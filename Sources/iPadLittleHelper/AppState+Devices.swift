import Foundation

extension AppState {
    // MARK: iPads einlesen

    func readDevices() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        guard await loadConnectedDevices() else { return }
        if mode == .klasse { assignStudents() }
        await lookupInJamf()
    }

    /// - Returns: true, wenn Geräte gefunden wurden
    private func loadConnectedDevices() async -> Bool {
        let result: CfgutilService.ReadResult
        do {
            result = try await readConnected(cfgutilPath)
        } catch {
            logLine("Einlesen fehlgeschlagen: \(error.localizedDescription)")
            return false
        }
        result.warnings.forEach { logLine("⚠️ \($0)") }
        guard !result.devices.isEmpty else {
            devices = []
            logLine("Keine iPads gefunden. Sind sie angeschlossen, entsperrt und dem Mac vertraut?")
            return false
        }

        let slots = SlotAssigner.assign(result.devices, remembered: slotMap)
        devices = SlotAssigner.sorted(result.devices).map { connected in
            var device = Device(id: connected.ecid, serial: connected.serial, deviceName: connected.name,
                                locationID: connected.locationID, slot: slots[connected.ecid] ?? 0)
            if !device.hasSerial {
                device.status = .gesperrt
                device.message = connected.error.map { "iPad entsperren und dem Mac vertrauen (\($0))" }
                    ?? "iPad entsperren und dem Mac vertrauen"
            }
            return device
        }
        .sorted { $0.slot < $1.slot }

        let remembered = SlotAssigner.rememberedCount(result.devices, remembered: slotMap)
        logLine("\(devices.count) iPad(s) erkannt, \(remembered) davon mit gemerktem Fach.")
        logDeviceHints(result)
        return true
    }

    private func logDeviceHints(_ result: CfgutilService.ReadResult) {
        let locked = devices.filter { !$0.hasSerial }
        if !locked.isEmpty {
            logLine("⚠️ \(locked.count) iPad(s) ohne Seriennummer – entsperren und dem Mac vertrauen, dann neu einlesen.")
            logLine("Rohausgabe von cfgutil:\n\(result.raw.prefix(2000))")
        } else if !result.warnings.isEmpty {
            logLine("Rohausgabe von cfgutil:\n\(result.raw.prefix(2000))")
        }
        if devices.contains(where: { $0.locationID == nil }) {
            logLine("Hinweis: cfgutil liefert nicht für alle iPads eine USB-Position – Fächer bitte von Hand prüfen.")
        }
    }

    func lookup() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await lookupInJamf()
    }

    func lookupInJamf() async {
        let client: JamfAPI
        do { client = try makeClient() } catch {
            logLine(error.localizedDescription)
            return
        }
        if (jamfAttributes.isEmpty && !attributesUnreadable) || jamfGroups.isEmpty {
            do { try await loadLists(client) } catch { logLine("Listen aus Jamf laden: \(error.localizedDescription)") }
        }
        var found = 0
        for device in devices where device.hasSerial {
            do {
                if let jamf = try await client.findDevice(serial: device.serial) {
                    found += 1
                    update(device.id) {
                        $0.jamf = jamf
                        $0.status = .gefunden
                        $0.message = jamf.supervised == false
                            ? "Jamf: \(jamf.name) – nicht betreut, Umbenennen klappt evtl. nicht"
                            : "Jamf: \(jamf.name)"
                    }
                } else {
                    update(device.id) {
                        $0.jamf = nil
                        $0.status = .fehlt
                        $0.message = "nicht in Jamf – noch nicht eingeschrieben?"
                    }
                }
            } catch {
                update(device.id) { $0.status = .fehler; $0.message = error.localizedDescription }
            }
        }
        logLine("Jamf: \(found) von \(devices.filter(\.hasSerial).count) iPads gefunden.")
        adoptAttributesFromDevices()
    }

    /// Ohne Leserecht für die Attributliste: Namen, IDs und Typen aus den iPad-Daten übernehmen
    func adoptAttributesFromDevices() {
        guard attributesUnreadable && jamfAttributes.isEmpty else { return }
        var seen = Set<String>()
        let found = devices.compactMap(\.jamf).flatMap(\.attributes).map(\.attribute)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard !found.isEmpty else { return }
        jamfAttributes = found
        logLine("\(found.count) Extension Attributes aus den iPad-Daten übernommen. "
                + "Pop-up-Auswahlwerte sind so nicht bekannt, Werte bitte genau wie in Jamf schreiben.")
    }

    /// Aktuelle Attributwerte in Jamf: zuerst die eingetragenen Attribute (auch leer), dann alle übrigen mit Wert
    func currentAttributes(of device: Device) -> String {
        guard let jamf = device.jamf else { return "" }
        let names = Set(config.activeRules.map(\.attributeName))
        let shown = jamf.attributes.filter { names.contains($0.attribute.name) }
            + jamf.attributes.filter { !names.contains($0.attribute.name) && !$0.value.isEmpty }
        return shown.map { "\($0.attribute.name): \($0.value.isEmpty ? "–" : $0.value)" }.joined(separator: " · ")
    }

    // MARK: Fächer

    func setSlot(_ slot: Int, for id: String) {
        update(id) { $0.slot = max(0, slot) }
    }

    func sortBySlot() {
        devices.sort { $0.slot < $1.slot }
    }

    func rememberSlots() {
        var count = 0
        for device in devices {
            guard let loc = device.locationID else { continue }
            slotMap[String(loc)] = device.slot
            count += 1
        }
        logLine("Fach-Zuordnung für \(count) USB-Positionen gespeichert. Gilt ab dem nächsten Einlesen für jeden Koffer.")
    }

    func forgetSlots() {
        slotMap = [:]
        logLine("Gemerkte Fach-Zuordnung gelöscht.")
    }

    // MARK: Automatisch neu einlesen

    func updatePolling() {
        pollingTask?.cancel()
        pollingTask = nil
        guard autoRefresh else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.pollOnce()
            }
        }
    }

    private func pollOnce() async {
        guard !busy else { return }
        guard let ecids = try? await CfgutilService.connectedECIDs(custom: cfgutilPath) else { return }
        guard !busy, ecids != Set(devices.map(\.id)) else { return }
        logLine("Angeschlossene iPads haben sich geändert – lese neu ein.")
        await readDevices()
    }
}
