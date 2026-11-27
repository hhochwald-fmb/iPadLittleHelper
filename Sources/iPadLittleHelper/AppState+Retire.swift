import Foundation

/// Alte iPads aussortieren: optional über USB zurücksetzen, dann aus Jamf löschen.
extension AppState {
    var retirePlan: RetirePlan { RetirePlan(devices: devices, erase: retireErase, excluded: excludedIDs) }

    /// Text für den Bestätigungsdialog
    var retireSummary: String {
        let plan = retirePlan
        var lines: [String] = []
        if plan.eraseCount > 0 {
            lines.append("\(plan.eraseCount) iPads werden über USB zurückgesetzt – alle Inhalte und Einstellungen werden gelöscht.")
        }
        if plan.deleteCount > 0 { lines.append("\(plan.deleteCount) iPads werden aus Jamf gelöscht.") }
        if !plan.skipped.isEmpty { lines.append("\(plan.skipped.count) iPads werden übersprungen (siehe Tabelle).") }
        lines.append("Das lässt sich nicht rückgängig machen.")
        return lines.joined(separator: "\n")
    }

    func retire() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }

        let plan = retirePlan
        guard !plan.active.isEmpty else {
            logLine("Nichts zu tun: kein iPad kann aussortiert werden.")
            plan.skipped.forEach { logLine("Fach \($0.device.slot): \($0.actionText)") }
            return
        }
        if dryRun {
            previewRetire(plan)
        } else {
            await runRetire(plan)
        }
    }

    private func previewRetire(_ plan: RetirePlan) {
        logLine("— VORSCHAU Aussortieren (es wird nichts gelöscht) —")
        for item in plan.items {
            let name = item.device.jamf?.name ?? item.device.deviceName
            logLine("[Vorschau] Fach \(item.device.slot): \(item.device.serial) „\(name)“ \(item.actionText)")
            if !item.isSkipped {
                update(item.device.id) { $0.status = .vorschau; $0.message = item.actionText }
            }
        }
        logRetireHints()
        logLine("— Vorschau fertig. „Nur Vorschau“ ausschalten, um wirklich auszusortieren. —")
    }

    private func logRetireHints() {
        logLine("Hinweis: iPads aus Apple School Manager vorher dort freigeben bzw. aus der automatischen "
                + "Registrierung nehmen, sonst melden sie sich nach dem Zurücksetzen wieder bei Jamf an.")
    }

    private func runRetire(_ plan: RetirePlan) async {
        let client: JamfAPI?
        if plan.deleteCount > 0 {
            do { client = try makeClient() } catch {
                logLine(error.localizedDescription)
                return
            }
        } else {
            client = nil
        }
        startRunLog(name: "Aussortieren")
        defer { finishRunLog() }
        logLine("— Aussortieren: \(plan.eraseCount) zurücksetzen, \(plan.deleteCount) aus Jamf löschen —")
        if client != nil { logLine("Jamf: \(jamfURL) – angemeldet als \(loginDescription)") }
        writeRetireList(plan)

        let erased = await eraseDevices(plan)
        var deleted = 0
        var failed = 0
        for item in plan.active {
            if item.erase && !erased.contains(item.device.id) {
                failed += 1
                continue
            }
            if item.delete, let client, let jamf = item.device.jamf {
                if await deleteFromJamf(item, jamf: jamf, client: client) { deleted += 1 } else { failed += 1 }
            } else {
                update(item.device.id) { $0.status = .fertig; $0.message = "zurückgesetzt" }
            }
        }
        logLine("— Fertig: \(erased.count) zurückgesetzt, \(deleted) aus Jamf gelöscht, \(failed) mit Fehler, "
                + "\(plan.skipped.count) übersprungen. —")
        logRetireHints()
    }

    /// - Returns: die Geräte-IDs (ECIDs), die erfolgreich zurückgesetzt wurden
    private func eraseDevices(_ plan: RetirePlan) async -> Set<String> {
        let ecids = plan.active.filter(\.erase).map(\.device.id)
        guard !ecids.isEmpty else { return [] }
        logLine("Setze \(ecids.count) iPads über USB zurück … das kann einige Minuten dauern.")
        ecids.forEach { id in update(id) { $0.status = .laeuft; $0.message = "wird zurückgesetzt …" } }
        do {
            let result = try await eraseConnected(cfgutilPath, ecids)
            for id in ecids {
                if let error = result.errors[id] {
                    update(id) { $0.status = .fehler; $0.message = "Zurücksetzen fehlgeschlagen: \(error)" }
                    logLine("✗ Fach \(slot(of: id)): Zurücksetzen fehlgeschlagen (\(error)) – bleibt in Jamf.")
                } else {
                    logLine("✓ Fach \(slot(of: id)): zurückgesetzt.")
                }
            }
            if !result.errors.isEmpty { logLine("Rohausgabe von cfgutil:\n\(result.raw.prefix(2000))") }
            return result.erased
        } catch {
            ecids.forEach { id in update(id) { $0.status = .fehler; $0.message = error.localizedDescription } }
            logLine("✗ Zurücksetzen fehlgeschlagen: \(error.localizedDescription). Es wird nichts aus Jamf gelöscht.")
            return []
        }
    }

    private func deleteFromJamf(_ item: RetirePlan.Item, jamf: JamfDevice, client: JamfAPI) async -> Bool {
        do {
            try await client.deleteDevice(id: jamf.id)
            let text = item.erase ? "zurückgesetzt und aus Jamf gelöscht" : "aus Jamf gelöscht"
            update(item.device.id) { $0.status = .fertig; $0.message = text }
            logLine("✓ Fach \(item.device.slot): \(item.device.serial) „\(jamf.name)“ (Jamf-ID \(jamf.id)) \(text).")
            return true
        } catch {
            update(item.device.id) { $0.status = .fehler; $0.message = error.localizedDescription }
            logLine("✗ Fach \(item.device.slot): Löschen in Jamf fehlgeschlagen – \(error.localizedDescription)")
            return false
        }
    }

    private func slot(of deviceID: String) -> Int {
        devices.first { $0.id == deviceID }?.slot ?? 0
    }

    /// Hält vor dem Löschen fest, welche iPads aussortiert werden (für Inventar und Nachfragen).
    private func writeRetireList(_ plan: RetirePlan) {
        var csv = "Fach;Seriennummer;Name in Jamf;Jamf-ID;Zurückgesetzt;Aus Jamf gelöscht\r\n"
        for item in plan.active {
            let fields = [String(item.device.slot), item.device.serial, item.device.jamf?.name ?? item.device.deviceName,
                          item.device.jamf?.id ?? "", item.erase ? "ja" : "nein", item.delete ? "ja" : "nein"]
            csv += fields.map(Self.csvField).joined(separator: ";") + "\r\n"
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = RunLogFile.directory.appendingPathComponent("\(stamp.string(from: Date()))_Aussortiert.csv")
        do {
            try FileManager.default.createDirectory(at: RunLogFile.directory, withIntermediateDirectories: true)
            try ("\u{FEFF}" + csv).write(to: url, atomically: true, encoding: .utf8)
            logLine("Liste der aussortierten iPads: \(url.path)")
        } catch {
            logLine("⚠️ Liste der aussortierten iPads nicht gespeichert: \(error.localizedDescription)")
        }
    }
}
