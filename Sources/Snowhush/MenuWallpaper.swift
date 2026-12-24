import Accelerate
import AppKit

/// The wallpaper of the screen the menu opens on, in small, for the menu's scene; and the snow that would lie on it, where
/// the app has found snow can lie in it.
final class MenuWallpaper {
    struct Look {
        let picture: CGImage
        /// See-through where nothing lies; nil until the wallpaper has been read for its depth.
        let snow: CGImage?
    }

    /// Nil where the system names no picture, as for a plain colour.
    private(set) var look: Look?
    /// The look is another one now.
    var changed: () -> Void = {}

    /// What the look was made of.
    private var made: Wallpaper.Picture?
    /// Counts the lookings: what an earlier one finds out late is dropped.
    private var asking = 0
    private static let queue = DispatchQueue(label: "com.mbezruchko.Snowhush.menu.wallpaper", qos: .userInitiated)

    /// Looks at the screen's wallpaper again; `staying`, while its snow isn't known yet, every other second until `stop`.
    func update(for screen: NSScreen, columnWidth: Float, staying: Bool) {
        asking += 1
        look(asking, Wallpaper.asked(on: screen), columnWidth, staying)
    }

    func stop() { asking += 1 }

    private func look(_ turn: Int, _ asked: Wallpaper.Asked?, _ columnWidth: Float, _ staying: Bool) {
        guard turn == asking else { return }
        let made = made, known = look
        // The file may lie in a folder the system guards, where a first look waits for the user to allow it.
        Self.queue.async { [weak self] in
            let picture = asked.flatMap(Wallpaper.picture)
            if let picture, picture == made, known?.snow != nil { return }
            let shown = picture == made ? known?.picture : nil
            let fresh = picture.flatMap { picture in
                (shown ?? Self.small(picture)).map { Look(picture: $0, snow: Self.snow(on: picture, columnWidth)) }
            }
            DispatchQueue.main.async {
                guard let self, turn == self.asking else { return }
                self.made = picture
                if fresh != nil || known != nil {
                    self.look = fresh
                    if shown == nil || fresh?.snow != nil { self.changed() }
                }
                guard staying, let fresh, fresh.snow == nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.look(turn, asked, columnWidth, staying) }
            }
        }
    }

    // MARK: - Pictures

    /// Twice the scene's points.
    private static let scale: CGFloat = 2

    /// Where the whole screen goes for its middle to fill the scene, in the scene's pixels.
    private static func place(_ screen: CGSize) -> CGRect {
        let wide = MenuPicture.size.width * scale, high = MenuPicture.size.height * scale
        let fit = max(wide / screen.width, high / screen.height)
        let size = CGSize(width: screen.width * fit, height: screen.height * fit)
        return CGRect(x: (wide - size.width) / 2, y: (high - size.height) / 2, width: size.width, height: size.height)
    }

    private static func canvas(_ draw: (CGContext) -> Void) -> CGImage? {
        let context = CGContext(data: nil, width: Int(MenuPicture.size.width * scale), height: Int(MenuPicture.size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context else { return nil }
        context.interpolationQuality = .high
        draw(context)
        return context.makeImage()
    }

    /// Read at the size it is shown at: the whole screen's pixels would take megabytes.
    private static func small(_ picture: Wallpaper.Picture) -> CGImage? {
        guard picture.size.width > 0, picture.size.height > 0 else { return nil }
        let place = place(picture.size), by = place.width / picture.size.width
        let size = CGSize(width: place.width.rounded(.up), height: place.height.rounded(.up))
        let laid = picture.placement.applying(CGAffineTransform(scaleX: by, y: by))
        let reduced = Wallpaper.Picture(url: picture.url, size: size, placement: laid, fill: picture.fill, modified: picture.modified, bytes: picture.bytes)
        guard let image = Wallpaper.render(reduced)?.image() else { return nil }
        return canvas { $0.draw(image, in: CGRect(origin: place.origin, size: size)) }
    }

    /// The snow as it lies on the desktop once it has settled: on what faces up and along the tops of things, first where
    /// the picture is lighter than round it, in the light the picture has.
    private static func snow(on picture: Wallpaper.Picture, _ columnWidth: Float) -> CGImage? {
        guard let scene = Wallpaper.remembered(picture, columnWidth: columnWidth) else { return nil }
        let relief = scene.relief, light = scene.light
        let count = relief.width * relief.height
        guard count > 0, relief.hold.count >= count, relief.tops.count >= count, relief.lightness.count >= count,
              light.width > 0, light.pixels.count >= light.width * light.height * 4 else { return nil }
        let hold = [UInt8](relief.hold), tops = [UInt8](relief.tops), lightness = [UInt8](relief.lightness), glow = [UInt8](light.pixels)
        let around = blurred(lightness, relief.width, relief.height)
        var pixels = [UInt8](repeating: 0, count: count * 4)
        for y in 0..<relief.height {
            let lit = min(y * relief.cell / light.cell, light.height - 1) * light.width
            for x in 0..<relief.width {
                let k = y * relief.width + x
                let holds = max(Float(hold[k]), Float(tops[k]) * 0.9) / 255
                guard holds > 0.02 else { continue }
                let paler = (Float(lightness[k]) - Float(around[k])) / 255
                let cover = Wallpaper.smoothstep(0.22, 0.62, holds + paler * 1.6) * min(1, holds * 2.2) * 0.92
                let at = (lit + min(x * relief.cell / light.cell, light.width - 1)) * 4
                for c in 0..<3 {
                    // A little of the picture's own light and shade shows through.
                    let tone = min(255, (Float(glow[at + c]) * 0.55 + 255 * 0.45) * (1 + paler * 0.5))
                    pixels[4 * k + c] = UInt8(max(0, tone) * cover)
                }
                pixels[4 * k + 3] = UInt8(255 * cover)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: relief.width, height: relief.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: relief.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let place = place(picture.size), by = place.width / picture.size.width
        let covered = CGSize(width: CGFloat(relief.width * relief.cell) * by, height: CGFloat(relief.height * relief.cell) * by)
        return canvas { context in
            // The relief starts at the screen's top; the canvas counts up from its bottom.
            context.draw(image, in: CGRect(x: place.minX, y: place.maxY - covered.height, width: covered.width, height: covered.height))
            // The caps along ridges and boughs.
            context.setLineCap(.round)
            context.setStrokeColor(MenuPicture.color(0xFFFFFF, 0.9))
            for ridge in scene.ridges {
                for k in stride(from: 4, to: ridge.tops.count, by: 4) {
                    let room = k < ridge.room.count ? CGFloat(ridge.room[k]) : 1
                    guard room > 0.1 else { continue }
                    func spot(_ i: Int) -> CGPoint {
                        CGPoint(x: place.minX + CGFloat(ridge.left + Float(i) * columnWidth) * by, y: place.minY + CGFloat(ridge.tops[i]) * by)
                    }
                    context.setLineWidth((0.6 + 2.2 * CGFloat(ridge.nearness)) * room)
                    context.strokeLineSegments(between: [spot(k - 4), spot(k)])
                }
            }
        }
    }

    private static func blurred(_ plane: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        var from = plane, to = plane
        let side = UInt32(max(3, min(width, height) / 12) | 1)
        from.withUnsafeMutableBytes { source in
            to.withUnsafeMutableBytes { target in
                var a = vImage_Buffer(data: source.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var b = vImage_Buffer(data: target.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                vImageBoxConvolve_Planar8(&a, &b, nil, 0, 0, side, side, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        return to
    }
}
