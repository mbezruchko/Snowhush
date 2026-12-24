import AppKit

/// The desktop in small at the top of the menu, under its own wallpaper, with what falls falling over it as it is set. What
/// falls is picked over it; a click on a thing in it switches whether snow settles there, shown by the snow lying on it, and
/// a drag out from the middle of the dial sets the wind: the farther out, the stronger. Back in the middle, or
/// double-clicked, it is calm. The controls are slight until the pointer comes to them, and everything is named only then. The menu stays open, so several can be switched
/// in one go.
final class MenuScene: NSView {
    var toggled: (Surfaces) -> Void = { _ in }
    var changed: ((Wind) -> Void)?
    /// Dragged while the wind wandered: it blows as set from now on.
    var stoppedWandering: (() -> Void)?
    /// The wind as it wanders, while the menu is open.
    var wandered: ((Wind) -> Void)?

    /// What falls and how the wind blows, picked in the scene itself.
    let modeStrip = MenuModes()
    let windBar = MenuWind()
    /// How much falls, up the left side, and how see-through it is, up the right.
    let intensityLevel = MenuLevel(name: tr("intensity"), symbol: "aqi.medium", least: 0)
    let opacityLevel = MenuLevel(name: tr("opacity"), symbol: "circle.lefthalf.filled", least: Preferences.opacityRange.lowerBound)

    /// What the desktop is pictured with.
    let wallpaper = MenuWallpaper()

