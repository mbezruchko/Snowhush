import AppKit

/// The modes in the menu's scene: a strip of icons, lit while they fall, with Mixed at its end. The menu stays open, for the
/// scene to show what was picked.
final class MenuModes: NSView {
    var picked: (Mode) -> Void = { _ in }
    var toggledMixed: () -> Void = {}
    /// The pointer has come to a button, or left them: its name, and where its middle is.
    var pointed: ((name: String, x: CGFloat)?) -> Void = { _ in }

    /// What falls: one mode, or two while mixed.
    var modes: [Mode] = [.snow] {
        didSet { needsDisplay = true }
    }
    var mixed = false {
        didSet { needsDisplay = true }
    }

    private enum Button: Equatable {
        case mode(Mode), mixed

        static let all = Mode.allCases.map(Button.mode) + [.mixed]

        var name: String {
            switch self {
            case let .mode(mode): tr(mode.key)
            case .mixed: tr("mixed")
            }
        }
    }

    private var hovered: Button? {
        didSet {
            guard hovered != oldValue else { return }
            needsDisplay = true
            pointed(hovered.map { ($0.name, frame.minX + self.frame(of: $0).midX) })
        }
    }

    /// What the button went down on: a click counts only where it began.
    private var pressed: Button?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 190, height: 30))
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(tr("mode"))
        setAccessibilityChildren(Button.all.map { button in
            let element = Element(button)
            element.setAccessibilityParent(self)
            return element
        })
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private func frame(of button: Button) -> NSRect {
        let inside = bounds.insetBy(dx: 2, dy: 2), width = inside.width / CGFloat(Button.all.count)
        return NSRect(x: inside.minX + width * CGFloat(Button.all.firstIndex(of: button) ?? 0), y: inside.minY, width: width, height: inside.height)
    }

    private func isOn(_ button: Button) -> Bool {
        switch button {
        case let .mode(mode): modes.contains(mode)
        case .mixed: mixed
        }
    }

    private func press(_ button: Button) {
        switch button {
        case let .mode(mode): picked(mode)
        case .mixed: toggledMixed()
        }
    }

    private func button(at event: NSEvent) -> Button? {
        let point = convert(event.locationInWindow, from: nil)
        return Button.all.first { frame(of: $0).contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { hovered = button(at: event) }

    override func mouseEntered(with event: NSEvent) {
        hovered = button(at: event)
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) { pressed = button(at: event) }

    override func mouseDragged(with event: NSEvent) { hovered = button(at: event) }

    override func mouseUp(with event: NSEvent) {
        let began = pressed
        pressed = nil
        guard let button = button(at: event), began == nil || began == button else { return }
        press(button)
    }

    /// The menu closing takes the row out of its window without a last event.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        hovered = nil
        pressed = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.glass(bounds, radius: 9)
        for button in Button.all {
            let box = frame(of: button), on = isOn(button)
            if on || hovered == button {
                (on ? NSColor.controlAccentColor : .white.withAlphaComponent(0.18)).setFill()
                NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
            }
            Self.draw(button, in: box, color: .white)
        }
    }

    /// Dark glass, for white on any sky.
    static func glass(_ box: NSRect, radius: CGFloat, _ depth: CGFloat = 0.6) {
        NSColor(srgbRed: 0.04, green: 0.09, blue: 0.17, alpha: depth).setFill()
        NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
        NSColor.white.withAlphaComponent(min(0.18, depth * 0.3)).setStroke()
        let edge = NSBezierPath(roundedRect: box.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        edge.lineWidth = 0.5
        edge.stroke()
    }

    private static func draw(_ button: Button, in box: NSRect, color: NSColor) {
        guard case let .mode(mode) = button else {
            // Two rings, one over the other: no symbol shows them so.
            color.setStroke()
            for x in [box.midX - 3, box.midX + 3] {
                let ring = NSBezierPath(ovalIn: NSRect(x: x - 5, y: box.midY - 5, width: 10, height: 10))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            return
        }
        guard let icon = icon(of: mode, color: color) else { return }
        icon.draw(in: NSRect(x: box.midX - icon.size.width / 2, y: box.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
    }

    private static func icon(of mode: Mode, color: NSColor) -> NSImage? {
        guard let symbol = mode.symbol else {
            let flower = Blossom.icon
            return NSImage(size: flower.size, flipped: false) { rect in
                flower.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)
                return true
            }
        }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [color])))
    }

    /// One button, for VoiceOver.
    private final class Element: NSAccessibilityElement {
        let button: Button

        init(_ button: Button) {
            self.button = button
            super.init()
            setAccessibilityRole(button == .mixed ? .checkBox : .radioButton)
            setAccessibilityLabel(button.name)
        }

        private var row: MenuModes? { accessibilityParent() as? MenuModes }

        override func accessibilityValue() -> Any? { row?.isOn(button) == true ? 1 : 0 }

        override func accessibilityFrame() -> NSRect {
            guard let row, let window = row.window else { return .zero }
            return window.convertToScreen(row.convert(row.frame(of: button), to: nil))
        }

        override func accessibilityPerformPress() -> Bool {
            row?.press(button)
            return true
        }
    }
}

extension Mode {
    /// Its symbol, in the menu bar and in the menu; `Blossom` draws the one there is none for.
    var symbol: String? {
        switch self {
        case .snow: "snowflake"
        case .autumn: "leaf"
        case .rain: "cloud.rain"
        case .blossom: nil
        }
    }
}
