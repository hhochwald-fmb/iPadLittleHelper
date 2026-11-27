import Foundation

struct ValidationIssue: Hashable {
    enum Severity { case error, warning }
    let severity: Severity
    let text: String

    static func error(_ text: String) -> ValidationIssue { .init(severity: .error, text: text) }
    static func warning(_ text: String) -> ValidationIssue { .init(severity: .warning, text: text) }
}

/// Prüft vor dem Übernehmen, ob Konfiguration und Geräteliste stimmig sind.
struct Validator {
    let config: RunConfig
    let devices: [Device]
    /// Leer, solange nichts aus Jamf geladen wurde. Dann entfallen die Prüfungen gegen Jamf.
    let jamfAttributes: [JamfEA]
    /// Klassen-Modus: ist eine Schülerliste geladen?
    var hasRoster = false
    /// Jamf hat das Lesen der Extension Attributes verweigert (Recht fehlt)
    var attributesUnreadable = false

    func issues() -> [ValidationIssue] {
        basicIssues() + klasseIssues() + slotAndNameIssues() + attributeIssues() + groupIssues() + wallpaperIssues()
            + deviceWarnings()
    }

    /// Die Geräte, die tatsächlich bearbeitet würden
    private var relevantDevices: [Device] {
        devices.filter { $0.hasSerial && (config.mode == .koffer || $0.student != nil) }
    }

    var errors: [String] { issues().filter { $0.severity == .error }.map(\.text) }

