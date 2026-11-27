import SwiftUI

/// Hintergrundbild mit Text pro iPad (Name, Nummer oder Schülername)
struct WallpaperBox: View {
    @EnvironmentObject var state: AppState

    private var wallpaper: Binding<WallpaperConfig> { $state.config.wallpaper }

    var body: some View {
        GroupBox("Hintergrundbild") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Hintergrundbild per USB setzen", isOn: wallpaper.enabled)
                    .help("Nur bei betreuten iPads. Das Bild ist keine Jamf-Einstellung und wird direkt am iPad gesetzt.")
                if state.config.wallpaper.enabled {
                    settings
                    WallpaperPreview()
                    HStack {
                        Spacer()
                        Button(state.dryRun ? "Nur Bilder: Vorschau" : "Nur Bilder setzen") {
                            Task { await state.applyWallpapersOnly() }
                        }
                        .disabled(state.busy || state.wallpaperDevices.isEmpty)
                        .help("Setzt nur die Hintergrundbilder, ohne etwas in Jamf zu ändern.")
                    }
                }
            }
            .padding(6)
        }
    }

    @ViewBuilder private var settings: some View {
        LabeledRow("Bild") {
            Text(imageName)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(state.config.wallpaper.imagePath.isEmpty ? .secondary : .primary)
            Spacer()
            Button("Wählen …") { state.chooseWallpaperImage() }
        }
        LabeledRow("Text") {
            TextField("{ipadname}", text: wallpaper.textPattern)
        }
        Text(textHint)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        LabeledRow("Wo") {
            Picker("", selection: wallpaper.screen) {
                ForEach(WallpaperScreen.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
        }
        LabeledRow("Schrift") {
            Picker("", selection: wallpaper.position) {
                ForEach(WallpaperPosition.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Picker("", selection: wallpaper.size) {
                ForEach(WallpaperTextSize.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            Picker("", selection: wallpaper.color) {
                ForEach(WallpaperColor.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
        }
    }

    private var imageName: String {
        let path = state.config.wallpaper.imagePath
        return path.isEmpty ? "kein Bild gewählt" : (path as NSString).lastPathComponent
    }

    private var textHint: String {
        let base = "{ipadname} = neuer iPad-Name, {nr1} = Nummer, z. B. „Physik2 · {nr1}“"
        return state.mode == .klasse ? base + "\n{vorname}, {nachname}, {name}, z. B. „iPad von {vorname}“" : base
    }
}

/// Verkleinerte Vorschau des Bildes für das erste iPad (oder ein Beispiel)
struct WallpaperPreview: View {
    @EnvironmentObject var state: AppState
    @State private var image: NSImage?
    @State private var base: CGImage?
    @State private var basePath = ""

    private struct Key: Equatable {
        let style: WallpaperConfig
        let text: String
    }

    private var sampleText: String {
        if let device = state.wallpaperDevices.first { return state.wallpaperText(for: device) }
        let student = state.mode == .klasse ? Student(id: -1, vorname: "Anna", nachname: "Muster", klasse: "7a") : nil
        return state.config.wallpaper.text(for: DeviceContext(slot: 5, serial: "DMPX12345", student: student),
                                           config: state.config)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity)
                Text("Beispiel: „\(sampleText)“")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: Key(style: state.config.wallpaper, text: sampleText)) { render() }
    }

    private func render() {
        let path = state.config.wallpaper.imagePath
        if path != basePath {
            basePath = path
            base = WallpaperRenderer.load(path).map { WallpaperRenderer.scaled($0, maxSide: 700) }
        }
        guard let base, let rendered = WallpaperRenderer.render(base: base, text: sampleText, style: state.config.wallpaper) else {
            image = nil
            return
        }
        image = NSImage(cgImage: rendered, size: NSSize(width: rendered.width, height: rendered.height))
    }
}
