// Macht aus einem quadratischen Bild ein macOS-App-Icon (abgerundete Fläche mit Rand und Schatten, 1024 × 1024 PNG).
// Aufruf: swift scripts/make-icon.swift AppIcon.jpg build/icon-1024.png
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("Aufruf: make-icon.swift <Eingabebild> <Ausgabe.png>\n".utf8))
    exit(1)
}

let canvas: CGFloat = 1024
let body: CGFloat = 824            // Icon-Raster von macOS: 824 pt Fläche auf 1024 pt
let radius: CGFloat = 185.4
let rect = NSRect(x: (canvas - body) / 2, y: (canvas - body) / 2 + 10, width: body, height: body)

guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas),
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSGraphicsContext.current?.imageInterpolation = .high

let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

// Schatten unter der Fläche
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowBlurRadius = 20
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
NSColor.black.setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()

// Bild in die abgerundete Fläche
NSGraphicsContext.saveGraphicsState()
path.addClip()
source.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
NSGraphicsContext.restoreGraphicsState()

// feiner heller Rand
NSColor.white.withAlphaComponent(0.12).setStroke()
path.lineWidth = 2
path.stroke()

NSGraphicsContext.restoreGraphicsState()
guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: args[2]))
