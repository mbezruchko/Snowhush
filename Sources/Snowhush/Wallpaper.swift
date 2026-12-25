import Accelerate
import AppKit
import CryptoKit

/// What snow on the wallpaper needs to know of it: where it can lie, and how the picture lights it.
struct WallpaperScene: Codable, Equatable {
    var ridges: [WallpaperRidge]
    var light: WallpaperLight
    var terrain: WallpaperTerrain
    var relief: WallpaperRelief
}

/// What the snow lying in the wallpaper is drawn from, a cell to every `cell` points, top row first, each 0 to 255:
/// how light the picture is, so snow shows first where it is lighter than around, on flat ground and old snow, and
/// last on the dark of trees and rock; how much each cell is the top of something darker than what is just over it, a
/// branch against the mist, a ledge under the sky; how well it holds snow, from 0 for the sky, a cliff or the side of
/// something to 1 for ground facing up; and how near it is. Kept on disk as PNGs.
struct WallpaperRelief: Codable, Equatable {
    var width: Int
    var height: Int
    var cell: Int
    var lightness: Data
    var tops: Data
    var hold: Data
    var near: Data

    init(width: Int, height: Int, cell: Int, lightness: Data, tops: Data, hold: Data, near: Data) {
        self.width = width
        self.height = height
        self.cell = cell
        self.lightness = lightness
        self.tops = tops
        self.hold = hold
        self.near = near
    }

