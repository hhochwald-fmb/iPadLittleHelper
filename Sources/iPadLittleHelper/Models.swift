import Foundation

/// Ein am Mac angeschlossenes iPad, wie es in der Tabelle steht
struct Device: Identifiable, Hashable {
    let id: String            // ECID aus cfgutil
    var serial: String
    var deviceName: String
    var locationID: Int?      // USB-Position im Koffer
    var slot: Int             // Fachnummer im Koffer
    var jamf: JamfDevice?
    /// Klassen-Modus: der Schüler, der dieses iPad bekommt
    var student: Student?
    var status: DeviceStatus = .neu
    var message: String = ""

    var hasSerial: Bool { !serial.isEmpty }
    var isReady: Bool { hasSerial && jamf != nil }
    var context: DeviceContext { DeviceContext(slot: slot, serial: serial, student: student) }
}

enum DeviceStatus: String {
    case neu = "–"
    case gesperrt = "Seriennummer fehlt"
    case gefunden = "in Jamf gefunden"
    case fehlt = "nicht in Jamf"
    case laeuft = "läuft …"
    case vorschau = "Vorschau ok"
    case fertig = "fertig"
    case fehler = "Fehler"
}

/// Ein Gerät, wie Jamf Pro es kennt
struct JamfDevice: Hashable, Sendable {
    let id: String
    var name: String
    let serial: String
    let managementID: String?
    let supervised: Bool?
    /// Aktivierungssperre laut Jamf (Abschnitt SECURITY)
    var activationLock: Bool?
    /// Modell laut Jamf, z. B. „iPad 6th generation (Wi-Fi)“
    var model: String?
    /// Extension Attributes am Gerät (kommen mit „Read Mobile Devices“, auch ohne Leserecht für die Attributliste)
    var attributes: [JamfAttributeValue] = []

    func value(of attribute: String) -> String? {
        attributes.first { $0.attribute.name == attribute }?.value
    }
}

/// Aktueller Wert eines Extension Attributes an einem iPad
struct JamfAttributeValue: Hashable, Sendable {
    let attribute: JamfEA
    let value: String
}

/// Ein Extension Attribute, das gesetzt werden soll
struct AttributeRule: Identifiable, Codable, Hashable {
    var id = UUID()
    var attributeName: String
    var valuePattern: String
}

enum GroupMode: String, CaseIterable, Identifiable, Codable {
    case keine = "Keine"
    case staticGroup = "Statisch"
    case smartGroup = "Smart"
    var id: String { rawValue }
}

struct JamfGroup: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isSmart: Bool
}

/// Extension Attribute aus Jamf, inklusive Typ und erlaubter Pop-up-Werte
struct JamfEA: Identifiable, Hashable, Sendable {
    enum DataType: String, Sendable {
        case string = "STRING"
        case integer = "INTEGER"
        case date = "DATE"
    }

    let id: String
    let name: String
    var dataType: DataType = .string
    var popupChoices: [String] = []

    var isPopup: Bool { !popupChoices.isEmpty }
}
