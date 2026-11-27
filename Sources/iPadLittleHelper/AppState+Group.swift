import Foundation

extension AppState {
    func applyGroup(client: JamfAPI, deviceIDs: [String]) async {
        guard config.groupMode != .keine, !deviceIDs.isEmpty else { return }
        let groupName = config.groupName
        do {
            jamfGroups = try await client.groups()
            let existing = jamfGroups.first { $0.name == groupName }
            switch config.groupMode {
            case .keine:
                return
            case .staticGroup:
                try await applyStaticGroup(client: client, name: groupName, existing: existing, deviceIDs: deviceIDs)
            case .smartGroup:
                try await applySmartGroup(client: client, name: groupName, existing: existing)
            }
            jamfGroups = try await client.groups()
        } catch {
            logLine("✗ Gruppe „\(groupName)“: \(error.localizedDescription)")
        }
    }

    private func applyStaticGroup(client: JamfAPI, name: String, existing: JamfGroup?, deviceIDs: [String]) async throws {
        if let existing, existing.isSmart {
            logLine("⛔️ „\(name)“ ist eine Smart Group – iPads lassen sich dort nicht von Hand hinzufügen.")
            return
        }
        guard let existing else {
            let id = try await client.createStaticGroup(name: name, deviceIDs: deviceIDs)
            logLine("✓ Statische Gruppe „\(name)“ angelegt (ID \(id)) mit \(deviceIDs.count) iPads.")
            return
        }
        do {
            try await client.addToStaticGroup(groupID: existing.id, groupName: name, deviceIDs: deviceIDs)
            logLine("✓ \(deviceIDs.count) iPads in „\(name)“.")
        } catch {
            // Im Block abgelehnt (z. B. weil ein Gerät schon drin ist): einzeln versuchen
            logLine("Gruppe im Block nicht möglich (\(error.localizedDescription)) – versuche die iPads einzeln.")
            var added = 0
            for id in deviceIDs {
                do {
                    try await client.addToStaticGroup(groupID: existing.id, groupName: name, deviceIDs: [id])
                    added += 1
                } catch {
                    logLine("✗ Gruppe: Jamf-ID \(id) – \(error.localizedDescription)")
                }
            }
            logLine("\(added) von \(deviceIDs.count) iPads in „\(name)“.")
        }
    }

    private func applySmartGroup(client: JamfAPI, name: String, existing: JamfGroup?) async throws {
        if let existing {
            logLine(existing.isSmart
                    ? "Smart Group „\(name)“ gibt es schon und bleibt unverändert. Bitte in Jamf prüfen, ob ihr Kriterium "
                      + "zu „\(config.smartAttribute) ist \(config.smartValue)“ passt."
                    : "⚠️ „\(name)“ gibt es schon als statische Gruppe. Bitte einen anderen Namen wählen.")
            return
        }
        let criterion = config.smartAttribute.trimmingCharacters(in: .whitespaces)
        let id = try await client.createSmartGroup(name: name, criterion: criterion, value: config.smartValue)
        logLine("✓ Smart Group „\(name)“ angelegt (ID \(id)): \(criterion) ist „\(config.smartValue)“.")
    }
}
