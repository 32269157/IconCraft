import AppKit
import GlassRenderer

// Importing a compiled app icon (from a .app, an .ipa or an Assets.car) back into an Icon Composer document.
//
// What actool keeps of an icon.json, as measured on macOS 27 / Xcode 27.2 by compiling known .icon files and reading
// them back with CoreUI (GRCatalog.m):
// - One layer stack per appearance: NSAppearanceNameAqua / UIAppearanceLight (Default), …DarkAqua / UIAppearanceDark
//   (Dark) and ISAppearanceTintable (Icon Composer's Mono "tinted" values, which Clear and Tinted show). Each holds that
//   appearance's values only; specializations are gone, so values that are the same everywhere come back as one.
// - The background: a colour, a gradient (one colour of type 0 for an automatic gradient), or the gradients named
//   "system-light" / "system-dark" (Dark shows system-dark when the file has no dark background).
// - Groups and layers bottom to top. A group's name is kept ("Group", "Group 2"… numbered over the visible groups); a
//   layer is known by its image's name. Groups and layers hidden in every appearance are left out; one hidden in some
//   appearances only is there with opacity 0 and Glass off in those.
// - Group position and scale are folded into the layers' frames, which are whole points: the origin rounded down and the
//   size rounded to the nearest point. `place` finds the simplest translation and scale that give the same frame
//   (Icon Composer writes scales with 5 decimals), so most layers come back exactly and the rest within a point.
// - Opacity, blend mode, Glass (hasLightingEffects) and fill per layer; per group opacity, blend mode, lighting, specular
//   and its location, shadow kind and opacity, translucency (0 when off), blur, refraction strength and depth (0 and 0
//   when off).
// - SVG artwork comes back as SVG (CoreSVG writes the document out again), bitmaps at their own pixel size.
enum IconImport {
    /// Where an app's catalog is and what it calls its icon.
    struct Source {
        var catalog: URL?   // nil: the app has no asset catalog, only `iconFile`
        var iconFile: URL?  // a macOS app's .icns (CFBundleIconFile), for apps without a layered icon
        var iconName: String?
        var title: String
        var mac = false
        var watch = false   // a watchOS app (UIDeviceFamily 4 alone): its icon is round
        var folder: URL?    // an iOS app's own folder, where icons that aren't in its catalog lie as pictures
        /// An iOS app's other icons (CFBundleAlternateIcons), which it lets people choose: each one's name in the catalog
        /// and the picture files it names. An app can only switch to an icon it declares, so these are all it has.
        var alternates: [(name: String, files: [String])] = []
        var bareCatalog = false   // an Assets.car chosen by itself: nothing says which of its icons are the app's
    }

    /// One of the icons an app brings.
    struct AppIcon {
        enum Kind: Equatable {
            case layered      // an Icon Composer layer stack
            case flat         // an icon set in the catalog
            case file(URL)    // a picture beside the catalog (Duolingo's StreakSaverAppIcon@3x.png)
        }
        var name: String
        var kind: Kind
    }

    enum Failure: LocalizedError {
        case noCatalog(String), noIcon(String)
        var errorDescription: String? {
            switch self {
            case .noCatalog(let s): "“\(s)” has no asset catalog (Assets.car) to import an icon from."
            case .noIcon(let s): "“\(s)” has no app icon that Vitro can import."
            }
        }
    }

    /// Unzipped .ipa files and imported icons until they are saved somewhere else (this launch's folder; see ImportsFolder).
    static var tempFolder: URL { ImportsFolder.session }

    /// Finds the catalog and icon name of a .app (macOS or iOS), an .ipa (unzipped into a temporary folder) or an
    /// Assets.car.
    static func source(for url: URL) throws -> Source {
        let title = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "car":
            // A catalog inside an app is named after the app.
            let app = url.pathComponents.last { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
            return Source(catalog: url, iconName: nil, title: app ?? title, mac: url.path.contains(".app/Contents/"), bareCatalog: true)
        case "ipa":
            let dest = tempFolder.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", url.path, dest.path]
            try p.run()
            p.waitUntilExit()
            let payload = dest.appendingPathComponent("Payload")
            guard p.terminationStatus == 0,
                  let app = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil))?
                      .first(where: { $0.pathExtension == "app" }) else { throw Failure.noCatalog(url.lastPathComponent) }
            var s = try source(for: app)
            s.title = app.deletingPathExtension().lastPathComponent
            return s
        default:
            // macOS: Contents/Info.plist and Contents/Resources/Assets.car. iOS: both at the top. Mac Catalyst / iOS apps
            // installed on a Mac keep the iOS app in Wrapper.
            let fm = FileManager.default
            var root = url
            if !fm.fileExists(atPath: url.appendingPathComponent("Contents").path),
               let wrapped = (try? fm.contentsOfDirectory(at: url.appendingPathComponent("Wrapper"), includingPropertiesForKeys: nil))?
                   .first(where: { $0.pathExtension == "app" }) {
                root = wrapped
            }
            let mac = fm.fileExists(atPath: root.appendingPathComponent("Contents/Info.plist").path)
            let info = root.appendingPathComponent(mac ? "Contents/Info.plist" : "Info.plist")
            let car = root.appendingPathComponent(mac ? "Contents/Resources/Assets.car" : "Assets.car")
            let plist = (try? Data(contentsOf: info)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
            let display = plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String ?? title
            var icns: URL?
            if mac, var file = plist["CFBundleIconFile"] as? String {
                if URL(fileURLWithPath: file).pathExtension.isEmpty { file += ".icns" }
                let u = root.appendingPathComponent("Contents/Resources").appendingPathComponent(file)
                if fm.fileExists(atPath: u.path) { icns = u }
            }
            // The icon file named is not there, or none is named, but the usual one is (Bluetooth's UI server).
            if mac, icns == nil, !fm.fileExists(atPath: car.path) {
                let u = root.appendingPathComponent("Contents/Resources/AppIcon.icns")
                if fm.fileExists(atPath: u.path) { icns = u }
            }
            let icons = mac ? [:] : declaredIcons(plist)
            // An iOS app from before asset catalogs: its icon as pictures.
            if !mac { icns = pictureFile(icons[""] ?? [], in: root) }
            let hasCatalog = fm.fileExists(atPath: car.path)
            guard hasCatalog || icns != nil else { throw Failure.noCatalog(url.lastPathComponent) }
            let families = plist["UIDeviceFamily"] as? [Int] ?? []
            return Source(catalog: hasCatalog ? car : nil, iconFile: icns, iconName: iconName(plist), title: display, mac: mac,
                          watch: families == [4], folder: mac ? nil : root,
                          alternates: icons.filter { $0.key != "" }.map { (name: $0.key, files: $0.value) }
                              .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    /// The icons an iOS app's Info.plist declares, iPhone's and iPad's together: catalog name → picture files, the app's
    /// own under "".
    static func declaredIcons(_ plist: [String: Any]) -> [String: [String]] {
        func files(_ o: [String: Any]) -> [String] {
            (o["CFBundleIconFiles"] as? [String] ?? []) + [o["CFBundleIconFile"] as? String].compactMap { $0 }
        }
        var out = ["": files(plist)]
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            guard let icons = plist[key] as? [String: Any] else { continue }
            if let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] { out[""]! += files(primary) }
            for (name, value) in icons["CFBundleAlternateIcons"] as? [String: Any] ?? [:] {
                guard let icon = value as? [String: Any] else { continue }
                out[icon["CFBundleIconName"] as? String ?? name, default: []] += files(icon)
            }
        }
        return out
    }

