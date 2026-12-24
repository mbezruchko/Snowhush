import AppKit

/// An upright slider at a side of the menu's scene, in steps of 5%: a thin line filled from its foot, over an icon for what it
/// sets. Under the pointer it widens into a column, and its name and percentage show. The view follows the pointer itself: a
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

    /// Widens it under the pointer.
    private let ease = MenuEase()
    /// The line's length; the icon is under it.
    static let length: CGFloat = 124

    init(name: String, symbol: String, least: Double) {
        self.name = name
        self.symbol = symbol
        self.least = least
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: Self.length + 24))
        ease.moved = { [unowned self] in needsDisplay = true }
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
        set(Double(1 - convert(event.locationInWindow, from: nil).y / Self.length))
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
        ease.out = hovered || dragging
        pointed(hovered || dragging ? ("\(name)  \(percent)", Self.length * (1 - value)) : nil)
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
        let wide = 5 + 13 * ease.value, radius = min(wide / 2, 7)
        let line = NSRect(x: bounds.midX - wide / 2, y: 0, width: wide, height: Self.length)
        MenuModes.glass(line, radius: radius)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: line, xRadius: radius, yRadius: radius).addClip()
        NSColor.white.withAlphaComponent(0.88).setFill()
        NSRect(x: line.minX, y: line.height * (1 - value), width: wide, height: line.height * value).fill()
        NSGraphicsContext.restoreGraphicsState()

        guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .semibold).applying(.init(paletteColors: [.white]))) else { return }
        NSGraphicsContext.saveGraphicsState()
        let shade = NSShadow()
        shade.shadowBlurRadius = 3
        shade.shadowColor = .black.withAlphaComponent(0.7)
        shade.set()
        icon.draw(in: NSRect(x: bounds.midX - icon.size.width / 2, y: Self.length + 15 - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
}
