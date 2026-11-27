import Foundation
import SwiftUI

typealias JamfClientFactory = (_ url: String, _ credentials: JamfCredentials) throws -> JamfAPI
typealias DeviceReader = (_ cfgutilPath: String) async throws -> CfgutilService.ReadResult
typealias WallpaperSetter = (_ cfgutilPath: String, _ ecid: String, _ image: URL, _ screen: WallpaperScreen,
                             _ identity: SupervisionIdentity?) async throws -> Void
typealias DeviceEraser = (_ cfgutilPath: String, _ ecids: [String]) async throws -> CfgutilService.EraseResult

@MainActor
final class AppState: ObservableObject {
    enum Key {
        static let jamfURL = "jamfURL"
        static let clientID = "clientID"
        static let cfgutilPath = "cfgutilPath"
        static let config = "runConfig"
        static let klasseConfig = "klasseConfig"
        static let mode = "runMode"
        static let rosterPath = "rosterPath"
        static let dryRun = "dryRun"
        static let autoRefresh = "autoRefresh"
        static let slotMap = "slotMap"
        static let secretAccount = "clientSecret"
        static let passwordAccount = "jamfPassword"
        static let authMethod = "authMethod"
        static let username = "jamfUsername"
        static let supervisionCertificate = "supervisionCertificate"
        static let supervisionKey = "supervisionKey"
    }

    let defaults: UserDefaults
    let secrets: SecretStore
    let makeJamf: JamfClientFactory
    let readConnected: DeviceReader
    let eraseConnected: DeviceEraser
    let setWallpaper: WallpaperSetter

    // MARK: Einstellungen
    @Published var jamfURL: String { didSet { defaults.set(jamfURL, forKey: Key.jamfURL) } }
    @Published var clientID: String { didSet { defaults.set(clientID, forKey: Key.clientID) } }
    /// Wird erst mit `saveSecret()` in den Schlüsselbund geschrieben, nicht bei jedem Tastendruck.
    @Published var clientSecret: String
    @Published var authMethod: AuthMethod { didSet { defaults.set(authMethod.rawValue, forKey: Key.authMethod) } }
    @Published var username: String { didSet { defaults.set(username, forKey: Key.username) } }
    /// Passwort des lokalen Jamf-Kontos, liegt wie das Secret im Schlüsselbund
    @Published var password: String
    @Published var cfgutilPath: String { didSet { defaults.set(cfgutilPath, forKey: Key.cfgutilPath) } }
    /// Optional: Betreuungsidentität für cfgutil (DER-Zertifikat und -Schlüssel)
    @Published var supervisionCertificate: String {
        didSet { defaults.set(supervisionCertificate, forKey: Key.supervisionCertificate) }
    }
    @Published var supervisionKey: String { didSet { defaults.set(supervisionKey, forKey: Key.supervisionKey) } }

    // MARK: Konfiguration – getrennt für Koffer- und Klassen-Modus
    @Published var mode: RunMode {
        didSet {
            defaults.set(mode.rawValue, forKey: Key.mode)
            if mode == .klasse { assignStudents() }
        }
    }
    @Published var kofferConfig: RunConfig { didSet { save(kofferConfig, key: Key.config) } }
    @Published var klasseConfig: RunConfig { didSet { save(klasseConfig, key: Key.klasseConfig) } }

    /// Die Konfiguration des aktuellen Modus
    var config: RunConfig {
        get { mode == .klasse ? klasseConfig : kofferConfig }
        set { if mode == .klasse { klasseConfig = newValue } else { kofferConfig = newValue } }
    }

    /// Klassen-Modus: die geladene Schülerliste
    @Published var roster: Roster?
    /// Aussortieren: iPads zusätzlich zurücksetzen. Wird bewusst nicht gespeichert.
    @Published var retireErase = false
    @Published var dryRun: Bool { didSet { defaults.set(dryRun, forKey: Key.dryRun) } }
    @Published var autoRefresh: Bool {
        didSet {
            defaults.set(autoRefresh, forKey: Key.autoRefresh)
            updatePolling()
        }
    }
    /// USB-Position (locationID) → Fachnummer
    @Published var slotMap: [String: Int] { didSet { defaults.set(slotMap, forKey: Key.slotMap) } }