    /// The largest picture that `names` (CFBundleIconFiles) stand for: "Name" is Name.png, Name@2x.png, Name@3x~ipad.png…
    static func pictureFile(_ names: [String], in folder: URL) -> URL? {
        func base(_ file: String) -> String {
            var n = file
            if n.lowercased().hasSuffix(".png") { n.removeLast(4) }
            for end in ["~ipad", "~iphone"] where n.hasSuffix(end) { n.removeLast(end.count) }
            for end in ["@2x", "@3x"] where n.hasSuffix(end) { n.removeLast(end.count) }
            return n
        }
        var best: (url: URL, width: Int)?
        for (sub, wanted) in Dictionary(grouping: Set(names), by: { ($0 as NSString).deletingLastPathComponent }) {
            let bases = Set(wanted.map { base(($0 as NSString).lastPathComponent) })
            let dir = sub.isEmpty ? folder : folder.appendingPathComponent(sub)
            for file in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            where file.lowercased().hasSuffix(".png") && bases.contains(base(file)) {
                let url = dir.appendingPathComponent(file)
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = size[kCGImagePropertyPixelWidth] as? Int, width > best?.width ?? 0 else { continue }
                best = (url, width)
            }
        }
        return best?.url
    }

    /// Every icon that can be imported from `source`: its layer stacks, then its flat icons — the app's own and the
    /// alternates it declares, or for a catalog alone every icon set in it. actool adds a flat copy of each layered icon,
    /// under the same name, for older systems: listed once.
    static func icons(of source: Source) throws -> [AppIcon] {
        let catalog = try source.catalog.map { try GRCatalog(url: $0) }
        var out = (catalog?.iconStackNames() ?? []).map { AppIcon(name: $0, kind: .layered) }
        var seen = Set(out.map(\.name))
        if source.bareCatalog {
            return out + (catalog?.flatIconNames() ?? []).filter { !seen.contains($0) }.map { AppIcon(name: $0, kind: .flat) }
        }
        func add(_ name: String, _ picture: () -> URL?) {
            guard !seen.contains(name) else { return }
            if catalog?.flatIcon(name) != nil {
                out.append(AppIcon(name: name, kind: .flat))
            } else if let file = picture() {
                out.append(AppIcon(name: name, kind: .file(file)))
            } else {
                return
            }
            seen.insert(name)
        }
        // (An app whose catalog has stacks but none for the name it gives: the stacks alone, unless a flat icon has it.)
        if source.iconName != nil || out.isEmpty { add(source.iconName ?? "AppIcon") { out.isEmpty ? source.iconFile : nil } }
        for a in source.alternates { add(a.name) { source.folder.flatMap { pictureFile(a.files, in: $0) } } }
        return out
    }

    /// The one of `icons` that is the app's own, when that is clear.
    static func ownIcon(_ icons: [AppIcon], of source: Source) -> AppIcon? {
        icons.first { $0.name == source.iconName } ?? (icons.count == 1 ? icons[0] : nil)
    }

    /// The Liquid Glass the icon's own system gives it when it is flat; nil for a layered icon and for one the system keeps
    /// flat. `generation`: the design generation of that system, 26 or 27.
    static func autoGlass(_ icon: AppIcon, from source: Source, catalog: GRCatalog? = nil, generation: Int = 27) -> GRAutoGlass? {
        var image: CGImage?, dark: CGImage?, tinted: CGImage?
        switch icon.kind {
        case .layered: return nil
        case .file(let url): image = largestImage(url)
        case .flat:
            guard let catalog = catalog ?? source.catalog.flatMap({ try? GRCatalog(url: $0) }) else { return nil }
            image = catalog.flatIcon(icon.name)
            dark = catalog.darkFlatIcon(icon.name)
            tinted = catalog.tintedFlatIcon(icon.name)
        }
        guard let image else { return nil }
        return GRAutoGlass(image: image, dark: dark, tinted: tinted, system: glassSystem(of: source, image: image), generation: generation)
    }

    /// Whose rules apply. A catalog by itself doesn't say: a Mac's icon has margins, an iPhone's fills its square.
    static func glassSystem(of source: Source, image: CGImage) -> GRAutoGlassSystem {
        if source.watch { return .watch }
        return source.mac || (source.bareCatalog && cornerIsClear(image)) ? .mac : .phone
    }

    /// That system's name; nil when none of `icons` is flat.
    static func glassSystemName(for icons: [AppIcon], of source: Source, catalog: GRCatalog?) -> String? {
        guard let flat = icons.first(where: { $0.kind != .layered }) else { return nil }
        if source.watch { return "watchOS" }
        // (Only a catalog by itself needs its picture looked at, and its icons are all in it.)
        let image = source.bareCatalog ? catalog?.flatIcon(flat.name) : nil
        return source.mac || image.map { glassSystem(of: source, image: $0) == .mac } == true ? "macOS" : "iOS"
    }

