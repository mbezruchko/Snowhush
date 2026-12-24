import AppKit

/// The desktop in small at the top of the menu, with what falls falling over it as it is set. A click on a thing in it
/// switches whether snow settles there, shown by the snow lying on it, and a drag out from the middle of the dial in its
/// sky sets the wind: the farther out, the stronger. Back in the middle, or double-clicked, it is calm. The menu stays
/// open, so several can be switched in one go.
final class MenuScene: NSView {
    var toggled: (Surfaces) -> Void = { _ in }
    var changed: ((Wind) -> Void)?
    /// Dragged while the wind wandered: it blows as set from now on.
    var stoppedWandering: (() -> Void)?
    /// The wind as it wanders, while the menu is open.
    var wandered: ((Wind) -> Void)?

    /// What can be switched: the ground can't while nothing heaps up on it.
    var choices: [Surfaces] = [] {
        didSet {
            guard choices != oldValue else { return }
            hovered = nil
            redraw()
            setAccessibilityChildren([dial] + choices.map { surface in
                let thing = Thing(surface)
                thing.setAccessibilityParent(self)
                return thing
            })
        }
    }
    var on: Surfaces = [] {
        didSet { if on != oldValue { redraw() } }
    }
    var modes: [Mode] = [.snow] {
        didSet {
            guard modes != oldValue else { return }
            flakes.modes = modes
            redraw()
        }
    }
    var intensity = 0.5 {
        didSet {
            flakes.intensity = intensity
        }
    }
    var opacity = 1.0 {
        didSet { flakes.opacity = opacity }
    }
    var wind = Wind.calm {
        didSet {
            flakes.wind = wind
            words.needsDisplay = true
        }
    }
    /// Shows the wind wandering on its own, as it blows over the snow, until dragged.
    var wanders = false {
        didSet { if wanders { followWandering() } }
    }
    /// Whether the menu is open: only then does anything in the scene move.
    var showing = false {
        didSet { updateTimer() }
    }

    private var hovered: Surfaces? {
        didSet { if hovered != oldValue { words.needsDisplay = true } }
    }
    private var dragging = false {
        didSet { words.needsDisplay = true }
    }
    /// What the button went down on: a click counts only where it began.
    private var pressed: Surfaces?
    private var timer: Timer?
    private let flakes = Flakes()
    private let words = Words()
    private lazy var dial: Dial = {
        let dial = Dial()
        dial.setAccessibilityParent(self)
        return dial
    }()

    /// The scene is drawn at this size and scaled to the menu's width.
    fileprivate static let size = CGSize(width: 296, height: 196)
    private static let inset: CGFloat = 12
    private static let top: CGFloat = 7
    private static let bottom: CGFloat = 4
    fileprivate static let middle = CGPoint(x: 133, y: 50)
    /// How far out the wind is at its strongest.
    fileprivate static let reach: CGFloat = 36

    init() {
        super.init(frame: .zero)
        autoresizingMask = .width
        words.scene = self
        for view in [flakes, words] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        fit(320)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(tr("accumulate"))
    }

    required init?(coder: NSCoder) { nil }

    deinit { timer?.invalidate() }

    override var isFlipped: Bool { true }

    /// Takes the menu's width, and the height that goes with it.
    func fit(_ width: CGFloat) {
        let scale = (width - 2 * Self.inset) / Self.size.width
        setFrameSize(NSSize(width: width, height: ceil(Self.top + Self.size.height * scale + Self.bottom)))
        flakes.frame = bounds
        words.frame = bounds
    }

