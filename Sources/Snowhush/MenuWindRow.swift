import AppKit

/// The wind in a row: how it blows, a button that lets it wander, filled while it does, and beside that a small one,
/// only an icon, that calms it. The menu stays open.
final class MenuWindRow: NSView {
    var toggled: (Bool) -> Void = { _ in }
    var reset: () -> Void = {}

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

    private enum Button: CaseIterable { case random, reset }

    private var hovered: Button? {
        didSet { if hovered != oldValue { needsDisplay = true } }
    }
    private var pressed: Button? {
        didSet { if pressed != oldValue { needsDisplay = true } }
    }

    /// Kept here: a tooltip doesn't hold on to its owner.
    private let resetTip = tr("reset") as NSString

    private static let height: CGFloat = 24
    private static let gap: CGFloat = 6
    private static let resetWidth: CGFloat = 32
    private static let font = NSFont.menuFont(ofSize: 0)
    private static let randomWidth = ceil(NSAttributedString(string: tr("random"), attributes: [.font: font]).size().width) + 43

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: Self.height + 8))
        autoresizingMask = .width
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
        // In line with the scene's edge.
        let right = bounds.width - 12 - Self.resetWidth
        return switch button {
        case .random: NSRect(x: right - Self.gap - Self.randomWidth, y: 4, width: Self.randomWidth, height: Self.height)
        case .reset: NSRect(x: right, y: 4, width: Self.resetWidth, height: Self.height)
        }
    }

    private func button(at event: NSEvent) -> Button? {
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
        // The icon alone doesn't say what it does.
        removeAllToolTips()
        addToolTip(frame(of: .reset), owner: resetTip, userData: nil)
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
        let text = NSMutableAttributedString(string: tr("wind"), attributes: [.font: Self.font, .foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: "  " + summary, attributes: [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor]))
        text.draw(at: NSPoint(x: MenuToggle.plainTitleX, y: (bounds.height - text.size().height) / 2))
        for button in Button.allCases {
            let box = frame(of: button)
            let filled = button == .random && isRandom
            let lit = isEnabled(button) && hovered == button
            let down = lit && pressed == button
            let ink = NSColor.labelColor
            let fill = filled ? ink.withAlphaComponent(down ? 0.65 : lit ? 0.9 : 0.8) : ink.withAlphaComponent(down ? 0.22 : lit ? 0.15 : 0.08)
            fill.setFill()
            NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
            let color: NSColor = filled ? .windowBackgroundColor : .labelColor
            // A symbol drawn in a see-through colour has its alpha applied twice, so a faint one takes a stronger colour.
            let icon = Self.icon(button == .random ? "shuffle" : "arrow.counterclockwise", isEnabled(button) ? color : .secondaryLabelColor)
            guard button == .random else {
                if let icon { Self.draw(icon, centeredAt: box.midX, in: box) }
                continue
            }
            let title = NSAttributedString(string: tr("random"), attributes: [.font: Self.font, .foregroundColor: color])
            let size = title.size()
            let room = icon.map { $0.size.width + 7 } ?? 0
            let left = box.midX - (room + size.width) / 2
            if let icon { Self.draw(icon, centeredAt: left + icon.size.width / 2, in: box) }
            title.draw(at: NSPoint(x: left + room, y: box.midY - size.height / 2))
        }
    }

    private static func icon(_ symbol: String, _ color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [color])))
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

        private var row: MenuWindRow? { accessibilityParent() as? MenuWindRow }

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