    // MARK: Laufzeit
    @Published var devices: [Device] = []
    @Published var jamfAttributes: [JamfEA] = []
    @Published var jamfGroups: [JamfGroup] = []
    /// Von Hand ausgeschlossene iPads (ECID), gilt bis zum Beenden der App
    @Published var excludedIDs: Set<String> = []
    /// Jamf hat die Attributliste verweigert (403)
    @Published var attributesUnreadable = false
    @Published var log: [LogEntry] = []
    @Published var busy = false
    @Published var connectionInfo = ""
    @Published var privilegeReport: PrivilegeReport?
    @Published var privilegeError: String?
    @Published var showSettings = false

    var runLog: RunLogFile?
    var pollingTask: Task<Void, Never>?
    private var savedSecret: String
    private var savedPassword: String

    init(defaults: UserDefaults = .standard,
         secrets: SecretStore = KeychainStore(),
         makeJamf: @escaping JamfClientFactory = { try JamfClient(url: $0, credentials: $1) },
         readConnected: @escaping DeviceReader = { try await CfgutilService.connectedDevices(custom: $0) },
         eraseConnected: @escaping DeviceEraser = { try await CfgutilService.erase(custom: $0, ecids: $1) },
         setWallpaper: @escaping WallpaperSetter = {
             try await CfgutilService.setWallpaper(custom: $0, ecid: $1, image: $2, screen: $3, identity: $4)
         }) {
        self.defaults = defaults
        self.secrets = secrets
        self.makeJamf = makeJamf
        self.readConnected = readConnected
        self.eraseConnected = eraseConnected
        self.setWallpaper = setWallpaper

        jamfURL = defaults.string(forKey: Key.jamfURL) ?? ""
        clientID = defaults.string(forKey: Key.clientID) ?? ""
        let secret = secrets.read(account: Key.secretAccount)
        clientSecret = secret
        savedSecret = secret
        authMethod = AuthMethod(rawValue: defaults.string(forKey: Key.authMethod) ?? "") ?? .apiClient
        username = defaults.string(forKey: Key.username) ?? ""
        let storedPassword = secrets.read(account: Key.passwordAccount)
        password = storedPassword
        savedPassword = storedPassword
        cfgutilPath = defaults.string(forKey: Key.cfgutilPath) ?? ""
        supervisionCertificate = defaults.string(forKey: Key.supervisionCertificate) ?? ""
        supervisionKey = defaults.string(forKey: Key.supervisionKey) ?? ""
        mode = RunMode(rawValue: defaults.string(forKey: Key.mode) ?? "") ?? .koffer
        var koffer = Self.loadConfig(defaults, key: Key.config) ?? RunConfig()
        koffer.mode = .koffer
        kofferConfig = koffer
        var klasse = Self.loadConfig(defaults, key: Key.klasseConfig) ?? .klasseDefault
        klasse.mode = .klasse
        klasseConfig = klasse
        dryRun = defaults.object(forKey: Key.dryRun) as? Bool ?? true
        autoRefresh = defaults.object(forKey: Key.autoRefresh) as? Bool ?? false
        slotMap = (defaults.dictionary(forKey: Key.slotMap) as? [String: Int]) ?? [:]

        logLine("iPadLittleHelper bereit. cfgutil: \(CfgutilService.path(custom: cfgutilPath) ?? "nicht gefunden")")
        showSettings = !isConfigured
        if autoRefresh { updatePolling() }
        reopenRoster()
    }

    var credentials: JamfCredentials {
        switch authMethod {
        case .apiClient: return .apiClient(id: clientID, secret: clientSecret)
        case .account: return .account(username: username, password: password)
        }
    }

    var isConfigured: Bool {
        !jamfURL.trimmingCharacters(in: .whitespaces).isEmpty && credentials.isComplete
    }

    /// Für das Protokoll: womit die App bei Jamf angemeldet ist
    var loginDescription: String {
        switch authMethod {
        case .apiClient: return "API-Client \(clientID.trimmingCharacters(in: .whitespaces))"
        case .account: return "Konto \(username.trimmingCharacters(in: .whitespaces))"
        }
    }

