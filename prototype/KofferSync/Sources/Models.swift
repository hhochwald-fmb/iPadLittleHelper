import SwiftUI

/// Ein am Configurator angeschlossenes iPad
struct Device: Identifiable, Hashable {
    let id: String            // ECID aus cfgutil
    var serial: String
    var deviceName: String
    var locationID: Int?      // USB-Position im Koffer
    var slot: Int             // Fachnummer im Koffer
    var jamfID: Int?
    var jamfName: String?
    var status: Status = .neu
    var message: String = ""

    enum Status: String {
        case neu = "–"
        case gefunden = "in Jamf gefunden"
        case fehlt = "nicht in Jamf"
        case laeuft = "läuft …"
        case vorschau = "Vorschau ok"
        case fertig = "fertig"
        case fehler = "Fehler"

        var symbol: String {
            switch self {
            case .neu: return "circle.dotted"
            case .gefunden: return "checkmark.circle"
            case .fehlt: return "questionmark.circle"
            case .laeuft: return "arrow.triangle.2.circlepath"
            case .vorschau: return "eye"
            case .fertig: return "checkmark.seal.fill"
            case .fehler: return "exclamationmark.triangle.fill"
            }
        }
        var color: Color {
            switch self {
            case .neu: return .secondary
            case .gefunden, .vorschau: return .blue
            case .fehlt: return .orange
            case .laeuft: return .secondary
            case .fertig: return .green
            case .fehler: return .red
            }
        }
    }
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

struct JamfGroup: Identifiable, Hashable {
    let id: Int
    let name: String
    let isSmart: Bool
}

struct JamfEA: Identifiable, Hashable {
    let id: Int
    let name: String
}

/// Platzhalter: {koffer}, {nr} (01, 02 …), {nr1} (1, 2 …), {serial}
enum Pattern {
    static func render(_ pattern: String, koffer: String, slot: Int, serial: String) -> String {
        pattern
            .replacingOccurrences(of: "{koffer}", with: koffer)
            .replacingOccurrences(of: "{nr}", with: String(format: "%02d", slot))
            .replacingOccurrences(of: "{nr1}", with: String(slot))
            .replacingOccurrences(of: "{serial}", with: serial)
            .trimmingCharacters(in: .whitespaces)
    }
}
