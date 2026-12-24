import AppKit

/// Something in the menu's scene coming out as the pointer reaches it and going back as it leaves, from 0 to 1. At once with
/// Reduce Motion on.
final class MenuEase {
    private(set) var value: CGFloat = 0
    var moved: () -> Void = {}
    private var from: CGFloat = 0
    private var began = 0.0
    private var timer: Timer?
    private static let length = 0.16

    var out = false {
        didSet {
            guard out != oldValue else { return }
            timer?.invalidate()
            timer = nil
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                value = out ? 1 : 0
                moved()
                return
            }
            from = value
            began = CACurrentMediaTime()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] in self?.step($0) }
            // The menu's own tracking runs the loop in another mode.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    deinit { timer?.invalidate() }

    private func step(_ timer: Timer) {
        let t = min(1, (CACurrentMediaTime() - began) / Self.length)
        value = from + ((out ? 1 : 0) - from) * CGFloat(1 - (1 - t) * (1 - t))
        if t >= 1 {
            timer.invalidate()
            self.timer = nil
        }
        moved()
    }
}
