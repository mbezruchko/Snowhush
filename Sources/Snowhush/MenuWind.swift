import AppKit

/// Comes out under the dial in the menu's scene while the pointer is there: how the wind blows, between a button that lets it
/// wander, filled while it does, and one that calms it. The menu stays open.
final class MenuWind: NSView {
    var toggled: (Bool) -> Void = { _ in }
    var reset: () -> Void = {}
    /// The pointer has come to a button, or left them: its name, and where its middle is.
    var pointed: ((name: String, x: CGFloat)?) -> Void = { _ in }

    var isRandom = false {
        didSet { needsDisplay = true }
    }
    /// Off while the wind is calm already: there is nothing to reset.
    var canReset = false {
        didSet { needsDisplay = true }
    }

    /// The wind as it blows now.
    var summary = "" {
        didSet { if summary != oldValue { needsDisplay = true } }
    }

    /// How far it has come out, from 0 to 1.
    var shown: CGFloat = 0 {
        didSet { if shown != oldValue { needsDisplay = true } }
    }

    private enum Button: CaseIterable { case random, reset }

    private var hovered: Button? {
        didSet {
            guard hovered != oldValue else { return }
            needsDisplay = true
            pointed(hovered.map { (tr($0 == .random ? "random" : "reset"), frame.minX + self.frame(of: $0).midX) })
        }
    }
    private var pressed: Button? {
        didSet { if pressed != oldValue { needsDisplay = true } }
    }

    private static let button = NSSize(width: 26, height: 22)

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 108, height: Self.button.height + 4))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(tr("wind"))
        setAccessibilityChildren(Button.allCases.map { button in
            let element = Element(button)
            element.setAccessibilityParent(self)
            return element
        })
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private func frame(of button: Button) -> NSRect {
        let x = button == .random ? 2 : bounds.width - 2 - Self.button.width
        return NSRect(origin: NSPoint(x: x, y: 2), size: Self.button)
    }

    private func button(at event: NSEvent) -> Button? {
        guard shown > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        return Button.allCases.first { frame(of: $0).contains(point) && isEnabled($0) }
    }

    private func isEnabled(_ button: Button) -> Bool { button == .random || canReset }

    private func press(_ button: Button) {
        guard isEnabled(button) else { return }
        switch button {
        case .random: toggled(!isRandom)
        case .reset: reset()
        }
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
        hovered = self.button(at: event)
    }

    /// The menu closing takes the row out of its window without a last event.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        hovered = nil
        pressed = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard shown > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(shown)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer {
            context.endTransparencyLayer()
            context.restoreGState()
        }
        MenuModes.glass(bounds, radius: 9)
        let room = bounds.width - 2 * Self.button.width - 8
        var size: CGFloat = 11
        func set() -> NSAttributedString {
            NSAttributedString(string: summary, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white])
        }
        var text = set()
        while text.size().width > room, size > 8 {
            size -= 0.5
            text = set()
        }
        text.draw(at: NSPoint(x: (bounds.width - text.size().width) / 2, y: (bounds.height - text.size().height) / 2))
        for button in Button.allCases {
            let box = frame(of: button), filled = button == .random && isRandom
            let lit = isEnabled(button) && hovered == button, down = lit && pressed == button
            NSColor.white.withAlphaComponent(filled ? (down ? 0.75 : lit ? 1 : 0.92) : down ? 0.32 : lit ? 0.2 : 0).setFill()
            NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
            let color = filled ? NSColor(srgbRed: 0.05, green: 0.1, blue: 0.2, alpha: 1) : isEnabled(button) ? .white : NSColor(white: 0.62, alpha: 1)
            if let icon = Self.icon(button == .random ? "shuffle" : "arrow.counterclockwise", color) { Self.draw(icon, centeredAt: box.midX, in: box) }
        }
    }

    private static func icon(_ symbol: String, _ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10.5, weight: .semibold).applying(.init(paletteColors: [color])))
    }

    private static func draw(_ icon: NSImage, centeredAt x: CGFloat, in box: NSRect) {
        icon.draw(in: NSRect(x: x - icon.size.width / 2, y: box.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
    }

    /// One button, for VoiceOver.
    private final class Element: NSAccessibilityElement {
        let button: Button

        init(_ button: Button) {
            self.button = button
            super.init()
            setAccessibilityRole(button == .random ? .checkBox : .button)
            setAccessibilityLabel(tr(button == .random ? "random" : "reset"))
        }

        private var row: MenuWind? { accessibilityParent() as? MenuWind }

        override func accessibilityValue() -> Any? { button == .random ? (row?.isRandom == true ? 1 : 0) : nil }

        override func isAccessibilityEnabled() -> Bool { row?.isEnabled(button) ?? false }

        override func accessibilityFrame() -> NSRect {
            guard let row, let window = row.window else { return .zero }
            return window.convertToScreen(row.convert(row.frame(of: button), to: nil))
        }

        override func accessibilityPerformPress() -> Bool {
            guard let row, row.isEnabled(button) else { return false }
            row.press(button)
            return true
        }
    }
}
