import Foundation

/// Wo cfgutil das Bild setzt (Werte entsprechen `cfgutil wallpaper -s`)
enum WallpaperScreen: String, CaseIterable, Identifiable, Codable {
    case lock, home, both
    var id: String { rawValue }

    var title: String {
        switch self {
        case .lock: return "Sperrbildschirm"
        case .home: return "Home-Bildschirm"
        case .both: return "Beide"
        }
    }
}

enum WallpaperPosition: String, CaseIterable, Identifiable, Codable {
    case oben, mitte, unten
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Abstand der Textmitte vom oberen Bildrand, relativ zur Bildhöhe.
    /// „Oben“ bleibt unter der Uhr des Sperrbildschirms.
    var fromTop: Double {
        switch self {
        case .oben: return 0.32
        case .mitte: return 0.5
        case .unten: return 0.78
        }
    }
}

enum WallpaperTextSize: String, CaseIterable, Identifiable, Codable {
    case klein, mittel, gross
    var id: String { rawValue }

    var title: String {
        switch self {
        case .klein: return "Klein"
        case .mittel: return "Mittel"
        case .gross: return "Groß"
        }
    }

    /// Schriftgröße relativ zur kürzeren Bildseite
    var factor: Double {
        switch self {
        case .klein: return 0.045
        case .mittel: return 0.07
        case .gross: return 0.11
        }
    }
}

enum WallpaperColor: String, CaseIterable, Identifiable, Codable {
    case weiss, schwarz
    var id: String { rawValue }
    var title: String { self == .weiss ? "Weiß" : "Schwarz" }
}

/// Hintergrundbild mit Text pro iPad, z. B. dem iPad-Namen oder der Fachnummer
struct WallpaperConfig: Equatable {
    var enabled = false
    var imagePath = ""
    var textPattern = "{ipadname}"
    var screen = WallpaperScreen.both
    var position = WallpaperPosition.mitte
    var size = WallpaperTextSize.mittel
    var color = WallpaperColor.weiss

    /// Zusätzlicher Platzhalter nur für das Hintergrundbild: der neue iPad-Name
    static let namePlaceholder = "ipadname"

    func text(for context: DeviceContext, config: RunConfig) -> String {
        var values = context.values(koffer: config.koffer, klasse: config.klasse)
        values[Self.namePlaceholder] = config.name(context)
        return Pattern.render(textPattern, values: values)
    }
}

extension WallpaperConfig: Codable {
    enum CodingKeys: String, CodingKey {
        case enabled, imagePath, textPattern, screen, position, size, color
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var config = WallpaperConfig()
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<WallpaperConfig, T>) {
            if let value = try? container.decodeIfPresent(T.self, forKey: key) { config[keyPath: path] = value }
        }
        read(.enabled, \.enabled)
        read(.imagePath, \.imagePath)
        read(.textPattern, \.textPattern)
        read(.screen, \.screen)
        read(.position, \.position)
        read(.size, \.size)
        read(.color, \.color)
        self = config
    }
}

/// Betreuungsidentität (Zertifikat + privater Schlüssel, DER) für cfgutil `-C`/`-K`
struct SupervisionIdentity: Equatable, Sendable {
    let certificate: String
    let privateKey: String
}
