import Foundation

/// Antwort von `GET /api/v1/auth`: wer angemeldet ist und welche Rechte der Zugang hat.
struct JamfAuthInfo: Equatable, Sendable {
    var username: String
    var authType: String
    var privilegeSet: String
    var accessLevel: String
    var privileges: Set<String>

    var isAdministrator: Bool { privilegeSet.uppercased() == "ADMINISTRATOR" }

    /// Rechte aller Sites und Kontogruppen zusammen
    static func parse(_ data: Data) throws -> JamfAuthInfo {
        let object = try JSON.object(data)
        let account = object["account"] as? [String: Any] ?? [:]
        var privileges = Set<String>()
        for list in (account["privilegesBySite"] as? [String: Any] ?? [:]).values {
            privileges.formUnion(list as? [String] ?? [])
        }
        for group in object["accountGroups"] as? [[String: Any]] ?? [] {
            privileges.formUnion(group["privileges"] as? [String] ?? [])
        }
        return JamfAuthInfo(username: JSON.string(account["username"]) ?? "",
                            authType: JSON.string(object["authenticationType"]) ?? "",
                            privilegeSet: JSON.string(account["privilegeSet"]) ?? "",
                            accessLevel: JSON.string(account["accessLevel"]) ?? "",
                            privileges: privileges)
    }
}

/// Ein Recht, das eine Funktion der App braucht, mit dem Namen, den Jamf in der Rechteliste zeigt.
struct RequiredPrivilege: Hashable, Sendable {
    let name: String
    let purpose: String

    static let all: [RequiredPrivilege] = [
        .init(name: "Read Mobile Devices", purpose: "iPads in Jamf finden"),
        .init(name: "Update Mobile Devices", purpose: "Name, Asset Tag und Attribute setzen"),
        .init(name: "Read Mobile Device Extension Attributes", purpose: "Attribute laden"),
        .init(name: "Send Mobile Device Set Device Name Command", purpose: "Namen aufs iPad schicken"),
        .init(name: "Send Inventory Requests to Mobile Devices", purpose: "Inventar aktualisieren"),
        .init(name: "View MDM command information in Jamf Pro API", purpose: "MDM-Befehle senden"),
        .init(name: "Read Static Mobile Device Groups", purpose: "Gruppen laden"),
        .init(name: "Create Static Mobile Device Groups", purpose: "statische Gruppe anlegen"),
        .init(name: "Update Static Mobile Device Groups", purpose: "iPads zur Gruppe hinzufügen"),
        .init(name: "Read Smart Mobile Device Groups", purpose: "Smart Groups laden"),
        .init(name: "Create Smart Mobile Device Groups", purpose: "Smart Group anlegen"),
        .init(name: "Assign Users to Mobile Devices", purpose: "Klassen-Modus: Schüler eintragen"),
        .init(name: "Delete Mobile Devices", purpose: "Aussortieren: iPads löschen")
    ]
}

/// Vergleich der vorhandenen mit den benötigten Rechten.
struct PrivilegeReport: Equatable, Sendable {
    struct Line: Hashable, Sendable {
        let privilege: RequiredPrivilege
        let granted: Bool
    }

    let info: JamfAuthInfo
    let lines: [Line]

    init(info: JamfAuthInfo, required: [RequiredPrivilege] = RequiredPrivilege.all) {
        self.info = info
        let have = Set(info.privileges.map(Self.normalize))
        lines = required.map { requirement in
            Line(privilege: requirement, granted: info.isAdministrator || have.contains(Self.normalize(requirement.name)))
        }
    }

    var missing: [RequiredPrivilege] { lines.filter { !$0.granted }.map(\.privilege) }

    /// Vorhandene Rechte rund um Mobilgeräte, falls Jamf die Namen anders schreibt als erwartet
    var relatedGranted: [String] {
        info.privileges.filter { $0.localizedCaseInsensitiveContains("Mobile Device") }.sorted()
    }

    var summary: String {
        if info.isAdministrator { return "Administrator – alle Rechte vorhanden." }
        if missing.isEmpty { return "Alle \(lines.count) benötigten Rechte vorhanden." }
        return "\(lines.count - missing.count) von \(lines.count) Rechten vorhanden, es fehlen: "
            + missing.map(\.name).joined(separator: ", ")
    }

    private static func normalize(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace }
    }
}
