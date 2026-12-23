import AppKit
import Metal
import QuartzCore
import simd

/// The fog on one display. Nearly all of it hangs in the wallpaper, in a window at the desktop's level: the window
/// server hides it behind every window, so none of it is ever over what is being worked on. Only a breath of mist along
/// the very bottom of the screen goes in front, under the Dock. Made when the fog comes in and closed once it is gone.
final class Fog {
    /// How high the strip of mist in front is, in points.
    private static let strip: CGFloat = 120
    /// How high the mist in it reaches while nothing heaves it up.
    private static let mist: Float = 48
    /// How long the Dock takes to come out and to leave.
    private static let dockRises: CFTimeInterval = 0.2, dockSinks: CFTimeInterval = 0.25
    /// Frames a second: while the air is still, while it swirls, and while something stirs it.
    private static let calmRate = 10, swirlRate = 20, stirRate = 30

    /// With Max Smoothness.
    private static let smoothRate = 60

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let back: OverlayWindow
    private let front: OverlayWindow
    private let backLayer: DrawableLayer
    private let frontLayer: DrawableLayer
    private var renderer: FogRenderer?
    private var size: CGSize
    private let started = CACurrentMediaTime()
    private var steppedAt: CFTimeInterval = 0
    private var amount: Float?
    private var drift = SIMD2<Float>(Float.random(in: 0...4000), 0)
    /// Where the cursor and the windows were when the fog was last drawn.
    private var cursor: SIMD2<Float>?
    private var frames: [SIMD4<Float>] = []
    private var stirredAt: CFTimeInterval = -10
    /// The Dock where it rests, last seen out, whether it is, and since when it has been coming or leaving.
    private var dock = SIMD4<Float>(repeating: 0)
    private var dockOut: Bool?
    private var dockMovedAt: CFTimeInterval = -10
    /// How far out it was when the fog was last drawn, from 0 to 1.
    private var dockShare: Float = 0
    private let palette: FogPalette
    /// The strip in front is so faint and slow that every other frame will do, unless something stirs the fog.
    private var skipsFront = false
    /// The mist on a window or the Dock, and how far it has gathered.
    private struct Mist {
        var frame: SIMD4<Float>
        var radius: Float
        var isDock: Bool
        var share: Float
    }
    private var gathered: [ObjectIdentifier: Mist] = [:]
    /// The wallpaper to change to, once the fog has thinned to hide the change, and since when.
    private var lost: CFTimeInterval?
    private var veil: Float = 1

    init?(screen: NSScreen, device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        palette = FogPalette(device: device)
        size = screen.frame.size
        back = OverlayWindow(screen: screen)
        back.behindWindows = true
        front = OverlayWindow(screen: screen, level: OverlayWindow.belowDockLevel)
        func layer(in window: OverlayWindow) -> DrawableLayer {
            let layer = CAMetalLayer()
            layer.device = device
            layer.pixelFormat = .bgra8Unorm
            layer.isOpaque = false
            layer.framebufferOnly = true
            // Fog has no edge finer than two points: it is drawn that coarse and stretched.
            layer.contentsGravity = .resize
            layer.magnificationFilter = .linear
            let view = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
            view.layer = layer
            view.wantsLayer = true
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            return DrawableLayer(layer)
        }
        backLayer = layer(in: back)
        frontLayer = layer(in: front)
        fit(to: screen)
        back.orderFrontRegardless()
        front.orderFrontRegardless()
        FogRenderer.Kit.ready(for: device) { [weak self] kit in self?.renderer = FogRenderer(device: device, kit: kit) }
    }

    var windows: [OverlayWindow] { [back, front] }

    var behindWindows = false {
        didSet { front.behindWindows = behindWindows }
    }

