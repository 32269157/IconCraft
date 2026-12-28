import AppKit
import GlassRenderer

/// --autoglasscheck [folder [app…]]: flat icons made up for it get their system's Liquid Glass or stay flat, as expected; each one
/// that gets it is saved as an .icon, and ictool's drawing of that file is the system's own of the icon, in every
/// appearance. An app with such an icon in its catalog brings its Dark and Tinted pictures along, and the import window's
/// checkbox follows the chosen icon. `folder` keeps the icons and drawings; every flat icon of the apps given (.app, .ipa,
/// Assets.car) is compared as well.
extension SelfTest {
    static func runAutoGlassCheck() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let fm = FileManager.default
        let kept = value("--autoglasscheck").flatMap { $0.hasPrefix("--") ? nil : URL(fileURLWithPath: $0) }
        let folder = kept ?? fm.temporaryDirectory.appendingPathComponent("autoglasscheck-\(ProcessInfo.processInfo.processIdentifier)")
        defer { if kept == nil { try? fm.removeItem(at: folder) } }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { print(ok ? "ok" : "FAIL", name, detail) }

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func picture(_ space: CGColorSpace? = nil, _ info: CGImageAlphaInfo = .premultipliedLast, _ draw: (CGContext) -> Void) -> CGImage {
            let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space ?? srgb, bitmapInfo: info.rawValue)!
            draw(ctx)
            return ctx.makeImage()!
        }
        let whole = CGRect(x: 0, y: 0, width: 1024, height: 1024), disc = CGRect(x: 262, y: 262, width: 500, height: 500)
        let blue = colour(0.1, 0.35, 0.9), white = colour(1, 1, 1)
        func gradient(_ ctx: CGContext, _ a: CGColor, _ b: CGColor) {
            ctx.drawLinearGradient(CGGradient(colorsSpace: srgb, colors: [a, b] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: 1024), end: .zero, options: [])
        }
        func plain(_ background: CGColor, _ shape: CGColor) -> CGImage {
            picture { $0.setFillColor(background); $0.fill(whole); $0.setFillColor(shape); $0.fillEllipse(in: disc) }
        }
        let onBlue = plain(blue, white)
        let noise = picture { ctx in
            var random = SystemRandomNumberGenerator()
            for y in stride(from: 0, to: 1024, by: 8) {
                for x in stride(from: 0, to: 1024, by: 8) {
                    ctx.setFillColor(colour(.random(in: 0...1, using: &random), .random(in: 0...1, using: &random), .random(in: 0...1, using: &random)))
                    ctx.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        typealias Case = (name: String, image: CGImage, dark: CGImage?, tinted: CGImage?, system: GRAutoGlassSystem, glass: Bool)
        let cases: [Case] = [
            ("White on Blue", onBlue, nil, nil, .phone, true),
            ("Three Colors", picture { ctx in
                ctx.setFillColor(blue); ctx.fill(whole)
                for (i, c) in [colour(1, 0.8, 0.1), colour(1, 1, 1), colour(0.95, 0.25, 0.2)].enumerated() {
                    ctx.setFillColor(c); ctx.fill(CGRect(x: 212 + 200 * i, y: 262, width: 200, height: 500))
                }
            }, nil, nil, .phone, true),
            ("On a Gradient", picture { gradient($0, colour(0.3, 0.8, 1), blue); $0.setFillColor(white); $0.fillEllipse(in: disc) }, nil, nil, .phone, true),
            ("Red on White", plain(white, colour(0.9, 0.15, 0.15)), nil, nil, .phone, true),
            ("Gray PNG", picture(CGColorSpaceCreateDeviceGray(), CGImageAlphaInfo.none) {
                $0.setFillColor(gray: 0, alpha: 1); $0.fill(whole); $0.setFillColor(gray: 1, alpha: 1); $0.fillEllipse(in: disc)
            }, nil, nil, .phone, true),
            ("Own Dark", onBlue, plain(colour(0.05, 0.05, 0.1), colour(0.4, 0.6, 1)), nil, .phone, true),
            ("Own Clear Dark", onBlue, picture { $0.setFillColor(colour(0.4, 0.6, 1)); $0.fillEllipse(in: disc) },
             picture(CGColorSpaceCreateDeviceGray(), CGImageAlphaInfo.none) {
                 $0.setFillColor(gray: 0, alpha: 1); $0.fill(whole); $0.setFillColor(gray: 0.8, alpha: 1); $0.fill(disc)
             }, .phone, true),
            ("Own Shadow", picture { ctx in   // kept whole, with the cut-out over it for its highlights
                ctx.setFillColor(blue); ctx.fill(whole)
                ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 60, color: CGColor(gray: 0, alpha: 0.5))
                ctx.setFillColor(white); ctx.fillEllipse(in: disc)
            }, nil, nil, .phone, true),
            ("Mac Shape", picture { ctx in
                ctx.addPath(CGPath(roundedRect: whole.insetBy(dx: 100, dy: 100), cornerWidth: 185, cornerHeight: 185, transform: nil))
                ctx.setFillColor(blue); ctx.fillPath(); ctx.setFillColor(white); ctx.fillEllipse(in: disc)
            }, nil, nil, .mac, true),
            ("Watch", onBlue, nil, nil, .watch, true),
            ("Noise", noise, nil, nil, .phone, false),
            ("Square on a Mac", onBlue, nil, nil, .mac, false),
        ]
        /// Writes `glass` as an .icon the way Vitro saves one, and compares ictool's drawings of it with the system's.
        func compare(_ name: String, _ glass: GRAutoGlass, _ source: IconImport.Source, mac: Bool) throws {
            let made = try IconImport.makeIcon(IconImport.AppIcon(name: name, kind: .flat), from: source, title: name,
                                               in: folder.appendingPathComponent("made"), glass: glass)
            let saved = folder.appendingPathComponent(name + ".icon")
            try? fm.removeItem(at: saved)
            try IconFile.write(IconFile.read(made.url), to: saved)
            // (A watch icon has one look.)
            let looks: [(String, GRGraphicAppearance)] = [("Default", .light)] + (source.watch ? [] : [("Dark", .dark), ("ClearLight", .clearLight), ("ClearDark", .clearDark)])
            for (rendition, appearance) in looks {
                let theirs = glass.render(appearance, pixels: 512, deviceClass: source.watch ? Platform.watch.deviceClass : 0)
                let ours = ictoolRender(saved, rendition: rendition, platform: source.watch ? "watchOS" : mac ? "macOS" : "iOS",
                                        to: folder.appendingPathComponent("\(name) \(rendition).png"), size: 512)
                guard let theirs, let ours else { check("\(name), \(rendition)", false, "no drawing"); continue }
                if kept != nil { _ = Rasterizer.writePNG(theirs, to: folder.appendingPathComponent("\(name) \(rendition) System.png")) }
                let d = levels(theirs, ours, size: 512, rendition: rendition)
                check("\(name), \(rendition)", d.mean < 1, String(format: "%.2f levels off", d.mean))
            }
        }

        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for c in cases {
                let glass = GRAutoGlass(image: c.image, dark: c.dark, tinted: c.tinted, system: c.system, generation: 27)
                check(c.name, (glass != nil) == c.glass, glass != nil ? "glass" : "flat")
                guard c.glass, let glass else { continue }
                if c.name == "Own Shadow" { check("Own Shadow, two groups", (glass.stacks["light"]?["groups"] as? [Any])?.count == 2) }
                try compare(c.name, glass, IconImport.Source(catalog: nil, iconName: nil, title: c.name, mac: c.system == .mac, watch: c.system == .watch),
                            mac: c.system == .mac)
            }

            // The import window: an icon with glass, one the system keeps flat, one with its own layers.
            let glassPicture = plain(white, blue)
            let picker = IconPicker([("Glass", onBlue, true), ("Flat", noise, true), ("Layers", onBlue, false)], selected: 0, system: "iOS") { $0 == 0 ? glassPicture : nil }
            let views = picker.arrangedSubviews
            if let shown = views[0] as? NSImageView, let menu = views[1] as? NSPopUpButton, let box = views[2] as? NSButton {
                func state() -> String {
                    let image = shown.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    return "\(box.state == .on ? "on" : "off") \(box.isEnabled ? "enabled" : "dimmed") \(image === glassPicture ? "glass" : "flat")"
                }
                func choose(_ i: Int) { menu.selectItem(at: i); menu.sendAction(menu.action, to: menu.target) }
                check("picker, on at first", state() == "on enabled glass", state())
                choose(1); check("picker, kept flat", state() == "off dimmed flat" && box.toolTip == "iOS keeps this icon flat", state())
                choose(2); check("picker, layers", state() == "off dimmed flat" && box.toolTip != "iOS keeps this icon flat", state())
                choose(0); check("picker, back on", state() == "on enabled glass" && box.toolTip == nil, state())
                box.performClick(nil); check("picker, turned off", state() == "off enabled flat" && !picker.wantsGlass, state())
                choose(1); choose(0); check("picker, stays off", state() == "off enabled flat", state())
            } else {
                check("picker", false, "other views")
            }

            // Kept flat, a watch icon fills its larger canvas too.
            let file = folder.appendingPathComponent("watch.png")
            guard Rasterizer.writePNG(onBlue, to: file) else { throw CocoaError(.fileWriteUnknown) }
            let flat = try IconImport.makeIcon(IconImport.AppIcon(name: "Flat Watch", kind: .file(file)),
                                               from: IconImport.Source(catalog: nil, iconName: nil, title: "Flat Watch", watch: true), title: "Flat Watch", in: folder.appendingPathComponent("made"))
            let round = picture { ctx in ctx.addEllipse(in: whole); ctx.clip(); ctx.draw(onBlue, in: whole) }
            if let drawn = ictoolRender(flat.url, rendition: "Default", platform: "watchOS", to: folder.appendingPathComponent("Flat Watch.png"), size: 512) {
                let d = levels(round, drawn, size: 512, inset: 4)
                check("Flat Watch", d.mean < 2, String(format: "%.2f levels off", d.mean))
            } else {
                check("Flat Watch", false, "no drawing")
            }

            // The same through an app's catalog, which has the Dark and Tinted pictures under one name.
            let assets = folder.appendingPathComponent("Assets.xcassets"), app = folder.appendingPathComponent("Made Up.app")
            let set = assets.appendingPathComponent("AppIcon.appiconset")
            try fm.createDirectory(at: set, withIntermediateDirectories: true)
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
            let own = cases.first { $0.name == "Own Clear Dark" }!
            var images: [[String: Any]] = []
            for (file, image, look) in [("light.png", own.image, nil), ("dark.png", own.dark!, "dark"), ("tinted.png", own.tinted!, "tinted")] as [(String, CGImage, String?)] {
                guard Rasterizer.writePNG(image, to: set.appendingPathComponent(file)) else { throw CocoaError(.fileWriteUnknown) }
                images.append(["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": file]
                    .merging(look.map { ["appearances": [["appearance": "luminosity", "value": $0]]] } ?? [:]) { $1 })
            }
            try JSONSerialization.data(withJSONObject: ["images": images, "info": ["author": "xcode", "version": 1]]).write(to: set.appendingPathComponent("Contents.json"))
            let r = run("/usr/bin/xcrun", ["actool", assets.path, "--compile", app.path, "--platform", "iphoneos", "--minimum-deployment-target", "18.0",
                                            "--target-device", "iphone", "--app-icon", "AppIcon",
                                            "--output-partial-info-plist", folder.appendingPathComponent("partial.plist").path])
            guard fm.fileExists(atPath: app.appendingPathComponent("Assets.car").path) else { check("actool", false, r.output); return }
            let plist: [String: Any] = ["CFBundleName": "Made Up", "UIDeviceFamily": [1], "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconName": "AppIcon"]]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: app.appendingPathComponent("Info.plist"))
            let source = try IconImport.source(for: app)
            let icons = try IconImport.icons(of: source)
            check("system named", IconImport.glassSystemName(for: icons, of: source, catalog: nil) == "iOS")
            let direct = GRAutoGlass(image: own.image, dark: own.dark, tinted: own.tinted, system: .phone, generation: 27)
            let through = icons.first.flatMap { IconImport.autoGlass($0, from: source) }
            for (name, appearance) in [("Default", .light), ("Dark", .dark), ("ClearLight", .clearLight)] as [(String, GRGraphicAppearance)] {
                guard let a = direct?.render(appearance, pixels: 256, deviceClass: 0), let b = through?.render(appearance, pixels: 256, deviceClass: 0) else {
                    check("from a catalog, \(name)", false, "no drawing"); continue
                }
                let d = levels(a, b, size: 256, rendition: name)
                check("from a catalog, \(name)", d.mean < 0.5, String(format: "%.2f levels off", d.mean))
            }

            let i = arguments.firstIndex(of: "--autoglasscheck")!
            for path in arguments.dropFirst(i + 2) where !path.hasPrefix("--") {
                let source = try IconImport.source(for: URL(fileURLWithPath: path))
                let catalog = try source.catalog.map { try GRCatalog(url: $0) }
                let icons = try IconImport.icons(of: source).filter { $0.kind != .layered }
                var flat: [String] = []
                for icon in icons {
                    guard let glass = IconImport.autoGlass(icon, from: source, catalog: catalog) else { flat.append(icon.name); continue }
                    try compare(source.title + " " + icon.name, glass, source, mac: IconImport.glassSystemName(for: [icon], of: source, catalog: catalog) == "macOS")
                }
                print("\(source.title): \(icons.count) flat icons, the system keeps \(flat.count) of them flat: \(flat.joined(separator: ", "))")
            }
        } catch {
            check("import", false, error.localizedDescription)
        }
    }
}