    /// What can be switched: the ground can't while nothing heaps up on it.
    var choices: [Surfaces] = [] {
        didSet {
            guard choices != oldValue else { return }
            hovered = nil
            redraw()
            setAccessibilityChildren([modeStrip, dial, windBar, intensityLevel, opacityLevel] + choices.map { surface in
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
            intensityLevel.value = intensity
        }
    }
    var opacity = 1.0 {
        didSet {
            flakes.opacity = opacity
            opacityLevel.value = opacity
        }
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
    /// The control under the pointer: what to say of it, where in the picture, and which part of the words goes there, from
    /// 0 for their start to 1 for their end.
    private var pointed: (name: String, at: CGPoint, anchor: CGFloat)? {
        didSet { words.needsDisplay = true }
    }
    /// The pointer is at the wind: its dial has come out, and how it blows under it.
    private let windOut = MenuEase()
    private var dragging = false {
        didSet {
            words.needsDisplay = true
            if !dragging { windOut.out = atWind }
        }
    }
    private var atWind = false {
        didSet { if atWind != oldValue, !dragging { windOut.out = atWind } }
    }
    /// What the button went down on: a click counts only where it began.
    private var pressed: Surfaces?
    private var timer: Timer?
    private let desktop = Desktop()
    private let flakes = MenuFlakes()
    private let words = Words()
    private lazy var dial: Dial = {
        let dial = Dial()
        dial.setAccessibilityParent(self)
        return dial
    }()

    /// The picture's margins in the menu.
    private static let inset: CGFloat = 12
    private static let top: CGFloat = 7
    private static let bottom: CGFloat = 6
    fileprivate static let middle = CGPoint(x: 284, y: 94)
    /// How far down the upright sliders start.
    private static let sides: CGFloat = 62
    /// Where what comes out under the dial starts.
    private static let barTop = middle.y + reach + 7
    /// How far out the wind is at its strongest.
    fileprivate static let reach: CGFloat = 28

    init() {
        let picture = MenuPicture.size
        super.init(frame: NSRect(x: 0, y: 0, width: picture.width + 2 * Self.inset, height: Self.top + picture.height + Self.bottom))
        autoresizingMask = .width
        desktop.scene = self
        words.scene = self
        flakes.placement = { [unowned self] in placement }
        for view in [desktop, flakes, words] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        for view in controls { addSubview(view) }
        modeStrip.pointed = { [unowned self] in pointed = $0.map { ($0.name, CGPoint(x: $0.x - placement.tx, y: 51), 0.5) } }
        windBar.pointed = { [unowned self] in pointed = $0.map { ($0.name, CGPoint(x: $0.x - placement.tx, y: Self.barTop + 38), 0.5) } }
        // Beside the column, as high as it is filled.
        intensityLevel.pointed = { [unowned self] in pointed = $0.map { ($0.name, CGPoint(x: 36, y: Self.sides + min(max($0.y, 9), MenuLevel.length - 9)), 0) } }
        opacityLevel.pointed = { [unowned self] in
            pointed = $0.map { ($0.name, CGPoint(x: MenuPicture.size.width - 36, y: Self.sides + min(max($0.y, 9), MenuLevel.length - 9)), 1) }
        }
        windOut.moved = { [unowned self] in
            windBar.shown = windOut.value
            words.needsDisplay = true
        }
        wallpaper.changed = { [unowned self] in desktop.needsDisplay = true }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Snowhush")
    }

    required init?(coder: NSCoder) { nil }

    deinit { timer?.invalidate() }

    override var isFlipped: Bool { true }

    private var controls: [NSView] { [modeStrip, windBar, intensityLevel, opacityLevel] }

    override func layout() {
        super.layout()
        let left = placement.tx, right = left + MenuPicture.size.width
        modeStrip.setFrameOrigin(NSPoint(x: left + (MenuPicture.size.width - modeStrip.frame.width) / 2, y: Self.top + 11))
        windBar.setFrameOrigin(NSPoint(x: left + Self.middle.x - windBar.frame.width / 2, y: Self.top + Self.barTop))
        intensityLevel.setFrameOrigin(NSPoint(x: left + 6, y: Self.top + Self.sides))
        opacityLevel.setFrameOrigin(NSPoint(x: right - 6 - opacityLevel.frame.width, y: Self.top + Self.sides))
    }

    // MARK: - Pointer

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        let inside = convert(point, from: superview)
        // The wind's buttons are there only once they have come out.
        return controls.first { $0.frame.contains(inside) && ($0 !== windBar || atWind) } ?? self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { look(at: point(event)) }

    /// What the pointer is at. Once out, the wind stays out from its dial to its buttons.
    private func look(at point: CGPoint) {
        let bar = windBar.frame.applying(placement.inverted())
        atWind = Self.isDial(point) || atWind && bar.insetBy(dx: -4, dy: -9).contains(point)
        hovered = atWind ? nil : surface(at: point)
    }

    override func mouseEntered(with event: NSEvent) {
        look(at: point(event))
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        atWind = false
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
            look(at: point(event))
            return
        }
        let began = pressed
        pressed = nil
        guard let surface = surface(at: point(event)), began == nil || began == surface else { return }
        toggled(surface)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        atWind = false
        dragging = false
        pressed = nil
        hovered = nil
    }

    /// Where an event is in the picture.
    private func point(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).applying(placement.inverted())
    }

    /// From the picture to the view: across the middle of a menu some other row has made wider.
    fileprivate var placement: CGAffineTransform {
        CGAffineTransform(translationX: ((bounds.width - MenuPicture.size.width) / 2).rounded(), y: Self.top)
    }

    private static func isDial(_ point: CGPoint) -> Bool {
        hypot(point.x - middle.x, point.y - middle.y) <= reach + 5
    }

    private func surface(at point: CGPoint) -> Surfaces? {
        guard CGRect(origin: .zero, size: MenuPicture.size).contains(point) else { return nil }
        let things: [Surfaces] = [.widgets, .windows, .selection, .dock]
        let hit: Surfaces? = if let thing = things.first(where: { MenuPicture.box(of: $0).contains(point) }) {
            thing
        } else if Self.isDial(point) {
            nil
        } else if point.y > 229, choices.contains(.ground) {
            .ground
        } else if point.y > 128 {
            .wallpaper
        } else {
            nil
        }
        return hit.flatMap { choices.contains($0) ? $0 : nil }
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
        desktop.needsDisplay = true
        words.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    fileprivate var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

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

        override func accessibilityFrame() -> NSRect { scene?.onScreen(MenuPicture.box(of: surface)) ?? .zero }

        override func accessibilityPerformPress() -> Bool {
            scene?.toggled(surface)
            return true
        }
    }

    private func onScreen(_ box: CGRect) -> NSRect {
        window.map { $0.convertToScreen(convert(box.applying(placement), to: nil)) } ?? .zero
    }

    // MARK: - Over the picture

    /// The desktop itself, on its own as it takes longest to draw: the menu has every row drawn again whenever the pointer
    /// goes from one to another.
    private final class Desktop: NSView {
        weak var scene: MenuScene?

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let scene, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(scene.placement)
            context.addPath(MenuPicture.outline)
            context.clip()
            MenuPicture.draw(in: context, on: scene.on, choices: scene.choices, modes: scene.modes, look: scene.wallpaper.look, dark: scene.isDark)
        }
    }

