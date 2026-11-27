import Foundation

/// Vergibt Fachnummern: zuerst gemerkte USB-Positionen, dann die kleinsten freien Nummern in USB-Reihenfolge.
enum SlotAssigner {
    /// Sortiert nach USB-Position; Geräte ohne Position kommen ans Ende.
    static func sorted(_ devices: [ConnectedDevice]) -> [ConnectedDevice] {
        devices.sorted {
            ($0.locationID ?? Int.max, $0.serial, $0.ecid) < ($1.locationID ?? Int.max, $1.serial, $1.ecid)
        }
    }

    /// - Returns: ECID → Fachnummer
    static func assign(_ devices: [ConnectedDevice], remembered: [String: Int]) -> [String: Int] {
        let ordered = sorted(devices)
        var slots: [String: Int] = [:]
        var used = Set<Int>()

        for device in ordered {
            guard let loc = device.locationID, let slot = remembered[String(loc)], slot > 0,
                  !used.contains(slot) else { continue }
            slots[device.ecid] = slot
            used.insert(slot)
        }

        var next = 1
        for device in ordered where slots[device.ecid] == nil {
            while used.contains(next) { next += 1 }
            slots[device.ecid] = next
            used.insert(next)
        }
        return slots
    }

    /// Wie viele Geräte ihr Fach aus der gemerkten Zuordnung bekommen haben
    static func rememberedCount(_ devices: [ConnectedDevice], remembered: [String: Int]) -> Int {
        devices.filter { device in device.locationID.map { remembered[String($0)] != nil } ?? false }.count
    }
}