    func fit(to screen: NSScreen) {
        let frame = screen.frame
        size = frame.size
        back.setFrame(frame, display: false)
        front.setFrame(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.strip), display: false)
        let pixel = CGFloat(FogRenderer.pixel)
        backLayer.layer.drawableSize = CGSize(width: (frame.width / pixel).rounded(.up), height: (frame.height / pixel).rounded(.up))
        frontLayer.layer.drawableSize = CGSize(width: (frame.width / pixel).rounded(.up), height: Self.strip / pixel)
    }

    func close() {
        for window in windows { window.orderOut(nil) }
    }

    /// How often the fog wants to be drawn now.
    func frameRate(now: CFTimeInterval, arriving: Bool, smooth: Bool, saving: Bool) -> Int {
        // The Dock is out within a fifth of a second: every frame of that counts.
        if now - dockMovedAt < 0.45 { return Self.smoothRate }
        // Rolling in or thinning away it changes all over the screen, for a few seconds.
        if arriving || veil < 1 { return max(Self.stirRate, smooth ? Self.smoothRate : 0) }
        if saving { return Self.calmRate }
        if smooth { return Self.smoothRate }
        return now - stirredAt < 0.4 ? Self.stirRate : renderer?.stirred == true ? Self.swirlRate : Self.calmRate
    }

    /// Moves the fog on and draws it, if it is time to.
    func step(now: CFTimeInterval, simulation: SnowSimulation, cursor point: SIMD2<Float>, light: SIMD3<Float>, backdrop: FogBackdrop?, deep: Bool, dock: CGRect?, on display: NSScreen, rate: Int) {
        guard let renderer else { return }
        watch(dock, now: now)
        // Half a frame early is on time: the display's frames never fall quite on the mark.
        guard now - steppedAt >= 1 / Double(rate) - 0.004 else { return }
        let dt = Float(min(steppedAt > 0 ? now - steppedAt : 1 / Double(rate), 0.2))
        steppedAt = now
        let screen = SIMD2(Float(size.width), Float(size.height))
        if !deep { palette.look(at: display, now: now) }
        change(to: deep ? backdrop : palette.backdrop, on: renderer, now: now, dt: dt)
        let wanted = simulation.intensity
        // Turned off, it leaves as thick as it was, only thinning.
        if wanted > 0 { amount = amount.map { $0 + (wanted - $0) * min(dt / 0.6, 1) } ?? wanted }
        drift += simulation.fogWind * dt

        var stir = stir(at: point, frames: simulation.windowFrames, dt: dt, top: renderer.top(amount: amount ?? wanted, height: screen.y), screen: screen)
        stir.pushes = dockPushes(now: now, dt: dt) + stir.pushes
        if !stir.still { stirredAt = now }
        let frame = FogFrame(size: screen, time: Float(now - started), amount: amount ?? wanted, presence: simulation.fog, shown: simulation.fallingOpacity * veil,
                             drift: drift, light: light, ledges: ledges(of: simulation, dt: dt))
        guard let commands = queue.makeCommandBuffer() else { return }
        renderer.step(stir, dt: dt, size: screen, into: commands)
        // Covered by windows, the wallpaper shows none of it.
        if back.occlusionState.contains(.visible) {
            if let drawable = backLayer.nextDrawable() {
                renderer.drawInPicture(frame, into: drawable.texture, with: commands)
                commands.present(drawable)
            }
        } else {
            renderer.releaseBanks()
        }
        skipsFront = !renderer.stirred && simulation.fog >= 1 && !skipsFront
        if !skipsFront, let drawable = frontLayer.nextDrawable() {
            renderer.drawInFront(frame, height: Float(Self.strip), into: drawable.texture, with: commands)
            commands.present(drawable)
        }
        commands.commit()
    }

    /// The fog thins, takes to the other wallpaper, and gathers again. Gone for a moment, as on a Space just come to
    /// whose wallpaper isn't known yet, a wallpaper is most likely coming back.
    private func change(to backdrop: FogBackdrop?, on renderer: FogRenderer, now: CFTimeInterval, dt: Float) {
        if backdrop != nil { lost = nil } else if lost == nil { lost = now }
        let same = backdrop?.picture == renderer.backdrop?.picture && (backdrop?.relief == nil) == (renderer.backdrop?.relief == nil)
        if same || (backdrop == nil && now - (lost ?? now) < 2.5) {
            if same { renderer.backdrop = backdrop }
            veil = min(veil + dt / 1.2, 1)
        } else {
            veil = max(veil - dt / 0.35, 0)
            if veil == 0 { renderer.backdrop = backdrop }
        }
    }

    private func watch(_ frame: CGRect?, now: CFTimeInterval) {
        if let frame { dock = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.maxX), Float(frame.maxY)) }
        let out = frame != nil
        guard out != dockOut else { return }
        // Found out or away at first, it has not moved.
        if dockOut == nil { dockShare = out ? 1 : 0 } else { dockMovedAt = now }
        dockOut = out
    }

    /// The Dock rising shoves the fog up and out to its sides, in a roll around it; sinking it drags the fog down along
    /// and leaves a hollow, which fog pours into from the sides and closes over.
    private func dockPushes(now: CFTimeInterval, dt: Float) -> [(frame: SIMD4<Float>, velocity: SIMD2<Float>, heap: Float)] {
        let out = dockOut == true
        let progress = Float(min((now - dockMovedAt) / (out ? Self.dockRises : Self.dockSinks), 1))
        let share = out ? 1 - pow(1 - progress, 3) : 1 - progress * progress * (3 - 2 * progress)
        let last = dockShare
        dockShare = share
        guard share != last, dock.w > 0 else { return [] }
        let top = dock.w * max(share, last), side = min(dock.w * 1.3, 130)
        let speed = min(max(dock.w * (share - last) / max(dt, 0.004), -650), 650)
        let heap: Float = speed > 0 ? 1 : -1
        return [
            (SIMD4(dock.x, -20, dock.z, top), SIMD2(0, speed), heap),
            (SIMD4(dock.x - side, -20, dock.x - 6, top), SIMD2(-0.75, 0.3) * speed, 0),
            (SIMD4(dock.z + 6, -20, dock.z + side, top), SIMD2(0.75, 0.3) * speed, 0),
        ]
    }

    /// What stirs the fog: the cursor where the fog shows under it, and the windows on the move.
    private func stir(at point: SIMD2<Float>, frames now: [SIMD4<Float>], dt: Float, top: Float, screen: SIMD2<Float>) -> FogStir {
        var stir = FogStir()
        let last = cursor ?? point
        cursor = point
        let covered = now.contains { point.x > $0.x && point.x < $0.z && point.y > $0.y && point.y < $0.w }
        let inside = point.x >= 0 && point.x <= screen.x && point.y >= 0
        let way = point - last, long = simd_length(way)
        if inside, point.y < (covered ? Self.mist : top), long > 0.5, long < 900 {
            let velocity = way / max(dt, 0.004), speed = simd_length(velocity)
            stir.from = last
            stir.to = point
            stir.velocity = speed > 900 ? velocity * (900 / speed) : velocity
        }
        if now != frames {
            stir.pushes = now.compactMap { frame in
                let velocity = Self.motion(of: frame, among: frames, dt: dt)
                return simd_length_squared(velocity) > 100 ? (frame, velocity, 0) : nil
            }
            frames = now
        }
        return stir
    }

    /// How fast a window moved, matched to the one of its size nearest to where it was.
    private static func motion(of frame: SIMD4<Float>, among before: [SIMD4<Float>], dt: Float) -> SIMD2<Float> {
        let size = frame.highHalf - frame.lowHalf
        var shift: SIMD2<Float>?
        for old in before where simd_reduce_max(simd_abs(size - (old.highHalf - old.lowHalf))) < 1 {
            let moved = frame.lowHalf - old.lowHalf
            if simd_length(moved) < 400, shift.map({ simd_length(moved) < simd_length($0) }) ?? true { shift = moved }
        }
        let velocity = (shift ?? .zero) / max(dt, 0.004), speed = simd_length(velocity)
        return speed > 700 ? velocity * (700 / speed) : velocity
    }

    private func ledges(of simulation: SnowSimulation, dt: Float) -> [FogLedge] {
        var fresh: [ObjectIdentifier: Mist] = [:]
        for ledge in simulation.mistyLedges.filter({ $0.frame.z - $0.frame.x >= 240 }).prefix(16) {
            fresh[ledge.id] = Mist(frame: ledge.frame, radius: ledge.radius, isDock: ledge.isDock, share: min((gathered[ledge.id]?.share ?? 0) + dt / 2.5, 1))
        }
        // A window gone leaves its mist to thin away, and the Dock takes it along down.
        for (id, mist) in gathered where fresh[id] == nil && mist.share > 0 {
            var left = mist
            left.share -= dt / 0.5
            if mist.isDock { left.frame -= SIMD4(0, 1, 0, 1) * mist.frame.w * min(dt / Float(Self.dockSinks), 1) }
            if left.share > 0 { fresh[id] = left }
        }
        gathered = fresh
        return fresh.prefix(20).map { id, mist in
            // Each window keeps mist of its own as it moves.
            let seed = Float(UInt(bitPattern: id.hashValue) % 997) / 997
            return FogLedge(frame: mist.frame, radius: mist.radius, strength: 0.65 * mist.share * mist.share * (3 - 2 * mist.share), seed: seed)
        }
    }
}