    private enum Keys: String, CodingKey { case width, height, cell, lightness, tops, hold, near }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let width = try values.decode(Int.self, forKey: .width), height = try values.decode(Int.self, forKey: .height)
        self.width = width
        self.height = height
        cell = try values.decode(Int.self, forKey: .cell)
        func plane(_ key: Keys) throws -> Data {
            guard let plane = Self.gray(fromPNG: try values.decode(Data.self, forKey: key), width: width, height: height) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "unreadable plane")
            }
            return plane
        }
        lightness = try plane(.lightness)
        tops = try plane(.tops)
        hold = try plane(.hold)
        near = try plane(.near)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(width, forKey: .width)
        try values.encode(height, forKey: .height)
        try values.encode(cell, forKey: .cell)
        try values.encode(Self.png(ofGray: lightness, width: width, height: height), forKey: .lightness)
        try values.encode(Self.png(ofGray: tops, width: width, height: height), forKey: .tops)
        try values.encode(Self.png(ofGray: hold, width: width, height: height), forKey: .hold)
        try values.encode(Self.png(ofGray: near, width: width, height: height), forKey: .near)
    }

    private static func gray(fromPNG png: Data, width: Int, height: Int) -> Data? {
        var decoded = Data(count: width * height)
        let read = decoded.withUnsafeMutableBytes { bytes -> Bool in
            guard let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return read ? decoded : nil
    }

    private static func png(ofGray gray: Data, width: Int, height: Int) -> Data {
        let png = NSMutableData()
        guard let provider = CGDataProvider(data: gray as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return png as Data
    }
}

/// How near each spot of the wallpaper is, for the flakes that fall among its things: a cell to every `cell` points,
/// top row first, 0 to 255 for 0 to 1.
struct WallpaperTerrain: Codable, Equatable {
    var width: Int
    var height: Int
    var cell: Int
    var near: Data
    /// How near the farthest and the nearest of the things in it are, the sky aside.
    var far: Float
    var close: Float
}

/// The light snow would take on across the wallpaper, a cell to every `cell` points, top row first, RGBA: from the
/// brightest light on what it lies on, so it glows where the picture glows and greys where it is dusk.
struct WallpaperLight: Codable, Equatable {
    var width: Int
    var height: Int
    var cell: Int
    var pixels: Data
    /// The colour things fade into far off: of the farthest of what the picture shows, the sky if it has one. Red,
    /// green and blue, 0 to 1.
    var haze: [Float] = [0.8, 0.82, 0.85]
}

/// The top of something in the wallpaper that snow can lie on: a ridge against the sky, a roof, a branch.
struct WallpaperRidge: Codable, Equatable {
    /// Where its first column starts, in points from the screen's left edge.
    var left: Float
    /// The top of the thing at each column, in points from the screen's bottom.
    var tops: [Float]
    /// How near it looks, from 0 for the horizon to 1 for right in front.
    var nearness: Float
    /// How much of a full cap of snow each column can carry, 0 to 1: a mountain all of it, a thin branch a thin line.
    var room: [Float] = []
    /// Whether each column is a mountain's, 1, or a branch's or a rock's, 0: under a mountain's ridge the sky over
    /// it doesn't show again.
    var mass: [Float] = []
}

/// The wallpaper as a display shows it, and the tops of the things in it found from a depth map: wherever a nearer
/// thing ends against something farther behind it, its top edge can catch snow. The depth comes once per picture
/// from a small network on the Neural Engine, and what is found is kept on disk, so it costs nothing on later launches.
enum Wallpaper {
    /// A display's wallpaper and how it is laid out on it.
    struct Picture: Equatable, Codable {
        let url: URL
        /// The screen's size in points.
        let size: CGSize
        /// Where the picture is drawn, in points from the screen's top left; it may reach past the screen.
        let placement: CGRect
        /// The colour around a picture that doesn't fill the screen: red, green and blue.
        let fill: [CGFloat]?
        let modified: Date
        let bytes: Int

        static func == (a: Picture, b: Picture) -> Bool {
            a.url == b.url && a.size == b.size && a.placement == b.placement && a.modified == b.modified && a.bytes == b.bytes
        }
    }

    /// Raise whenever what is found changes, so pictures already done are looked at again.
    private static let version = 50

    /// Which wallpaper a screen shows and how it lays it out, as the system tells it: nothing of the picture's file.
    struct Asked: Equatable {
        let url: URL
        let size: CGSize
        let scaling: NSImageScaling
        let clips: Bool
        let fill: NSColor?
    }

    /// Asks the system which wallpaper the screen shows now; nil for none. For the main thread: it opens no file.
    static func asked(on screen: NSScreen) -> Asked? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) } ?? .scaleProportionallyUpOrDown
        let clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        return Asked(url: url, size: screen.frame.size, scaling: scaling, clips: clips, fill: options[.fillColor] as? NSColor)
    }

    /// The wallpaper asked about, with its file looked at. Never for the main thread: the file may lie in a folder the
    /// system guards, as Downloads, and the first look at it then waits for as long as the user takes to allow it.
    static func picture(_ asked: Asked) -> Picture? {
        picture(url: asked.url, size: asked.size, scaling: asked.scaling, clips: asked.clips, fill: asked.fill)
    }

    static func picture(url picked: URL, size: CGSize, scaling: NSImageScaling, clips: Bool, fill: NSColor?) -> Picture? {
        // The system's default wallpaper is named by a link to it.
        guard let url = picture(for: picked)?.resolvingSymlinksInPath(),
              let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let pixels = orientedSize(of: source) else { return nil }
        let placement: CGRect
        switch scaling {
        case .scaleAxesIndependently:
            placement = CGRect(origin: .zero, size: size)
        case .scaleNone:
            placement = CGRect(x: (size.width - pixels.width) / 2, y: (size.height - pixels.height) / 2, width: pixels.width, height: pixels.height)
        default:
            let scale = clips ? max(size.width / pixels.width, size.height / pixels.height) : min(size.width / pixels.width, size.height / pixels.height)
            let drawn = CGSize(width: pixels.width * scale, height: pixels.height * scale)
            placement = CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height)
        }
        let colour = fill?.usingColorSpace(.deviceRGB).map { [$0.redComponent, $0.greenComponent, $0.blueComponent] }
        return Picture(url: url, size: size, placement: placement, fill: colour, modified: values.contentModificationDate ?? .distantPast,
                       bytes: values.fileSize ?? 0)
    }

    /// A wallpaper picked from the system's own is only a description of it: the picture itself is an asset the system
    /// downloads, found by its id. Nil until it's there.
    private static func picture(for url: URL) -> URL? {
        guard url.pathExtension == "madesktop" else { return url }
        guard let description = NSDictionary(contentsOf: url), let id = description["mobileAssetID"] as? String else { return nil }
        let assets = URL(fileURLWithPath: "/System/Library/AssetsV2/com_apple_MobileAsset_DesktopPicture")
        let found = (try? FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)) ?? []
        for asset in found where asset.pathExtension == "asset" {
            guard let info = NSDictionary(contentsOf: asset.appendingPathComponent("Info.plist")),
                  (info["MobileAssetProperties"] as? [String: Any])?["DesktopPictureID"] as? String == id else { continue }
            let data = (try? FileManager.default.contentsOfDirectory(at: asset.appendingPathComponent("AssetData"), includingPropertiesForKeys: nil)) ?? []
            return data.first { ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
        }
        return nil
    }

    /// What was found in a picture when it was looked at before, if it was.
    static func remembered(_ picture: Picture, columnWidth: Float) -> WallpaperScene? {
        guard let file = cacheFile(for: picture, columnWidth: columnWidth), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WallpaperScene.self, from: data)
    }

    /// The argument that makes the app read a wallpaper and quit instead of starting up.
    static let readArgument = "--read-wallpaper"

    /// What is in the picture, read by another run of the app when it wasn't looked at before. Reading takes the depth
    /// network, and what running a network leaves behind in a process stays for as long as it lives: tens of megabytes
    /// for one look. So a process of its own does the looking, keeps what it found on disk and quits. Slow the first
    /// time: call it off the main thread.
    static func sceneReadApart(in picture: Picture, columnWidth: Float) -> WallpaperScene? {
        if let kept = remembered(picture, columnWidth: columnWidth) { return kept }
        guard let executable = Bundle.main.executableURL, let asked = try? JSONEncoder().encode(picture),
              let argument = String(data: asked, encoding: .utf8) else { return nil }
        let reader = Process()
        reader.executableURL = executable
        reader.arguments = [readArgument, argument, "\(columnWidth)"]
        reader.standardOutput = FileHandle.nullDevice
        reader.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        reader.terminationHandler = { _ in done.signal() }
        guard (try? reader.run()) != nil else { return nil }
        if done.wait(timeout: .now() + 60) == .timedOut { reader.terminate() }
        return remembered(picture, columnWidth: columnWidth)
    }

    /// The other run's side of `sceneReadApart`: reads the wallpaper asked for in the arguments and keeps what it found.
    static func readForAnotherRun(_ arguments: [String]) {
        guard arguments.count >= 2, let asked = arguments[0].data(using: .utf8), let picture = try? JSONDecoder().decode(Picture.self, from: asked),
              let columnWidth = Float(arguments[1]) else { return }
        _ = scene(in: picture, columnWidth: columnWidth)
    }

    /// The ridges in the picture and its light, from the cache when it was looked at before. Slow the first time, and
    /// it leaves the depth network's memory behind: for the app itself there is `sceneReadApart`.
    static func scene(in picture: Picture, columnWidth: Float, model: URL? = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc")) -> WallpaperScene? {
        let file = cacheFile(for: picture, columnWidth: columnWidth)
        if let kept = remembered(picture, columnWidth: columnWidth) { return kept }
        guard Surfaces.offered.contains(.wallpaper) else {
            let found = render(picture).map(flatScene)
            if let file, let found { keep(found, in: file) }
            return found
        }
        guard let model, let shown = render(picture), let network = Network(url: model), let depths = depths(of: shown, network: network) else { return nil }
        let cell = 2
        let lightness = lightness(of: shown, cell: cell)
        let depth = snapped(depths.fine, to: lightness)
        let far = haze(of: shown, depth: depth)
        var light = light(of: shown, sky: far, skylight: skylight(of: shown, depth: depth))
        light.haze = far
        var ridges = find(in: shown, depth: depths.whole, columnWidth: columnWidth)
        for k in ridges.indices {
            let body = body(under: ridges[k], in: shown, depth: depth, cell: Float(cell), columnWidth: columnWidth)
            ridges[k].tops = zip(ridges[k].tops, body.lift).map { $0 + $1 }
            ridges[k].mass = mass(under: ridges[k], in: shown, columnWidth: columnWidth)
            // No cap on what is as white as the cap: a line of the same snow along a ridge of snow is an outline.
            ridges[k].room = body.room.enumerated().map { j, room in
                let x = Int(ridges[k].left + (Float(j) + 0.5) * columnWidth), y = shown.height - Int(ridges[k].tops[j]) + 8
                return room * (1 - white(atX: x, y: y, in: shown, light: light))
            }
        }
        let relief = WallpaperRelief(width: depth.width, height: depth.height, cell: cell, lightness: Data(lightness), tops: Data(tops(of: lightness, width: depth.width)),
                                     hold: Data(hold(of: depth, lightness: lightness, shown: shown, lighting: light, cell: Float(cell), screenHeight: Float(shown.height),
                                                     ridges: ridges, columnWidth: columnWidth)),
                                     near: Data(depth.values.map { UInt8(min(max($0, 0), 1) * 255) }))
        let found = WallpaperScene(ridges: ridges, light: light, terrain: terrain(of: depth), relief: relief)
        if let file { keep(found, in: file) }
        return found
    }

    /// The picture's light alone, all of it as far off as the sky, where there is no telling how near anything in it is:
    /// no snow lies in it and nothing hides behind it, but it lights the flakes, and snowmen walk the bottom of the
    /// screen as in any wallpaper with no ground.
    static func flatScene(of shown: Shown) -> WallpaperScene {
        let cell = 2
        let depth = Grid(width: shown.width / cell, height: shown.height / cell) { _, _ in 0 }
        let far = haze(of: shown, depth: depth)
        var light = light(of: shown, sky: far, skylight: skylight(of: shown, depth: depth))
        light.haze = far
        let none = Data(count: depth.width * depth.height)
        let relief = WallpaperRelief(width: depth.width, height: depth.height, cell: cell, lightness: none, tops: none, hold: none, near: none)
        return WallpaperScene(ridges: [], light: light, terrain: terrain(of: depth), relief: relief)
    }

    private static func keep(_ scene: WallpaperScene, in file: URL) {
        guard let data = try? JSONEncoder().encode(scene) else { return }
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        forgetOld(in: folder)
    }

    static let modelName = "DepthAnythingV2SmallF16P6"

    private static func cacheFile(for picture: Picture, columnWidth: Float) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        // A flat scene isn't taken for the real one once the Mac is updated.
        let version = Surfaces.offered.contains(.wallpaper) ? "\(version)" : "\(version) flat"
        let key = [picture.url.path, "\(picture.size)", "\(picture.placement)", "\(picture.modified.timeIntervalSince1970)", "\(picture.bytes)",
                   "\(columnWidth)", version].joined(separator: "|")
        let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return caches.appendingPathComponent("com.mbezruchko.Snowhush/Wallpaper/\(name).json")
    }

    /// Keeps the pictures looked at most recently, for a wallpaper that changes on its own every so often.
    private static func forgetOld(in folder: URL, keeping kept: Int = 32) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > kept else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(kept) { try? FileManager.default.removeItem(at: file) }
    }

    private static func orientedSize(of source: CGImageSource) -> CGSize? {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The screen as the wallpaper fills it, a pixel to a point. A dynamic wallpaper's pictures all show the same
    /// scene, so any of them does.
    static func render(_ picture: Picture) -> Shown? {
        guard let source = CGImageSourceCreateWithURL(picture.url as CFURL, nil) else { return nil }
        let biggest = max(picture.placement.width, picture.placement.height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(biggest.rounded(.up)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary) else { return nil }
        let width = Int(picture.size.width), height = Int(picture.size.height)
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            if let fill = picture.fill, fill.count == 3 {
                context.setFillColor(red: fill[0], green: fill[1], blue: fill[2], alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
            context.interpolationQuality = .high
            let place = picture.placement
            context.draw(image, in: CGRect(x: place.minX, y: picture.size.height - place.maxY, width: place.width, height: place.height))
            return true
        }
        return drawn ? Shown(width: width, height: height, pixels: pixels) : nil
    }

    /// The screen's wallpaper pixels, top row first, RGBX.
    struct Shown {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func image() -> CGImage? {
            guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                           shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    /// Relative depth across the screen, top row first: 1 the nearest, 0 the farthest.
    struct DepthMap {
        let width: Int
        let height: Int
        let values: [Float]

        init(width: Int, height: Int, values: [Float]) {
            self.width = width
            self.height = height
            self.values = values
        }

        /// Bilinear, in the screen's points from its top left.
        func value(x: Float, y: Float, screen: SIMD2<Float>) -> Float {
            let u = min(max(x / screen.x * Float(width) - 0.5, 0), Float(width - 1))
            let v = min(max(y / screen.y * Float(height) - 0.5, 0), Float(height - 1))
            let x0 = Int(u), y0 = Int(v)
            let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
            let fx = u - Float(x0), fy = v - Float(y0)
            let top = values[y0 * width + x0] * (1 - fx) + values[y0 * width + x1] * fx
            let bottom = values[y1 * width + x0] * (1 - fx) + values[y1 * width + x1] * fx
            return top * (1 - fy) + bottom * fy
        }
    }

    // MARK: - Light

    /// Snow lit by the picture, a cell to every sixteen points. Snow is as white as anything gets: it looks as the
    /// whitest things about it do, the snow or cloud already in the picture, and a little brighter for being fresh. So
    /// each cell takes the whitest quarter of its pixels, of a few cells at and below it the lightest. What is that
    /// white, and not strongly coloured as lit rock is, shows the light's own colour, and the snow keeps most of it:
    /// blue at the blue hour, glowing under a sunset. Of the colour of anything less white it keeps a little, and
    /// none where the bright things are of another colour than all about them: twigs and lamps among needles are
    /// things, not light. Where nothing about is white, in a dark wood, the snow is lit by the sky the picture has,
    /// `sky`, and takes its cast: in the dark the colour of a few pixels is anyone's guess, and beige snow in a blue
    /// picture is a wrong one.
    static func light(of shown: Shown, sky: [Float], skylight: Float, cell: Int = 16) -> WallpaperLight {
        let width = (shown.width + cell - 1) / cell, height = (shown.height + cell - 1) / cell
        func lightness(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        let bins = 32
        var counts = [UInt16](repeating: 0, count: width * height * bins)
        var all = [Int](repeating: 0, count: 256)
        shown.pixels.withUnsafeBufferPointer { p in
            for y in 0..<shown.height {
                let row = (y / cell) * width
                for x in 0..<shown.width {
                    let i = (y * shown.width + x) * 4
                    let level = (2126 * Int(p[i]) + 7152 * Int(p[i + 1]) + 722 * Int(p[i + 2])) / 10000
                    counts[(row + x / cell) * bins + level * bins / 256] += 1
                    all[level] += 1
                }
            }
        }
        // Where each cell's whitest quarter begins.
        var quarters = [Int](repeating: 0, count: width * height)
        for k in quarters.indices {
            var total = 0
            for b in 0..<bins { total += Int(counts[k * bins + b]) }
            var seen = 0, bin = bins - 1
            while bin > 0, seen + Int(counts[k * bins + bin]) < total / 4 {
                seen += Int(counts[k * bins + bin])
                bin -= 1
            }
            quarters[k] = bin
        }
        var whites = [SIMD4<Float>](repeating: .zero, count: width * height)
        var sums = [SIMD4<Float>](repeating: .zero, count: width * height)
        shown.pixels.withUnsafeBufferPointer { p in
            for y in 0..<shown.height {
                let row = (y / cell) * width
                for x in 0..<shown.width {
                    let i = (y * shown.width + x) * 4
                    let k = row + x / cell
                    let level = (2126 * Int(p[i]) + 7152 * Int(p[i + 1]) + 722 * Int(p[i + 2])) / 10000
                    let colour = SIMD4(Float(p[i]), Float(p[i + 1]), Float(p[i + 2]), 255)
                    sums[k] += colour
                    if level * bins / 256 >= quarters[k] { whites[k] += colour }
                }
            }
        }
        let colours = whites.map { $0.w > 0 ? SIMD3($0.x, $0.y, $0.z) / $0.w : SIMD3(repeating: 0) }
        let means = sums.map { $0.w > 0 ? SIMD3($0.x, $0.y, $0.z) / $0.w : SIMD3(repeating: 0) }
        // The whitest fiftieth of the whole picture: what white looks like in it.
        var above = 0, whitest = 255
        while whitest > 0, above + all[whitest] < shown.width * shown.height / 50 {
            above += all[whitest]
            whitest -= 1
        }
        let white = Float(whitest) / 255
        // Snow is never far under the picture's whites, or under what can be told from the dark at all; nor is it
        // brighter than the sky that lights it. Under a dusk sky the snow in a peak's shade is dim, however bright
        // the peak's lit side, and snow laid there as bright as that would be a pale patch.
        let least = max(0.9 * min(white, skylight), 0.45)
        // A colour as a cast on white, keeping `kept` of how far it is from grey.
        func cast(_ c: SIMD3<Float>, kept: Float) -> SIMD3<Float> {
            let grey = lightness(c)
            guard grey > 0.004 else { return SIMD3(repeating: 1) }
            let mixed = SIMD3(repeating: grey) + (c - SIMD3(repeating: grey)) * kept
            return (mixed / grey).clamped(lowerBound: SIMD3(repeating: 0.6), upperBound: SIMD3(repeating: 1.5))
        }
        let overhead = cast(SIMD3(sky[0], sky[1], sky[2]), kept: 0.35)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var best = SIMD3<Float>(repeating: 0), lightest: Float = -1, whole = SIMD3<Float>(repeating: 0)
                for dy in 0...2 {
                    for dx in -1...1 {
                        let k = min(max(y + dy, 0), height - 1) * width + min(max(x + dx, 0), width - 1)
                        let l = lightness(colours[k])
                        if l > lightest {
                            lightest = l
                            best = colours[k]
                            whole = means[k]
                        }
                    }
                }
                // As white as the picture's whites and not strongly coloured: it shows the light itself.
                func showing(_ c: SIMD3<Float>) -> Float {
                    let strong = (c.max() - c.min()) / max(c.max(), 0.02)
                    return smoothstep(0.5, 0.9, lightness(c) / max(white, 0.05)) * (1 - smoothstep(0.3, 0.6, strong))
                }
                // Snow in the shade of a peak is white too, and lit less than the snow in the sun beside it: a cell
                // with white of its own goes by that, not by a brighter neighbour's.
                let own = colours[y * width + x]
                let mine = showing(own)
                best += (own - best) * mine
                whole += (means[y * width + x] - whole) * mine
                lightest = lightness(best)
                let shows = showing(best)
                let hue = cast(best, kept: 0.25 + 0.55 * shows)
                let level = min(max(lightest * 1.2, least), 0.95)
                let dim = min(max((least - lightest * 1.2) / least, 0), 1)
                let apart = cast(best, kept: 1) - cast(whole, kept: 1)
                let alike = lightness(whole) > 0.03 ? 1 - smoothstep(0.3, 0.7, (apart * apart).sum().squareRoot()) : 1
                let sure = smoothstep(0.06, 0.2, lightest) * (1 - 0.5 * dim) * alike
                let tint = (overhead + (hue - overhead) * sure) * level
                let i = (y * width + x) * 4
                pixels[i] = UInt8(min(max(tint.x, 0), 1) * 255)
                pixels[i + 1] = UInt8(min(max(tint.y, 0), 1) * 255)
                pixels[i + 2] = UInt8(min(max(tint.z, 0), 1) * 255)
            }
        }
        return WallpaperLight(width: width, height: height, cell: cell, pixels: Data(pixels))
    }

    /// How nearly the picture is, at a spot, already the snow that would be laid there, 0 to 1: about as light and
    /// of its colour. Snow in the shade of a peak is, and pale rock; snow on it would show as a flat patch a shade
    /// off, or as nothing. What is of another colour than the snow's light, rock in a sunset, is not, however
    /// bright, and snow on it shows as paler.
    static func white(atX x: Int, y: Int, in shown: Shown, light: WallpaperLight) -> Float {
        var sum = SIMD3<Float>(repeating: 0)
        for dy in 0...1 {
            for dx in 0...1 {
                let i = (min(max(y + dy, 0), shown.height - 1) * shown.width + min(max(x + dx, 0), shown.width - 1)) * 4
                sum += SIMD3(Float(shown.pixels[i]), Float(shown.pixels[i + 1]), Float(shown.pixels[i + 2]))
            }
        }
        let here = sum / (4 * 255)
        let k = (min(max(y / light.cell, 0), light.height - 1) * light.width + min(max(x / light.cell, 0), light.width - 1)) * 4 + light.pixels.startIndex
        let snow = SIMD3(Float(light.pixels[k]), Float(light.pixels[k + 1]), Float(light.pixels[k + 2])) / 255
        let against = here / pointwiseMax(snow, SIMD3(repeating: 0.05))
        let unlike = (against.max() - against.min()) / max(against.max(), 0.02)
        let level = 0.2126 * against.x + 0.7152 * against.y + 0.0722 * against.z
        return smoothstep(0.55, 0.75, level) * (1 - smoothstep(0.25, 0.5, unlike))
    }

    /// How light the picture's sky is, 0 to 1: the brighter half of its farthest tenth. The half, since through a
    /// wood's canopy the farthest of the picture is as much dark crowns as sky.
    static func skylight(of shown: Shown, depth: Grid) -> Float {
        let ordered = depth.values.sorted()
        let far = ordered[ordered.count / 10]
        let cell = shown.width / depth.width
        var levels: [Float] = []
        shown.pixels.withUnsafeBufferPointer { p in
            for y in stride(from: 0, to: depth.height, by: 2) {
                for x in stride(from: 0, to: depth.width, by: 2) where depth.values[y * depth.width + x] <= far {
                    let i = (y * cell * shown.width + x * cell) * 4
                    levels.append((0.2126 * Float(p[i]) + 0.7152 * Float(p[i + 1]) + 0.0722 * Float(p[i + 2])) / 255)
                }
            }
        }
        guard !levels.isEmpty else { return 0.8 }
        levels.sort()
        let upper = levels[(levels.count / 2)...]
        return upper.reduce(0, +) / Float(upper.count)
    }

    /// The mean colour of the farthest tenth of the picture: its sky, or failing one the mist or the far wood behind
    /// everything else.
    static func haze(of shown: Shown, depth: Grid) -> [Float] {
        let ordered = depth.values.sorted()
        let far = ordered[ordered.count / 10]
        let cell = shown.width / depth.width
        var sum = SIMD3<Float>(repeating: 0)
        var count: Float = 0
        shown.pixels.withUnsafeBufferPointer { p in
            for y in stride(from: 0, to: depth.height, by: 2) {
                for x in stride(from: 0, to: depth.width, by: 2) where depth.values[y * depth.width + x] <= far {
                    let i = (y * cell * shown.width + x * cell) * 4
                    sum += SIMD3(Float(p[i]), Float(p[i + 1]), Float(p[i + 2]))
                    count += 1
                }
            }
        }
        guard count > 0 else { return [0.8, 0.82, 0.85] }
        return [sum.x / count / 255, sum.y / count / 255, sum.z / count / 255]
    }

    // MARK: - Terrain

    /// The sky's nearness and less, in the depth map's own range.
    static let sky: Float = 0.06
    /// Clouds come out a little nearer than the sky: only what is nearer still is ground for snow to lie on.
    static let ground: Float = 0.12

    /// How thick the thing under each column of a ridge is, as the room it leaves for a cap, 0 to 1, and how far over
    /// the ridge's line its own top edge shows, in points. A cap can't stand much thicker than what it stands on. A
    /// mountain goes on down from its ridge: in the depth map it steps nearer there and stays so. A branch is a
    /// sliver: it steps nearer and, a few points down, back again. How thick the sliver is, and where its top edge
    /// lies, the picture itself shows better than the depth map, which smears it.
    static func body(under ridge: WallpaperRidge, in shown: Shown, depth: Grid, cell: Float, columnWidth: Float) -> (room: [Float], lift: [Float]) {
        let full: Float = 12
        let size = max(Int(cell), 1)
        func colour(_ x: Int, _ y: Int) -> SIMD3<Float> {
            var sum = SIMD3<Float>(repeating: 0)
            for dx in -1...1 {
                let i = (y * shown.width + min(max(x + dx, 0), shown.width - 1)) * 4
                sum += SIMD3(Float(shown.pixels[i]), Float(shown.pixels[i + 1]), Float(shown.pixels[i + 2]))
            }
            return sum / 3
        }
        var slivers: [Bool] = []
        var thick: [Float] = [], lifts: [Float] = []
        for (k, top) in ridge.tops.enumerated() {
            let x = Int(ridge.left + (Float(k) + 0.5) * columnWidth)
            let y = shown.height - Int(top)
            var sliver = false
            var thickness = full, lift: Float = 0
            if x >= 0, x < shown.width, y >= 16, y + 16 < shown.height {
                func near(_ r: Int) -> Float {
                    depth.values[min((y + r) / size, depth.height - 1) * depth.width + min(x / size, depth.width - 1)]
                }
                var front: Float = 0, under = Float.infinity
                for r in stride(from: -6, through: 2, by: 2) { front = max(front, near(r)) }
                for r in stride(from: 4, through: 14, by: 2) { under = min(under, near(r)) }
                let step = front - near(-12)
                if step > 0.02, front - under >= max(0.3 * step, 0.02) {
                    sliver = true
                    thickness = 5
                    lift = 3.5
                    var behind = SIMD3<Float>(repeating: 0)
                    for r in -13 ... -10 { behind += colour(x, y + r) }
                    behind /= 4
                    let rows = Array(-8...12)
                    let unlike = rows.map { r -> Float in
                        let apart = colour(x, y + r) - behind
                        return (apart * apart).sum().squareRoot()
                    }
                    // The sliver is what stands out most from what is over it; where nothing does, it is taken for
                    // a few points thick.
                    if let peak = unlike[0...12].max(), peak >= 10, let at = unlike[0...12].firstIndex(of: peak) {
                        var first = at, last = at
                        while first > 0, unlike[first - 1] > peak / 2 { first -= 1 }
                        while last < unlike.count - 1, unlike[last + 1] > peak / 2 { last += 1 }
                        thickness = Float(last - first + 1)
                        lift = max(Float(-rows[first]), -2)
                    }
                }
            }
            slivers.append(sliver)
            thick.append(thickness)
            lifts.append(lift)
        }
        // The depth map misses stretches of a branch and sees a stray sliver in a ridge. A thing that is a sliver
        // along most of its length is one all along, and one that hardly ever is, isn't.
        let found = slivers
        let share = Float(found.filter { $0 }.count) / Float(max(found.count, 1))
        if share < 0.15 {
            return ([Float](repeating: 1, count: found.count), [Float](repeating: 0, count: found.count))
        } else if share >= 0.5 {
            let known = zip(found, thick).filter { $0.0 }.map { $0.1 }.sorted()
            for k in found.indices where !found[k] {
                slivers[k] = true
                thick[k] = known[known.count / 2]
            }
        }
        let room = evened(zip(slivers, thick).map { $0 ? min(max($1 / full, 0.12), 1) : 1 })
        // Only the columns where the sliver showed say where its top is.
        var known = lifts
        for k in known.indices where !found[k] {
            known[k] = (1...(slivers[k] ? found.count : 8)).lazy.compactMap { d -> Float? in
                if k - d >= 0, found[k - d] { return lifts[k - d] }
                if k + d < lifts.count, found[k + d] { return lifts[k + d] }
                return nil
            }.first ?? 0
        }
        let lift = zip(evened(known), room).map { $0 * (1 - smoothstep(0.25, 0.9, $1)) }
        return (room, lift)
    }

    /// The middle of what the columns around say, then evened out: a branch stays thin where it crosses a trunk, and a
    /// ridge doesn't change for one stray column.
    static func evened(_ values: [Float]) -> [Float] {
        var middle = values
        for k in values.indices {
            let around = values[max(k - 8, 0)...min(k + 8, values.count - 1)].sorted()
            middle[k] = around[around.count / 2]
        }
        var even = middle
        for k in middle.indices {
            let low = max(k - 3, 0), high = min(k + 3, middle.count - 1)
            even[k] = middle[low...high].reduce(0, +) / Float(high - low + 1)
        }
        return even
    }

    /// Whether each column of a ridge is a mountain's, 0 to 1. A mountain goes on down: sixty points under its ridge
    /// the sky that is over it has not shown again. Under a branch it has, however thick the depth map takes the
    /// branch for. Where no edge shows at all, or the rock under a ridge is as dark as the night over it, it is
    /// taken for no mountain, and nothing is done to it as one. Snow in a peak's shade is lit by the sky and as blue,
    /// and passes for the sky showing again: so a ridge that is a mountain's along most of its length is one all
    /// along, and one that hardly ever is, a bough crossing a trunk, isn't.
    static func mass(under ridge: WallpaperRidge, in shown: Shown, columnWidth: Float) -> [Float] {
        func colour(_ x: Int, _ y: Int) -> SIMD3<Float> {
            var sum = SIMD3<Float>(repeating: 0)
            for dx in -1...1 {
                let i = (y * shown.width + min(max(x + dx, 0), shown.width - 1)) * 4
                sum += SIMD3(Float(shown.pixels[i]), Float(shown.pixels[i + 1]), Float(shown.pixels[i + 2]))
            }
            return sum / 3
        }
        func apart(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { ((a - b) * (a - b)).sum().squareRoot() }
        let found = evened(ridge.tops.enumerated().map { k, top -> Float in
            let x = Int(ridge.left + (Float(k) + 0.5) * columnWidth)
            let y = shown.height - Int(top)
            guard x >= 0, x < shown.width, y >= 16, y + 64 < shown.height else { return 0 }
            var behind = SIMD3<Float>(repeating: 0), thing = SIMD3<Float>(repeating: 0)
            for r in -13 ... -10 { behind += colour(x, y + r) }
            for r in 3...6 { thing += colour(x, y + r) }
            behind /= 4
            thing /= 4
            let edge = apart(thing, behind)
            guard edge >= 12 else { return 0 }
            for r in stride(from: 8, through: 60, by: 2) where apart(colour(x, y + r), behind) < edge * 0.35 { return 0 }
            return 1
        })
        let share = found.reduce(0, +) / Float(max(found.count, 1))
        if share >= 0.5 { return [Float](repeating: 1, count: found.count) }
        if share < 0.25 { return [Float](repeating: 0, count: found.count) }
        return found
    }

    /// How much grain the picture shows before it counts as a thing with a surface, as a share of how light it is
    /// there. A bank of cloud, mist, anything out of focus and snow lying smooth already show next to none; rock,
    /// bark, needles and the ripples of a dune show several times this.
    static let grain: ClosedRange<Float> = 0.012...0.0225

    /// How near each spot of the picture is, for the flakes: a cell to every four points, each the mean of the finer
    /// depth's four.
    static func terrain(of depth: Grid) -> WallpaperTerrain {
        let width = depth.width / 2, height = depth.height / 2
        var near = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = 2 * y * depth.width + 2 * x
                near[y * width + x] = (depth.values[i] + depth.values[i + 1] + depth.values[i + depth.width] + depth.values[i + depth.width + 1]) / 4
            }
        }
        let things = near.filter { $0 > sky }.sorted()
        let far = things.isEmpty ? sky : things[Int(Float(things.count - 1) * 0.02)]
        let close = things.isEmpty ? 1 : things[Int(Float(things.count - 1) * 0.98)]
        return WallpaperTerrain(width: width, height: height, cell: 4, near: Data(near.map { UInt8(min(max($0, 0), 1) * 255) }), far: far, close: close)
    }

    /// How well each cell of the depth holds snow, 0 to 255. A surface facing up recedes as it rises on the screen, so
    /// its depth grows nearer going down; a cliff facing the viewer stays as near all the way down. How fast the depth
    /// grows for level ground differs from picture to picture, with the lens and with how the network read it: so each
    /// picture is measured against its own flattest ground. Where the depth jumps at the top of something, the top
    /// holds snow up to its edge and the sky over it doesn't; above a ridge's own edge, nothing lies.
    static func hold(of depth: Grid, lightness: [UInt8], shown: Shown, lighting: WallpaperLight, cell: Float, screenHeight: Float, ridges: [WallpaperRidge],
                     columnWidth: Float) -> [UInt8] {
        let width = depth.width, height = depth.height
        let smooth = depth.blurred(radius: 1).values
        let fine = depth.values
        // Slopes over four points each way, as much as a cell of the coarser depth they were first tuned on.
        let reach = max(Int((4 / cell).rounded()), 1)
        var steepness = [Float](repeating: -1, count: width * height)
        var sides = [Float](repeating: 0, count: width * height)
        var falls = [Float](repeating: 0, count: width * height)
        var level: [Float] = []
        for y in (2 * reach)..<(height - 2 * reach) {
            for x in reach..<(width - reach) {
                let i = y * width + x
                let near = smooth[i]
                guard near > ground else { continue }
                let down = (smooth[i + reach * width] - smooth[i - reach * width]) / 2
                let across = (smooth[i + reach] - smooth[i - reach]) / 2
                let above = smooth[i - 2 * reach * width], below = smooth[i + 2 * reach * width]
                // Up in a jump in depth, nearer the far side than the near: the sky over the top of something.
                if below - above > 2 * jump.lowerBound && near - above < (below - above) / 2 { continue }
                // The depth map squeezes the distance: far off, the same slope changes its depth less.
                steepness[i] = max(down, 0) / (near + 0.15)
                falls[i] = down
                // A surface that lies level runs nearer straight down the screen. One whose depth runs across more than
                // down leans over sideways as steeply: the side of a fir's crown against the wood behind, the flank
                // of a crag. However slight the step in depth, that is no place to lie.
                sides[i] = max(smoothstep(jump.lowerBound, jump.upperBound, abs(across)), smoothstep(1.0, 2.2, abs(across) / max(down, 1e-5)))
                if down > 0, abs(down) < jump.lowerBound, abs(across) < jump.lowerBound, (x + y) % 5 == 0 { level.append(steepness[i]) }
            }
        }
        level.sort()
        let flattest = level.isEmpty ? rise.upperBound : max(level[Int(Float(level.count - 1) * 0.85)], 1e-5)
        // Ground runs nearer all the way down it. In a tangle of branches every twig is nearer at its top and farther
        // again under it: slopes that face up and down by turns within a few points are no ground to lie on.
        let around = max(Int((24 / cell).rounded()), 1)
        let net = Grid(width: width, height: height, values: falls).blurred(radius: around).values
        let gross = Grid(width: width, height: height, values: falls.map { abs($0) }).blurred(radius: around).values
        var hold = [Float](repeating: 0, count: width * height)
        for i in hold.indices where steepness[i] >= 0 {
            let lasting = smoothstep(0.15, 0.5, net[i] / max(gross[i], 1e-6))
            hold[i] = smoothstep(0.3 * flattest, 1.3 * flattest, steepness[i]) * (1 - sides[i]) * lasting
        }
        // The top of anything nearer than what is over it, a crown, a rock, a far ridge, holds snow along its edge.
        let band = max(Int((6 / cell).rounded()), 1)
        for y in 1..<(height - 1 - band) {
            for x in 0..<width {
                let i = y * width + x
                let step = fine[i + width] - fine[i - width]
                guard step > 0.04, fine[i + width] > ground else { continue }
                let top = 0.85 * smoothstep(0.04, 0.1, step)
                for k in 1...band { hold[i + k * width] = max(hold[i + k * width], top) }
            }
        }
        // A ridge's own edge is sharper than the depth map's: its top holds snow right up to it, and nothing lies over it.
        func ridgeColumns(_ body: (_ x: Int, _ edge: Float, _ room: Float) -> Void) {
            for ridge in ridges {
                for (k, top) in ridge.tops.enumerated() {
                    let edge = screenHeight - top - 3.5
                    guard edge > 0 else { continue }
                    let from = Int((ridge.left + Float(k) * columnWidth) / cell), to = Int((ridge.left + Float(k + 1) * columnWidth) / cell)
                    let room = k < ridge.room.count ? ridge.room[k] : 1
                    for x in max(from, 0)..<min(max(to, from + 1), width) { body(x, edge, room) }
                }
            }
        }
        // Under a thing no thicker than a branch there is only what is behind it, which holds none of its snow.
        ridgeColumns { x, edge, room in
            let under = 3.5 + 12.5 * smoothstep(0.25, 0.9, room)
            for y in max(Int(edge / cell), 0)..<min(Int((edge + under) / cell), height) { hold[y * width + x] = max(hold[y * width + x], 0.8) }
        }
        // Softened over a few points, the edges of what holds snow follow the land rather than the cells.
        hold = Grid(width: width, height: height, values: hold).blurred(radius: max(Int((3 / cell).rounded()), 1)).values
        for i in hold.indices where fine[i] <= ground { hold[i] = 0 }
        // What shows no grain has no surface to see snow on: cloud and mist, what is out of focus, snow lying smooth
        // already.
        let light = lightness.map { Float($0) / 255 }
        let lit = Grid(width: width, height: height, values: light)
        let even = lit.blurred(radius: 2).values, about = lit.blurred(radius: 8).values
        let rough = Grid(width: width, height: height, values: zip(light, even).map { abs($0 - $1) }).blurred(radius: 8).values
        // Where rock ends over a bank of cloud the cloud is the nearer, and its upper edge would pass for the top of a
        // thing: so the grain is asked for a little further down too, in what the snow would lie on.
        let under = max(Int((16 / cell).rounded()), 1)
        for i in hold.indices where hold[i] > 0 {
            let below = min(i + under * width, hold.count - 1)
            let grained = min(rough[i] / (about[i] + 0.1), rough[below] / (about[below] + 0.1))
            hold[i] *= smoothstep(grain.lowerBound, grain.upperBound, grained)
            // On what is as white already little more shows, and what did would be a patch a shade off.
            if hold[i] > 0 { hold[i] *= 1 - 0.85 * white(atX: (i % width) * Int(cell), y: (i / width) * Int(cell), in: shown, light: lighting) }
        }
        ridgeColumns { x, edge, room in
            for y in max(Int((edge - 28) / cell), 0)..<min(Int(edge / cell), height) { hold[y * width + x] = 0 }
            // A branch carries its snow on top, as its cap: what the depth map takes for a ledge under it is air.
            let thick = smoothstep(0.25, 0.9, room)
            guard thick < 1 else { return }
            for y in max(Int(edge / cell), 0)..<min(Int((edge + 20) / cell), height) { hold[y * width + x] *= thick }
        }
        return hold.map { UInt8(min(max($0, 0), 1) * 255) }
    }

    /// How light the picture is, a cell to every `cell` points, 0 to 255.
    static func lightness(of shown: Shown, cell: Int) -> [UInt8] {
        let width = shown.width / cell, height = shown.height / cell
        var pixels = [UInt8](repeating: 0, count: width * height)
        shown.pixels.withUnsafeBufferPointer { p in
            for y in 0..<height {
                for x in 0..<width {
                    var sum: Float = 0
                    for dy in 0..<cell {
                        for dx in 0..<cell {
                            let i = ((y * cell + dy) * shown.width + x * cell + dx) * 4
                            sum += 0.2126 * Float(p[i]) + 0.7152 * Float(p[i + 1]) + 0.0722 * Float(p[i + 2])
                        }
                    }
                    pixels[y * width + x] = UInt8(min(sum / Float(cell * cell), 255))
                }
            }
        }
        return pixels
    }

    /// The tops of darker things: lighter just over them than on them. Only those that run along a little, as a branch
    /// or a ledge does, not a speck of the picture's grain, and softened, so the snow on them has no cells' edges.
    static func tops(of lightness: [UInt8], width: Int) -> [UInt8] {
        let height = lightness.count / width
        // Measured against how light it is around: in a dark wood the lit top of a bough is only a little lighter than
        // the shade under it, and is as much a top as a rock against the sky.
        let around = Grid(width: width, height: height, values: lightness.map { Float($0) / 255 }).blurred(radius: 6).values
        var tops = [Float](repeating: 0, count: width * height)
        for y in 2..<height {
            for x in 0..<width {
                let here = Float(lightness[y * width + x]) / 255
                let over = Float(max(lightness[(y - 1) * width + x], lightness[(y - 2) * width + x])) / 255
                tops[y * width + x] = smoothstep(0.12, 0.5, (over - here) / (around[y * width + x] + 0.1))
            }
        }
        var along = tops
        for y in 0..<height {
            for x in 1..<(width - 1) { along[y * width + x] = min(tops[y * width + x - 1], tops[y * width + x], tops[y * width + x + 1]) }
        }
        var soft = along
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var sum: Float = 0
                for dy in -1...1 { for dx in -1...1 { sum += along[(y + dy) * width + x + dx] * (dx == 0 ? 2 : 1) * (dy == 0 ? 2 : 1) } }
                soft[y * width + x] = sum / 16
            }
        }
        return soft.map { UInt8(min($0, 1) * 255) }
    }

    /// How fast the depth grows nearer going down on ground that holds snow fully, where a picture has none to measure.
    static let rise: ClosedRange<Float> = 0.001...0.006
    /// How steep a step in depth, over four points, is the edge of something rather than a surface.
    static let jump: ClosedRange<Float> = 0.012...0.03

    static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    // MARK: - Finding the ridges

    /// How much nearer, in the depth map's own range, a thing must be than what is right above it for its top to count.
    private static let step: Float = 0.035
    /// How far apart in points, across one column, two points of a ridge can still be the same ridge.
    private static let link: Float = 6
    /// How far the colour edge may lie from where the depth map puts it, in points: the network's edges are soft and
    /// a few of its pixels off.
    private static let reach = 12
    /// The fewest points a ridge must run across to be kept.
    private static let shortest: Float = 64
    /// The most columns of ridges kept over the whole screen, to keep the snow on them cheap.
    private static let budget = 5000
    /// Ridges this near the screen's top are under the menu bar; this near its bottom, under the drift.
    private static let topMargin: Float = 40
    private static let bottomMargin: Float = 48

    private struct Chain {
        var first: Int
        var rows: [Float]
        var steps: [Float]
        var near: [Float]
        var missed = 0
    }

    static func find(in shown: Shown, depth: DepthMap, columnWidth: Float) -> [WallpaperRidge] {
        let screen = SIMD2(Float(shown.width), Float(shown.height))
        let columns = Int(screen.x / columnWidth)
        let rowHeight = screen.y / Float(depth.height)
        var open: [Chain] = []
        var done: [Chain] = []
        var profile = [Float](repeating: 0, count: depth.height)
        for c in 0..<columns {
            let x = (Float(c) + 0.5) * columnWidth
            for v in 0..<depth.height { profile[v] = depth.value(x: x, y: (Float(v) + 0.5) * rowHeight, screen: screen) }
            // Where the depth steps up going down: something nearer starts there, with something farther above it.
            var found: [(row: Float, step: Float, near: Float)] = []
            for v in 1..<(depth.height - 1) {
                let rise = profile[min(v + 2, depth.height - 1)] - profile[max(v - 2, 0)]
                let before = profile[min(v + 1, depth.height - 1)] - profile[max(v - 3, 0)]
                let after = profile[min(v + 3, depth.height - 1)] - profile[max(v - 1, 0)]
                guard rise > step, rise >= before, rise > after else { continue }
                found.append(((Float(v) + 0.5) * rowHeight, rise, profile[min(v + 4, depth.height - 1)]))
            }
            var taken = [Bool](repeating: false, count: found.count)
            for k in open.indices {
                let last = open[k].rows[open[k].rows.count - 1]
                var best: Int?
                for (j, point) in found.enumerated() where !taken[j] && abs(point.row - last) <= link * Float(open[k].missed + 1) {
                    if best == nil || abs(point.row - last) < abs(found[best!].row - last) { best = j }
                }
                if let best {
                    taken[best] = true
                    // Columns skipped on the way are filled in along a straight line.
                    for m in 0..<open[k].missed {
                        let t = Float(m + 1) / Float(open[k].missed + 1)
                        open[k].rows.append(last + (found[best].row - last) * t)
                        open[k].steps.append(0)
                        open[k].near.append(open[k].near.last ?? 0)
                    }
                    open[k].rows.append(found[best].row)
                    open[k].steps.append(found[best].step)
                    open[k].near.append(found[best].near)
                    open[k].missed = 0
                } else {
                    open[k].missed += 1
                }
            }
            done += open.filter { $0.missed > 3 }
            open.removeAll { $0.missed > 3 }
            for (j, point) in found.enumerated() where !taken[j] {
                open.append(Chain(first: c, rows: [point.row], steps: [point.step], near: [point.near]))
            }
        }
        done += open
        let minimum = Int(shortest / columnWidth)
        let paths = done.filter { $0.rows.count >= minimum }.map { snap($0, in: shown, columnWidth: columnWidth) }
        // How sharp the picture's clear edges are: next to them, a fainter edge is a ripple in the dark or a smooth
        // shading, not the top of anything.
        let all = paths.flatMap(\.strengths).sorted()
        let clear = all.isEmpty ? 0 : all[min(Int(Float(all.count) * 0.9), all.count - 1)]
        let pieces = paths.flatMap { cut($0, weak: max(0.035, 0.08 * clear), faint: max(0.06, 0.12 * clear), columnWidth: columnWidth) }
            .filter { $0.rows.count >= minimum }
        var ridges: [(ridge: WallpaperRidge, score: Float)] = []
        for piece in pieces {
            // Sunk a little into the thing's top, so no sky shows under the snow.
            let tops = piece.rows.map { screen.y - $0 - 4 }
            let lowest = tops.min() ?? 0, highest = tops.max() ?? 0
            guard lowest > bottomMargin, highest < screen.y - topMargin else { continue }
            let near = piece.near.reduce(0, +) / Float(piece.near.count)
            // Hardly nearer than the sky: the edge of a cloud.
            guard near > 0.1 else { continue }
            // Up and down all along, as the tops of a row of trees go: no ridgeline for a cap of snow to follow.
            let climb = (2..<max(2, tops.count - 2)).reduce(Float(0)) { $0 + abs(tops[$1 + 2] - tops[$1 - 2]) } / (4 * columnWidth * Float(max(tops.count - 4, 1)))
            var turns = 0
            var heading: Float = 0
            for k in stride(from: 0, to: tops.count - 4, by: 4) {
                let rise = tops[k + 4] - tops[k]
                guard abs(rise) > 3 else { continue }
                if heading != 0 && (rise > 0) != (heading > 0) { turns += 1 }
                heading = rise
            }
            let length = Float(tops.count) * columnWidth
            guard climb < 0.7, Float(turns) / length * 100 < 2, length >= 100 || climb < 0.45 else { continue }
            ridges.append((WallpaperRidge(left: Float(piece.first) * columnWidth, tops: tops, nearness: near), piece.score))
        }
        return keepBest(ridges, columnWidth: columnWidth)
    }

    /// A chain moved onto the picture's own edge: its row in each column and how sharp the edge is there.
    private struct Path {
        var first: Int
        var rows: [Float]
        var strengths: [Float]
        var steps: [Float]
        var near: [Float]
    }

    private struct Piece {
        var first: Int
        var rows: [Float]
        var near: [Float]
        var score: Float
    }

    /// Moves a chain from the depth map's soft edge onto the picture's own: the row in each column, within `reach`,
    /// where the colour changes most from above to below, with the path kept smooth.
    private static func snap(_ chain: Chain, in shown: Shown, columnWidth: Float) -> Path {
        let count = chain.rows.count
        let span = 2 * reach + 1
        var edge = [Float](repeating: 0, count: count * span)
        let width = Int(columnWidth)
        for i in 0..<count {
            let center = Int(chain.rows[i].rounded())
            let x0 = (chain.first + i) * width
            for s in 0..<span {
                edge[i * span + s] = contrast(shown, x: x0, width: width, row: center - reach + s)
            }
        }
        // Viterbi: each column picks a row; a column's row may move at most `turn` rows from its neighbour's, and
        // pays for moving at all.
        let turn = 3
        let bend: Float = 0.004
        let lower: Float = 0.006
        var total = [Float](repeating: 0, count: count * span)
        var from = [Int](repeating: 0, count: count * span)
        for s in 0..<span { total[s] = edge[s] + lower * Float(s - reach) }
        for i in 1..<count {
            let shift = Int(chain.rows[i].rounded()) - Int(chain.rows[i - 1].rounded())
            for s in 0..<span {
                var best = -Float.greatestFiniteMagnitude, pick = 0
                for d in -turn...turn {
                    let p = s + shift + d
                    guard p >= 0, p < span else { continue }
                    let value = total[(i - 1) * span + p] - bend * Float(d * d)
                    if value > best { best = value; pick = p }
                }
                // A haze or glow above a thing's top is part of what lies behind it: of two edges alike, the lower wins.
                total[i * span + s] = best + edge[i * span + s] + lower * Float(s - reach)
                from[i * span + s] = pick
            }
        }
        var rows = [Float](repeating: 0, count: count)
        var strengths = [Float](repeating: 0, count: count)
        var s = (0..<span).max { total[(count - 1) * span + $0] < total[(count - 1) * span + $1] } ?? reach
        for i in stride(from: count - 1, through: 0, by: -1) {
            rows[i] = Float(Int(chain.rows[i].rounded()) - reach + s)
            strengths[i] = edge[i * span + s]
            if i > 0 { s = from[i * span + s] }
        }
        // A little smoothing takes out the stair steps of whole rows.
        var smooth = rows
        for i in 1..<max(1, count - 1) { smooth[i] = 0.25 * rows[i - 1] + 0.5 * rows[i] + 0.25 * rows[i + 1] }
        return Path(first: chain.first, rows: smooth, strengths: strengths, steps: chain.steps, near: chain.near)
    }

    /// Cuts a path where the picture shows no edge to sit on for a while, or where it climbs too steeply for snow,
    /// and keeps the pieces whose edge is clear enough on the whole.
    private static func cut(_ path: Path, weak: Float, faint: Float, columnWidth: Float) -> [Piece] {
        let count = path.rows.count
        var pieces: [Piece] = []
        var start: Int?
        var gap = 0
        func close(_ end: Int) {
            guard let begin = start, end > begin else { return }
            let range = begin..<end
            let mean = range.reduce(Float(0)) { $0 + path.strengths[$1] } / Float(range.count)
            let rise = range.reduce(Float(0)) { $0 + path.steps[$1] } / Float(range.count)
            guard mean >= faint else { return }
            pieces.append(Piece(first: path.first + begin, rows: Array(path.rows[range]), near: Array(path.near[range]),
                                score: mean * rise * Float(range.count)))
        }
        // Snow slides off anything steeper than about 56 degrees, and a path that steep is mostly noise anyway.
        let steepest = 1.5 * columnWidth
        func steep(_ i: Int) -> Bool {
            let a = max(i - 2, 0), b = min(i + 2, count - 1)
            return abs(path.rows[b] - path.rows[a]) > steepest * Float(max(b - a, 1))
        }
        for i in 0..<count {
            if path.strengths[i] >= weak && !steep(i) {
                if start == nil { start = i }
                gap = 0
            } else if start != nil {
                gap += 1
                if gap >= 4 || steep(i) {
                    close(i - gap + 1)
                    start = nil
                    gap = 0
                }
            }
        }
        if start != nil { close(count - gap) }
        return pieces
    }

    /// How different the few rows just above `row` are from the few just below, over a column: the red, green and
    /// blue differences added up, 0 to 3.
    private static func contrast(_ shown: Shown, x: Int, width: Int, row: Int) -> Float {
        guard row >= 3, row + 3 < shown.height, x >= 0, x + width <= shown.width else { return 0 }
        var above = SIMD3<Float>(repeating: 0), below = SIMD3<Float>(repeating: 0)
        shown.pixels.withUnsafeBufferPointer { p in
            for dx in 0..<width {
                for dy in 1...3 {
                    let a = ((row - dy) * shown.width + x + dx) * 4
                    let b = ((row + dy) * shown.width + x + dx) * 4
                    above += SIMD3(Float(p[a]), Float(p[a + 1]), Float(p[a + 2]))
                    below += SIMD3(Float(p[b]), Float(p[b + 1]), Float(p[b + 2]))
                }
            }
        }
        let difference = above - below
        return (abs(difference.x) + abs(difference.y) + abs(difference.z)) / Float(3 * width * 255)
    }

    /// Drops ridges that double others, then keeps the strongest within the budget.
    private static func keepBest(_ ridges: [(ridge: WallpaperRidge, score: Float)], columnWidth: Float) -> [WallpaperRidge] {
        var kept: [WallpaperRidge] = []
        var used = 0
        for candidate in ridges.sorted(by: { $0.score > $1.score }) {
            let ridge = candidate.ridge
            let doubled = kept.contains { other in
                let first = max(ridge.left, other.left), last = min(ridge.left + Float(ridge.tops.count) * columnWidth, other.left + Float(other.tops.count) * columnWidth)
                guard last - first > 0 else { return false }
                var close = 0, all = 0
                var x = first
                while x < last {
                    let a = ridge.tops[min(Int((x - ridge.left) / columnWidth), ridge.tops.count - 1)]
                    let b = other.tops[min(Int((x - other.left) / columnWidth), other.tops.count - 1)]
                    if abs(a - b) < 6 { close += 1 }
                    all += 1
                    x += columnWidth
                }
                return close * 2 > all
            }
            guard !doubled, used + ridge.tops.count <= budget else { continue }
            kept.append(ridge)
            used += ridge.tops.count
        }
        return kept
    }
}
