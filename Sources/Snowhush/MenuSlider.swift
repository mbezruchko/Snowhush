import AppKit

/// A slider in the menu, in steps of 5%, on one line between its name and its percentage: Intensity, Opacity. The view
/// follows the pointer itself: the slider's own tracking runs a nested event loop, which falls out of step with the
/// menu's and leaves the knob stuck now and then.
final class MenuSlider: NSView {
    var changed: ((Double) -> Void)?

    var value = 1.0 {
        didSet { show() }
    }
    private var sent = 1.0

    private let slider = NSSlider()
    private let title: NSTextField
    private let caption = NSTextField(labelWithString: "")
    private var titleWidth: CGFloat { didSet { needsLayout = true } }
    private var captionWidth: CGFloat { didSet { needsLayout = true } }

    private static let gap: CGFloat = 10

    init(title: String, range: ClosedRange<Double>) {
        self.title = NSTextField(labelWithString: title)
        for label in [self.title, caption] { label.font = .menuFont(ofSize: 0) }
        titleWidth = ceil(self.title.fittingSize.width)
        // Room for the widest it says, so the track keeps its length.
        captionWidth = ["100%", range.lowerBound == 0 ? tr("off") : ""].map {
            ceil(NSAttributedString(string: $0, attributes: [.font: NSFont.menuFont(ofSize: 0)]).size().width + 4)
        }.max() ?? 0
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        autoresizingMask = .width

        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(slide)
        slider.setAccessibilityLabel(title)
        self.title.setAccessibilityElement(false)
        caption.setAccessibilityElement(false)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .right
        for view in [self.title, slider, caption] { addSubview(view) }
        show()
    }

    /// Starts the tracks of sliders under one another at the same place.
    static func align(_ sliders: [MenuSlider]) {
        let title = sliders.map(\.titleWidth).max() ?? 0, caption = sliders.map(\.captionWidth).max() ?? 0
        for slider in sliders {
            slider.titleWidth = title
            slider.captionWidth = caption
        }
    }

    override func layout() {
        super.layout()
        let inset = MenuToggle.plainTitleX
        func place(_ view: NSView, _ x: CGFloat, _ width: CGFloat) {
            let height = view.fittingSize.height
            view.frame = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        }
        let start = inset + titleWidth + Self.gap, end = bounds.width - inset - captionWidth
        // A label sets its text in by 2.
        place(title, inset - 2, titleWidth)
        place(slider, start, end - Self.gap - start)
        place(caption, end + 2, captionWidth)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    /// Where the knob was last pressed or dragged to, while it is: the slider's cell is told about the drag so its
    /// knob turns to glass as under the system's own tracking, which the view does without.
    private var pressed: NSPoint?

    override func mouseDown(with event: NSEvent) {
        let point = slider.convert(event.locationInWindow, from: nil)
        // The name and the percentage beside the track don't move the knob.
        guard slider.bounds.insetBy(dx: -4, dy: -6).contains(point) else { return }
        _ = slider.cell?.startTracking(at: point, in: slider)
        pressed = point
        follow(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last = pressed else { return }
        let point = slider.convert(event.locationInWindow, from: nil)
        _ = slider.cell?.continueTracking(last: last, current: point, in: slider)
        pressed = point
        follow(event)
    }

    override func mouseUp(with event: NSEvent) { release() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        release()
    }

    private func release() {
        guard let last = pressed else { return }
        pressed = nil
        slider.cell?.stopTracking(last: last, current: last, in: slider, mouseIsUp: true)
        slider.doubleValue = sent
    }

    /// Moves the knob to the pointer, to the nearest step.
    private func follow(_ event: NSEvent) {
        let x = slider.convert(event.locationInWindow, from: nil).x
        let knob = (slider.cell as? NSSliderCell)?.knobThickness ?? 0
        let width = slider.bounds.width - knob
        let along = width > 0 ? min(max((x - knob / 2) / width, 0), 1) : 0
        set((slider.minValue + along * (slider.maxValue - slider.minValue)) * 20)
    }

    /// Moved by accessibility.
    @objc private func slide() {
        set(slider.doubleValue * 20)
    }

    private func set(_ steps: Double) {
        let next = steps.rounded() / 20
        slider.doubleValue = next
        describe(next)
        guard next != sent else { return }
        sent = next
        changed?(next)
    }

    private func show() {
        slider.doubleValue = value
        sent = value
        describe(value)
    }

    static func percent(_ value: Double) -> String {
        value == 0 ? tr("off") : "\(Int((value * 100).rounded()))%"
    }

    private func describe(_ value: Double) {
        let text = Self.percent(value)
        slider.setAccessibilityValueDescription(text)
        caption.stringValue = text
    }
}