    // MARK: - Pointer

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hovered = surface(at: point(event)) }

    override func mouseEntered(with event: NSEvent) {
        hovered = surface(at: point(event))
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = surface(at: point(event))
        guard pressed == nil, Self.isDial(point(event)) else { return }
        if event.clickCount == 2 {
            set(.calm)
            return
        }
        dragging = true
        follow(event)
    }

    override func mouseDragged(with event: NSEvent) {
        if dragging { follow(event) } else { hovered = surface(at: point(event)) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            return
        }
        let began = pressed
        pressed = nil
        guard let surface = surface(at: point(event)), began == nil || began == surface else { return }
        toggled(surface)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        dragging = false
        pressed = nil
        hovered = nil
    }

    /// Where an event is in the scene, as it is drawn unscaled.
    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(placement.inverted())
    }

    /// From the scene as drawn to the view: across the middle of a menu some other row has made wider.
    fileprivate var placement: CGAffineTransform {
        let scale = (bounds.height - Self.top - Self.bottom) / Self.size.height
        return CGAffineTransform(translationX: (bounds.width - Self.size.width * scale) / 2, y: Self.top).scaledBy(x: scale, y: scale)
    }

    private static func isDial(_ point: CGPoint) -> Bool {
        hypot(point.x - middle.x, point.y - middle.y) <= reach + 6
    }

    private func surface(at point: CGPoint) -> Surfaces? {
        guard CGRect(origin: .zero, size: Self.size).contains(point) else { return nil }
        let things: [Surfaces] = [.widgets, .windows, .selection, .dock]
        let hit: Surfaces? = if let thing = things.first(where: { Self.box(of: $0).contains(point) }) {
            thing
        } else if Self.isDial(point) {
            nil
        } else if point.y > 174, choices.contains(.ground) {
            .ground
        } else if point.y > 92 {
            .wallpaper
        } else {
            nil
        }
        return hit.flatMap { choices.contains($0) ? $0 : nil }
    }

    /// The thing itself, or for the ground and the wallpaper, which reach across, their name.
    fileprivate static func box(of surface: Surfaces) -> CGRect {
        switch surface {
        case .widgets: CGRect(x: 14, y: 14, width: 66, height: 40)
        case .windows: CGRect(x: 186, y: 40, width: 96, height: 66)
        case .selection: CGRect(x: 100, y: 106, width: 80, height: 32)
        case .dock: CGRect(x: 104, y: 150, width: 88, height: 22)
        case .ground: CGRect(x: 6, y: 175, width: 76, height: 18)
        default: CGRect(x: 6, y: 138, width: 76, height: 20)
        }
    }

    static func name(of surface: Surfaces) -> String {
        switch surface {
        case .ground: tr("surface.ground")
        case .dock: tr("surface.dock")
        case .widgets: tr("surface.widgets")
        case .wallpaper: tr("surface.wallpaper")
        case .selection: tr("surface.selection")
        default: tr("surface.windows")
        }
    }

    // MARK: - Wind

    /// Moves the handle to the pointer: strength in steps of 5%, calm near the middle, and the direction caught on
    /// the eight compass points within a few degrees of one.
    private func follow(_ event: NSEvent) {
        let point = point(event)
        let x = point.x - Self.middle.x, y = Self.middle.y - point.y
        let strength = (min(hypot(x, y) / Self.reach, 1) * 20).rounded() / 20
        guard strength >= 0.1 else {
            set(Wind(strength: 0, direction: wind.direction))
            return
        }
        var direction = atan2(x, y) * 180 / .pi
        let compass = (direction / 45).rounded() * 45
        direction = abs(direction - compass) < 5 ? compass : direction.rounded()
        set(Wind(strength: strength, direction: direction))
    }

    fileprivate func set(_ next: Wind) {
        if wanders {
            wanders = false
            stoppedWandering?()
        }
        guard next != wind else { return }
        wind = next
        changed?(next)
    }

    private func followWandering() {
        wind = Wind.wandering(at: ProcessInfo.processInfo.systemUptime)
        wandered?(wind)
    }

    // MARK: - Motion

    /// Runs only while the menu is open; with Reduce Motion on, what falls hangs still and only a wandering wind is
    /// followed, now and then.
    private func updateTimer() {
        let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        timer?.invalidate()
        timer = nil
        guard showing else { return }
        if wanders { followWandering() }
        let interval = calm ? 1 : 1.0 / 30
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            if wanders { followWandering() }
            if !calm, intensity > 0 { flakes.advance(by: interval) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Drawing

    private func redraw() {
        needsDisplay = true
        words.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    fileprivate var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// Whether snow, leaves or petals fall, which heap up on things; rain only wets their edges.
    private var heaps: [Mode] { modes.filter { $0 != .rain } }

    fileprivate static func clip(_ context: CGContext) {
        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 10, cornerHeight: 10, transform: nil))
        context.clip()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = isDark
        func paint(_ path: CGPath, _ light: UInt32, _ night: UInt32, _ alpha: CGFloat = 1) {
            context.addPath(path)
            context.setFillColor(Self.color(dark ? night : light, alpha))
            context.fillPath()
        }
        func shown(_ surface: Surfaces) -> CGFloat { on.contains(surface) && choices.contains(surface) ? 1 : 0.78 }

        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(placement)
        Self.clip(context)
        paint(CGPath(rect: CGRect(origin: .zero, size: Self.size), transform: nil), 0xA9C3DA, 0x22344C)
        paint(Self.line([0, 120, 42, 74, 66, 98, 98, 62, 150, 116, 190, 84, 232, 118, 262, 96, 296, 126, 296, 196, 0, 196], closed: true), 0x7D9BB8, 0x33496A)
        let caps = CGMutablePath()
        caps.addPath(Self.line([42, 74, 25, 92.6, 33, 90, 39, 97, 45, 89, 52, 94, 57.5, 89.5], closed: true))
        caps.addPath(Self.line([98, 62, 78, 84.5, 87, 83, 93, 92, 101, 82, 109, 88, 121, 85.9], closed: true))
        settle(.wallpaper, caps, Self.line([25, 92.6, 42, 74, 66, 98, 98, 62, 121, 85.9]), in: context)
        paint(Self.line([0, 138, 44, 116, 92, 103, 140, 105, 188, 99, 240, 132, 296, 116, 296, 196, 0, 196], closed: true), 0x46627F, 0x263A57)

        let widgets = Self.box(of: .widgets), windows = Self.box(of: .windows), selection = Self.box(of: .selection), dock = Self.box(of: .dock)
        paint(CGPath(roundedRect: widgets, cornerWidth: 9, cornerHeight: 9, transform: nil), 0x2F4A68, 0x46608A, shown(.widgets))
        settle(.widgets, Self.cap(over: widgets.insetBy(dx: 3, dy: 0), height: 6), Self.edge(of: widgets, inset: 9), in: context)

        paint(CGPath(roundedRect: windows, cornerWidth: 7, cornerHeight: 7, transform: nil), 0xD9E3ED, 0xB9C5D4, shown(.windows))
        paint(CGPath(rect: CGRect(x: windows.minX, y: windows.minY + 13.5, width: windows.width, height: 1), transform: nil), 0x9AA8B8, 0x8492A4)
        for k in 0..<3 {
            paint(CGPath(ellipseIn: CGRect(x: windows.minX + 6 + 7 * CGFloat(k), y: windows.minY + 5, width: 4, height: 4), transform: nil), 0x8B99AA, 0x76859A)
        }
        settle(.windows, Self.cap(over: windows.insetBy(dx: 2, dy: 0), height: 8), Self.edge(of: windows, inset: 7), in: context)

        let marquee = CGPath(roundedRect: selection, cornerWidth: 3, cornerHeight: 3, transform: nil)
        paint(marquee, 0x8CB9F0, 0x8CB9F0, 0.18)
        context.saveGState()
        context.addPath(marquee)
        context.setStrokeColor(Self.color(0xD3E4F7, 1))
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.strokePath()
        context.restoreGState()
        settle(.selection, Self.cap(over: selection.insetBy(dx: 1, dy: 0), height: 5), Self.edge(of: selection, inset: 3), in: context)

        let hill = CGMutablePath(), drift = CGMutablePath()
        hill.move(to: CGPoint(x: 0, y: 182))
        hill.addCurve(to: CGPoint(x: 150, y: 179), control1: CGPoint(x: 60, y: 176), control2: CGPoint(x: 110, y: 180))
        hill.addCurve(to: CGPoint(x: 296, y: 181), control1: CGPoint(x: 190, y: 178), control2: CGPoint(x: 250, y: 175))
        drift.move(to: CGPoint(x: 0, y: 178))
        drift.addCurve(to: CGPoint(x: 120, y: 172), control1: CGPoint(x: 40, y: 166), control2: CGPoint(x: 82, y: 172))
        drift.addCurve(to: CGPoint(x: 232, y: 170), control1: CGPoint(x: 158, y: 172), control2: CGPoint(x: 200, y: 176))
        drift.addCurve(to: CGPoint(x: 296, y: 177), control1: CGPoint(x: 264, y: 164), control2: CGPoint(x: 280, y: 172))
        for path in [hill, drift] {
            path.addLine(to: CGPoint(x: 296, y: 196))
            path.addLine(to: CGPoint(x: 0, y: 196))
            path.closeSubpath()
        }
        paint(hill, 0x334C66, 0x1A2A41)
        if choices.contains(.ground) { settle(.ground, drift, nil, in: context) }

        paint(CGPath(roundedRect: dock, cornerWidth: 7, cornerHeight: 7, transform: nil), 0xBFD0E0, 0x8FA3BD, shown(.dock))
        settle(.dock, Self.cap(over: dock.insetBy(dx: 3, dy: 0), height: 6), Self.edge(of: dock, inset: 7), in: context)
    }

    /// Lays what falls on a thing that takes it: `heap` of snow, leaves or petals, or for rain, light along
    /// its `edge`. With two kinds falling, the second is strewn over the first.
    private func settle(_ surface: Surfaces, _ heap: CGPath, _ edge: CGPath?, in context: CGContext) {
        guard on.contains(surface) else { return }
        guard let first = heaps.first else {
            guard let edge else { return }
            context.addPath(edge)
            context.setStrokeColor(Self.color(0xA9D2F5, 0.95))
            context.setLineWidth(2)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return
        }
        context.addPath(heap)
        context.setFillColor(Self.color(Self.heapTint(first), 1))
        context.fillPath()
        guard let second = heaps.dropFirst().first else { return }
        context.saveGState()
        context.addPath(heap)
        context.clip()
        let area = heap.boundingBox
        context.setFillColor(Self.color(Self.heapTint(second), 1))
        for k in 0..<Int(area.width * area.height / 40) {
            let spot = CGPoint(x: area.minX + area.width * Flakes.scatter(k, 0.618), y: area.minY + area.height * Flakes.scatter(k, 0.377))
            // Not under the ground's name.
            if surface == .ground, Self.box(of: .ground).contains(spot) { continue }
            context.fillEllipse(in: CGRect(x: spot.x - 1.8, y: spot.y - 1.1, width: 3.6, height: 2.2))
        }
        context.restoreGState()
    }

    private static func heapTint(_ mode: Mode) -> UInt32 {
        mode == .autumn ? 0xD98F45 : mode == .blossom ? 0xF6C3D2 : 0xFFFFFF
    }

    fileprivate static func color(_ rgb: UInt32, _ alpha: CGFloat) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    /// A line through points given as x and y in turn.
    private static func line(_ numbers: [CGFloat], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) })
        if closed { path.closeSubpath() }
        return path
    }

    private static func edge(of box: CGRect, inset: CGFloat) -> CGPath {
        line([box.minX + inset, box.minY, box.maxX - inset, box.minY])
    }

    /// Snow lying along the top of `box`, uneven, hanging over it a little.
    private static func cap(over box: CGRect, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let left = box.minX - 1.5, right = box.maxX + 1.5, foot = box.minY + 3.5, crest = foot - height
        let shoulder = min(9, box.width * 0.15)
        path.move(to: CGPoint(x: left, y: foot))
        path.addQuadCurve(to: CGPoint(x: left + shoulder, y: crest), control: CGPoint(x: left, y: crest))
        let bumps = max(2, Int((box.width / 26).rounded()))
        let step = (right - left - 2 * shoulder) / CGFloat(bumps)
        for k in 0..<bumps {
            let x = left + shoulder + step * CGFloat(k)
            path.addQuadCurve(to: CGPoint(x: x + step, y: crest), control: CGPoint(x: x + step / 2, y: crest + (k % 2 == 0 ? -0.35 : 0.35) * height))
        }
        path.addQuadCurve(to: CGPoint(x: right, y: foot), control: CGPoint(x: right, y: crest))
        path.closeSubpath()
        return path
    }

    // MARK: - Accessibility

    /// The wind's dial to accessibility: a slider of its strength.
    private final class Dial: NSAccessibilityElement {
        override init() {
            super.init()
            setAccessibilityRole(.slider)
            setAccessibilityLabel(tr("wind"))
        }

        private var scene: MenuScene? { accessibilityParent() as? MenuScene }

        override func accessibilityValue() -> Any? {
            scene.map { $0.wanders ? tr("random") : $0.wind.summary }
        }

        override func accessibilityFrame() -> NSRect {
            let middle = MenuScene.middle, reach = MenuScene.reach
            return scene?.onScreen(CGRect(x: middle.x - reach, y: middle.y - reach, width: 2 * reach, height: 2 * reach)) ?? .zero
        }

        override func accessibilityPerformIncrement() -> Bool { step(0.05) }

        override func accessibilityPerformDecrement() -> Bool { step(-0.05) }

        private func step(_ more: Double) -> Bool {
            guard let scene else { return false }
            scene.set(Wind(strength: scene.wind.strength + more, direction: scene.wind.direction))
            return true
        }
    }

    /// One thing to accessibility: a checkbox named for its surface.
    private final class Thing: NSAccessibilityElement {
        let surface: Surfaces

        init(_ surface: Surfaces) {
            self.surface = surface
            super.init()
            setAccessibilityRole(.checkBox)
            setAccessibilityLabel(MenuScene.name(of: surface))
        }

        private var scene: MenuScene? { accessibilityParent() as? MenuScene }

        override func accessibilityValue() -> Any? { scene?.on.contains(surface) == true ? 1 : 0 }

        override func accessibilityFrame() -> NSRect { scene?.onScreen(MenuScene.box(of: surface)) ?? .zero }

        override func accessibilityPerformPress() -> Bool {
            scene?.toggled(surface)
            return true
        }
    }

    private func onScreen(_ box: CGRect) -> NSRect {
        window.map { $0.convertToScreen(convert(box.applying(placement), to: nil)) } ?? .zero
    }

    // MARK: - Over the picture

    /// The names of things and the wind's dial, over what falls.
    private final class Words: NSView {
        weak var scene: MenuScene?

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let scene, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(scene.placement)
            MenuScene.clip(context)
            for surface in scene.choices { name(surface, scene, context) }
            dial(scene, context)
            // White snow at the foot of the picture would run into a white menu.
            context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: MenuScene.size), cornerWidth: 10, cornerHeight: 10, transform: nil))
            context.setStrokeColor(MenuScene.color(scene.isDark ? 0xFFFFFF : 0x14243A, scene.isDark ? 0.12 : 0.3))
            context.setLineWidth(1)
            context.strokePath()
        }

        private func name(_ surface: Surfaces, _ scene: MenuScene, _ context: CGContext) {
            let box = MenuScene.box(of: surface), on = scene.on.contains(surface)
            // Dark on the pale window, the Dock and the drift; white on everything else.
            let pale = surface == .windows || surface == .dock || surface == .ground && on
            let ink = NSColor(cgColor: MenuScene.color(pale ? 0x14243A : 0xFFFFFF, 1)) ?? .white
            // Longer in some languages than the thing is wide: set smaller to fit.
            var size: CGFloat = 11
            func set() -> NSAttributedString {
                NSAttributedString(string: MenuScene.name(of: surface), attributes: [.font: NSFont.systemFont(ofSize: size, weight: on ? .medium : .regular), .foregroundColor: ink])
            }
            var title = set()
            while title.size().width > box.width - 6, size > 8 {
                size -= 0.5
                title = set()
            }
            let words = title.size()
            // A window's name sits in the middle of what is under its title bar.
            let y = surface == .windows ? box.midY + 7 : surface == .dock ? box.midY + 1 : box.midY
            title.draw(at: NSPoint(x: box.midX - words.width / 2, y: y - words.height / 2))
            guard scene.hovered == surface else { return }
            let ring = surface == .ground || surface == .wallpaper ? box.insetBy(dx: (box.width - words.width) / 2 - 6, dy: 1) : box.insetBy(dx: -1.5, dy: -1.5)
            context.addPath(CGPath(roundedRect: ring, cornerWidth: 7, cornerHeight: 7, transform: nil))
            context.setStrokeColor(MenuScene.color(surface == .ground && on ? 0x14243A : 0xFFFFFF, 0.95))
            context.setLineWidth(1.5)
            context.strokePath()
        }

        private func dial(_ scene: MenuScene, _ context: CGContext) {
            let middle = MenuScene.middle, reach = MenuScene.reach
            let ink = scene.isDark ? 0xFFFFFF : 0x16293D as UInt32
            context.addEllipse(in: CGRect(x: middle.x - reach, y: middle.y - reach, width: 2 * reach, height: 2 * reach))
            context.setStrokeColor(MenuScene.color(ink, scene.dragging ? 1 : 0.65))
            context.setLineWidth(1.2)
            context.setLineCap(.round)
            context.saveGState()
            context.setLineDash(phase: 0, lengths: [1, 5])
            context.strokePath()
            context.restoreGState()

            let vector = scene.wind.vector
            let tip = CGPoint(x: middle.x + CGFloat(vector.x) * reach, y: middle.y - CGFloat(vector.y) * reach)
            context.setFillColor(MenuScene.color(ink, scene.dragging ? 0.3 : 0.18))
            context.fillEllipse(in: CGRect(x: tip.x - 10, y: tip.y - 10, width: 20, height: 20))
            context.setFillColor(MenuScene.color(ink, 1))
            context.setStrokeColor(MenuScene.color(ink, 1))
            let length = hypot(tip.x - middle.x, tip.y - middle.y)
            guard length > 0.5 else {
                context.fillEllipse(in: CGRect(x: middle.x - 3, y: middle.y - 3, width: 6, height: 6))
                return
            }
            let along = CGPoint(x: (tip.x - middle.x) / length, y: (tip.y - middle.y) / length)
            let head = min(8, length * 0.7), wing = head * 0.6
            let base = CGPoint(x: tip.x - along.x * head, y: tip.y - along.y * head)
            context.setLineWidth(2.6)
            context.strokeLineSegments(between: [middle, base])
            context.addLines(between: [tip, CGPoint(x: base.x - along.y * wing, y: base.y + along.x * wing), CGPoint(x: base.x + along.y * wing, y: base.y - along.x * wing)])
            context.closePath()
            context.setLineJoin(.round)
            context.setLineWidth(1.3)
            context.drawPath(using: .fillStroke)
        }
    }

    /// What falls, on its own so that only it is drawn again as it moves.
    private final class Flakes: NSView {
        var modes: [Mode] = [.snow] { didSet { needsDisplay = true } }
        var intensity = 0.5 { didSet { needsDisplay = true } }
        var opacity = 1.0 { didSet { needsDisplay = true } }
        var wind = Wind.calm

        private struct Flake {
            var x: CGFloat
            var y: CGFloat
            /// How near it is: nearer ones are larger and faster.
            let near: CGFloat
        }

        private static let most = 130
        private var flakes = (0..<most).map { Flake(x: scatter($0, 0.7549), y: scatter($0, 0.5698), near: 0.4 + 0.6 * scatter($0, 0.3819)) }

        override var isFlipped: Bool { true }

        /// Spreads the numbers of a row evenly over 0 to 1, no two near ones close.
        static func scatter(_ k: Int, _ step: CGFloat) -> CGFloat { (CGFloat(k) * step).truncatingRemainder(dividingBy: 1) }

        private func kind(_ k: Int) -> Mode { modes[k % modes.count] }

        private var drift: CGVector {
            let vector = wind.vector
            return CGVector(dx: CGFloat(vector.x) * 0.7, dy: 0.16 - CGFloat(vector.y) * 0.12)
        }

        func advance(by seconds: Double) {
            let drift = drift, time = CGFloat(seconds)
            func wrap(_ x: CGFloat) -> CGFloat { x - x.rounded(.down) }
            for k in flakes.indices {
                let kind = kind(k), near = flakes[k].near
                flakes[k].x = wrap(flakes[k].x + drift.dx * time * near)
                flakes[k].y = wrap(flakes[k].y + drift.dy * time * near * (kind == .rain ? 5 : 1))
            }
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard intensity > 0, let scene = superview as? MenuScene, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(scene.placement)
            MenuScene.clip(context)
            let drift = drift, size = MenuScene.size
            for (k, flake) in flakes.prefix(Int((Double(Self.most) * intensity).rounded(.up))).enumerated() {
                let x = flake.x * size.width, y = flake.y * size.height, near = flake.near
                let alpha = opacity * (0.45 + 0.5 * near)
                switch kind(k) {
                case .snow:
                    let r = 0.7 + 1.1 * near
                    context.setFillColor(MenuScene.color(0xFFFFFF, alpha))
                    context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                case .rain:
                    context.setStrokeColor(MenuScene.color(0xDBEAFA, alpha))
                    context.setLineWidth(1)
                    context.strokeLineSegments(between: [CGPoint(x: x, y: y), CGPoint(x: x - drift.dx * 12, y: y - 8 * near)])
                case .autumn, .blossom:
                    // Fewer than flakes, and turning as they come down.
                    guard k % 5 < 3 else { continue }
                    let tint: UInt32 = kind(k) == .blossom ? 0xF9CCD9 : [0xD98F45, 0xC4642F, 0xE3B04F][k % 3]
                    context.saveGState()
                    context.translateBy(x: x, y: y)
                    context.rotate(by: CGFloat(k) + 9 * flake.y)
                    context.setFillColor(MenuScene.color(tint, alpha))
                    context.fillEllipse(in: CGRect(x: -3.2 * near, y: -1.7 * near, width: 6.4 * near, height: 3.4 * near))
                    context.restoreGState()
                }
            }
        }
    }
}
