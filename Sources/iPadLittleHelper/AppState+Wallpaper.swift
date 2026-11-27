import AppKit

extension AppState {
    var supervisionIdentity: SupervisionIdentity? {
        let cert = supervisionCertificate.trimmingCharacters(in: .whitespaces)
        let key = supervisionKey.trimmingCharacters(in: .whitespaces)
        guard !cert.isEmpty, !key.isEmpty else { return nil }
        return SupervisionIdentity(certificate: (cert as NSString).expandingTildeInPath,
                                   privateKey: (key as NSString).expandingTildeInPath)
    }

    func wallpaperText(for device: Device) -> String {
        config.wallpaper.text(for: device.context, config: config)
    }

    /// iPads, die ein Bild bekommen können: Seriennummer bekannt, im Klassen-Modus mit Schüler. Jamf ist dafür egal.
    var wallpaperDevices: [Device] {
        devices.filter { $0.hasSerial && isIncluded($0) && (mode != .klasse || $0.student != nil) }.sorted { $0.slot < $1.slot }
    }

    func chooseWallpaperImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Grundbild für die Hintergrundbilder wählen"
        if panel.runModal() == .OK, let url = panel.url {
            config.wallpaper.imagePath = url.path
        }
    }

    /// Nur die Hintergrundbilder setzen, ohne Jamf (Knopf im Bereich Hintergrundbild)
    func applyWallpapersOnly() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if dryRun {
            previewWallpapers(wallpaperDevices)
            logLine("— Vorschau fertig. „Nur Vorschau“ ausschalten, um die Bilder zu setzen. —")
            return
        }
        startRunLog()
        defer { finishRunLog() }
        await applyWallpapers(to: wallpaperDevices)
    }

    func previewWallpapers(_ list: [Device]) {
        guard config.wallpaper.enabled else { return }
        let screen = config.wallpaper.screen.title
        for device in list {
            logLine("[Vorschau] Fach \(device.slot): Hintergrundbild „\(wallpaperText(for: device))“ (\(screen))")
        }
    }

    func applyWallpapers(to list: [Device]) async {
        guard config.wallpaper.enabled, !list.isEmpty else { return }
        guard let base = WallpaperRenderer.load(config.wallpaper.imagePath) else {
            logLine("⛔️ Hintergrundbild: Grundbild nicht lesbar (\(config.wallpaper.imagePath)).")
            return
        }
        logLine("— Hintergrundbilder setzen (\(config.wallpaper.screen.title)) —")
        var succeeded = 0
        for device in list where await applyWallpaper(device, base: base) {
            succeeded += 1
        }
        logLine("Hintergrundbild: \(succeeded) von \(list.count) iPads gesetzt.")
        if succeeded < list.count && supervisionIdentity == nil {
            logLine("Tipp: Verweigert cfgutil das Bild, braucht es die Betreuungsidentität eurer Organisation "
                    + "(Einstellungen › Apple Configurator).")
        }
    }

    private func applyWallpaper(_ device: Device, base: CGImage) async -> Bool {
        let text = wallpaperText(for: device)
        do {
            let file = try WallpaperRenderer.makeFile(base: base, text: text, style: config.wallpaper,
                                                      name: "\(device.slot)-\(device.serial)")
            defer { try? FileManager.default.removeItem(at: file) }
            try await setWallpaper(cfgutilPath, device.id, file, config.wallpaper.screen, supervisionIdentity)
            update(device.id) { $0.message += $0.message.isEmpty ? "Bild gesetzt" : " · Bild gesetzt" }
            logLine("✓ Fach \(device.slot): Hintergrundbild „\(text)“")
            return true
        } catch {
            update(device.id) { $0.message += " · Bild fehlgeschlagen" }
            logLine("✗ Fach \(device.slot) (\(device.serial)): Hintergrundbild – \(error.localizedDescription)")
            return false
        }
    }
}
