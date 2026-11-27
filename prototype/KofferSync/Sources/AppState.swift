import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    private let ud = UserDefaults.standard

    // MARK: Einstellungen (Jamf / cfgutil)
    @Published var jamfURL: String { didSet { ud.set(jamfURL, forKey: "jamfURL") } }
    @Published var clientID: String { didSet { ud.set(clientID, forKey: "clientID") } }
    @Published var clientSecret: String { didSet { Keychain.set(clientSecret, account: "clientSecret") } }
    @Published var cfgutilPath: String { didSet { ud.set(cfgutilPath, forKey: "cfgutilPath") } }

    // MARK: Koffer-Konfiguration
    @Published var koffer: String { didSet { ud.set(koffer, forKey: "koffer") } }
    @Published var namePattern: String { didSet { ud.set(namePattern, forKey: "namePattern") } }
    @Published var enforceName: Bool { didSet { ud.set(enforceName, forKey: "enforceName") } }
    @Published var setAssetTag: Bool { didSet { ud.set(setAssetTag, forKey: "setAssetTag") } }
    @Published var assetTagPattern: String { didSet { ud.set(assetTagPattern, forKey: "assetTagPattern") } }
    @Published var rules: [AttributeRule] { didSet { saveRules() } }
    @Published var groupMode: GroupMode { didSet { ud.set(groupMode.rawValue, forKey: "groupMode") } }
    @Published var groupNamePattern: String { didSet { ud.set(groupNamePattern, forKey: "groupNamePattern") } }
    @Published var smartAttribute: String { didSet { ud.set(smartAttribute, forKey: "smartAttribute") } }
    @Published var smartValuePattern: String { didSet { ud.set(smartValuePattern, forKey: "smartValuePattern") } }
    @Published var sendInventoryUpdate: Bool { didSet { ud.set(sendInventoryUpdate, forKey: "sendInventoryUpdate") } }
    @Published var dryRun: Bool { didSet { ud.set(dryRun, forKey: "dryRun") } }
    /// USB-Position (locationID) → Fachnummer
    @Published var slotMap: [String: Int] { didSet { ud.set(slotMap, forKey: "slotMap") } }

    // MARK: Laufzeit
    @Published var devices: [Device] = []
    @Published var jamfAttributes: [JamfEA] = []
    @Published var jamfGroups: [JamfGroup] = []
    @Published var log: [String] = []
    @Published var busy = false
    @Published var connectionInfo = ""

    init() {
        jamfURL = ud.string(forKey: "jamfURL") ?? ""
        clientID = ud.string(forKey: "clientID") ?? ""
        clientSecret = Keychain.get(account: "clientSecret")
        cfgutilPath = ud.string(forKey: "cfgutilPath") ?? ""
        koffer = ud.string(forKey: "koffer") ?? "Physik2"
        namePattern = ud.string(forKey: "namePattern") ?? "{koffer}-{nr}"
        enforceName = ud.object(forKey: "enforceName") as? Bool ?? true
        setAssetTag = ud.object(forKey: "setAssetTag") as? Bool ?? false
        assetTagPattern = ud.string(forKey: "assetTagPattern") ?? "{koffer}-{nr}"
        groupMode = GroupMode(rawValue: ud.string(forKey: "groupMode") ?? "") ?? .staticGroup
        groupNamePattern = ud.string(forKey: "groupNamePattern") ?? "Koffer {koffer}"
        smartAttribute = ud.string(forKey: "smartAttribute") ?? "Koffer"
        smartValuePattern = ud.string(forKey: "smartValuePattern") ?? "{koffer}"
        sendInventoryUpdate = ud.object(forKey: "sendInventoryUpdate") as? Bool ?? true
        dryRun = ud.object(forKey: "dryRun") as? Bool ?? true
        slotMap = (ud.dictionary(forKey: "slotMap") as? [String: Int]) ?? [:]
        if let data = ud.data(forKey: "rules"),
           let r = try? JSONDecoder().decode([AttributeRule].self, from: data) {
            rules = r
        } else {
            rules = [
                AttributeRule(attributeName: "Koffer", valuePattern: "{koffer}"),
                AttributeRule(attributeName: "Gerät", valuePattern: "{nr1}"),
            ]
        }
        logLine("KofferSync bereit. cfgutil: \(Cfgutil.path(custom: cfgutilPath) ?? "nicht gefunden")")
    }

    private func saveRules() {
        if let d = try? JSONEncoder().encode(rules) { ud.set(d, forKey: "rules") }
    }

    // MARK: Hilfen

    var sortedDevices: [Device] { devices.sorted { ($0.slot, $0.serial) < ($1.slot, $1.serial) } }
    var jamfReadyCount: Int { devices.filter { $0.jamfID != nil }.count }

    func newName(for d: Device) -> String {
        Pattern.render(namePattern, koffer: koffer, slot: d.slot, serial: d.serial)
    }

    func logLine(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("\(f.string(from: Date()))  \(s)")
    }

    private func update(_ id: String, _ change: (inout Device) -> Void) {
        if let i = devices.firstIndex(where: { $0.id == id }) { change(&devices[i]) }
    }

    func setSlot(_ slot: Int, for id: String) {
        update(id) { $0.slot = max(0, slot) }
    }

    private func makeClient() throws -> JamfClient {
        try JamfClient(url: jamfURL, clientID: clientID, clientSecret: clientSecret)
    }

    // MARK: Verbindung

    func testConnection() async {
        busy = true
        defer { busy = false }
        do {
            let c = try makeClient()
            let v = try await c.version()
            connectionInfo = "Verbunden – Jamf Pro \(v)"
            logLine(connectionInfo)
            try await loadLists(c)
        } catch {
            connectionInfo = "Fehler: \(error.localizedDescription)"
            logLine(connectionInfo)
        }
    }

    func reloadLists() async {
        busy = true
        defer { busy = false }
        do { try await loadLists(try makeClient()) } catch { logLine("Listen laden: \(error.localizedDescription)") }
    }

    private func loadLists(_ c: JamfClient) async throws {
        jamfAttributes = try await c.extensionAttributes()
        jamfGroups = try await c.groups()
        logLine("\(jamfAttributes.count) Extension Attributes und \(jamfGroups.count) Gerätegruppen geladen.")
    }

    // MARK: iPads einlesen

    func readDevices() async {
        busy = true
        defer { busy = false }
        do {
            let found = try await Cfgutil.connectedDevices(custom: cfgutilPath)
            guard !found.isEmpty else {
                devices = []
                logLine("Keine iPads gefunden. Sind sie angeschlossen, entsperrt und dem Mac vertraut?")
                return
            }
            let sorted = found.sorted {
                ($0.locationID ?? Int.max, $0.serial) < ($1.locationID ?? Int.max, $1.serial)
            }
            var slots: [String: Int] = [:]
            var used = Set<Int>()
            // 1. gemerkte Fächer
            for c in sorted {
                if let loc = c.locationID, let s = slotMap[String(loc)], !used.contains(s) {
                    slots[c.ecid] = s
                    used.insert(s)
                }
            }
            // 2. übrige der USB-Reihenfolge nach durchnummerieren
            var next = 1
            for c in sorted where slots[c.ecid] == nil {
                while used.contains(next) { next += 1 }
                slots[c.ecid] = next
                used.insert(next)
            }
            devices = sorted.map {
                Device(id: $0.ecid, serial: $0.serial, deviceName: $0.name,
                       locationID: $0.locationID, slot: slots[$0.ecid] ?? 0)
            }
            let known = sorted.filter { $0.locationID != nil && slotMap[String($0.locationID!)] != nil }.count
            logLine("\(devices.count) iPad(s) erkannt, \(known) davon mit gemerktem Fach.")
            if devices.contains(where: { $0.serial.isEmpty }) {
                logLine("⚠️ Bei manchen iPads fehlt die Seriennummer. Rohausgabe von cfgutil:\n\(Cfgutil.lastRaw.prefix(1500))")
            }
            if devices.contains(where: { $0.locationID == nil }) {
                logLine("Hinweis: cfgutil liefert keine USB-Position – Fächer bitte von Hand prüfen.")
            }
        } catch {
            logLine("Einlesen fehlgeschlagen: \(error.localizedDescription)")
            return
        }
        await lookupInJamf()
    }

    func lookup() async {
        busy = true
        defer { busy = false }
        await lookupInJamf()
    }

    private func lookupInJamf() async {
        let client: JamfClient
        do { client = try makeClient() } catch {
            logLine(error.localizedDescription)
            return
        }
        if jamfAttributes.isEmpty || jamfGroups.isEmpty { try? await loadLists(client) }
        var found = 0
        for d in devices where !d.serial.isEmpty {
            do {
                if let r = try await client.findDevice(serial: d.serial) {
                    found += 1
                    update(d.id) { $0.jamfID = r.id; $0.jamfName = r.name; $0.status = .gefunden; $0.message = "Jamf-Name: \(r.name)" }
                } else {
                    update(d.id) { $0.jamfID = nil; $0.status = .fehlt; $0.message = "Seriennummer nicht in Jamf – noch nicht eingeschrieben?" }
                }
            } catch {
                update(d.id) { $0.status = .fehler; $0.message = error.localizedDescription }
            }
        }
        logLine("Jamf: \(found) von \(devices.count) iPads gefunden.")
    }

    // MARK: Fächer merken

    func rememberSlots() {
        var n = 0
        for d in devices {
            if let loc = d.locationID { slotMap[String(loc)] = d.slot; n += 1 }
        }
        logLine("Fach-Zuordnung für \(n) USB-Positionen gespeichert. Gilt beim nächsten Einlesen automatisch.")
    }

    func forgetSlots() {
        slotMap = [:]
        logLine("Gespeicherte Fach-Zuordnung gelöscht.")
    }

    // MARK: Prüfen

    func validate() -> [String] {
        var problems: [String] = []
        if koffer.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("Kofferkürzel fehlt.") }
        let slots = devices.map(\.slot)
        let dupSlots = Set(slots.filter { s in slots.filter { $0 == s }.count > 1 })
        if !dupSlots.isEmpty { problems.append("Fachnummer doppelt: \(dupSlots.sorted().map(String.init).joined(separator: ", "))") }
        if slots.contains(0) { problems.append("Fachnummer 0 ist nicht erlaubt.") }
        let names = devices.map { newName(for: $0) }
        if Set(names).count != names.count { problems.append("Das Namensschema erzeugt doppelte Namen.") }
        if !jamfAttributes.isEmpty {
            let known = Set(jamfAttributes.map(\.name))
            for r in rules where !r.attributeName.isEmpty && !known.contains(r.attributeName) {
                problems.append("Attribut „\(r.attributeName)“ gibt es in Jamf nicht.")
            }
            if groupMode == .smartGroup && !known.contains(smartAttribute) {
                problems.append("Smart-Group-Kriterium „\(smartAttribute)“ gibt es in Jamf nicht.")
            }
        }
        return problems
    }

    // MARK: Übernehmen

    func apply() async {
        busy = true
        defer { busy = false }
        let problems = validate()
        guard problems.isEmpty else {
            problems.forEach { logLine("⛔️ \($0)") }
            return
        }
        let client: JamfClient
        do { client = try makeClient() } catch {
            logLine(error.localizedDescription)
            return
        }
        let preview = dryRun
        logLine(preview ? "— VORSCHAU (es wird nichts geändert) —" : "— Übernehme in Jamf —")

        var done: [Int] = []
        for d in sortedDevices {
            guard let jid = d.jamfID else {
                logLine("Fach \(d.slot) (\(d.serial)): übersprungen, nicht in Jamf.")
                continue
            }
            let name = newName(for: d)
            let tag = setAssetTag ? Pattern.render(assetTagPattern, koffer: koffer, slot: d.slot, serial: d.serial) : nil
            let attrs: [(id: Int?, name: String, value: String)] = rules
                .filter { !$0.attributeName.isEmpty }
                .map { r in
                    (id: jamfAttributes.first(where: { $0.name == r.attributeName })?.id,
                     name: r.attributeName,
                     value: Pattern.render(r.valuePattern, koffer: koffer, slot: d.slot, serial: d.serial))
                }
            let attrText = attrs.map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
            let summary = "Fach \(d.slot): \(d.serial) → „\(name)“" + (tag.map { ", Asset Tag \($0)" } ?? "") + (attrText.isEmpty ? "" : ", \(attrText)")

            if preview {
                logLine("[Vorschau] " + summary)
                update(d.id) { $0.status = .vorschau; $0.message = attrText.isEmpty ? name : attrText }
                done.append(jid)
                continue
            }

            update(d.id) { $0.status = .laeuft; $0.message = "" }
            do {
                if tag != nil || !attrs.isEmpty {
                    try await client.updateInventory(id: jid, assetTag: tag, attributes: attrs)
                }
                try await client.setName(id: jid, name: name, enforce: enforceName)
                do {
                    try await client.sendDeviceName(id: jid, name: name)
                } catch {
                    logLine("Hinweis Fach \(d.slot): Umbenennungsbefehl nicht gesendet (\(error.localizedDescription)) – „Name erzwingen“ erledigt das beim nächsten Inventar.")
                }
                done.append(jid)
                update(d.id) { $0.status = .fertig; $0.message = name; $0.jamfName = name }
                logLine("✓ " + summary)
            } catch {
                update(d.id) { $0.status = .fehler; $0.message = error.localizedDescription }
                logLine("✗ Fach \(d.slot): \(error.localizedDescription)")
            }
        }

        await handleGroup(client: client, deviceIDs: done, preview: preview)

        if !preview && sendInventoryUpdate && !done.isEmpty {
            for id in done { try? await client.sendUpdateInventory(id: id) }
            logLine("Inventar-Aktualisierung an \(done.count) iPads gesendet.")
        }
        logLine(preview ? "— Vorschau fertig. „Nur Vorschau“ ausschalten, um zu übernehmen. —" : "— Fertig: \(done.count) iPads bearbeitet. —")
    }

    private func handleGroup(client: JamfClient, deviceIDs: [Int], preview: Bool) async {
        guard groupMode != .keine, !deviceIDs.isEmpty else { return }
        let groupName = Pattern.render(groupNamePattern, koffer: koffer, slot: 0, serial: "")
        guard !groupName.isEmpty else {
            logLine("⛔️ Gruppenname ist leer.")
            return
        }
        do {
            jamfGroups = try await client.groups()
            let existing = jamfGroups.first { $0.name == groupName }

            switch groupMode {
            case .keine:
                return

            case .staticGroup:
                if let e = existing, e.isSmart {
                    logLine("⛔️ „\(groupName)“ ist eine Smart Group – statisch hinzufügen geht nicht.")
                    return
                }
                if preview {
                    logLine("[Vorschau] \(existing == nil ? "Lege statische Gruppe an" : "Ergänze statische Gruppe"): „\(groupName)“ (+\(deviceIDs.count) iPads)")
                    return
                }
                let gid: Int
                if let e = existing { gid = e.id } else {
                    gid = try await client.createStaticGroup(name: groupName)
                    logLine("Statische Gruppe „\(groupName)“ angelegt (ID \(gid)).")
                }
                do {
                    try await client.addToStaticGroup(groupID: gid, deviceIDs: deviceIDs)
                } catch {
                    // Fallback: einzeln hinzufügen (z. B. wenn ein Gerät schon drin ist)
                    for id in deviceIDs {
                        do { try await client.addToStaticGroup(groupID: gid, deviceIDs: [id]) } catch {
                            logLine("Gruppe: Gerät \(id) – \(error.localizedDescription)")
                        }
                    }
                }
                logLine("✓ \(deviceIDs.count) iPads in „\(groupName)“.")

            case .smartGroup:
                let value = Pattern.render(smartValuePattern, koffer: koffer, slot: 0, serial: "")
                if let e = existing {
                    logLine(e.isSmart
                            ? "Smart Group „\(groupName)“ existiert bereits – die iPads landen über das Attribut automatisch darin."
                            : "⚠️ „\(groupName)“ existiert bereits als statische Gruppe.")
                    return
                }
                if preview {
                    logLine("[Vorschau] Lege Smart Group „\(groupName)“ an: \(smartAttribute) ist „\(value)“")
                    return
                }
                let gid = try await client.createSmartGroup(name: groupName, attribute: smartAttribute, value: value)
                logLine("✓ Smart Group „\(groupName)“ angelegt (ID \(gid)): \(smartAttribute) ist „\(value)“.")
            }
            jamfGroups = try await client.groups()
        } catch {
            logLine("✗ Gruppe: \(error.localizedDescription)")
        }
    }

    // MARK: Export

    func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Koffer-\(koffer).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var csv = "Fach;Seriennummer;Name;Koffer;Jamf-ID\n"
        for d in sortedDevices {
            csv += "\(d.slot);\(d.serial);\(newName(for: d));\(koffer);\(d.jamfID.map(String.init) ?? "")\n"
        }
        do {
            try ("\u{FEFF}" + csv).write(to: url, atomically: true, encoding: .utf8)
            logLine("CSV gespeichert: \(url.path)")
        } catch {
            logLine("CSV-Export fehlgeschlagen: \(error.localizedDescription)")
        }
    }
}
