import Foundation

/// Platzhalter: {koffer}, {nr} (01, 02 …), {nr1} (1, 2 …), {serial},
/// im Klassen-Modus zusätzlich {vorname}, {nachname}, {name}, {klasse}, {benutzer}
enum Pattern {
    static let devicePlaceholders = ["{nr}", "{nr1}", "{serial}", "{vorname}", "{nachname}", "{name}", "{benutzer}"]
    static let studentPlaceholders = ["{vorname}", "{nachname}", "{name}", "{benutzer}"]

    static func render(_ pattern: String, values: [String: String]) -> String {
        var result = pattern
        for (key, value) in values {
            result = result.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return result
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func render(_ pattern: String, koffer: String, slot: Int, serial: String) -> String {
        render(pattern, values: DeviceContext(slot: slot, serial: serial).values(koffer: koffer, klasse: ""))
    }

    /// true, wenn das Schema gerätebezogene Platzhalter enthält (für Gruppennamen nicht erlaubt)
    static func usesDevicePlaceholders(_ pattern: String) -> Bool {
        devicePlaceholders.contains { pattern.contains($0) }
    }

    static func usesStudentPlaceholders(_ pattern: String) -> Bool {
        studentPlaceholders.contains { pattern.contains($0) }
    }
}

/// Alles, was für ein einzelnes iPad in die Platzhalter eingesetzt wird
struct DeviceContext {
    var slot: Int
    var serial: String
    var student: Student?

    func values(koffer: String, klasse: String) -> [String: String] {
        let studentKlasse = student?.klasse.trimmingCharacters(in: .whitespaces) ?? ""
        return [
            "koffer": koffer.trimmingCharacters(in: .whitespaces),
            "nr": String(format: "%02d", slot),
            "nr1": String(slot),
            "serial": serial,
            "vorname": student?.vorname ?? "",
            "nachname": student?.nachname ?? "",
            "name": student?.fullName ?? "",
            "benutzer": student?.benutzer ?? "",
            "klasse": studentKlasse.isEmpty ? klasse.trimmingCharacters(in: .whitespaces) : studentKlasse
        ]
    }
}

/// Ein Attributwert, der für ein bestimmtes Gerät gesetzt wird
struct AttributeValue: Hashable {
    let name: String
    let value: String
}

/// Eingebaute Jamf-Kriterien für Smart Groups (zusätzlich zu den Extension Attributes)
enum JamfCriteria {
    static let assetTag = "Asset Tag"
    static let builtIn = [assetTag, "Display Name", "Serial Number", "Full Name", "Username", "Model"]

    static func isBuiltIn(_ name: String) -> Bool { builtIn.contains(name) }
}

enum RunMode: String, CaseIterable, Identifiable, Codable {
    case koffer = "Koffer"
    case klasse = "Klasse"
    case aussortieren = "Aussortieren"
    var id: String { rawValue }
}

/// Alles, was ein Lauf braucht. Wird als JSON gespeichert und lässt sich exportieren.
struct RunConfig: Equatable {
    var mode = RunMode.koffer
    var koffer = "Physik2"
    var klasse = ""
    var namePattern = "{koffer}-{nr}"
    var enforceName = true
    var setAssetTag = false
    var assetTagPattern = "{koffer}-{nr}"
    var rules = [
        AttributeRule(attributeName: "Koffer", valuePattern: "{koffer}"),
        AttributeRule(attributeName: "Gerät", valuePattern: "{nr1}")
    ]
    var groupMode = GroupMode.staticGroup
    var groupNamePattern = "Koffer {koffer}"
    var smartAttribute = "Koffer"
    var smartValuePattern = "{koffer}"
    var sendInventoryUpdate = true
    /// Klassen-Modus: Schüler in Jamf unter „Benutzer und Standort“ eintragen
    var setUserName = false
    var wallpaper = WallpaperConfig()

    /// Voreinstellung für den Klassen-Modus: iPads nach Schülern benennen
    static var klasseDefault: RunConfig {
        var config = RunConfig()
        config.mode = .klasse
        config.namePattern = "iPad {vorname} {nachname}"
        config.setAssetTag = true
        config.assetTagPattern = "{klasse}"
        config.rules = [
            AttributeRule(attributeName: "Koffer", valuePattern: "{koffer}"),
            AttributeRule(attributeName: "Gerät", valuePattern: "{nr1}")
        ]
        config.groupMode = .staticGroup
        config.groupNamePattern = "Klasse {klasse}"
        config.smartAttribute = JamfCriteria.assetTag
        config.smartValuePattern = "{klasse}"
        config.setUserName = true
        return config
    }

    var trimmedKoffer: String { koffer.trimmingCharacters(in: .whitespaces) }
    var trimmedKlasse: String { klasse.trimmingCharacters(in: .whitespaces) }

    func render(_ pattern: String, _ context: DeviceContext) -> String {
        Pattern.render(pattern, values: context.values(koffer: koffer, klasse: klasse))
    }

    func name(_ context: DeviceContext) -> String { render(namePattern, context) }

    func name(slot: Int, serial: String) -> String { name(DeviceContext(slot: slot, serial: serial)) }

    func assetTag(_ context: DeviceContext) -> String? {
        setAssetTag ? render(assetTagPattern, context) : nil
    }

    var activeRules: [AttributeRule] {
        rules.filter { !$0.attributeName.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    func attributes(_ context: DeviceContext) -> [AttributeValue] {
        activeRules.map { AttributeValue(name: $0.attributeName, value: render($0.valuePattern, context)) }
    }

    func attributes(slot: Int, serial: String) -> [AttributeValue] {
        attributes(DeviceContext(slot: slot, serial: serial))
    }

    private var groupContext: DeviceContext { DeviceContext(slot: 0, serial: "") }
    var groupName: String { render(groupNamePattern, groupContext) }
    var smartValue: String { render(smartValuePattern, groupContext) }
}

extension RunConfig: Codable {
    enum CodingKeys: String, CodingKey {
        case mode, koffer, klasse, namePattern, enforceName, setAssetTag, assetTagPattern, rules
        case groupMode, groupNamePattern, smartAttribute, smartValuePattern, sendInventoryUpdate, setUserName
        case wallpaper
    }

    /// Fehlende Felder (z. B. aus älteren Versionen) bekommen den Standardwert.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try container.decodeIfPresent(RunMode.self, forKey: .mode) ?? .koffer
        var config = mode == .klasse ? RunConfig.klasseDefault : RunConfig()
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<RunConfig, T>) throws {
            if let value = try container.decodeIfPresent(T.self, forKey: key) { config[keyPath: path] = value }
        }
        try read(.koffer, \.koffer)
        try read(.klasse, \.klasse)
        try read(.namePattern, \.namePattern)
        try read(.enforceName, \.enforceName)
        try read(.setAssetTag, \.setAssetTag)
        try read(.assetTagPattern, \.assetTagPattern)
        try read(.rules, \.rules)
        try read(.groupMode, \.groupMode)
        try read(.groupNamePattern, \.groupNamePattern)
        try read(.smartAttribute, \.smartAttribute)
        try read(.smartValuePattern, \.smartValuePattern)
        try read(.sendInventoryUpdate, \.sendInventoryUpdate)
        try read(.setUserName, \.setUserName)
        try read(.wallpaper, \.wallpaper)
        self = config
    }
}