    private static func cornerIsClear(_ image: CGImage) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixel[3] < 128
    }

    /// Writes `icon`, one of `source`'s, as `folder/title.icon`; `glass` (autoGlass) is its flat artwork as layers.
    static func makeIcon(_ icon: AppIcon, from source: Source, title: String, in folder: URL, glass: GRAutoGlass? = nil) throws -> Result {
        if let glass { return try makeIcon(glass, title: title, in: folder, watch: source.watch) }
        if case .file(let picture) = icon.kind {
            return try makeIcon(catalog: nil, name: icon.name, title: title, in: folder, iconFile: picture, watch: source.watch)
        }
        return try makeIcon(catalog: source.catalog, name: icon.name, title: title, in: folder, iconFile: source.iconFile, watch: source.watch)
    }

    private static func makeIcon(_ glass: GRAutoGlass, title: String, in folder: URL, watch: Bool) throws -> Result {
        let stacks = ["light", "dark", "tinted"].compactMap { v in (glass.stacks[v] as? [String: Any]).map { (variant: v, stack: $0) } }
        var result = try writeIcon(stacks: stacks, to: folder.appendingPathComponent(safe(title) + ".icon"), watch: watch)
        var note = "This icon wasn’t made with Icon Composer. Its artwork was cut out into one Liquid Glass layer, as the system does."
        let groups = stacks.first?.stack["groups"] as? [[String: Any]]
        if let raw = (groups?.last?["layers"] as? [[String: Any]])?.first?["image"], CFGetTypeID(raw as CFTypeRef) == CGImage.typeID {
            note += sizeNote(raw as! CGImage)
        }
        result.notes.append(note)
        return result
    }

    /// What to say of a flat icon that is smaller than the canvas.
    private static func sizeNote(_ image: CGImage) -> String {
        max(image.width, image.height) < Int(IconFile.canvas) ? " The largest size the app has is \(image.width) × \(image.height) pixels." : ""
    }

    /// A small picture of `icon` to choose it by, in the shape its system gives it.
    static func picture(of icon: AppIcon, from source: Source, catalog: GRCatalog?, pixels: Int) -> CGImage? {
        let image: CGImage?
        switch icon.kind {
        case .layered:
            let watch = catalog?.isWatchStack(icon.name) == true
            return catalog?.renderStack(icon.name, dark: false, clear: false, pixels: CGFloat(pixels), deviceClass: watch ? Platform.watch.deviceClass : 0)
        case .flat: image = catalog?.flatIcon(icon.name)
        case .file(let url): image = largestImage(url)
        }
        guard let image, let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        ctx.interpolationQuality = .high
        if !source.mac {   // (a Mac's flat icon has its own shape and margins)
            ctx.addPath(source.watch ? CGPath(ellipseIn: rect, transform: nil) : ConcentricRing.continuous(rect, rect.width * 0.225))
            ctx.clip()
        }
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    /// The same for a flat icon with its system's glass.
    static func picture(of glass: GRAutoGlass, from source: Source, pixels: Int) -> CGImage? {
        glass.render(.light, pixels: CGFloat(pixels), deviceClass: source.watch ? Platform.watch.deviceClass : 0)
    }

    /// CFBundleIconName, or the primary icon's name under CFBundleIcons (iOS).
    static func iconName(_ plist: [String: Any]) -> String? {
        if let n = plist["CFBundleIconName"] as? String { return n }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let primary = (plist[key] as? [String: Any])?["CFBundlePrimaryIcon"] {
                if let n = primary as? String { return n }
                if let n = (primary as? [String: Any])?["CFBundleIconName"] as? String { return n }
            }
        }
        return nil
    }

    /// The SVG with its hex colours (fill, stroke, stop-color… as attributes or in style) written as
    /// color(display-p3 r g b), the same numbers in Display P3, which CoreSVG reads.
    static func displayP3Colors(_ svg: Data) -> Data {
        guard let text = String(data: svg, encoding: .utf8) else { return svg }
        return Data(SVGColors.displayP3(text).utf8)
    }

    // MARK: Languages

    /// Which artwork comes in where a layer differs by language (Dictionary's glyph in 9 languages, Font Book's in 19):
    /// the language the system shows, or every language as its own layer, the system's shown and the others hidden.
    enum Languages { case system, all }

    /// File ▸ Import All Languages.
    static var chosenLanguages: Languages { UserDefaults.standard.bool(forKey: "importAllLanguages") ? .all : .system }

    /// The localization (of a catalog's `available` ones) the system shows, from the first preferred language:
    /// "zh-Hans-CN" → zh_CN, "zh-Hant-TW" → zh_TW, "zh-Hant-HK" → zh_HK (else zh_TW), "ja-JP" → ja; nil when the
    /// catalog has none for it (its default artwork, which English and most languages see).
    static func systemLocalization(_ available: [String], preferred: [String] = Locale.preferredLanguages) -> String? {
        guard let first = preferred.first else { return nil }
        let locale = Locale(identifier: first)
        guard let lang = locale.language.languageCode?.identifier else { return nil }
        let region = locale.region?.identifier, script = locale.language.script?.identifier
        var candidates: [String] = []
        if let region { candidates.append(lang + "_" + region) }
        if lang == "zh" {
            let traditional = script == "Hant" || ["TW", "HK", "MO"].contains(region ?? "")
            candidates += !traditional ? ["zh_CN"] : (region == "HK" || region == "MO") ? ["zh_HK", "zh_TW"] : ["zh_TW", "zh_HK"]
        }
        candidates.append(lang)
        return candidates.first { available.contains($0) }
    }

    /// A layer's artwork as bytes, to tell languages' artwork apart.
    private static func artworkKey(_ l: [String: Any]) -> Data? {
        if let svg = l["svg"] as? Data { return svg }
        if let raw = l["image"], CFGetTypeID(raw as CFTypeRef) == CGImage.typeID, let d = (raw as! CGImage).dataProvider?.data { return d as Data }
        return nil
    }

    /// Puts a catalog's localized artwork into `stacks` (fetched with its default artwork; `appearances` are the catalog
    /// names they came from). Layers are compared across the catalog's localizations in the first appearance; languages
    /// with the same artwork share a layer ("1.latin (zh_TW, zh_HK)"). Returns notes for the person.
    static func localize(_ stacks: inout [(variant: String, stack: [String: Any])], appearances: [String], catalog: GRCatalog,
                         name: String, languages: Languages) -> [String] {
        let locs = catalog.localizations
        guard !locs.isEmpty, !stacks.isEmpty else { return [] }
        let shown = systemLocalization(locs)
        func groups(_ s: [String: Any]?) -> [[String: Any]] { s?["groups"] as? [[String: Any]] ?? [] }
        func layers(_ g: [String: Any]) -> [[String: Any]] { g["layers"] as? [[String: Any]] ?? [] }
        // In the first appearance: for each localized layer (group, layer), the languages per distinct artwork.
        let base = groups(stacks[0].stack)
        let firstLocalized = Dictionary(uniqueKeysWithValues: locs.compactMap { l in
            catalog.iconStack(name, appearance: appearances[0], localization: l).map { (l, groups($0 as? [String: Any])) }
        })
        var plan: [[Int]: [[String]]] = [:]   // [group, layer] → language lists, "" for the default
        for (gi, g) in base.enumerated() {
            for (li, l) in layers(g).enumerated() {
                guard let key = artworkKey(l) else { continue }
                var variants: [(key: Data, langs: [String])] = [(key, [""])]
                for loc in locs {
                    guard let lg = firstLocalized[loc], gi < lg.count, li < layers(lg[gi]).count,
                          layers(lg[gi])[li]["name"] as? String == l["name"] as? String,
                          let k = artworkKey(layers(lg[gi])[li]) else { continue }
                    if let i = variants.firstIndex(where: { $0.key == k }) { variants[i].langs.append(loc) } else { variants.append((k, [loc])) }
                }
                if variants.count > 1 { plan[[gi, li]] = variants.map(\.langs) }
            }
        }
        guard !plan.isEmpty else { return [] }
        // Each appearance's localized stacks, then the layers replaced.
        var localizedLayerNames: [String] = []
        for si in stacks.indices {
            let byLang = Dictionary(uniqueKeysWithValues: locs.compactMap { l in
                catalog.iconStack(name, appearance: appearances[si], localization: l).map { (l, groups($0 as? [String: Any])) }
            })
            var gs = groups(stacks[si].stack)
            for gi in gs.indices {
                var ls = layers(gs[gi])
                for li in ls.indices.reversed() {
                    guard let variants = plan[[gi, li]] else { continue }
                    let original = ls[li]
                    func layer(for langs: [String]) -> [String: Any] {
                        guard let lang = langs.first, !lang.isEmpty, let lg = byLang[lang], gi < lg.count, li < layers(lg[gi]).count else { return original }
                        return layers(lg[gi])[li]
                    }
                    let visible = variants.firstIndex { $0.contains(shown ?? "") } ?? 0
                    let full = original["name"] as? String ?? "Layer"
                    if si == 0 { localizedLayerNames.append(URL(fileURLWithPath: full).lastPathComponent) }
                    switch languages {
                    case .system:
                        var l = layer(for: variants[visible])
                        l["name"] = full
                        ls[li] = l
                    case .all:
                        let copies = variants.enumerated().map { (i, langs) -> [String: Any] in
                            var l = layer(for: langs)
                            l["name"] = full + " (" + langs.map { $0.isEmpty ? "default" : $0 }.joined(separator: ", ") + ")"
                            if i != visible { l["hiddenEverywhere"] = true }
                            return l
                        }
                        ls.replaceSubrange(li...li, with: copies)
                    }
                }
                gs[gi]["layers"] = ls
            }
            stacks[si].stack["groups"] = gs
        }
        let named = localizedLayerNames.map { "“\($0)”" }.joined(separator: ", ")
        let showing = shown.map { "the system’s language (\($0))" } ?? "the default (the system’s language has none of its own)"
        switch languages {
        case .system:
            return ["\(named) differs by language (\(locs.count) besides the default); it came in in \(showing). Turn on File ▸ Import All Languages to bring in every language as a hidden layer."]
        case .all:
            return ["\(named) came in once per language, as layers named after them; \(showing) is shown and the others are hidden. Show one in the layer list to see it."]
        }
    }

    static func stackNames(_ catalog: URL?) throws -> [String] {
        guard let catalog else { return [] }
        return try GRCatalog(url: catalog).iconStackNames()
    }

    // MARK: Building the .icon

    /// What came back: the new .icon and anything the person should know about it.
    struct Result {
        var url: URL
        var notes: [String] = []
    }

    /// The appearances an icon.json knows, and the catalog names they were compiled under.
    private static let appearanceNames: [(variant: String, names: [String])] = [
        ("light", ["NSAppearanceNameAqua", "UIAppearanceLight"]),
        ("dark", ["NSAppearanceNameDarkAqua", "UIAppearanceDark"]),
        ("tinted", ["ISAppearanceTintable"]),
    ]

    /// Writes the icon `name` from `catalog` as `folder/title.icon` (replacing one that is there). A catalog without a layer
    /// stack of that name gives its flat image as a single layer (apps made before Icon Composer), else `iconFile` does.
    static func makeIcon(catalog url: URL?, name: String, title: String, in folder: URL, iconFile: URL? = nil, watch: Bool = false,
                         languages: Languages = IconImport.chosenLanguages) throws -> Result {
        let catalog = try url.map { try GRCatalog(url: $0) }
        let fm = FileManager.default
        let out = folder.appendingPathComponent(safe(title) + ".icon")
        try? fm.removeItem(at: out)
        let assets = out.appendingPathComponent("Assets")
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)

        let available = Set(catalog?.appearanceNames ?? [])
        var stacks: [(variant: String, stack: [String: Any])] = []
        var used: [String] = []   // the catalog's appearance name for each stack
        for (variant, names) in appearanceNames {
            for n in names where available.contains(n) {
                if let s = catalog?.iconStack(name, appearance: n) as? [String: Any] { stacks.append((variant, s)); used.append(n); break }
            }
        }
        var result = Result(url: out)
        if let catalog { result.notes += localize(&stacks, appearances: used, catalog: catalog, name: name, languages: languages) }
        var root: [String: Any]
        if stacks.isEmpty {
            guard let image = catalog?.flatIcon(name) ?? iconFile.flatMap(largestImage) else { throw Failure.noIcon(title) }
            let dark = catalog?.darkFlatIcon(name)
            root = try flatIcon(image, dark: dark, canvas: watch ? SceneDocument.watchCanvas : IconFile.canvas, assets: assets)
            var note = "This icon wasn’t made with Icon Composer. It was imported as a single image" + (dark == nil ? "." : ", with another for Dark.")
            note += sizeNote(image)
            result.notes.append(note)
        } else {
            var builder = Builder(assets: assets, stacks: stacks)
            root = try builder.build()
            result.notes += builder.notes
        }
        // A watchOS icon (its stack filed under the watch idiom, or a watch app's flat icon): for watchOS alone, so it
        // opens round, on the watch canvas. (Made for both, it opened as a rounded square.)
        if watch || catalog?.isWatchStack(name) == true { root["supported-platforms"] = ["circles": ["watchOS"]] }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: out.appendingPathComponent("icon.json"))
        return result
    }

    /// The largest picture in an .icns.
    static func largestImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var best: CGImage?
        for i in 0..<CGImageSourceGetCount(source) {
            if let im = CGImageSourceCreateImageAtIndex(source, i, nil), im.width > best?.width ?? 0 { best = im }
        }
        return best
    }

    /// Writes `stacks` (variant → a stack in GRCatalog's format; the first is the base) as `out`, a new .icon.
    static func writeIcon(stacks: [(variant: String, stack: [String: Any])], to out: URL, watch: Bool = false) throws -> Result {
        let fm = FileManager.default
        try? fm.removeItem(at: out)
        let assets = out.appendingPathComponent("Assets")
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        var builder = Builder(assets: assets, stacks: stacks)
        var root = try builder.build()
        if watch { root["supported-platforms"] = ["circles": ["watchOS"]] }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: out.appendingPathComponent("icon.json"))
        return Result(url: out, notes: builder.notes)
    }

    /// An icon from one picture filling the canvas (and another in Dark), with Icon Composer's effects off.
    private static func flatIcon(_ image: CGImage, dark: CGImage?, canvas: Double, assets: URL) throws -> [String: Any] {
        func write(_ image: CGImage, _ name: String) throws -> [String: Any] {
            guard Rasterizer.writePNG(image, to: assets.appendingPathComponent(name)) else { throw CocoaError(.fileWriteUnknown) }
            return ["scale": round5(canvas / Double(image.width)), "translation-in-points": [0, 0]]
        }
        func perAppearance(_ light: Any, _ dark: Any) -> [[String: Any]] { [["value": light], ["appearance": "dark", "value": dark]] }
        var layer: [String: Any] = ["name": "Icon", "glass": false]
        let place = try write(image, "Icon.png")
        if let dark {
            layer["image-name-specializations"] = perAppearance("Icon.png", "Icon Dark.png")
            let darkPlace = try write(dark, "Icon Dark.png")
            if same(place, darkPlace) { layer["position"] = place } else { layer["position-specializations"] = perAppearance(place, darkPlace) }
        } else {
            layer["image-name"] = "Icon.png"
            layer["position"] = place
        }
        let group: [String: Any] = [
            "name": "Group", "layers": [layer], "specular": false, "shadow": ["kind": "none", "opacity": 0.5],
            "translucency": ["enabled": false, "value": 0.5], "lighting": "individual",
        ]
        var root: [String: Any] = ["groups": [group], "supported-platforms": IconFile.defaultPlatforms]
        // Dark artwork may leave its background out (Apple's templates do): iOS puts it on System Dark.
        if dark == nil { root["fill"] = "system-light" } else { root["fill-specializations"] = perAppearance("system-light", "system-dark") }
        return root
    }

    private struct Builder {
        let assets: URL
        let stacks: [(variant: String, stack: [String: Any])]
        var notes: [String] = []
        private var written: [String: (data: Data, file: String)] = [:]   // asset name → what was written for it
        private var usedFiles = Set<String>()

        init(assets: URL, stacks: [(variant: String, stack: [String: Any])]) {
            self.assets = assets
            self.stacks = stacks
        }

        var base: String { stacks[0].variant }

        mutating func build() throws -> [String: Any] {
            var root: [String: Any] = ["supported-platforms": IconFile.defaultPlatforms]
            let size = stacks[0].stack["size"] as? [Double] ?? [1024, 1024]
            let canvas = CGSize(width: size.first ?? 1024, height: size.last ?? 1024)
            var backgrounds: [String: Any] = [:]
            for (v, s) in stacks {
                backgrounds[v] = (s["background"] as? [String: Any]).map { fillJSON($0, root: true) } ?? "automatic"
            }
            put(&root, "fill", backgrounds)
            // One "fill" for all appearances turns System Dark in Dark: a background that stays has to be named there.
            if base != "dark", let dark = backgrounds["dark"], !(dark is String), IconImport.same(dark, backgrounds[base]!) {
                let others = (root["fill-specializations"] as? [[String: Any]])?.dropFirst() ?? []
                root["fill"] = nil
                root["fill-specializations"] = [["value": dark], ["appearance": "dark", "value": dark]] + others
            }

            // Groups, then each group's layers, matched across appearances by name (top to bottom in icon.json).
            let groupLists = stacks.map { ($0.variant, $0.stack["groups"] as? [[String: Any]] ?? []) }
            let groups = IconImport.merge(groupLists) { $0["name"] as? String ?? "" }
            var groupsJSON: [[String: Any]] = []
            var features: [String] = []
            for slot in groups {
                var g: [String: Any] = [:]
                let any = slot.values.first!
                var name = any["name"] as? String ?? "Group"
                if let slash = name.firstIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
                g["name"] = name
                func each(_ f: ([String: Any]) -> Any) -> [String: Any] {
                    Dictionary(uniqueKeysWithValues: stacks.map { s in (s.variant, f(slot[s.variant] ?? any)) })
                }
                put(&g, "hidden", Dictionary(uniqueKeysWithValues: stacks.map { ($0.variant, slot[$0.variant] == nil) }))
                put(&g, "opacity", each { round5(number($0["opacity"], 1)) })
                put(&g, "blend-mode", each { blendName($0["blendMode"]) })
                put(&g, "lighting", each { bool($0["individualLighting"], true) ? "individual" : "combined" })
                put(&g, "specular", each { o -> Any in
                    guard bool(o["specular"], true) else { return false }
                    switch Int(number(o["specularPlacement"], 0)) {
                    case 1: return "inside"
                    case 2: return "outside"
                    default: return true
                    }
                })
                put(&g, "shadow", each { o -> Any in
                    let kind = [0: "none", 2: "layer-color"][Int(number(o["shadowStyle"], 3))] ?? "neutral"
                    return ["kind": kind, "opacity": round5(number(o["shadowOpacity"], 0.5))]
                })
                put(&g, "translucency", each { o -> Any in
                    let t = round5(number(o["translucency"], 0))
                    return ["enabled": t > 0, "value": t]
                })
                let blur = each { o -> Any in let b = round5(number(o["blur"], 0)); return b > 0 ? b : NSNull() }
                if blur.values.contains(where: { !($0 is NSNull) }) { put(&g, "blur-material", blur) }
                let refraction = each { o -> Any in
                    let s = round5(number(o["refractionStrength"], 0)), d = round5(number(o["refractionHeight"], 0))
                    return ["enabled": s != 0 || d != 0, "strength": s, "depth": d]
                }
                if refraction.values.contains(where: { ($0 as? [String: Any])?["enabled"] as? Bool == true }) {
                    put(&g, "refractivity", refraction)
                    if !features.contains("refractivity") { features.append("refractivity") }
                }
                if g["specular"] is String || (g["specular-specializations"] as? [[String: Any]])?.contains(where: { $0["value"] is String }) == true {
                    if !features.contains("specular-location") { features.append("specular-location") }
                }

                let layerLists = stacks.map { s in (s.variant, slot[s.variant]?["layers"] as? [[String: Any]] ?? []) }
                let layers = IconImport.merge(layerLists) { $0["name"] as? String ?? "" }
                var layersJSON: [[String: Any]] = []
                for l in layers {
                    layersJSON.append(try layerJSON(l, canvas: canvas))
                }
                g["layers"] = Array(layersJSON.reversed())
                groupsJSON.append(g)
            }
            root["groups"] = Array(groupsJSON.reversed())
            if !features.isEmpty { root["features"] = features }
            return root
        }

        private mutating func layerJSON(_ slot: [String: [String: Any]], canvas: CGSize) throws -> [String: Any] {
            let any = stacks.compactMap { slot[$0.variant] }.first!
            let assetName = any["name"] as? String ?? "Layer"
            let short = URL(fileURLWithPath: assetName).lastPathComponent
            var o: [String: Any] = ["name": short]
            // A compiled layer's artwork is one asset in every appearance; GRAutoGlass's has a picture for each.
            var files: [String: URL] = [:]
            for s in stacks where files.isEmpty || any["artwork"] != nil { files[s.variant] = try asset(slot[s.variant] ?? any) }
            put(&o, "image-name", files.mapValues(\.lastPathComponent))
            let naturals = files.mapValues { Rasterizer.naturalSize(path: $0.path) ?? CGSize(width: 1024, height: 1024) }
            func each(_ f: ([String: Any]) -> Any) -> [String: Any] {
                eachVariant { f($1) }
            }
            func eachVariant(_ f: (String, [String: Any]) -> Any) -> [String: Any] {
                Dictionary(uniqueKeysWithValues: stacks.map { s in (s.variant, f(s.variant, slot[s.variant] ?? any)) })
            }
            let hidden = Dictionary(uniqueKeysWithValues: stacks.map { ($0.variant, slot[$0.variant] == nil) })
            if stacks.contains(where: { slot[$0.variant]?["hiddenEverywhere"] as? Bool == true }) {
                o["hidden"] = true   // another language's artwork (IconImport.localize): shown by hand
            } else if hidden.values.contains(true) {
                put(&o, "hidden", hidden)
            }
            put(&o, "opacity", each { round5(number($0["opacity"], 1)) })
            let blend = each { blendName($0["blendMode"]) }
            if blend.values.contains(where: { $0 as? String != "normal" }) { put(&o, "blend-mode", blend) }
            put(&o, "glass", each { bool($0["glass"], true) })
            // Compiled Flippable: mirrored in right-to-left languages (Apps, Calendar, Contacts, Reminders… measured).
            if stacks.contains(where: { slot[$0.variant]?["flippable"] as? Bool == true }) { o["asset-mirroring"] = ["mirrorable": true] }
            let fills = each { l -> Any in (l["fill"] as? [String: Any]).map { fillJSON($0, root: false) } ?? "automatic" }
            // No fill is the artwork's own colours. Beside another appearance's fill that is "none": an "automatic" in
            // Dark or Mono draws Default's fill (`Styled.drawnVariant`).
            if fills.values.contains(where: { $0 as? String != "automatic" }) { put(&o, "fill", fills.mapValues { $0 as? String == "automatic" ? "none" : $0 }) }
            put(&o, "position", eachVariant { v, l -> Any in
                let natural = naturals[v] ?? naturals[base]!
                let f = l["frame"] as? [Double] ?? [0, 0, natural.width, natural.height]
                let p = IconImport.place(frame: CGRect(x: f[0], y: f[1], width: f[2], height: f[3]), natural: natural, canvas: canvas)
                return ["scale": p.scale, "translation-in-points": [p.x, p.y]]
            })
            return o
        }

        /// The layer's artwork in Assets (each asset once; a name used for two different pictures gets a number).
        private mutating func asset(_ l: [String: Any]) throws -> URL {
            let name = l["artwork"] as? String ?? l["name"] as? String ?? "Layer"
            let data: Data, ext: String
            if let svg = l["svg"] as? Data {
                // A vector compiled as Display P3 (CoreUI colour space 3) has its colours drawn as P3 values, but CoreSVG
                // writes them out as plain hex, which ictool reads as sRGB (Now Playing's bars came out 14 levels duller).
                // (Also every colour tagged Display P3 in a rendition not marked so: Chrome's, 1.8 levels duller.)
                data = (l["colorsP3"] as? Bool) == true ? IconImport.displayP3Colors(svg) : svg
                ext = "svg"
            } else if let raw = l["image"], CFGetTypeID(raw as CFTypeRef) == CGImage.typeID {
                let image = raw as! CGImage
                let out = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(dest, image, nil)
                guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
                data = out as Data; ext = "png"
            } else {
                data = Data(IconFile.emptySVG.utf8); ext = "svg"
                notes.append("“\(URL(fileURLWithPath: name).lastPathComponent)” had no artwork Vitro could read; it is an empty layer.")
            }
            if l["artwork"] != nil, let same = written.values.first(where: { $0.data == data }) { return assets.appendingPathComponent(same.file) }
            if let w = written[name], w.data == data { return assets.appendingPathComponent(w.file) }
            let base = IconImport.safe(URL(fileURLWithPath: name).lastPathComponent)
            var file = base + "." + ext, i = 2
            while usedFiles.contains(file.lowercased()) { file = "\(base) \(i).\(ext)"; i += 1 }
            usedFiles.insert(file.lowercased())
            try data.write(to: assets.appendingPathComponent(file))
            if written[name] == nil { written[name] = (data, file) }
            return assets.appendingPathComponent(file)
        }

        /// Writes `key` as one value when every appearance has the same, else as specializations of the base value.
        private func put(_ o: inout [String: Any], _ key: String, _ values: [String: Any]) {
            guard let baseValue = values[base] else { return }
            let others = stacks.dropFirst().compactMap { s -> [String: Any]? in
                guard let v = values[s.variant], !IconImport.same(v, baseValue) else { return nil }
                return ["appearance": s.variant, "value": v]
            }
            if others.isEmpty {
                o[key] = baseValue
            } else {
                o[key + "-specializations"] = [["value": baseValue]] + others
            }
        }
    }

    // MARK: Values

    /// Matches items across appearances by their keys (longest common subsequence against what is matched so far);
    /// returns the items bottom to top, each with its value per appearance (missing where that appearance has none).
    static func merge(_ lists: [(String, [[String: Any]])], key: ([String: Any]) -> String) -> [[String: [String: Any]]] {
        var merged: [[String: [String: Any]]] = []
        for (variant, items) in lists {
            let a = merged.map { slot in key(slot.values.first!) }, b = items.map(key)
            // LCS table
            var t = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    t[i][j] = a[i] == b[j] && merged[i][variant] == nil ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
                }
            }
            var out: [[String: [String: Any]]] = []
            var i = 0, j = 0
            while i < a.count || j < b.count {
                if i < a.count, j < b.count, a[i] == b[j], merged[i][variant] == nil, t[i][j] == t[i + 1][j + 1] + 1 {
                    var slot = merged[i]; slot[variant] = items[j]; out.append(slot); i += 1; j += 1
                } else if i < a.count, j == b.count || t[i + 1][j] >= t[i][j + 1] {
                    out.append(merged[i]); i += 1
                } else {
                    out.append([variant: items[j]]); j += 1
                }
            }
            merged = out
        }
        return merged
    }

    /// The layer's translation and scale in icon.json from its compiled frame (canvas points, origin rounded down, size
    /// rounded). Several translations and scales give the same frame. In the sample icons Icon Composer kept a layer's
    /// edges on whole points: scales are a whole number of points over the artwork's size, rounded to 5 decimals
    /// (1.08008 = 1106 / 1024), and odd sizes sit at half-point translations (821 pt wide at −0.5); layers left as they
    /// were added (scale 1, centred) are the exception. So the candidate taken is, in this order of weight: an untouched
    /// layer, a "round" scale (1, two decimals, or whole points), edges on whole points, a translation of 0 and in whole
    /// points, and the one nearest the middle of what fits.
    static func place(frame f: CGRect, natural: CGSize, canvas: CGSize) -> (x: Double, y: Double, scale: Double) {
        // Compiled canvases have been 1024 pt, but for watchOS 1088 pt: the 1024 pt artwork 1:1 in its middle, 32 pt in
        // from each side. There only that offset goes (scaled as a canvas of 1024, a watch icon came in 6 % small).
        let watch = abs(canvas.width - 1088) < 0.5
        let k = watch ? 1 : IconFile.canvas / canvas.width, o = watch ? (canvas.width - IconFile.canvas) / 2 : 0
        let f = CGRect(x: f.minX * k - o, y: f.minY * k - o, width: f.width * k, height: f.height * k)
        let c = IconFile.canvas / 2
        let nw = max(natural.width, 1), nh = max(natural.height, 1)
        let eps = 1e-7
        // Scale from the rounded size: N·s within half a point of the stored size, on both axes.
        let sizeLo = max((f.width - 0.5) / nw, (f.height - 0.5) / nh), sizeHi = min((f.width + 0.5) / nw, (f.height + 0.5) / nh)
        func candidates(_ o: Double, _ size: Double, step: Double) -> [Double] {
            let lo = o - c + (size - 0.5) / 2, hi = o - c + 1 + (size + 0.5) / 2
            var out: [Double] = []
            var v = (lo / step).rounded(.up) * step
            while v < hi { out.append(v); v += step }
            return out
        }
        // Origin rounded down: c + t − N·s/2 in [o, o + 1)  ⇔  s in ((c + t − o − 1)·2/N, (c + t − o)·2/N].
        func scaleRange(_ t: Double, _ o: Double, _ n: Double) -> (Double, Double) { ((c + t - o - 1) * 2 / n, (c + t - o) * 2 / n) }
        func whole(_ v: Double) -> Bool { abs(v - v.rounded()) < 0.01 }
        let midX = f.minX + f.width / 2 + 0.5 - c, midY = f.minY + f.height / 2 + 0.5 - c
        var best: (score: Double, x: Double, y: Double, s: Double)?
        for step in [0.5, 0.1] {
            for tx in candidates(f.minX, f.width, step: step) {
                for ty in candidates(f.minY, f.height, step: step) {
                    let (ax, bx) = scaleRange(tx, f.minX, nw), (ay, by) = scaleRange(ty, f.minY, nh)
                    let lo = max(sizeLo - eps, ax + eps, ay + eps), hi = min(sizeHi + eps, bx + eps, by + eps)
                    for (s, round) in scaleOptions(lo, hi, natural: nw) {
                        let w = nw * s, h = nh * s
                        let aligned = whole(w) && whole(h) && whole(c + tx - w / 2) && whole(c + ty - h / 2)
                        let untouched = abs(s - 1) < eps && abs(tx) < eps && abs(ty) < eps
                        let score = (untouched ? -10 : 0) + (aligned ? 0 : 3) + (round ? 0 : 10)
                            + (abs(tx) < eps ? 0 : 0.5) + (abs(ty) < eps ? 0 : 0.5)
                            + (whole(tx) ? 0 : 0.5) + (whole(ty) ? 0 : 0.5) + 0.1 * (abs(tx - midX) + abs(ty - midY))
                        if best == nil || score < best!.score { best = (score, tx, ty, s) }
                    }
                }
            }
            if best != nil { break }
        }
        if let b = best { return (round5(b.x), round5(b.y), round5(b.s)) }
        return (round5(midX), round5(midY), round5(f.width / nw))
    }

    /// Scales in [lo, hi] worth trying, with whether they are "round": 1, the two-decimal one nearest the middle, and
    /// each whole number of points over `natural` (as Icon Composer writes it, 5 decimals); else the one with the
    /// fewest decimals (not round).
    static func scaleOptions(_ lo: Double, _ hi: Double, natural n: Double) -> [(Double, Bool)] {
        guard lo <= hi else { return [] }
        var out: [(Double, Bool)] = []
        if lo <= 1, 1 <= hi { out.append((1, true)) }
        let mid = (lo + hi) / 2
        let first2 = (lo / 0.01).rounded(.up), last2 = (hi / 0.01).rounded(.down)
        if first2 <= last2 { out.append((min(max((mid / 0.01).rounded(), first2), last2) * 0.01, true)) }
        // Icon Composer rounds K / N to 5 decimals, which can land just past K / N itself: look one point further.
        let first = Int((lo * n).rounded(.down)), last = Int((hi * n).rounded(.up))
        if first <= last, last - first < 64 {
            for kk in first...last {
                let v = round5(Double(kk) / n)
                if v >= lo && v <= hi { out.append((Double(kk) / n, true)) }   // exact, so the edges test sees whole points
            }
        }
        if out.isEmpty, let v = simplest(lo, hi) { out.append((v, false)) }
        return out
    }

    /// The number with the fewest decimals (5 at most) in [lo, hi], nearest the middle.
    static func simplest(_ lo: Double, _ hi: Double) -> Double? {
        guard lo <= hi else { return nil }
        for d in 0...5 {
            let step = pow(10, -Double(d))
            let first = (lo / step).rounded(.up), last = (hi / step).rounded(.down)
            if first <= last {
                let mid = ((lo + hi) / 2 / step).rounded()
                return min(max(mid, first), last) * step
            }
        }
        return nil
    }

    static func round5(_ v: Double) -> Double { (v * 100000).rounded() / 100000 }

    static func number(_ v: Any?, _ fallback: Double) -> Double { (v as? NSNumber)?.doubleValue ?? fallback }
    static func bool(_ v: Any?, _ fallback: Bool) -> Bool { (v as? NSNumber)?.boolValue ?? fallback }

    static func blendName(_ v: Any?) -> String {
        IconFile.blendName(BlendMode(rawValue: Int(number(v, 0))) ?? .normal)
    }

    static func same(_ a: Any, _ b: Any) -> Bool {
        (a as AnyObject).isEqual(b as AnyObject)
    }

    /// icon.json's fill for a compiled one (see GRCatalog.h).
    static func fillJSON(_ f: [String: Any], root: Bool) -> Any {
        let name = f["name"] as? String ?? ""
        if name.hasSuffix("/system-light") || name == "system-light" { return "system-light" }
        if name.hasSuffix("/system-dark") || name == "system-dark" { return "system-dark" }
        if let c = f["color"] { return ["solid": colorString(c as! CGColor)] }
        let colors = (f["colors"] as? [Any] ?? []).map { $0 as! CGColor }
        guard let first = colors.first else { return "automatic" }
        if (f["gradientType"] as? NSNumber)?.intValue == 0 || colors.count == 1 {
            return ["automatic-gradient": colorString(first)]
        }
        let start = f["start"] as? [Double] ?? [0.5, 0], end = f["end"] as? [Double] ?? [0.5, 1]
        // CoreUI 975 (iOS 26.5's catalogs) compiled System Light and System Dark backgrounds as plain gradients, top to
        // bottom, of grey (gamma 2.2) 1 → 0.925 and 0.192 → 0.078; CoreUI 1011 (macOS and iOS 27.2) keeps the names and
        // compiles a gradient of those greys drawn in Icon Composer as just that. As gradients ictool draws 26.5's up to
        // 23 levels lighter than the system does; as the names they match (Health's Handwashing: 5.7 → 0.8 levels).
        if root, let v = (f["coreUIVersion"] as? NSNumber)?.intValue, v > 0, v < 1011, colors.count == 2, abs(start[0] - 0.5) < 0.001, abs(start[1]) < 0.001, abs(end[0] - 0.5) < 0.001, abs(end[1] - 1) < 0.001,
           colors.allSatisfy({ $0.colorSpace?.name == CGColorSpace.genericGrayGamma2_2 && ($0.components?.count ?? 0) == 2 && abs($0.alpha - 1) < 0.001 }) {
            let g = colors.map { Double($0.components![0]) }
            if abs(g[0] - 1) < 0.001, abs(g[1] - 0.925) < 0.001 { return "system-light" }
            if abs(g[0] - 0.192) < 0.001, abs(g[1] - 0.078) < 0.001 { return "system-dark" }
        }
        return ["linear-gradient": [colorString(first), colorString(colors[colors.count - 1])],
                "orientation": ["start": ["x": round5(start[0]), "y": round5(start[1])],
                                "stop": ["x": round5(end[0]), "y": round5(end[1])]]]
    }

    /// "display-p3:r,g,b,a" and the like, in the colour's own space where icon.json has a name for it.
    static func colorString(_ c: CGColor) -> String {
        let names: [(CFString, String)] = [
            (CGColorSpace.sRGB, "srgb"), (CGColorSpace.extendedSRGB, "extended-srgb"),
            (CGColorSpace.displayP3, "display-p3"), (CGColorSpace.extendedDisplayP3, "extended-display-p3"),
            (CGColorSpace.genericGrayGamma2_2, "gray"), (CGColorSpace.extendedGray, "extended-gray"),
        ]
        var color = c, prefix = "extended-srgb"
        if let spaceName = c.colorSpace?.name, let match = names.first(where: { $0.0 == spaceName }) {
            prefix = match.1
        } else if let converted = c.converted(to: CGColorSpace(name: CGColorSpace.extendedSRGB)!, intent: .defaultIntent, options: nil) {
            color = converted
        }
        let parts = (color.components ?? []).map { String(format: "%.5f", Double($0)) }
        return prefix + ":" + parts.joined(separator: ",")
    }

    static func safe(_ s: String) -> String {
        let t = String(s.map { "/:\\".contains($0) ? "-" : $0 })
        return t.isEmpty ? "Icon" : t
    }
}
