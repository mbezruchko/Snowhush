import AppKit
import QuartzCore

final class JCBView: NSView {
    static let sweepDuration: Float = 2.6
    private static let vehicleSize = CGSize(width: 258, height: 145)

    private var timer: Timer?
    private var startedAt: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private var progress: CGFloat = 1

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func drive(duration: Float) {
        stop()
        guard duration > 0 else { return }
        self.duration = CFTimeInterval(duration)
        startedAt = CACurrentMediaTime()
        progress = 0
        isHidden = false
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            progress = min(CGFloat((CACurrentMediaTime() - startedAt) / self.duration), 1)
            needsDisplay = true
            if progress >= 1 { stop() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        needsDisplay = true
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isHidden = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard progress < 1, let context = NSGraphicsContext.current?.cgContext else { return }
        let travel = 1 - pow(1 - progress, 2)
        let width = Self.vehicleSize.width
        let x = bounds.width - (bounds.width + width) * travel
        context.saveGState()
        context.translateBy(x: x, y: 0)
        drawVehicle(in: context)
        context.restoreGState()
    }

    private func drawVehicle(in context: CGContext) {
        func path(_ points: [CGPoint], closed: Bool = true) -> NSBezierPath {
            let shape = NSBezierPath()
            guard let first = points.first else { return shape }
            shape.move(to: first)
            for point in points.dropFirst() { shape.line(to: point) }
            if closed { shape.close() }
            shape.lineJoinStyle = .round
            shape.lineCapStyle = .round
            return shape
        }

        func rounded(_ rect: CGRect, radius: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }

        func circle(_ center: CGPoint, radius: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
        }

        func stroke(_ points: [CGPoint], color: NSColor, width: CGFloat) {
            let line = path(points, closed: false)
            line.lineWidth = width
            color.setStroke()
            line.stroke()
        }

        func joint(_ point: CGPoint, radius: CGFloat) {
            circle(point, radius: radius, color: NSColor(white: 0.16, alpha: 1))
            circle(point, radius: radius * 0.46, color: NSColor(srgbRed: 0.96, green: 0.59, blue: 0.04, alpha: 1))
            circle(point, radius: radius * 0.16, color: NSColor(white: 0.3, alpha: 1))
        }

        let yellow = NSColor(srgbRed: 1, green: 0.61, blue: 0.025, alpha: 1)
        let brightYellow = NSColor(srgbRed: 1, green: 0.76, blue: 0.08, alpha: 1)
        let darkYellow = NSColor(srgbRed: 0.79, green: 0.37, blue: 0.015, alpha: 1)
        let rubber = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.09, alpha: 1)
        let glass = NSColor(srgbRed: 0.13, green: 0.21, blue: 0.26, alpha: 0.96)
        let outline = NSColor(srgbRed: 0.22, green: 0.16, blue: 0.08, alpha: 1)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        NSColor.black.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: CGRect(x: 18, y: 5, width: 220, height: 13)).fill()
        context.restoreGState()

        stroke([CGPoint(x: 186, y: 82), CGPoint(x: 222, y: 108), CGPoint(x: 248, y: 95), CGPoint(x: 238, y: 65)],
               color: outline, width: 17)
        stroke([CGPoint(x: 186, y: 82), CGPoint(x: 222, y: 108), CGPoint(x: 248, y: 95), CGPoint(x: 238, y: 65)],
               color: yellow, width: 12)
        stroke([CGPoint(x: 197, y: 85), CGPoint(x: 222, y: 103)], color: brightYellow, width: 3)
        stroke([CGPoint(x: 229, y: 102), CGPoint(x: 239, y: 93)], color: darkYellow, width: 2)
        joint(CGPoint(x: 188, y: 82), radius: 7)
        joint(CGPoint(x: 222, y: 108), radius: 5)
        joint(CGPoint(x: 248, y: 95), radius: 4)
        stroke([CGPoint(x: 239, y: 66), CGPoint(x: 246, y: 52), CGPoint(x: 256, y: 50)], color: rubber, width: 13)
        stroke([CGPoint(x: 239, y: 66), CGPoint(x: 246, y: 52), CGPoint(x: 256, y: 50)], color: NSColor(white: 0.16, alpha: 1), width: 9)