/// The colours of the wallpaper showing, for the fog while Deep Interaction doesn't read the picture itself.
final class FogPalette {
    private static let reader = DispatchQueue(label: "fog.palette", qos: .utility)
    private let device: MTLDevice
    private(set) var backdrop: FogBackdrop?
    private var asked: Wallpaper.Asked?
    private var askedAt: CFTimeInterval = -100
    private var space: NSObjectProtocol?
    private var turn = 0

    init(device: MTLDevice) {
        self.device = device
        // The system names a Space's wallpaper only once the Space is there, and is slow to answer while it slides in.
        space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.askedAt = CACurrentMediaTime() - 29
        }
    }

    deinit {
        if let space { NSWorkspace.shared.notificationCenter.removeObserver(space) }
    }

    func look(at screen: NSScreen, now: CFTimeInterval) {
        guard now - askedAt >= 30 else { return }
        askedAt = now
        let fresh = Wallpaper.asked(on: screen)
        guard fresh != asked else { return }
        turn += 1
        guard let fresh, !Self.guarded(fresh.url) else {
            // Asked again next time: the folder may have been opened meanwhile.
            asked = nil
            backdrop = nil
            return
        }
        asked = fresh
        let turn = turn, device = device
        Self.reader.async { [weak self] in
            let found = Wallpaper.picture(fresh).flatMap { FogBackdrop(coloursOf: $0, device: device) }
            DispatchQueue.main.async {
                guard let self, self.turn == turn else { return }
                self.backdrop = found
            }
        }
    }

    /// In a folder the system asks the user about first, and that hasn't been answered yet. The fog's colour isn't worth
    /// the question: there it stays grey.
    private static func guarded(_ url: URL) -> Bool {
        guard let folder = guardedFolder(of: url) else { return false }
        return !(UserDefaults.standard.stringArray(forKey: openedKey) ?? []).contains(folder)
    }

    private static let openedKey = "wallpaperFoldersOpened"

    /// Deep Interaction has read a wallpaper from this folder: the system has let it, and won't ask again.
    static func opened(_ url: URL) {
        guard let folder = guardedFolder(of: url) else { return }
        let known = UserDefaults.standard.stringArray(forKey: openedKey) ?? []
        if !known.contains(folder) { UserDefaults.standard.set(known + [folder], forKey: openedKey) }
    }

    private static func guardedFolder(of url: URL) -> String? {
        let path = url.resolvingSymlinksInPath().path, home = NSHomeDirectory()
        return ["/Volumes/", home + "/Desktop/", home + "/Documents/", home + "/Downloads/", home + "/Library/Mobile Documents/", home + "/Library/CloudStorage/"]
            .first { path.hasPrefix($0) }
    }
}
