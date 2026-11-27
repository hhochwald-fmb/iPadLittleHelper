import Foundation

/// Einzelne iPads oder ganze Modelle vom Lauf ausschließen, ohne den Koffer neu einzulesen
extension AppState {
    func isIncluded(_ device: Device) -> Bool { !excludedIDs.contains(device.id) }

    func setIncluded(_ included: Bool, for id: String) {
        if included { excludedIDs.remove(id) } else { excludedIDs.insert(id) }
    }

    /// Modelle der eingelesenen iPads mit Anzahl, z. B. für „alle iPad 8th generation ausschließen“
    var deviceModels: [(model: String, count: Int)] {
        let models = devices.compactMap { $0.jamf?.model }.filter { !$0.isEmpty }
        return Dictionary(grouping: models, by: { $0 }).map { ($0.key, $0.value.count) }
            .sorted { $0.model.localizedStandardCompare($1.model) == .orderedAscending }
    }

    func isModelIncluded(_ model: String) -> Bool {
        devices.filter { $0.jamf?.model == model }.contains(where: isIncluded)
    }

    func setModel(_ model: String, included: Bool) {
        for device in devices where device.jamf?.model == model {
            setIncluded(included, for: device.id)
        }
    }

    var excludedCount: Int { devices.filter { !isIncluded($0) }.count }
}
