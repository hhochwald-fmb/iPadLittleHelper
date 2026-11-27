import XCTest
@testable import iPadLittleHelper

final class WallpaperTests: XCTestCase {
    func testTextPlaceholders() {
        var config = RunConfig()
        config.koffer = "Physik2"
        config.namePattern = "{koffer}-{nr1}"
        let context = DeviceContext(slot: 5, serial: "X")
        config.wallpaper.textPattern = "{ipadname}"
        XCTAssertEqual(config.wallpaper.text(for: context, config: config), "Physik2-5")
        config.wallpaper.textPattern = "Fach {nr}"
        XCTAssertEqual(config.wallpaper.text(for: context, config: config), "Fach 05")

        let student = Student(id: 0, vorname: "Anna", nachname: "Muster", klasse: "7a")
        config.wallpaper.textPattern = "iPad von {vorname}"
        XCTAssertEqual(config.wallpaper.text(for: DeviceContext(slot: 1, serial: "X", student: student), config: config),
                       "iPad von Anna")
    }

    func testOldConfigDecodesWithDefaultWallpaper() throws {
        let config = try JSONDecoder().decode(RunConfig.self, from: Data(#"{"koffer":"Bio1"}"#.utf8))
        XCTAssertEqual(config.wallpaper, WallpaperConfig())
        var changed = config
        changed.wallpaper.enabled = true
        changed.wallpaper.position = .oben
        let roundTrip = try JSONDecoder().decode(RunConfig.self, from: try JSONEncoder().encode(changed))
        XCTAssertEqual(roundTrip.wallpaper, changed.wallpaper)
    }

    func testRenderKeepsSizeAndDrawsText() throws {
        let base = try XCTUnwrap(Self.solidImage(width: 400, height: 300))
        var style = WallpaperConfig()
        style.color = .weiss
        let empty = try XCTUnwrap(WallpaperRenderer.render(base: base, text: "", style: style))
        let rendered = try XCTUnwrap(WallpaperRenderer.render(base: base, text: "Physik2-05", style: style))
        XCTAssertEqual(rendered.width, 400)
        XCTAssertEqual(rendered.height, 300)
        XCTAssertNotEqual(Self.pixels(rendered), Self.pixels(empty))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wp-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try WallpaperRenderer.writePNG(rendered, to: url)
        XCTAssertEqual(WallpaperRenderer.load(url.path)?.width, 400)
    }

    func testWallpaperErrorParsing() throws {
        XCTAssertNil(try CfgutilService.wallpaperError(from: Data(), ecid: "e1"))
        let success = #"{"Command":"wallpaper","Type":"CommandOutput","Output":{},"Devices":["e1"]}"#
        XCTAssertNil(try CfgutilService.wallpaperError(from: Data(success.utf8), ecid: "e1"))
        let failed = #"{"Command":"wallpaper","Type":"CommandOutput","Output":{"Errors":{"e1":{"Message":"not supervised"}}}}"#
        XCTAssertEqual(try CfgutilService.wallpaperError(from: Data(failed.utf8), ecid: "e1"), "not supervised")
    }

    func testValidatorNeedsImage() {
        var config = RunConfig()
        config.rules = []
        config.wallpaper.enabled = true
        let errors = Validator(config: config, devices: [], jamfAttributes: []).errors
        XCTAssertTrue(errors.contains { $0.contains("kein Bild") })
    }

    static func solidImage(width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func pixels(_ image: CGImage) -> Data {
        (image.dataProvider?.data as Data?) ?? Data()
    }

    static func writeSampleImage() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("base-\(UUID()).png")
        try WallpaperRenderer.writePNG(try XCTUnwrap(solidImage(width: 300, height: 200)), to: url)
        return url
    }
}

@MainActor
final class WallpaperFlowTests: XCTestCase {
    private struct Call {
        let ecid: String
        let screen: WallpaperScreen
        let exists: Bool
    }

    private actor Calls {
        var items: [Call] = []
        func add(_ ecid: String, _ screen: WallpaperScreen, _ exists: Bool) {
            items.append(Call(ecid: ecid, screen: screen, exists: exists))
        }
    }

    func testRealRunSetsWallpaperPerDevice() async throws {
        let mock = MockJamf()
        await mock.setUp(devices: (1...2).map { index in
            JamfDevice(id: "\(index)", name: "iPad", serial: "SER\(index)", managementID: "m\(index)", supervised: true)
        })
        let calls = Calls()
        let defaults = UserDefaults(suiteName: "WallpaperFlow-\(UUID())")!
        defaults.set("https://schule.jamfcloud.com", forKey: AppState.Key.jamfURL)
        defaults.set("client", forKey: AppState.Key.clientID)
        let connected = (1...2).map { (index: Int) in
            ConnectedDevice(ecid: "e\(index)", serial: "SER\(index)", name: "iPad", locationID: index)
        }
        let state = AppState(defaults: defaults, secrets: MemorySecrets(), makeJamf: { _, _ in mock },
                             readConnected: { _ in CfgutilService.ReadResult(devices: connected, warnings: [], raw: "") },
                             setWallpaper: { _, ecid, url, screen, _ in
                                 await calls.add(ecid, screen, FileManager.default.fileExists(atPath: url.path))
                             })
        let image = try WallpaperTests.writeSampleImage()
        defer { try? FileManager.default.removeItem(at: image) }
        state.config.rules = []
        state.config.wallpaper.enabled = true
        state.config.wallpaper.imagePath = image.path
        state.config.wallpaper.screen = .lock
        await state.readDevices()

        await state.apply()
        var recorded = await calls.items
        XCTAssertTrue(recorded.isEmpty, "Vorschau setzt keine Bilder")

        state.dryRun = false
        await state.apply()
        recorded = await calls.items
        XCTAssertEqual(recorded.map(\.ecid), ["e1", "e2"])
        XCTAssertTrue(recorded.allSatisfy { $0.screen == .lock && $0.exists })
    }
}