    /// The names of things and the wind's dial, over what falls.
    private final class Words: NSView {
        weak var scene: MenuScene?

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let scene, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(scene.placement)
            context.saveGState()
            dial(scene, context)
            context.restoreGState()
            if let hovered = scene.hovered { name(hovered, context) }
            if let pointed = scene.pointed { chip(pointed.name, at: pointed.at, anchor: pointed.anchor) }
            // White snow at the foot of the picture would run into a white menu.
            context.addPath(MenuPicture.outline)
            context.setStrokeColor(MenuPicture.color(scene.isDark ? 0xFFFFFF : 0x14243A, scene.isDark ? 0.14 : 0.28))
            context.setLineWidth(0.5)
            context.strokePath()
        }

        /// The thing under the pointer, ringed and named.
        private func name(_ surface: Surfaces, _ context: CGContext) {
            let box = MenuPicture.box(of: surface)
            if surface != .ground, surface != .wallpaper {
                let radius: CGFloat = surface == .selection ? 2 : surface == .widgets ? 13 : 9
                context.addPath(CGPath(roundedRect: box.insetBy(dx: -1.5, dy: -1.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.setStrokeColor(MenuPicture.color(0xFFFFFF, 0.95))
                context.setLineWidth(1.5)
                context.strokePath()
            }
            chip(MenuScene.name(of: surface), at: CGPoint(x: box.midX, y: box.midY))
        }

        /// A name on dark glass, kept inside the picture, its `anchor` part at `spot`.
        private func chip(_ name: String, at spot: CGPoint, anchor: CGFloat = 0.5, alpha: CGFloat = 1) {
            let title = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white.withAlphaComponent(alpha)])
            let words = title.size(), width = words.width + 16
            let x = min(max(spot.x - width * anchor, 6), MenuPicture.size.width - 6 - width)
            MenuModes.glass(NSRect(x: x, y: spot.y - 9, width: width, height: 18), radius: 8, 0.8 * alpha)
            title.draw(at: NSPoint(x: x + 8, y: spot.y - words.height / 2))
        }

        private func dial(_ scene: MenuScene, _ context: CGContext) {
            let middle = MenuScene.middle, reach = MenuScene.reach
            let circle = CGRect(x: middle.x - reach, y: middle.y - reach, width: 2 * reach, height: 2 * reach)
            let out = scene.dragging ? 1 : scene.windOut.value
            // Slight at rest, only a ring and its arrow; dark glass once the pointer is there.
            context.setFillColor(MenuPicture.color(0x0C1A30, 0.14 + 0.36 * out))
            context.fillEllipse(in: circle)
            context.setStrokeColor(MenuPicture.color(0xFFFFFF, 0.35 + 0.4 * out))
            context.setLineWidth(0.75)
            context.strokeEllipse(in: circle.insetBy(dx: 0.4, dy: 0.4))
            if out > 0 { chip(tr("wind"), at: CGPoint(x: middle.x, y: middle.y - reach - 11), alpha: out) }

            let vector = scene.wind.vector
            let tip = CGPoint(x: middle.x + CGFloat(vector.x) * reach, y: middle.y - CGFloat(vector.y) * reach)
            context.setFillColor(MenuPicture.color(0xFFFFFF, 0.24 * out))
            context.fillEllipse(in: CGRect(x: tip.x - 8, y: tip.y - 8, width: 16, height: 16))
            context.setFillColor(MenuPicture.color(0xFFFFFF))
            context.setStrokeColor(MenuPicture.color(0xFFFFFF))
            context.setShadow(offset: .zero, blur: 3, color: MenuPicture.color(0x000000, 0.6))
            // One shadow for the whole arrow.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer { context.endTransparencyLayer() }
            let length = hypot(tip.x - middle.x, tip.y - middle.y)
            guard length > 0.5 else {
                context.fillEllipse(in: CGRect(x: middle.x - 2.5, y: middle.y - 2.5, width: 5, height: 5))
                return
            }
            let along = CGPoint(x: (tip.x - middle.x) / length, y: (tip.y - middle.y) / length)
            let head = min(7.5, length * 0.7), wing = head * 0.55
            let base = CGPoint(x: tip.x - along.x * head, y: tip.y - along.y * head)
            context.setLineCap(.round)
            context.setLineWidth(2.2)
            context.strokeLineSegments(between: [middle, base])
            context.addLines(between: [tip, CGPoint(x: base.x - along.y * wing, y: base.y + along.x * wing), CGPoint(x: base.x + along.y * wing, y: base.y - along.x * wing)])
            context.closePath()
            context.setLineJoin(.round)
            context.setLineWidth(1.2)
            context.drawPath(using: .fillStroke)
        }
    }
}
