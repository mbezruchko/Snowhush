import AppKit

/// An upright slider at a side of the menu's scene, in steps of 5%: a glass column that fills from its foot, with an icon
/// there for what it sets. Its name and percentage show while the pointer is on it. The view follows the pointer itself: a
/// slider's own tracking runs a nested event loop, which falls out of step with the menu's.
final class MenuLevel: NSView {
    var changed: ((Double) -> Void)?
    /// The pointer has come to it, moved it or left it: what to say, and how far down the view it is filled to.
    var pointed: ((name: String, y: CGFloat)?) -> Void = { _ in }

    var value = 1.0 {
        didSet { if value != oldValue { needsDisplay = true } }
    }

    private let name: String
    private let symbol: String
    private let least: Double
    private var hovered = false {
        didSet { if hovered != oldValue { tell() } }
    }
    private var dragging = false {
        didSet { if dragging != oldValue { tell() } }
    }

    private static let radius: CGFloat = 9

    init(name: String, symbol: String, least: Double) {
        self.name = name
        self.symbol = symbol
        self.least = least
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 148))
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(name)
        setAccessibilityOrientation(.vertical)
        setAccessibilityMinValue(least)
        setAccessibilityMaxValue(1)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }

    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        follow(event)
    }

    override func mouseDragged(with event: NSEvent) { if dragging { follow(event) } }

    override func mouseUp(with event: NSEvent) { dragging = false }

    /// The menu closing takes the view out of its window without a last event.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        dragging = false
        hovered = false
    }

    /// Fills it up to the pointer, to the nearest step.
    private func follow(_ event: NSEvent) {
        set(Double(1 - convert(event.locationInWindow, from: nil).y / bounds.height))
    }

    private func set(_ next: Double) {
        let next = min(max((next * 20).rounded() / 20, least), 1)
        guard next != value else { return }
        value = next
        changed?(next)
        tell()
    }

    private func tell() {
        needsDisplay = true
        pointed(hovered || dragging ? ("\(name)  \(percent)", bounds.height * (1 - value)) : nil)
    }

    private var percent: String { value == 0 ? tr("off") : "\(Int((value * 100).rounded()))%" }

    // MARK: - Accessibility

    override func accessibilityValue() -> Any? { value }

    override func accessibilityValueDescription() -> String? { percent }

    override func accessibilityPerformIncrement() -> Bool {
        set(value + 0.05)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        set(value - 0.05)
        return true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        MenuModes.glass(bounds, radius: Self.radius)
        let fill = NSRect(x: 0, y: bounds.height * (1 - value), width: bounds.width, height: bounds.height * value)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius).addClip()
        NSColor.white.withAlphaComponent(dragging ? 1 : hovered ? 0.88 : 0.74).setFill()
        fill.fill()
        NSGraphicsContext.restoreGraphicsState()
        // Dark on the filling, white on the glass over it, and both where it ends across the icon.
        let empty = NSRect(x: 0, y: 0, width: bounds.width, height: fill.minY)
        for (part, color) in [(fill, NSColor(srgbRed: 0.09, green: 0.15, blue: 0.25, alpha: 1)), (empty, .white)] where part.height > 0 {
            guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [color]))) else { return }
            NSGraphicsContext.saveGraphicsState()
            part.clip()
            icon.draw(in: NSRect(x: bounds.midX - icon.size.width / 2, y: bounds.height - 15 - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
