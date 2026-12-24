import AppKit

/// The modes as a strip of icons, lit while they fall, with Mixed beside it, under a header that names what falls, or
/// the mode under the pointer. The menu stays open, for the scene above to show what was picked.
final class MenuModes: NSView {
    var picked: (Mode) -> Void = { _ in }
    var toggledMixed: () -> Void = {}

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
        didSet { if hovered != oldValue { needsDisplay = true } }
    }

    /// What the button went down on: a click counts only where it began.
    private var pressed: Button?

    private static let header: CGFloat = 24
    private static let height: CGFloat = 36
    private static let bottom: CGFloat = 6
    /// In line with the scene above.
    private static let inset: CGFloat = 12
    private static let gap: CGFloat = 6
    private static let mixedWidth: CGFloat = 40

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: Self.header + Self.height + Self.bottom))
        autoresizingMask = .width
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

    private var strip: NSRect {
        NSRect(x: Self.inset, y: Self.header, width: bounds.width - 2 * Self.inset - Self.gap - Self.mixedWidth, height: Self.height)
    }

    private func frame(of button: Button) -> NSRect {
        switch button {
        case let .mode(mode):
            let inside = strip.insetBy(dx: 2, dy: 2)
            let width = inside.width / CGFloat(Mode.allCases.count)
            return NSRect(x: inside.minX + width * CGFloat(mode.rawValue), y: inside.minY, width: width, height: inside.height)
        case .mixed:
            return NSRect(x: strip.maxX + Self.gap, y: Self.header, width: Self.mixedWidth, height: Self.height)
        }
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
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let title = NSAttributedString(string: tr("mode"), attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let falling = Mode.allCases.filter(modes.contains).map { tr($0.key) }.joined(separator: " + ")
        let value = NSAttributedString(string: hovered?.name ?? falling, attributes: [
            .font: small, .foregroundColor: hovered.map(isOn) == false ? NSColor.secondaryLabelColor : .labelColor,
        ])
        let y = (Self.header - title.size().height) / 2
        title.draw(at: NSPoint(x: MenuToggle.plainTitleX, y: y))
        value.draw(at: NSPoint(x: bounds.width - MenuToggle.plainTitleX - value.size().width, y: y))

        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: strip, xRadius: 10, yRadius: 10).fill()
        for button in Button.all {
            let box = frame(of: button), on = isOn(button)
            let radius: CGFloat = button == .mixed ? 10 : 8
            if on {
                NSColor.controlAccentColor.setFill()
            } else {
                NSColor.labelColor.withAlphaComponent((button == .mixed ? 0.08 : 0) + (hovered == button ? 0.08 : 0)).setFill()
            }
            NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
            Self.draw(button, in: box, color: on ? .selectedMenuItemTextColor : .textColor)
        }
    }

    private static func draw(_ button: Button, in box: NSRect, color: NSColor) {
        guard case let .mode(mode) = button else {
            // Two rings, one over the other: no symbol shows them so.
            color.setStroke()
            for x in [box.midX - 3.5, box.midX + 3.5] {
                let ring = NSBezierPath(ovalIn: NSRect(x: x - 5.5, y: box.midY - 5.5, width: 11, height: 11))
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
            .withSymbolConfiguration(.init(pointSize: 14.5, weight: .medium).applying(.init(paletteColors: [color])))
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