        for center in [CGPoint(x: 91, y: 39), CGPoint(x: 185, y: 40)] {
            circle(center, radius: 31, color: rubber)
            circle(center, radius: 25, color: NSColor(white: 0.12, alpha: 1))
            circle(center, radius: 18, color: yellow)
            circle(center, radius: 13, color: NSColor(srgbRed: 0.99, green: 0.7, blue: 0.07, alpha: 1))
            circle(center, radius: 6, color: NSColor(white: 0.18, alpha: 1))
            for angle in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 4) {
                let point = CGPoint(x: center.x + cos(angle) * 22, y: center.y + sin(angle) * 22)
                circle(point, radius: 2, color: NSColor(white: 0.35, alpha: 1))
            }
        }

        rounded(CGRect(x: 49, y: 49, width: 151, height: 30), radius: 8, color: darkYellow)
        rounded(CGRect(x: 48, y: 53, width: 146, height: 28), radius: 7, color: yellow)
        let hood = path([CGPoint(x: 40, y: 55), CGPoint(x: 55, y: 77), CGPoint(x: 92, y: 79),
                         CGPoint(x: 105, y: 67), CGPoint(x: 100, y: 51), CGPoint(x: 69, y: 46)])
        yellow.setFill()
        hood.fill()
        rounded(CGRect(x: 74, y: 43, width: 101, height: 12), radius: 4, color: NSColor(srgbRed: 0.96, green: 0.47, blue: 0.015, alpha: 1))
        rounded(CGRect(x: 105, y: 52, width: 69, height: 8), radius: 3, color: NSColor(srgbRed: 0.19, green: 0.2, blue: 0.2, alpha: 1))

        let cab = path([CGPoint(x: 99, y: 79), CGPoint(x: 108, y: 118), CGPoint(x: 119, y: 128),
                        CGPoint(x: 159, y: 128), CGPoint(x: 173, y: 116), CGPoint(x: 169, y: 79)])
        yellow.setFill()
        cab.fill()
        let windows = path([CGPoint(x: 112, y: 82), CGPoint(x: 119, y: 115), CGPoint(x: 124, y: 120),
                            CGPoint(x: 151, y: 120), CGPoint(x: 164, y: 111), CGPoint(x: 162, y: 82)])
        glass.setFill()
        windows.fill()
        stroke([CGPoint(x: 119, y: 115), CGPoint(x: 124, y: 120), CGPoint(x: 151, y: 120)],
               color: NSColor(white: 0.78, alpha: 0.45), width: 2)
        stroke([CGPoint(x: 136, y: 119), CGPoint(x: 136, y: 84)], color: outline, width: 2)
        stroke([CGPoint(x: 106, y: 79), CGPoint(x: 101, y: 125), CGPoint(x: 164, y: 125), CGPoint(x: 172, y: 79)],
               color: outline, width: 4)
        rounded(CGRect(x: 105, y: 126, width: 69, height: 8), radius: 4, color: brightYellow)
        stroke([CGPoint(x: 114, y: 132), CGPoint(x: 164, y: 132)], color: darkYellow, width: 2)

        stroke([CGPoint(x: 60, y: 69), CGPoint(x: 41, y: 48), CGPoint(x: 24, y: 34)], color: outline, width: 15)
        stroke([CGPoint(x: 60, y: 69), CGPoint(x: 41, y: 48), CGPoint(x: 24, y: 34)], color: yellow, width: 10)
        stroke([CGPoint(x: 51, y: 62), CGPoint(x: 39, y: 48)], color: brightYellow, width: 3)
        joint(CGPoint(x: 61, y: 69), radius: 7)
        joint(CGPoint(x: 41, y: 48), radius: 5)
        stroke([CGPoint(x: 25, y: 35), CGPoint(x: 18, y: 26), CGPoint(x: 7, y: 22)], color: rubber, width: 12)
        stroke([CGPoint(x: 25, y: 35), CGPoint(x: 18, y: 26), CGPoint(x: 7, y: 22)], color: NSColor(white: 0.16, alpha: 1), width: 8)
        let scoop = path([CGPoint(x: 13, y: 28), CGPoint(x: 4, y: 24), CGPoint(x: 1, y: 15),
                          CGPoint(x: 7, y: 8), CGPoint(x: 23, y: 12), CGPoint(x: 29, y: 22)])
        NSColor(srgbRed: 0.12, green: 0.13, blue: 0.14, alpha: 1).setFill()
        scoop.fill()
        stroke([CGPoint(x: 4, y: 22), CGPoint(x: 8, y: 12), CGPoint(x: 23, y: 16)],
               color: NSColor(white: 0.49, alpha: 1), width: 1.5)
        let backhoeBucket = path([CGPoint(x: 248, y: 56), CGPoint(x: 257, y: 52), CGPoint(x: 258, y: 44),
                                  CGPoint(x: 249, y: 41), CGPoint(x: 241, y: 49)])
        rubber.setFill()
        backhoeBucket.fill()
        stroke([CGPoint(x: 69, y: 72), CGPoint(x: 44, y: 59), CGPoint(x: 28, y: 39)], color: NSColor(white: 0.68, alpha: 1), width: 3)
        stroke([CGPoint(x: 69, y: 72), CGPoint(x: 44, y: 59), CGPoint(x: 28, y: 39)], color: NSColor(white: 0.31, alpha: 1), width: 1)

        rounded(CGRect(x: 53, y: 65, width: 33, height: 13), radius: 4, color: NSColor(srgbRed: 0.16, green: 0.17, blue: 0.17, alpha: 1))
        rounded(CGRect(x: 59, y: 67, width: 21, height: 8), radius: 2, color: yellow)
        rounded(CGRect(x: 55, y: 81, width: 23, height: 8), radius: 2, color: NSColor(white: 0.22, alpha: 1))
        rounded(CGRect(x: 57, y: 82, width: 19, height: 5), radius: 1, color: NSColor(srgbRed: 0.95, green: 0.68, blue: 0.1, alpha: 1))
        rounded(CGRect(x: 44, y: 78, width: 6, height: 7), radius: 2, color: NSColor(srgbRed: 1, green: 0.88, blue: 0.38, alpha: 1))
        rounded(CGRect(x: 81, y: 72, width: 7, height: 4), radius: 1, color: NSColor(srgbRed: 0.85, green: 0.08, blue: 0.025, alpha: 1))

        let logo = NSAttributedString(string: "JCB", attributes: [
            .font: NSFont.systemFont(ofSize: 8, weight: .black),
            .foregroundColor: NSColor(white: 0.08, alpha: 1),
        ])
        logo.draw(at: CGPoint(x: 65, y: 56))
        stroke([CGPoint(x: 176, y: 132), CGPoint(x: 176, y: 108)], color: NSColor(white: 0.45, alpha: 1), width: 2)
        rounded(CGRect(x: 173, y: 129, width: 6, height: 9), radius: 2, color: NSColor(white: 0.23, alpha: 1))
        stroke([CGPoint(x: 187, y: 62), CGPoint(x: 206, y: 62)], color: darkYellow, width: 2)
    }
}
