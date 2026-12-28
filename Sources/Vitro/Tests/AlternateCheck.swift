import AppKit
import GlassRenderer

/// --alternatecheck: an iOS app made up for it, with a flat icon (an image per size, the 1024 px one for the App Store
/// alone), an alternate in the catalog with a Dark image, and two alternates as pictures beside it. All of them are
/// listed, each comes in at its largest size with its Dark image, and ictool draws what came in. Pass an app, .ipa or
/// Assets.car to list its icons and import each one as well.
extension SelfTest {
    static func runAlternateCheck() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("alternatecheck-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? fm.removeItem(at: folder) }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { print(ok ? "ok" : "FAIL", name, detail) }
        /// A plain picture; its colour tells which file came in.
        func paint(_ rgb: [CGFloat], _ side: Int, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            guard Rasterizer.writePNG(ctx.makeImage()!, to: url) else { throw CocoaError(.fileWriteUnknown) }
        }
        func middle(_ image: CGImage?) -> [Double]? {
            guard let image else { return nil }
            var p = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.draw(Rasterizer.sdr(image), in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
            return p[0..<3].map { Double($0) / 255 }
        }
        func near(_ a: [Double]?, _ b: [CGFloat]) -> Bool { a.map { zip($0, b).allSatisfy { abs($0 - Double($1)) < 0.03 } } ?? false }

        let red: [CGFloat] = [0.8, 0.2, 0.2], small: [CGFloat] = [0.2, 0.8, 0.2], blue: [CGFloat] = [0.2, 0.2, 0.8], night: [CGFloat] = [0.1, 0.1, 0.3]
        let loose: [CGFloat] = [0.8, 0.8, 0.2], loose2: [CGFloat] = [0.2, 0.8, 0.8]
        do {
            let assets = folder.appendingPathComponent("Assets.xcassets"), app = folder.appendingPathComponent("Made Up.app")
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
            func set(_ name: String, _ images: [[String: Any]]) throws {
                let data = try JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]])
                try data.write(to: assets.appendingPathComponent(name + ".appiconset/Contents.json"))
            }
            try paint(small, 180, assets.appendingPathComponent("Main.appiconset/180.png"))
            try paint(red, 1024, assets.appendingPathComponent("Main.appiconset/1024.png"))
            try set("Main", [["idiom": "iphone", "scale": "3x", "size": "60x60", "filename": "180.png"],
                             ["idiom": "ios-marketing", "scale": "1x", "size": "1024x1024", "filename": "1024.png"]])
            try paint(blue, 1024, assets.appendingPathComponent("Night.appiconset/light.png"))
            try paint(night, 1024, assets.appendingPathComponent("Night.appiconset/dark.png"))
            let one: [String: Any] = ["idiom": "universal", "platform": "ios", "size": "1024x1024"]
            try set("Night", [one.merging(["filename": "light.png"]) { $1 },
                              one.merging(["filename": "dark.png", "appearances": [["appearance": "luminosity", "value": "dark"]]]) { $1 }])
            // "Loose" must not take Loose2's pictures, nor a file that only starts with its name.
            try paint(small, 120, app.appendingPathComponent("Loose@2x.png"))
            try paint(loose, 180, app.appendingPathComponent("Loose@3x.png"))
            try paint(small, 1024, app.appendingPathComponent("LooseEnd.png"))
            try paint(loose2, 167, app.appendingPathComponent("Loose2@2x~ipad.png"))
            let r = run("/usr/bin/xcrun", ["actool", assets.path, "--compile", app.path, "--platform", "iphoneos", "--minimum-deployment-target", "17.0",
                                            "--target-device", "iphone", "--target-device", "ipad", "--app-icon", "Main", "--alternate-app-icon", "Night",
                                            "--output-partial-info-plist", folder.appendingPathComponent("partial.plist").path])
            guard fm.fileExists(atPath: app.appendingPathComponent("Assets.car").path) else { check("actool", false, r.output); return }
            let plist: [String: Any] = ["CFBundleName": "Made Up", "UIDeviceFamily": [1, 2], "CFBundleIcons": [
                "CFBundlePrimaryIcon": ["CFBundleIconName": "Main", "CFBundleIconFiles": ["Main60x60"]],
                "CFBundleAlternateIcons": ["Night": ["CFBundleIconName": "Night"], "Loose": ["CFBundleIconFiles": ["Loose"]],
                                           "Loose2": ["CFBundleIconFiles": ["Loose2"]], "Missing": ["CFBundleIconFiles": ["Missing"]]],
            ]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: app.appendingPathComponent("Info.plist"))

            let source = try IconImport.source(for: app)
            let icons = try IconImport.icons(of: source)
            check("listed", icons.map(\.name) == ["Main", "Loose", "Loose2", "Night"], icons.map(\.name).joined(separator: ", "))
            check("the app's own", IconImport.ownIcon(icons, of: source)?.name == "Main")
            let alone = try IconImport.icons(of: IconImport.source(for: app.appendingPathComponent("Assets.car")))
            check("catalog alone", alone.map(\.name) == ["Main", "Night"], alone.map(\.name).joined(separator: ", "))

            let expected: [String: (light: [CGFloat], dark: [CGFloat], side: Int)] = [
                "Main": (red, red, 1024), "Night": (blue, night, 1024), "Loose": (loose, loose, 180), "Loose2": (loose2, loose2, 167),
            ]
            for icon in icons {
                guard let want = expected[icon.name] else { continue }
                let result = try IconImport.makeIcon(icon, from: source, title: icon.name, in: folder.appendingPathComponent("made"))
                let picture = Rasterizer.load(path: result.url.appendingPathComponent("Assets/Icon.png").path)
                check(icon.name + ", largest", picture?.width == want.side, "\(picture?.width ?? 0) px")
                let saved = folder.appendingPathComponent("saved/" + icon.name + ".icon")
                try fm.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
                try IconFile.write(IconFile.read(result.url), to: saved)
                for (rendition, colour) in [("Default", want.light), ("Dark", want.dark)] {
                    let drawn = middle(ictoolRender(saved, rendition: rendition, platform: "iOS", to: folder.appendingPathComponent("drawn.png"), size: 256))
                    check("\(icon.name), \(rendition)", near(drawn, colour), (drawn ?? []).map { String(format: "%.2f", $0) }.joined(separator: " "))
                }
            }

            if let i = arguments.firstIndex(of: "--alternatecheck"), i + 1 < arguments.count, !arguments[i + 1].hasPrefix("--") {
                let source = try IconImport.source(for: URL(fileURLWithPath: arguments[i + 1]))
                for icon in try IconImport.icons(of: source) {
                    let result = try IconImport.makeIcon(icon, from: source, title: icon.name, in: folder.appendingPathComponent("given"))
                    let layers = try IconFile.read(result.url).groups.reduce(0) { $0 + $1.layers.count }
                    check(icon.name, layers > 0, "\(layers) layers. " + result.notes.joined(separator: " "))
                }
            }
        } catch {
            check("import", false, error.localizedDescription)
        }
    }
}
