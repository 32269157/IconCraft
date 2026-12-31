import AppKit

/// --lookcheck [icons] [--appearances default,clear,…] [--out folder]: the exploded view's two switches (Settings ▸ General) and what
/// they rest on, for a plain band that reaches the icon's edge under two lenses of one group that overlap:
/// - flat, where the lenses overlap only the front one bends what is below, as on the canvas;
/// - closed, both switches change nothing: the view opens without a jump;
/// - edge highlights on every layer: laid flat, the band's edge is as light as the canvas's, which it isn't without, and
///   nothing changes away from the edge;
/// - glass through glass: apart, the lenses show what they do in two groups of their own, where the front one always has
///   the other behind it; the same for one that blurs. Without, the front one hides the other's bending.
/// And for glass that blurs in the icon's corner, and any icons given (Default and Dark, whose picture has the stage in it): closed over a
/// bright stage it is what the canvas shows, so leaving the view ends without a jump.
/// `--out`: the pictures of the last two side by side: without, with, as two groups.
extension SelfTest {
    static func runLookCheck() {
        let wanted = value("--appearances").map { $0.split(separator: ",").compactMap { Appearance(rawValue: String($0)) } } ?? Appearance.allCases
        let out = value("--out").map { URL(fileURLWithPath: $0) }
        if let out { try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }
        var failed = false
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            if !ok { failed = true }
            print("\(ok ? "ok" : "FAIL") \(name): \(detail)")
        }
        let grey = CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1), scale = 0.5
        func shape(_ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ colour: RGBA, radius: Double = 0) -> LayerModel {
            var l = LayerModel(name: name, kind: .shape, x: x, y: y, width: width, height: height, radius: radius)
            l.fill = Fill(kind: .solid, color: colour)
            return l
        }
        /// `apart`: the lenses in groups of their own.
        func scene(_ appearance: Appearance, apart: Bool = false, blurs: Bool = false) -> SceneDocument {
            var below = GroupModel(name: "Below", layers: [shape("Band", 512, 150, 1024, 300, RGBA(r: 0.2, g: 0.55, b: 0.9))]
                + [300.0, 480, 660].map { shape("Stripe", $0, 640, 70, 560, RGBA(r: 0.95, g: 0.5, b: 0.15)) })
            for i in below.layers.indices { below.layers[i].glass = false }
            (below.shadow, below.specular) = (.off, .off)
            let lenses = [shape("Back", 610, 560, 440, 440, RGBA(r: 1, g: 1, b: 1, a: 0.05), radius: 220), shape("Front", 430, 660, 440, 440, RGBA(r: 1, g: 1, b: 1, a: 0.05), radius: 220)]
            func glass(_ layers: [LayerModel]) -> GroupModel {
                var g = GroupModel(name: "Glass", layers: layers)
                (g.shadow, g.specular, g.translucencyOn, g.blurOn, g.refractionOn) = (.off, .off, false, false, true)
                (g.refractionStrength, g.refractionHeight) = (0.45, 0.7)
                return g
            }
            var d = IconFile.newDocument()
            d.background = Fill(kind: .solid, color: RGBA(r: 0.85, g: 0.85, b: 0.8))
            d.groups = [below] + (apart ? lenses.map { glass([$0]) } : [glass(lenses)])
            if blurs { for i in 1..<d.groups.count { (d.groups[i].blurOn, d.groups[i].blur) = (true, 0.3) } }
            d.appearance = appearance
            return d
        }

        func checkOne(_ appearance: Appearance) {
            let d = scene(appearance), title = appearance.title, canvas = d.previewCanvas
            let w = Int(canvas.width * scale), h = Int(canvas.height * scale), room = 60   // (room around it: what is beside the icon counts)
            let size = CGSize(width: w + 2 * room, height: h + 2 * room), renderer = ExplodedRenderer(), engine = RenderEngine()
            engine.iconBackdrop = IconBackdrop(color: grey)
            func view(_ d: SceneDocument, depths: [Double], turned: Bool, open: Double, rims: Bool, through: Bool) -> FloatPixels? {
                let p = ExplodeProjection(canvas: canvas, k: scale * (turned ? 0.8 : 1), center: CGPoint(x: size.width / 2, y: size.height / 2), yaw: turned ? -0.4 : 0, pitch: turned ? 0.2 : 0,
                                          spacing: turned ? 50 : 0, depths: depths, distance: turned ? 3.2 * canvas.width * scale : 1e9)
                var r = ExplodedRenderer.Request(document: d, projection: p, viewport: size, scale: scale, stage: grey)
                r.iconBackdrop = IconBackdrop(color: grey)
                (r.amount, r.rims, r.through) = (open, rims, through)
                guard var px = renderer.render(r).picture.flatMap(FloatPixels.init(raw:)) else { return nil }
                for j in stride(from: 0, to: px.p.count, by: 4) { for c in 0..<3 { px.p[j + c] = min(max(px.p[j + c] + (1 - px.p[j + 3]) * 0.5, 0), 1.086) } }
                return px
            }
            /// How far apart two pictures are, in levels, where `counts` (nil: none do).
            func off(_ a: FloatPixels, _ b: FloatPixels, dx: Int = 0, _ counts: (Int, Int) -> Bool = { _, _ in true }) -> Double {
                var sum = 0.0, n = 0.0
                for y in 0..<b.h { for x in 0..<b.w where counts(x, y) { for c in 0..<3 { sum += Double(abs(a[x + dx, y + dx, c] - b[x, y, c])); n += 1 } } }
                return n > 0 ? sum / n * 255 : .infinity
            }
            let depths = ExplodedRenderer.layout(of: d).map(\.depth)
            guard var system = engine.render(d, scale: scale, cached: false).image.map({ FloatPixels($0) }), let flat = view(d, depths: depths, turned: false, open: 0, rims: false, through: false),
                  let closed = view(d, depths: depths, turned: false, open: 0, rims: true, through: true), let lit = view(d, depths: depths, turned: false, open: 1, rims: true, through: false) else { check(title, false, "no picture"); return }
            let shown = system
            for j in stride(from: 0, to: system.p.count, by: 4) { for c in 0..<3 { system.p[j + c] = min(max(system.p[j + c] + (1 - system.p[j + 3]) * 0.5, 0), 1.086) } }

            func within(_ x: Int, _ y: Int, _ cx: Double, _ cy: Double, _ r: Double) -> Bool { hypot(Double(x) / scale - cx, Double(y) / scale - cy) < r }
            let lens = off(flat, system, dx: room) { within($0, $1, 610, 560, 205) && within($0, $1, 430, 660, 205) }
            check("\(title), lenses that overlap, flat", lens < 2, String(format: "%.2f levels off the canvas (at most 2)", lens))
            let jump = off(closed, flat)
            check("\(title), closed", jump == 0, String(format: "the switches change it by %.3f levels (must be 0)", jump))

            func byEdge(_ x: Int, _ y: Int) -> Bool {   // on the band, by the icon's outline
                guard y < Int(280 * scale), shown[x, y, 3] > 0.99 else { return false }
                return [(8, 0), (-8, 0), (0, -8), (6, -6), (-6, -6)].contains { let u = x + $0.0, v = y + $0.1; return u < 0 || v < 0 || u >= w || shown[u, v, 3] < 0.01 }
            }
            let without = off(flat, system, dx: room, byEdge), with = off(lit, system, dx: room, byEdge)
            let most = appearance == .tinted ? 3.5 : 1.5   // (one gray can't follow all three colors of a tint)
            check("\(title), the band's edge", with < most && with < 0.4 * without, String(format: "%.2f levels off the canvas with its highlight (at most %.1f), %.2f without", with, most, without))
            let middle = off(lit, flat) { x, y in x > room + 70 && x < room + w - 70 && y > room + 70 && y < room + h - 70 }
            check("\(title), away from the edge", middle < 0.1, String(format: "the highlight changes %.3f levels (at most 0.1)", middle))

            if !appearance.isMono {
                var corner = IconFile.newDocument()
                corner.background = Fill(kind: .solid, color: RGBA(r: 0.1, g: 0.1, b: 0.1))
                var g = GroupModel(name: "Glass", layers: [shape("Plate", 260, 200, 520, 400, RGBA(r: 1, g: 1, b: 1, a: 0.16))])
                (g.shadow, g.specular, g.translucencyOn, g.blurOn, g.blur) = (.off, .off, false, true, 0.5)
                corner.groups = [g]
                corner.appearance = appearance
                let icons = arguments.filter { $0.hasSuffix(".icon") }.compactMap { path -> (String, SceneDocument)? in
                    guard var d = try? IconFile.read(URL(fileURLWithPath: path)) else { return nil }
                    d.appearance = appearance
                    d.showCurrent()
                    return (URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, d)
                }
                for (name, d) in [("glass in the corner", corner)] + icons {
                    let c = d.previewCanvas, w = Int(c.width * scale), h = Int(c.height * scale), white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
                    let p = ExplodeProjection(canvas: c, k: scale, center: CGPoint(x: w / 2 + room, y: h / 2 + room), yaw: 0, pitch: 0, spacing: 0, depths: ExplodedRenderer.layout(of: d).map(\.depth), distance: 1e9)
                    var r = ExplodedRenderer.Request(document: d, projection: p, viewport: CGSize(width: w + 2 * room, height: h + 2 * room), scale: scale, stage: white)
                    (r.amount, r.measuresRest, r.rest) = (0, true, 1)
                    guard let made = renderer.render(r).picture.flatMap(FloatPixels.init(raw:)), let system = engine.render(d, scale: scale, cached: false).image.map({ FloatPixels($0) }) else { check("\(title), \(name)", false, "no picture"); continue }
                    var far: [Double] = []
                    for y in 0..<h { for x in 0..<w where system[x, y, 3] > 0.01 {
                        var sum: Double = 0
                        for c in 0..<3 {
                            let a: Float = min(max(made[x + room, y + room, c] + 1 - made[x + room, y + room, 3], 0), 1)
                            let b: Float = min(max(system[x, y, c] + 1 - system[x, y, 3], 0), 1)
                            sum += Double(abs(a - b))
                        }
                        far.append(sum / 3 * 255)
                    } }
                    let worst = far.sorted().suffix(far.count / 500), mean = worst.reduce(0, +) / Double(max(worst.count, 1))
                    check("\(title), \(name), closed over white", !worst.isEmpty && mean < 3, String(format: "%.2f levels off the canvas where it is furthest off (at most 3)", mean))
                }
            }

            for blurs in [false, true] {
                // (The same planes for both: groups lie further apart than a group's layers.)
                let one = scene(appearance, blurs: blurs), two = scene(appearance, apart: true, blurs: blurs), depths = ExplodedRenderer.layout(of: two).map(\.depth)
                guard let hidden = view(one, depths: depths, turned: true, open: 1, rims: false, through: false), let through = view(one, depths: depths, turned: true, open: 1, rims: false, through: true),
                      let split = view(two, depths: depths, turned: true, open: 1, rims: false, through: false) else { check(title, false, "no picture"); continue }
                func differs(_ x: Int, _ y: Int) -> Bool { (0..<3).contains { abs(hidden[x, y, $0] - split[x, y, $0]) > 0.02 } }
                let before = off(hidden, split, differs), after = off(through, split, differs), all = off(through, split)
                check("\(title), glass through \(blurs ? "blurring glass" : "glass")", after < 0.35 * before && all < 0.35,
                      String(format: "%.2f levels off two groups (at most 35 %% of %.2f without), %.3f over all (at most 0.35)", after, before, all))
                if let out, let sheet = Rasterizer.context(size.width * 3, size.height) {
                    for (n, px) in [hidden, through, split].enumerated() {
                        var px = px
                        for j in stride(from: 3, to: px.p.count, by: 4) { px.p[j] = 1 }
                        sheet.draw(Rasterizer.sdr(px.image()), in: CGRect(x: size.width * Double(n), y: 0, width: size.width, height: size.height))
                    }
                    if let image = sheet.makeImage() { _ = Rasterizer.writePNG(image, to: out.appendingPathComponent("\(appearance.rawValue)\(blurs ? "-blur" : "").png")) }
                }
            }
        }
        for appearance in wanted { autoreleasepool { checkOne(appearance) } }
        exit(failed ? 1 : 0)
    }
}
