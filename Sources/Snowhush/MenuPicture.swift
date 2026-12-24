import AppKit

/// The desktop the menu's scene shows, as if photographed small: the wallpaper by day or by night, a widget, a window, a
/// selection and the Dock, each with what falls lying on it where it settles.
enum MenuPicture {
    /// Everything is placed and drawn at this size, from the top left.
    static let size = CGSize(width: 296, height: 254)
    static let cornerRadius: CGFloat = 12
    static let outline = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    /// The thing itself, or for the wallpaper and the ground, which reach across, their name.
    static func box(of surface: Surfaces) -> CGRect {
        switch surface {
        case .widgets: CGRect(x: 12, y: 68, width: 68, height: 44)
        case .windows: CGRect(x: 190, y: 76, width: 94, height: 74)
        case .selection: CGRect(x: 100, y: 171, width: 80, height: 24)
        case .dock: CGRect(x: 74, y: 206, width: 148, height: 24)
        case .ground: CGRect(x: 4, y: 235, width: 90, height: 17)
        default: CGRect(x: 4, y: 174, width: 90, height: 18)
        }
    }

    /// Where a thing's name goes.
    static func nameBox(of surface: Surfaces) -> CGRect {
        let box = box(of: surface)
        return switch surface {
        case .widgets: CGRect(x: box.minX, y: box.minY + 23, width: box.width, height: 16)
        case .windows: CGRect(x: box.minX + sidebar, y: box.minY + 16, width: box.width - sidebar, height: 40)
        case .dock: CGRect(x: box.minX + 3, y: box.minY + 2, width: 50, height: box.height - 2)
        default: box
        }
    }

    /// Whether a thing's name is dark: on a light window and the Dock's light glass.
    static func isPale(_ surface: Surfaces, dark: Bool) -> Bool {
        !dark && (surface == .windows || surface == .dock)
    }

    private static let sidebar: CGFloat = 24

    // MARK: - Things

    /// Draws into a flipped context, already clipped to the picture.
    static func draw(in context: CGContext, on: Surfaces, choices: [Surfaces], modes: [Mode], dark: Bool) {
        let frame = CGRect(origin: .zero, size: size)
        let heaps = Mode.allCases.filter { modes.contains($0) && $0 != .rain }
        context.setFillColor(color(dark ? 0x14233F : 0x5F86B2))
        context.fill(frame)
        if let land = picture("scene-\(dark ? "night" : "day")", "jpg") { draw(land, in: frame, context) }
        if on.contains(.wallpaper), let snow = picture("scene-\(dark ? "night" : "day")-snow", "png") {
            frost(snow, in: frame, heaps, context)
        }
        for surface in [Surfaces.widgets, .windows, .selection, .dock] {
            let settled = on.contains(surface)
            // What takes nothing stands back a little.
            context.saveGState()
            context.setAlpha(settled ? 1 : 0.86)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            switch surface {
            case .widgets: widget(box(of: surface), dark, context)
            case .windows: window(box(of: surface), dark, context)
            case .selection: selection(box(of: surface), context)
            default: dock(box(of: surface), dark, context)
            }
            context.endTransparencyLayer()
            context.restoreGState()
            guard settled else { continue }
            let radius: CGFloat = surface == .selection ? 1 : surface == .dock ? 8 : surface == .windows ? 8 : 12
            let top = box(of: surface)
            if heaps.isEmpty {
                wet(top, radius: radius, context)
            } else {
                heap(ledge(on: top, radius: radius, height: surface == .windows ? 8 : 6.5, seed: surface.rawValue), heaps, dark, context)
            }
        }
        if choices.contains(.ground), on.contains(.ground) { heap(drift, heaps, dark, context) }
    }