    private func basicIssues() -> [ValidationIssue] {
        var result: [ValidationIssue] = []
        let usesKoffer = ([config.namePattern, config.groupNamePattern] + config.activeRules.map(\.valuePattern)
                          + (config.setAssetTag ? [config.assetTagPattern] : [])).contains { $0.contains("{koffer}") }
        if config.trimmedKoffer.isEmpty && (config.mode == .koffer || usesKoffer) {
            result.append(.error("Das Kofferkürzel fehlt."))
        }
        if config.namePattern.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(.error("Das Namensschema ist leer."))
        }
        if config.setAssetTag && config.assetTagPattern.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(.error("Das Asset-Tag-Schema ist leer."))
        }
        return result
    }

    private func klasseIssues() -> [ValidationIssue] {
        guard config.mode == .klasse else { return [] }
        var result: [ValidationIssue] = []
        if !hasRoster { result.append(.error("Es ist keine Schülerliste geladen.")) }
        if !Pattern.usesStudentPlaceholders(config.namePattern) {
            result.append(.warning("Das Namensschema enthält keinen Schülernamen ({vorname}, {nachname} oder {name})."))
        }
        let usesKlasse = ([config.namePattern, config.groupNamePattern] + config.activeRules.map(\.valuePattern))
            .contains { $0.contains("{klasse}") }
        let missingKlasse = relevantDevices.contains { ($0.student?.klasse ?? "").isEmpty } && config.trimmedKlasse.isEmpty
        if usesKlasse && missingKlasse { result.append(.error("Die Klasse fehlt (Feld „Klasse“ ausfüllen).")) }
        if config.groupMode != .keine && config.groupNamePattern.contains("{klasse}") && config.trimmedKlasse.isEmpty {
            result.append(.error("Für den Gruppennamen fehlt die Klasse (Feld „Klasse“ ausfüllen)."))
        }
        return result
    }

    private func slotAndNameIssues() -> [ValidationIssue] {
        var result: [ValidationIssue] = []
        let slots = devices.map(\.slot)
        let duplicates = Self.duplicates(slots)
        if !duplicates.isEmpty {
            let list = duplicates.sorted().map(String.init).joined(separator: ", ")
            result.append(.error("Fachnummer doppelt vergeben: \(list)"))
        }
        if slots.contains(where: { $0 <= 0 }) { result.append(.error("Fachnummer 0 ist nicht erlaubt.")) }

        let names = relevantDevices.map { config.name($0.context) }
        if names.contains(where: \.isEmpty) { result.append(.error("Das Namensschema ergibt einen leeren Namen.")) }
        let duplicateNames = Self.duplicates(names.filter { !$0.isEmpty })
        if !duplicateNames.isEmpty {
            result.append(.error("Das Namensschema erzeugt doppelte Namen: \(duplicateNames.sorted().joined(separator: ", "))"))
        }
        return result
    }

    private func attributeIssues() -> [ValidationIssue] {
        var result: [ValidationIssue] = []
        let ruleNames = config.activeRules.map(\.attributeName)
        for name in Self.duplicates(ruleNames).sorted() {
            result.append(.error("Das Attribut „\(name)“ ist mehrfach eingetragen."))
        }
        if attributesUnreadable && jamfAttributes.isEmpty && !config.activeRules.isEmpty {
            result.append(.error("Die Attribute sind noch unbekannt, weil dem Jamf-Zugang das Recht „Read Mobile Device "
                                 + "Extension Attributes“ fehlt. Erst iPads einlesen, dann übernimmt die App die Attribute "
                                 + "aus den iPad-Daten. Oder die Attribut-Zeilen entfernen."))
        }
        guard !jamfAttributes.isEmpty else { return result }

        for rule in config.activeRules {
            guard let attribute = jamfAttributes.first(where: { $0.name == rule.attributeName }) else {
                result.append(.error("Das Attribut „\(rule.attributeName)“ gibt es in Jamf nicht."))
                continue
            }
            let values = relevantDevices.map { config.render(rule.valuePattern, $0.context) }
            result += valueIssues(attribute: attribute, values: values)
        }
        return result
    }

    private func valueIssues(attribute: JamfEA, values: [String]) -> [ValidationIssue] {
        var result: [ValidationIssue] = []
        if attribute.isPopup {
            let invalid = Self.unique(values.filter { !$0.isEmpty && !attribute.popupChoices.contains($0) })
            if !invalid.isEmpty {
                let allowed = attribute.popupChoices.joined(separator: ", ")
                result.append(.error("Ungültiger Wert für „\(attribute.name)“: \(invalid.joined(separator: ", ")). Erlaubt: \(allowed)"))
            }
        }
        if attribute.dataType == .integer {
            let invalid = Self.unique(values.filter { !$0.isEmpty && Int($0) == nil })
            if !invalid.isEmpty {
                result.append(.error("„\(attribute.name)“ erwartet eine Zahl, nicht: \(invalid.joined(separator: ", "))"))
            }
        }
        return result
    }

    private func groupIssues() -> [ValidationIssue] {
        guard config.groupMode != .keine else { return [] }
        var result: [ValidationIssue] = []
        if config.groupName.isEmpty { result.append(.error("Der Gruppenname ist leer.")) }
        if Pattern.usesDevicePlaceholders(config.groupNamePattern) {
            result.append(.error("Im Gruppennamen sind nur {koffer}, {klasse} und fester Text erlaubt."))
        }
        guard config.groupMode == .smartGroup else { return result }

        let criterion = config.smartAttribute.trimmingCharacters(in: .whitespaces)
        if criterion.isEmpty {
            result.append(.error("Für die Smart Group fehlt das Kriterium."))
        } else if !jamfAttributes.isEmpty && !JamfCriteria.isBuiltIn(criterion)
                    && !jamfAttributes.contains(where: { $0.name == criterion }) {
            result.append(.error("Das Smart-Group-Kriterium „\(criterion)“ gibt es in Jamf nicht."))
        }
        if Pattern.usesDevicePlaceholders(config.smartValuePattern) {
            result.append(.error("Im Smart-Group-Wert sind nur {koffer}, {klasse} und fester Text erlaubt."))
        }
        let setByApp = config.activeRules.contains { $0.attributeName == criterion }
            || (criterion == JamfCriteria.assetTag && config.setAssetTag)
        if !criterion.isEmpty && !setByApp && !JamfCriteria.isBuiltIn(criterion) {
            result.append(.warning("Kein Attribut setzt „\(criterion)“. "
                                   + "Die iPads landen nur in der Smart Group, wenn es schon gesetzt ist."))
        }
        return result
    }

    private func deviceWarnings() -> [ValidationIssue] {
        var result: [ValidationIssue] = []
        let noSerial = devices.filter { !$0.hasSerial }
        if !noSerial.isEmpty {
            let slots = noSerial.map { String($0.slot) }.joined(separator: ", ")
            result.append(.warning("Fach \(slots): Seriennummer fehlt, wird übersprungen. iPad entsperren und dem Mac vertrauen."))
        }
        let notInJamf = devices.filter { $0.hasSerial && $0.jamf == nil }
        if !notInJamf.isEmpty {
            let slots = notInJamf.map { String($0.slot) }.joined(separator: ", ")
            result.append(.warning("Fach \(slots): nicht in Jamf, wird übersprungen."))
        }
        if config.mode == .klasse && hasRoster {
            let noStudent = devices.filter { $0.hasSerial && $0.student == nil }
            if !noStudent.isEmpty {
                let slots = noStudent.map { String($0.slot) }.joined(separator: ", ")
                result.append(.warning("Fach \(slots): kein Schüler zugeordnet, wird übersprungen."))
            }
        }
        return result
    }

    static func duplicates<T: Hashable>(_ items: [T]) -> Set<T> {
        var seen = Set<T>()
        var dup = Set<T>()
        for item in items where !seen.insert(item).inserted { dup.insert(item) }
        return dup
    }

    static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }
}

extension Validator {
    func wallpaperIssues() -> [ValidationIssue] {
        let wallpaper = config.wallpaper
        guard wallpaper.enabled else { return [] }
        var result: [ValidationIssue] = []
        let path = (wallpaper.imagePath as NSString).expandingTildeInPath
        if wallpaper.imagePath.trimmingCharacters(in: .whitespaces).isEmpty {
            result.append(.error("Für das Hintergrundbild ist kein Bild gewählt."))
        } else if !FileManager.default.isReadableFile(atPath: path) {
            result.append(.error("Das Bild für den Hintergrund gibt es nicht mehr: \(wallpaper.imagePath)"))
        }
        if config.mode == .koffer && Pattern.usesStudentPlaceholders(wallpaper.textPattern) {
            result.append(.warning("Der Bildtext nutzt Schüler-Platzhalter, die es nur im Klassen-Modus gibt."))
        }
        let unsupervised = devices.filter { $0.jamf?.supervised == false }.map { String($0.slot) }
        if !unsupervised.isEmpty {
            result.append(.warning("Nicht betreut, dort klappt das Hintergrundbild nicht: Fach "
                                   + unsupervised.joined(separator: ", ")))
        }
        return result
    }
}
