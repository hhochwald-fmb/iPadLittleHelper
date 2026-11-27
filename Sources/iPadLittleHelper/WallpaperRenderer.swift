import AppKit
import ImageIO

/// Zeichnet den Text eines iPads auf das Grundbild und speichert das Ergebnis als PNG.
enum WallpaperRenderer {
    enum RenderError: LocalizedError {
        case unreadable(String)
        case drawing
        case writing(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let path): return "Bild nicht lesbar: \(path)"
            case .drawing: return "Hintergrundbild konnte nicht gezeichnet werden."
            case .writing(let path): return "Hintergrundbild konnte nicht gespeichert werden: \(path)"
            }
        }
    }

    static func load(_ path: String) -> CGImage? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary
        // Thumbnail-Weg, damit die EXIF-Drehung von Fotos berücksichtigt wird
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// Verkleinertes Grundbild für die Vorschau in der App
    static func scaled(_ image: CGImage, maxSide: Int) -> CGImage {
        let scale = Double(maxSide) / Double(max(image.width, image.height))
        guard scale < 1 else { return image }
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = makeContext(width: width, height: height) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    static func render(base: CGImage, text: String, style: WallpaperConfig) -> CGImage? {
        let width = base.width
        let height = base.height
        guard let context = makeContext(width: width, height: height) else { return nil }
        context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard !text.isEmpty else { return context.makeImage() }

        let string = fittedText(text, style: style, width: width, height: height)
        let bounds = string.size()
        let centerY = CGFloat(height) * CGFloat(1 - style.position.fromTop)
        let origin = CGPoint(x: (CGFloat(width) - bounds.width) / 2, y: centerY - bounds.height / 2)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(at: origin)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// Schrift so verkleinern, dass der Text auch im Hochformat-Ausschnitt ganz sichtbar bleibt
    private static func fittedText(_ text: String, style: WallpaperConfig, width: Int, height: Int) -> NSAttributedString {
        let shortSide = Double(min(width, height))
        let maxWidth = shortSide * 0.62
        var fontSize = shortSide * style.size.factor
        var string = attributed(text, size: fontSize, color: style.color)
        let measured = Double(string.size().width)
        if measured > maxWidth {
            fontSize *= maxWidth / measured
            string = attributed(text, size: fontSize, color: style.color)
        }
        return string
    }

    private static func attributed(_ text: String, size: Double, color: WallpaperColor) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = (color == .weiss ? NSColor.black : NSColor.white).withAlphaComponent(0.65)
        shadow.shadowBlurRadius = size * 0.15
        shadow.shadowOffset = .zero
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .bold),
            .foregroundColor: color == .weiss ? NSColor.white : NSColor.black,
            .shadow: shadow
        ])
    }

    private static func makeContext(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw RenderError.writing(url.path)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.writing(url.path) }
    }

    /// Fertiges Bild für ein iPad im temporären Ordner
    static func makeFile(base: CGImage, text: String, style: WallpaperConfig, name: String) throws -> URL {
        guard let image = render(base: base, text: text, style: style) else { throw RenderError.drawing }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iPadLittleHelper-Wallpaper", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let url = folder.appendingPathComponent("\(safe.isEmpty ? UUID().uuidString : safe).png")
        try writePNG(image, to: url)
        return url
    }
}