    /// The snow on the wallpaper, in the colour of what lies there; in rain only a wet gleam.
    private static func frost(_ snow: CGImage, in frame: CGRect, _ heaps: [Mode], _ context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if heaps.isEmpty { context.setAlpha(0.28) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(snow, in: frame, context)
        if heaps != [.snow], !heaps.isEmpty {
            let tint: UInt32 = switch heaps {
            case [.autumn]: 0xEE9A45
            case [.blossom]: 0xFFB9CE
            case [.snow, .autumn]: 0xF7CD9E
            case [.snow, .blossom]: 0xFFDCE6
            default: 0xF7AA8A
            }
            context.setBlendMode(.multiply)
            context.setFillColor(color(tint))
            context.fill(frame)
            context.setBlendMode(.destinationIn)
            draw(snow, in: frame, context)
        }
        context.endTransparencyLayer()
    }

    private static func widget(_ box: CGRect, _ dark: Bool, _ context: CGContext) {
        raised(CGPath(roundedRect: box, cornerWidth: 12, cornerHeight: 12, transform: nil), context) {
            fade(dark ? [0x1C2B4C, 0x31456E] : [0x1D5794, 0x3069A4], in: box, context)
        }
        symbol("cloud.sun.fill", at: CGPoint(x: box.midX, y: box.minY + 15), size: 12, colors: [.white, NSColor(srgbRed: 1, green: 0.8, blue: 0.25, alpha: 1)])
    }

    private static func window(_ box: CGRect, _ dark: Bool, _ context: CGContext) {
        raised(CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil), context) {
            context.setFillColor(color(dark ? 0x232327 : 0xFDFDFE))
            context.fill(box)
            context.setFillColor(color(dark ? 0x33333A : 0xE9ECF1))
            context.fill(CGRect(x: box.minX, y: box.minY, width: sidebar, height: box.height))
            context.setFillColor(color(dark ? 0x3E3E46 : 0xDCDFE5))
            context.fill(CGRect(x: box.minX + sidebar, y: box.minY + 14, width: box.width - sidebar, height: 0.5))
            for (k, light) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
                context.setFillColor(color(UInt32(light)))
                context.fillEllipse(in: CGRect(x: box.minX + 5 + 5.6 * CGFloat(k), y: box.minY + 6, width: 4, height: 4))
            }
            // Rows in the sidebar, and a few lines of text under the name.
            func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ tint: UInt32) {
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
                context.setFillColor(color(tint))
                context.fillPath()
            }
            for k in 0..<5 {
                line(box.minX + 5, box.minY + 19 + 9 * CGFloat(k), 3.4, 3.4, k == 0 ? 0x2F7CF6 : dark ? 0x74747E : 0xA9B0BC)
                line(box.minX + 10.5, box.minY + 19.6 + 9 * CGFloat(k), [9, 7, 10, 6, 8][k], 2.2, dark ? 0x5B5B65 : 0xC1C7D1)
            }
            for (k, width) in [54.0, 48, 32].enumerated() {
                line(box.minX + sidebar + 7, box.maxY - 18 + 5 * CGFloat(k), width, 1.8, dark ? 0x45454E : 0xDDE1E7)
            }
        }
        context.addPath(CGPath(roundedRect: box.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.setStrokeColor(color(dark ? 0xFFFFFF : 0x000000, dark ? 0.22 : 0.16))
        context.setLineWidth(0.5)
        context.strokePath()
    }

    private static func selection(_ box: CGRect, _ context: CGContext) {
        context.setFillColor(color(0x1C3350, 0.62))
        context.fill(box)
        context.setStrokeColor(color(0xFFFFFF, 0.85))
        context.setLineWidth(0.75)
        context.stroke(box)
    }

    private static func dock(_ box: CGRect, _ dark: Bool, _ context: CGContext) {
        let glass = CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil)
        context.addPath(glass)
        context.setFillColor(color(dark ? 0x1C2438 : 0xE8EEF4, dark ? 0.72 : 0.74))
        context.fillPath()
        context.addPath(CGPath(roundedRect: box.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.setStrokeColor(color(0xFFFFFF, dark ? 0.28 : 0.7))
        context.setLineWidth(0.5)
        context.strokePath()
        let apps: [(symbol: String, tints: [UInt32])] = [
            ("folder.fill", [0x5EC3FA, 0x1E86E5]), ("message.fill", [0x6BE36F, 0x27B53C]), ("envelope.fill", [0x55A8FB, 0x1C62E0]),
            ("music.note", [0xFB6A7E, 0xE5304C]), ("gearshape.fill", [0xA9AEB8, 0x686E7A]),
        ]
        let side: CGFloat = 15, gap: CGFloat = 3
        for (k, app) in apps.enumerated() {
            let icon = CGRect(x: box.maxX - 5 - (side + gap) * CGFloat(apps.count - k) + gap, y: box.midY - side / 2 + 0.5, width: side, height: side)
            context.saveGState()
            context.addPath(CGPath(roundedRect: icon, cornerWidth: 3.8, cornerHeight: 3.8, transform: nil))
            context.clip()
            fade(app.tints, in: icon, context)
            context.restoreGState()
            symbol(app.symbol, at: CGPoint(x: icon.midX, y: icon.midY), size: 7.5, colors: [.white])
        }
    }

    /// Fills `path` with what `inside` draws, over the soft shadow it casts.
    private static func raised(_ path: CGPath, _ context: CGContext, _ inside: () -> Void) {
        context.saveGState()
        // A shadow falls down the screen whichever way the context is flipped.
        context.setShadow(offset: CGSize(width: 0, height: -3), blur: 9, color: color(0x000000, 0.45))
        context.addPath(path)
        context.setFillColor(color(0x202020))
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(path)
        context.clip()
        inside()
        context.restoreGState()
    }

    // MARK: - What lies on them

    /// A heap by its outline.
    fileprivate struct Heap {
        let path: CGPath
        let bounds: CGRect
    }

    /// What lies along the top of `box`: thin toward its rounded corners, uneven, hanging over the edge a little.
    private static func ledge(on box: CGRect, radius: CGFloat, height: CGFloat, seed: Int) -> Heap {
        let left = box.minX + min(2, radius / 2), right = box.maxX - min(2, radius / 2)
        func corner(_ x: CGFloat) -> CGFloat {
            let into = min(x - box.minX, box.maxX - x)
            guard into < radius else { return 0 }
            return radius - (radius * radius - (radius - into) * (radius - into)).squareRoot()
        }
        func crest(_ x: CGFloat) -> CGFloat {
            let into = min(x - left, right - x)
            let round = min(1, max(0, into) / (height * 1.9))
            let bumps = 1 + 0.16 * sin(x * 0.17 + CGFloat(seed)) + 0.09 * sin(x * 0.43 + CGFloat(seed) * 2.3) + 0.04 * sin(x * 1.1)
            return box.minY + corner(x) * 0.75 - height * (1 - (1 - round) * (1 - round)).squareRoot() * bumps
        }
        func foot(_ x: CGFloat) -> CGFloat {
            let into = min(1, min(x - left, right - x) / 5)
            return box.minY + corner(x) + (1.3 + 1.1 * max(0, sin(x * 0.31 + CGFloat(seed) * 1.7)) + 0.5 * sin(x * 0.83)) * into + 0.4
        }
        return Heap(between: left, right, crest, foot)
    }

    /// What lies along the bottom of the screen.
    private static let drift = Heap(between: -2, size.width + 2, { x in
        237 - 3.4 * sin(x * 0.021 + 0.5) - 1.8 * sin(x * 0.052 + 2) - 0.6 * sin(x * 0.19)
    }, { _ in size.height + 2 })

    private static func heap(_ heap: Heap, _ modes: [Mode], _ dark: Bool, _ context: CGContext) {
        guard let first = modes.first else { return }
        if first == .snow { snow(heap, dark, context) } else { litter(heap, first, dark, 1, context) }
        if let second = modes.dropFirst().first { litter(heap, second, dark, first == .snow ? 0.13 : 0.5, context) }
    }

    /// Snow: lit along its crest, bluer down in its own shade, and grainy.
    private static func snow(_ heap: Heap, _ dark: Bool, _ context: CGContext) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5, color: color(0x0A1628, 0.45))
        context.addPath(heap.path)
        context.setFillColor(color(dark ? 0xDCE5F3 : 0xF6F9FD))
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(heap.path)
        context.clip()
        fade(dark ? [0xF3F7FF, 0xD3DEF0, 0x9FB2D2] : [0xFFFFFF, 0xF1F6FC, 0xC5D5E9], in: heap.bounds, context)
        for k in 0..<Int(heap.bounds.width * heap.bounds.height / 2.2) {
            let r = 0.3 + 0.45 * chance(k, 3)
            context.setFillColor(k % 2 == 0 ? color(0xFFFFFF, 0.45) : color(dark ? 0x6F86AE : 0x8FA9C9, 0.22))
            context.fillEllipse(in: CGRect(x: heap.bounds.minX + heap.bounds.width * chance(k, 1) - r, y: heap.bounds.minY + heap.bounds.height * chance(k, 2) - r, width: 2 * r, height: 2 * r))
        }
        context.addPath(heap.path)
        context.setStrokeColor(color(0xFFFFFF, 0.55))
        context.setLineWidth(0.8)
        context.strokePath()
        context.restoreGState()
    }

    /// Leaves or petals, one on another; `share` of what it takes to cover the heap.
    private static func litter(_ heap: Heap, _ mode: Mode, _ dark: Bool, _ share: CGFloat, _ context: CGContext) {
        let tints = tints(of: mode), long: CGFloat = mode == .autumn ? 5.6 : 4.4
        context.saveGState()
        defer { context.restoreGState() }
        if share == 1 {
            context.addPath(heap.path)
            context.setFillColor(color(mode == .autumn ? 0x7A3A17 : 0xE79DB4))
            context.fillPath()
        }
        context.setShadow(offset: CGSize(width: 0, height: -0.6), blur: 1, color: color(mode == .autumn ? 0x2A1206 : 0x7A3B52, 0.5))
        for k in 0..<Int(heap.bounds.width * heap.bounds.height / 3.4 * share) {
            let spot = CGPoint(x: heap.bounds.minX + heap.bounds.width * chance(k, 4), y: heap.bounds.minY + heap.bounds.height * chance(k, 5))
            guard heap.path.contains(spot) else { continue }
            context.saveGState()
            context.translateBy(x: spot.x, y: spot.y)
            context.rotate(by: (chance(k, 6) - 0.5) * 2.4)
            let grown = 0.75 + 0.5 * chance(k, 7)
            context.scaleBy(x: grown, y: grown * (0.55 + 0.45 * chance(k, 8)))
            context.addPath(leaf(long, long * 0.5))
            context.setFillColor(color(tints[k % tints.count]))
            context.fillPath()
            context.restoreGState()
        }
        if dark {
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.addPath(heap.path)
            context.setFillColor(color(0x101C38, share == 1 ? 0.16 : 0))
            context.fillPath()
        }
    }

    /// Rain on an edge: a gleam along it and drops hanging there.
    private static func wet(_ box: CGRect, radius: CGFloat, _ context: CGContext) {
        let left = box.minX + radius * 0.8, right = box.maxX - radius * 0.8
        context.setStrokeColor(color(0xE6F3FF, 0.95))
        context.setLineWidth(1.4)
        context.setLineCap(.round)
        context.strokeLineSegments(between: [CGPoint(x: left, y: box.minY), CGPoint(x: right, y: box.minY)])
        for k in 0..<Int((right - left) / 6) {
            let r = 0.8 + 1.0 * chance(k, 9), x = left + (right - left) * chance(k, 10)
            let drop = CGRect(x: x - r, y: box.minY - 0.6, width: 2 * r, height: 2.6 * r)
            context.setFillColor(color(0xBFDDF7, 0.9))
            context.fillEllipse(in: drop)
            context.setFillColor(color(0xFFFFFF, 0.95))
            context.fillEllipse(in: CGRect(x: x - r * 0.5, y: drop.minY + r * 0.5, width: r * 0.8, height: r * 0.8))
        }
    }

    /// The colours leaves or petals come in.
    static func tints(of mode: Mode) -> [UInt32] {
        mode == .autumn ? [0xD9822B, 0xC2521F, 0xE3AC3D, 0xA93A22, 0xCF6C24] : [0xFBD3DE, 0xF7BACB, 0xFDE8EE, 0xF3A9BF]
    }

    /// A leaf or petal lying along x round the middle, pointed at both ends.
    static func leaf(_ long: CGFloat, _ wide: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -long / 2, y: 0))
        path.addQuadCurve(to: CGPoint(x: long / 2, y: 0), control: CGPoint(x: -long * 0.05, y: -wide))
        path.addQuadCurve(to: CGPoint(x: -long / 2, y: 0), control: CGPoint(x: -long * 0.05, y: wide))
        path.closeSubpath()
        return path
    }

    // MARK: - Tools

    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    /// A number from 0 to 1 for `k` and `salt`, always the same.
    static func chance(_ k: Int, _ salt: Int) -> CGFloat {
        var z = UInt64(truncatingIfNeeded: k) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(truncatingIfNeeded: salt) &* 0xD1B5_4A32_D192_ED03
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return CGFloat((z ^ (z >> 31)) >> 11) / CGFloat(UInt64(1) << 53)
    }

    /// Fills `box` with colours from its top to its bottom.
    private static func fade(_ colors: [UInt32], in box: CGRect, _ context: CGContext) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map { color($0) } as CFArray, locations: nil) else { return }
        context.saveGState()
        context.clip(to: box)
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
        context.restoreGState()
    }

    private static func symbol(_ name: String, at middle: CGPoint, size: CGFloat, colors: [NSColor]) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: colors))) else { return }
        image.draw(in: NSRect(x: middle.x - image.size.width / 2, y: middle.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Upright in a flipped context.
    private static func draw(_ image: CGImage, in box: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: box.minX, y: box.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: box.size))
        context.restoreGState()
    }

    private static var pictures: [String: CGImage] = [:]

    /// A picture baked by scripts/bake-scene.py, read the first time the menu needs it.
    private static func picture(_ name: String, _ kind: String) -> CGImage? {
        if let known = pictures[name] { return known }
        guard let url = Bundle.main.url(forResource: name, withExtension: kind),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        pictures[name] = image
        return image
    }
}

private extension MenuPicture.Heap {
    /// The stretch from `left` to `right` between a crest and a foot.
    init(between left: CGFloat, _ right: CGFloat, _ crest: (CGFloat) -> CGFloat, _ foot: (CGFloat) -> CGFloat) {
        let steps = Int((right - left) / 1.5)
        let across = (0...steps).map { left + (right - left) * CGFloat($0) / CGFloat(steps) }
        let path = CGMutablePath()
        path.addLines(between: across.map { CGPoint(x: $0, y: crest($0)) } + across.reversed().map { CGPoint(x: $0, y: foot($0)) })
        path.closeSubpath()
        self.init(path: path, bounds: path.boundingBox)
    }
}
