import Foundation

/// Plant für jedes angeschlossene iPad, was beim Aussortieren passiert.
struct RetirePlan {
    struct Item: Identifiable {
        let device: Device
        let erase: Bool
        let delete: Bool
        /// Grund, warum das iPad übersprungen wird
        let skipReason: String?

        var id: String { device.id }
        var isSkipped: Bool { skipReason != nil }

        var actionText: String {
            if let skipReason { return "übersprungen – \(skipReason)" }
            switch (erase, delete) {
            case (true, true): return "wird zurückgesetzt und aus Jamf gelöscht"
            case (true, false): return "wird zurückgesetzt (nicht in Jamf)"
            default: return "wird aus Jamf gelöscht"
            }
        }
    }

    let items: [Item]

    init(devices: [Device], erase: Bool, excluded: Set<String> = []) {
        items = devices.sorted { $0.slot < $1.slot }.map { device in
            if excluded.contains(device.id) {
                return Item(device: device, erase: false, delete: false, skipReason: "von Hand ausgeschlossen")
            }
            if !device.hasSerial {
                return Item(device: device, erase: false, delete: false,
                            skipReason: "Seriennummer fehlt, iPad entsperren und dem Mac vertrauen")
            }
            if device.jamf?.activationLock == true {
                return Item(device: device, erase: false, delete: false,
                            skipReason: "Aktivierungssperre aktiv, erst in Jamf aufheben")
            }
            let delete = device.jamf != nil
            if !erase && !delete {
                return Item(device: device, erase: false, delete: false, skipReason: "nicht in Jamf")
            }
            return Item(device: device, erase: erase, delete: delete, skipReason: nil)
        }
    }

    var active: [Item] { items.filter { !$0.isSkipped } }
    var skipped: [Item] { items.filter(\.isSkipped) }
    var eraseCount: Int { active.filter(\.erase).count }
    var deleteCount: Int { active.filter(\.delete).count }
}
