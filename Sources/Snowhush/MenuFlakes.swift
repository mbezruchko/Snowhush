import AppKit

/// What falls over the menu's scene, on its own so that only it is drawn again as it moves. Near flakes are larger,
/// softer and faster than far ones.
final class MenuFlakes: NSView {
    var modes: [Mode] = [.snow] { didSet { needsDisplay = true } }
    var intensity = 0.5 { didSet { needsDisplay = true } }
    var opacity = 1.0 { didSet { needsDisplay = true } }
    var wind = Wind.calm
    /// From the scene as drawn to the view.
    var placement: () -> CGAffineTransform = { .identity }

    private struct Flake {
        var x: CGFloat
        var y: CGFloat
        /// From 0, far, to 1.
        let near: CGFloat
        /// Where in its sway and its turning it began.
        let phase: CGFloat
    }

    private static let most = 170
    private var flakes = (0..<most).map { k in
        // Squared, so that most are far.
        Flake(x: MenuPicture.chance(k, 11), y: MenuPicture.chance(k, 12), near: pow(MenuPicture.chance(k, 13), 2), phase: 7 * MenuPicture.chance(k, 14))
    }
    private var time: CGFloat = 0

    override var isFlipped: Bool { true }

    private func kind(_ k: Int) -> Mode { modes[k % modes.count] }

    /// Across and down in a second, in widths and heights of the scene.
    private var drift: CGVector {
        let vector = wind.vector
        return CGVector(dx: CGFloat(vector.x) * 0.8, dy: 0.17 - CGFloat(vector.y) * 0.12)
    }

    func advance(by seconds: Double) {
        let drift = drift, step = CGFloat(seconds)
        time += step
        func wrap(_ x: CGFloat) -> CGFloat { x - x.rounded(.down) }
        for k in flakes.indices {
            let rain = kind(k) == .rain, near = 0.4 + 0.6 * flakes[k].near
            let sway = rain ? 0 : 0.018 * sin(time * 1.3 + flakes[k].phase)
            flakes[k].x = wrap(flakes[k].x + (drift.dx * near + sway) * step)
            flakes[k].y = wrap(flakes[k].y + drift.dy * step * near * (rain ? 9 : 1))
        }
        needsDisplay = true
    }

    /// A flake out of focus: white, fading to its edge.
    private static let soft: CGImage? = {
        let side = 32
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: nil, colors: [1, 0.85, 0.3, 0].map { MenuPicture.color(0xFFFFFF, $0) } as CFArray, locations: [0, 0.4, 0.72, 1])
        else { return nil }
        let middle = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: CGFloat(side) / 2, options: [])
        return context.makeImage()
    }()

    private static let leaf = MenuPicture.leaf(7.6, 3.8)

    override func draw(_ dirtyRect: NSRect) {
        guard intensity > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(placement())
        context.addPath(MenuPicture.outline)
        context.clip()
        let drift = drift, size = MenuPicture.size
        // Rain falls along the way it is blown.
        let fall = CGVector(dx: drift.dx * size.width, dy: drift.dy * size.height * 9), speed = max(1, hypot(fall.dx, fall.dy))
        for (k, flake) in flakes.prefix(Int((Double(Self.most) * intensity).rounded(.up))).enumerated() {
            let x = flake.x * size.width, y = flake.y * size.height, near = flake.near
            switch kind(k) {
            case .snow:
                guard let soft = Self.soft else { continue }
                let r = 1.1 + 2.1 * near
                context.setAlpha(opacity * (0.95 - 0.25 * near))
                context.draw(soft, in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            case .rain:
                let long = 7 + 11 * near
                context.setAlpha(opacity * (0.28 + 0.34 * near))
                context.setStrokeColor(MenuPicture.color(0xE4F0FC))
                context.setLineWidth(0.5 + 0.5 * near)
                context.strokeLineSegments(between: [CGPoint(x: x, y: y), CGPoint(x: x - fall.dx / speed * long, y: y - fall.dy / speed * long)])
            case .autumn, .blossom:
                // Fewer than flakes, tumbling as they come down.
                guard k % 5 < 3 else { continue }
                let tints = MenuPicture.tints(of: kind(k)), turn = time * 1.7 + flake.phase * 3
                let grown = 0.45 + 0.65 * near
                context.saveGState()
                context.setAlpha(opacity)
                context.translateBy(x: x, y: y)
                context.rotate(by: turn * 0.6)
                context.scaleBy(x: grown, y: grown * (0.25 + 0.75 * abs(cos(turn))))
                context.addPath(Self.leaf)
                context.setFillColor(MenuPicture.color(tints[k % tints.count]))
                context.fillPath()
                context.restoreGState()
            }
        }
    }
}