    private static func loadConfig(_ defaults: UserDefaults, key: String) -> RunConfig? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RunConfig.self, from: $0) }
    }

    private func save(_ config: RunConfig, key: String) {
        if let data = try? JSONEncoder().encode(config) { defaults.set(data, forKey: key) }
    }

    /// Schreibt geänderte Secrets (Client-Secret, Passwort) in den Schlüsselbund.
    func saveSecret() {
        if clientSecret != savedSecret {
            if let problem = secrets.write(clientSecret, account: Key.secretAccount) {
                logLine("⚠️ Client-Secret konnte nicht im Schlüsselbund gespeichert werden: \(problem)")
            } else {
                savedSecret = clientSecret
            }
        }
        if password != savedPassword {
            if let problem = secrets.write(password, account: Key.passwordAccount) {
                logLine("⚠️ Passwort konnte nicht im Schlüsselbund gespeichert werden: \(problem)")
            } else {
                savedPassword = password
            }
        }
    }

    // MARK: Hilfen

    var readyDevices: [Device] {
        devices.filter { $0.isReady && isIncluded($0) && (mode != .klasse || $0.student != nil) }
            .sorted { $0.slot < $1.slot }
    }

    func newName(for device: Device) -> String {
        if mode == .aussortieren || (mode == .klasse && device.student == nil) { return "" }
        return config.name(device.context)
    }

    func attribute(named name: String) -> JamfEA? {
        jamfAttributes.first { $0.name == name }
    }

    func logLine(_ text: String) {
        let entry = LogEntry(date: Date(), text: text)
        log.append(entry)
        runLog?.write(entry)
    }

    func update(_ id: String, _ change: (inout Device) -> Void) {
        if let index = devices.firstIndex(where: { $0.id == id }) { change(&devices[index]) }
    }

    func makeClient() throws -> JamfAPI {
        saveSecret()
        return try makeJamf(jamfURL, credentials)
    }

    func validationIssues() -> [ValidationIssue] {
        Validator(config: config, devices: devices, jamfAttributes: jamfAttributes, hasRoster: roster != nil,
                  attributesUnreadable: attributesUnreadable).issues()
    }

    // MARK: Verbindung

    func testConnection() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let client = try makeClient()
            let version = try await client.version()
            connectionInfo = "Verbunden – Jamf Pro \(version), angemeldet als \(loginDescription)"
            logLine(connectionInfo)
            await checkPrivileges(client)
            try await loadLists(client)
        } catch {
            connectionInfo = "Fehler: \(error.localizedDescription)"
            logLine(connectionInfo)
        }
    }

    /// Liest die Rechte des Zugangs. Ein Fehler hier bricht den Verbindungstest nicht ab.
    func checkPrivileges(_ client: JamfAPI) async {
        do {
            let report = PrivilegeReport(info: try await client.authInfo())
            privilegeReport = report
            privilegeError = nil
            logLine("Rechte: \(report.summary)")
        } catch {
            privilegeReport = nil
            privilegeError = "Rechte konnten nicht gelesen werden: \(error.localizedDescription)"
            logLine(privilegeError ?? "")
        }
    }

    func reloadLists() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await loadLists(try makeClient())
        } catch {
            logLine("Listen aus Jamf laden: \(error.localizedDescription)")
        }
    }

    /// Lädt Attribute und Gruppen unabhängig voneinander: fehlt ein Recht, kommt der Rest trotzdem.
    func loadLists(_ client: JamfAPI) async throws {
        do {
            jamfAttributes = try await client.extensionAttributes()
            attributesUnreadable = false
            let popups = jamfAttributes.filter(\.isPopup).count
            logLine("\(jamfAttributes.count) Extension Attributes (\(popups) Pop-up) geladen.")
        } catch JamfError.http(403, _) {
            jamfAttributes = []
            attributesUnreadable = true
            logLine("Extension Attributes: kein Leserecht („Read Mobile Device Extension Attributes“). "
                    + "Die Attribute werden beim Einlesen aus den iPad-Daten übernommen.")
        }
        jamfGroups = try await client.groups()
        logLine("\(jamfGroups.count) Gerätegruppen geladen.")
    }
}
