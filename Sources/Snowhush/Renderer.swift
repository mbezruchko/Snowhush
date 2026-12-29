import MetalKit
import QuartzCore

struct Uniforms {
    var viewSize: SIMD2<Float>
    var scale: Float
    var time: Float
    var columnWidth: Float
    var columnCount: Int32 = 0
    var pileTop: Float = 0
    var occluderCount: Int32 = 0
    var origin: SIMD2<Float> = .zero
    var pileBottom: Float = 0
    /// One while leaves fall instead of snow, for a ghost; a pile has its own leaves and petals in each column.
    var autumn: Float = 0
    /// One while the leaves are cherry blossom petals.
    var blossom: Float = 0
    /// One while fallen leaves wither away.
    var wilt: Float = 0
    var light = SIMD4<Float>(1, 1, 1, 1)
    var shadowTint = SIMD4<Float>(0, 0, 0, 0)
    var rim = SIMD4<Float>(0, 0, 0, 0)
    /// The cursor's glow: where it is, how far it reaches and how bright it is.
    var lantern = SIMD4<Float>(0, 0, 0, 0)
    /// How far everything is jolted: x and y. For a pile, z is how far along its window its snow has drifted, w one for the
    /// drift along the bottom of the screen.
    var shake = SIMD4<Float>(0, 0, 0, 0)
    /// The pumpkins' candles: where each burns, how far its light reaches and how bright it is.
    var pumpkins = (SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0))
    /// The New Year's garland lighting the snow round the tree's foot: where, how far and how brightly, and in what colour.
    var garland = (SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0))
    var garlandColors = (SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0))
}

struct PumpkinUniforms {
    var anchor: SIMD2<Float>
    var width: Float
    var seed: Float
}

struct SignUniforms {
    var anchor: SIMD2<Float>
    var size: SIMD2<Float>
    var angle: Float
    var ground: Float
}

enum RendererError: Error {
    case unavailable
}

final class Renderer: NSObject, MTKViewDelegate {
    var cursorLocation: () -> SIMD2<Float> = { SIMD2(-10_000, -10_000) }
    var windowSurfaces: (CFTimeInterval) -> WindowUpdate? = { _ in nil }
    /// Snow on windows reaching over from other displays, which keep it.
    var borrowedSnow: () -> [BorrowedSnow] = { [] }
    /// Called after each step, for what the step sent on to other displays.
    var stepped: () -> Void = {}
    /// Draws the fireworks, nil once there are none, at the desktop's level behind every window, and says whether it
    /// did; if not, they are drawn here, kept off the windows by their frames.
    var fireworksOnDesktop: (Fireworks?, Float) -> Bool = { _, _ in false }
    /// Frames per second while the snow is being disturbed: the display's highest rate, up to 120 on ProMotion screens.
    var interactiveFrameRate = 60
    var budget = PowerBudget.full
    /// Every frame at the display's highest rate, whatever the snow is doing and whatever the power.
    var maxFrameRate = false
    /// Called when there is nothing to draw and nothing on its way, for the view to stop until the snow is stirred.
    var rest: () -> Void = {}
    private static let lanternReach: Float = 130
    /// Where the Dock's snow is drawn; without one it stays in the main overlay.
    var dockOverlay: DockOverlay?
    /// Where the New Year's tree is drawn, under the snow and at the screen's full resolution.
    var treeView: TreeView?
    private var treeRenderer: TreeRenderer?
    private var treeDrawn = false
    var sceneLight: (CFTimeInterval) -> (light: SIMD3<Float>, shadowTint: SIMD4<Float>, rim: SIMD4<Float>, lantern: Float) = { _ in (SIMD3(repeating: 1), .zero, .zero, 0) }
    private var ambient: (light: SIMD3<Float>, shadowTint: SIMD4<Float>, rim: SIMD4<Float>, lantern: Float) = (SIMD3(repeating: 1), .zero, .zero, 0)
    private var lanternAt = SIMD2<Float>(-10_000, -10_000)
    var capacityReached: (() -> Void)?

    private let simulation: SnowSimulation
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let spritePipeline: MTLRenderPipelineState
    private let pilePipeline: MTLRenderPipelineState
    private var airTexture: MTLTexture?
    private var airVersion = -1
    private let signPipeline: MTLRenderPipelineState
    private let pumpkinPipeline: MTLRenderPipelineState
    /// Drops on the glass: their bumps added up into a field, and the glass drawn from it.
    private let fieldPipeline: MTLRenderPipelineState
    private let glassPipeline: MTLRenderPipelineState
    private var field: MTLTexture?
    /// The pumpkin's shell and its face, drawn the first time it is needed.
    private var pumpkinPictures: (shell: MTLTexture, face: MTLTexture)?
    /// Each caption's sign, drawn the first time a ghost holds it up, and its size in points.
    private var signPictures: [Int: (texture: MTLTexture, size: SIMD2<Float>)] = [:]
    private let framesInFlight = 3
    private let semaphore: DispatchSemaphore
    private var spriteBuffers: [MTLBuffer] = []
    private var heightBuffers: [MTLBuffer] = []
    private var spriteCapacity = 0
    private var heightCapacity = 0
    private var slot = 0
    private var lastTime: CFTimeInterval = 0
    private var idleFrames = 0
    /// Whether the Dock's strip still shows snow.
    private var dockDrawn = false
    private let epoch = CACurrentMediaTime()

    init(device: MTLDevice, pixelFormat: MTLPixelFormat, simulation: SnowSimulation) throws {
        guard let queue = device.makeCommandQueue() else { throw RendererError.unavailable }
        let pipelines = try Self.pipelines(for: device, pixelFormat: pixelFormat)
        self.device = device
        self.queue = queue
        self.simulation = simulation
        self.semaphore = DispatchSemaphore(value: framesInFlight)
        self.spritePipeline = pipelines.sprite
        self.pilePipeline = pipelines.pile
        self.signPipeline = pipelines.sign
        self.pumpkinPipeline = pipelines.pumpkin
        self.glassPipeline = pipelines.glass
        self.fieldPipeline = pipelines.field
        super.init()
    }

    private struct Pipelines {
        let sprite, pile, sign, pumpkin, glass, field: MTLRenderPipelineState
    }

    private struct PipelineKey: Hashable {
        let device: UInt64
        let pixelFormat: UInt
    }

    /// Built once for each GPU and shared by every display's renderer: compiling the shaders takes about half a second.
    private static var built: [PipelineKey: Pipelines] = [:]

    private static func pipelines(for device: MTLDevice, pixelFormat: MTLPixelFormat) throws -> Pipelines {
        let key = PipelineKey(device: device.registryID, pixelFormat: pixelFormat.rawValue)
        if let pipelines = built[key] { return pipelines }
        let library = try device.makeLibrary(source: shaderSource, options: nil)

        func pipeline(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }

        let field = MTLRenderPipelineDescriptor()
        field.vertexFunction = library.makeFunction(name: "fieldVertex")
        field.fragmentFunction = library.makeFunction(name: "fieldFragment")
        let adding = field.colorAttachments[0]!
        adding.pixelFormat = .rg16Float
        adding.isBlendingEnabled = true
        adding.sourceRGBBlendFactor = .one
        adding.destinationRGBBlendFactor = .one
        adding.sourceAlphaBlendFactor = .one
        adding.destinationAlphaBlendFactor = .one
        let pipelines = try Pipelines(
            sprite: pipeline("spriteVertex", "spriteFragment"),
            pile: pipeline("pileVertex", "pileFragment"),
            sign: pipeline("signVertex", "signFragment"),
            pumpkin: pipeline("pumpkinVertex", "pumpkinFragment"),
            glass: pipeline("glassVertex", "glassFragment"),
            field: device.makeRenderPipelineState(descriptor: field)
        )
        built[key] = pipelines
        return pipelines
    }

    func resetClock() {
        lastTime = 0
    }

    /// Whether the lantern's glow at `point` reaches this screen: three times its reach out it is gone.
    private func lights(_ point: SIMD2<Float>) -> Bool {
        let reach: Float = Self.lanternReach * 3
        return point.x > -reach && point.y > -reach && point.x < simulation.width + reach && point.y < simulation.height + reach
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Snow is soft enough that one pixel per point is indistinguishable from Retina, at a quarter of the fill and memory.
    static func fitDrawable(of view: MTKView) {
        resize(view, to: view.bounds.size)
    }

    /// The view passes its size on to its layer only as it next draws; the layer gets it at once.
    private static func resize(_ view: MTKView, to size: CGSize) {
        view.drawableSize = size
        (view.layer as? CAMetalLayer)?.drawableSize = size
    }

    /// Clears the screen and the Dock's strip down to a pixel, so the screen-sized frames held for drawing go back
    /// until the next drawing fits them again. A layer lets go of frames of an old size only as it hands out new
    /// ones, once the screen shows them no more, so a second clear frame follows the first.
    func releaseFrames(of view: MTKView) {
        guard view.drawableSize != Self.released else { return }
        field = nil
        Self.resize(view, to: Self.released)
        clear(view)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.handBack) { [weak self, weak view] in
            guard let self, let view, view.drawableSize == Self.released else { return }
            clear(view)
        }
    }

    private static let released = CGSize(width: 1, height: 1)
    /// Long enough for a clear frame to reach the screen, so the frames it replaced can go.
    private static let handBack: TimeInterval = 0.25

    private func clear(_ view: MTKView) {
        guard let commandBuffer = queue.makeCommandBuffer() else { return }
        // Straight from the layer: the view would keep the pixel-sized drawable for its next frame.
        if let drawable = (view.layer as? CAMetalLayer)?.nextDrawable() {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            commandBuffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            commandBuffer.present(drawable)
        }
        clearDock(into: commandBuffer)
        commandBuffer.commit()
    }

    private func clearDock(into commandBuffer: MTLCommandBuffer) {
        guard let frame = dockOverlay?.emptyFrame(), let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: frame.pass) else { return }
        encoder.endEncoding()
        commandBuffer.present(frame.drawable)
        dockDrawn = false
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastTime > 0 ? Float(min(now - lastTime, 0.05)) : 1.0 / 60
        lastTime = now

        ambient = sceneLight(now)
        if let update = windowSurfaces(now) {
            simulation.updateWindows(update.surfaces, interval: update.interval, parked: update.parked, elsewhere: update.elsewhere, sliding: update.sliding)
            if update.slideVelocity != 0 { simulation.spaceSlid(velocity: update.slideVelocity) }
        }
        simulation.setBorrowed(borrowedSnow())
        simulation.celebration = simulation.tree != nil ? NewYear.celebration() : nil
        simulation.fireworksPerMinute = simulation.tree != nil ? NewYear.fireworksPerMinute() : 0
        let cursor = cursorLocation()
        let changed = simulation.step(dt: dt, cursor: cursor)
        if simulation.takeAutoClearRequested() {
            capacityReached?()
        }
        stepped()
        // The frame shown last stays up, as it would anyway with nothing to draw, without ticking over in vain.
        if !changed && simulation.isEmpty {
            rest()
            return
        }
        // The lantern follows the cursor even over snow that lies still.
        let lanternMoved = ambient.lantern > 0 && simd_distance(cursor, lanternAt) > 0.5 && (lights(cursor) || lights(lanternAt))
        lanternAt = cursor
        let fastest = budget == .full ? interactiveFrameRate : min(60, interactiveFrameRate)
        // 24 only where it divides the display's rate evenly; elsewhere it would judder.
        let calm = budget == .saver && interactiveFrameRate % 24 == 0 ? 24 : 30
        let frameRate = switch simulation.pace {
        case .calm: calm
        case .lively: min(60, fastest)
        case .interactive: fastest
        }
        let pace = maxFrameRate ? interactiveFrameRate : lanternMoved ? max(frameRate, min(60, fastest)) : frameRate
        if view.preferredFramesPerSecond != pace { view.preferredFramesPerSecond = pace }
        idleFrames = changed || lanternMoved ? 0 : idleFrames + 1
        // A still pile only needs a slow refresh for its glints.
        guard changed || lanternMoved || ((simulation.hasSnow || !simulation.pumpkins.isEmpty) && idleFrames % 2 == 0) else { return }

        semaphore.wait()
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else {
            semaphore.signal()
            return
        }
        let scale = Float(view.drawableSize.width / max(view.bounds.width, 1))
        encode(into: commandBuffer, pass: pass, scale: scale, time: Float((now - epoch).truncatingRemainder(dividingBy: 1000)))
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [semaphore] _ in semaphore.signal() }
        commandBuffer.commit()
    }

    func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, scale: Float, time: Float) {
        reserve(sprites: simulation.spriteCount, columns: simulation.columnCount)
        guard spriteBuffers.count == framesInFlight, heightBuffers.count == framesInFlight else { return }

        let index = slot % framesInFlight
        slot += 1
        let spriteBuffer = spriteBuffers[index]
        let heightBuffer = heightBuffers[index]
        let sprites = simulation.writeSprites(
            into: spriteBuffer.contents().bindMemory(to: Sprite.self, capacity: spriteCapacity),
            capacity: spriteCapacity
        )
        let piles = simulation.writeLayers(
            into: heightBuffer.contents().bindMemory(to: Float.self, capacity: heightCapacity),
            capacity: heightCapacity
        )

        var uniforms = Uniforms(
            viewSize: SIMD2(simulation.width, simulation.height),
            scale: scale,
            time: time,
            columnWidth: simulation.columnWidth,
            light: SIMD4(ambient.light, 1),
            shadowTint: ambient.shadowTint,
            rim: ambient.rim,
            lantern: SIMD4(lowHalf: lanternAt, highHalf: SIMD2(Self.lanternReach, ambient.lantern)),
            shake: SIMD4(lowHalf: simulation.shake, highHalf: .zero)
        )
        uniforms.autumn = simulation.leafy ? 1 : 0
        uniforms.blossom = simulation.leafy && simulation.modes.contains(.blossom) ? 1 : 0
        uniforms.wilt = simulation.thaws && simulation.accumulates ? 1 : 0
        let pumpkins = simulation.pumpkins
        let candles = pumpkins.prefix(3).map { pumpkin in
            let height = pumpkin.width * HalloweenPumpkin.aspect
            let flame = pumpkin.anchor + (HalloweenPumpkin.candle - SIMD2(0.5, 0)) * SIMD2(pumpkin.width, height)
            return SIMD4(lowHalf: flame, highHalf: SIMD2(pumpkin.width * 1.6, 0.4 + 0.6 * ambient.lantern))
        }
        if candles.count > 0 { uniforms.pumpkins.0 = candles[0] }
        if candles.count > 1 { uniforms.pumpkins.1 = candles[1] }
        if candles.count > 2 { uniforms.pumpkins.2 = candles[2] }
        if let tree = simulation.tree { light(&uniforms, from: tree) }
        let uniformsLength = MemoryLayout<Uniforms>.stride

        let glass = sprites > 0 && simulation.hasGlassDrops ? encodeField(sprites: spriteBuffer, count: sprites, into: commandBuffer, matching: pass, uniforms: uniforms) : nil
        if !simulation.hasGlassDrops { field = nil }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        drawPumpkins(pumpkins, with: encoder, uniforms: uniforms)
        // Far off in the sky: behind the snow.
        if !fireworksOnDesktop(simulation.fireworks, uniforms.time), let fireworks = simulation.fireworks, !fireworks.isEmpty,
           let treeRenderer = treeRenderer ?? makeTreeRenderer() {
            treeRenderer.encode(fireworks.sparks, with: encoder, uniforms: TreeUniforms(origin: .zero, size: uniforms.viewSize, time: uniforms.time, shake: SIMD2(uniforms.shake.x, uniforms.shake.y)),
                                air: pictureAir(), covers: simulation.desktopCovers)
        }
        // The sparklers in the hands, in front of the tree, which stands under the snow, as the hands are.
        if let held = simulation.fireworks?.held, !held.isEmpty, let treeRenderer = treeRenderer ?? makeTreeRenderer() {
            treeRenderer.encode(held, with: encoder, uniforms: TreeUniforms(origin: .zero, size: uniforms.viewSize, time: uniforms.time, shake: SIMD2(uniforms.shake.x, uniforms.shake.y)),
                                air: nil, covers: [])
        }
        drawPiles(piles.filter { !$0.isDock }, with: encoder, uniforms: uniforms, heights: heightBuffer)
        drawSigns(simulation.signs, with: encoder, uniforms: uniforms)
        if sprites > 0 {
            encoder.setRenderPipelineState(spritePipeline)
            encoder.setVertexTexture(pictureAir(), index: 0)
            encoder.setVertexBuffer(spriteBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setFragmentTexture(SnowGrain.texture(for: device), index: 0)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: sprites)
        }
        // The glass shows at most 2 points below the drops.
        if let glass, let scissor = scissor(around: simulation.glassReach, margin: 4, in: glass, uniforms: uniforms) {
            encoder.setRenderPipelineState(glassPipeline)
            encoder.setFragmentTexture(glass, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setScissorRect(scissor)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        encodeDock(piles.filter(\.isDock), into: commandBuffer, uniforms: uniforms, heights: heightBuffer)
        encodeTree(into: commandBuffer, uniforms: uniforms)
    }

    /// The garland's lowest bulbs, in three bunches across the tree, light the drift round its foot.
    private func light(_ uniforms: inout Uniforms, from tree: ChristmasTree) {
        // Place and count, and colour, of each bunch: left, middle, right.
        var left = (SIMD3<Float>.zero, SIMD3<Float>.zero), middle = left, right = left
        for bulb in tree.bulbs {
            let place = tree.bulbPosition(bulb)
            guard place.y < tree.base.y + 80 else { continue }
            let at = SIMD3(place, 1), color = bulb.color * bulb.brightness
            if place.x < tree.base.x - 18 {
                left = (left.0 + at, left.1 + color)
            } else if place.x > tree.base.x + 18 {
                right = (right.0 + at, right.1 + color)
            } else {
                middle = (middle.0 + at, middle.1 + color)
            }
        }
        func light(_ bunch: (SIMD3<Float>, SIMD3<Float>)) -> (SIMD4<Float>, SIMD4<Float>) {
            guard bunch.0.z > 0 else { return (.zero, .zero) }
            let place = SIMD2(bunch.0.x, bunch.0.y) / bunch.0.z
            return (SIMD4(place.x, max(place.y - 20, tree.base.y), 60, 0.32), SIMD4(bunch.1 / bunch.0.z, 0))
        }
        let lights = (light(left), light(middle), light(right))
        uniforms.garland = (lights.0.0, lights.1.0, lights.2.0)
        uniforms.garlandColors = (lights.0.1, lights.1.1, lights.2.1)
        // At midnight the bursts light the snow instead, the brightest ones.
        guard let flashes = simulation.fireworks?.lights, !flashes.isEmpty else { return }
        let slots = (0..<3).map { k -> (SIMD4<Float>, SIMD4<Float>) in
            guard k < flashes.count else { return (.zero, .zero) }
            let flash = flashes[k]
            return (SIMD4(flash.position.x, flash.position.y, 420, flash.strength * 0.5), SIMD4(flash.color, 0))
        }
        uniforms.garland = (slots[0].0, slots[1].0, slots[2].0)
        uniforms.garlandColors = (slots[0].1, slots[1].1, slots[2].1)
    }

    private func makeTreeRenderer() -> TreeRenderer? {
        treeRenderer = try? TreeRenderer(device: device, queue: queue, pixelFormat: .bgra8Unorm)
        return treeRenderer
    }

    /// Draws the tree into its own layer, and clears that once after the tree is gone.
    private func encodeTree(into commandBuffer: MTLCommandBuffer, uniforms: Uniforms) {
        guard let treeView else { return }
        let tree = simulation.tree.flatMap { $0.base.y > -ChristmasTree.height - 30 ? $0 : nil }
        guard tree != nil || treeDrawn else { return }
        let layer = treeView.metalLayer
        guard let treeRenderer = treeRenderer ?? makeTreeRenderer(), let drawable = layer.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let tree {
            let frame = treeView.frame
            let treeUniforms = TreeUniforms(
                origin: SIMD2(Float(frame.minX), Float(frame.minY)),
                size: SIMD2(Float(frame.width), Float(frame.height)),
                time: uniforms.time,
                shake: SIMD2(uniforms.shake.x, uniforms.shake.y),
                light: uniforms.light,
                shadowTint: uniforms.shadowTint
            )
            treeRenderer.encode(tree, with: encoder, uniforms: treeUniforms)
        }
        encoder.endEncoding()
        commandBuffer.present(drawable)
        treeDrawn = tree != nil
    }

    /// Adds up the bumps of the drops on the glass into the field, as big as the frame drawn, for the glass to be drawn
    /// from.
    private func encodeField(sprites: MTLBuffer, count: Int, into commandBuffer: MTLCommandBuffer, matching pass: MTLRenderPassDescriptor, uniforms: Uniforms) -> MTLTexture? {
        guard let target = pass.colorAttachments[0].texture else { return nil }
        if field?.width != target.width || field?.height != target.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: target.width, height: target.height, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            field = device.makeTexture(descriptor: descriptor)
        }
        guard let field else { return nil }
        let fieldPass = MTLRenderPassDescriptor()
        fieldPass.colorAttachments[0].texture = field
        fieldPass.colorAttachments[0].loadAction = .clear
        fieldPass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        fieldPass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: fieldPass) else { return nil }
        if let scissor = scissor(around: simulation.glassReach, margin: 8, in: field, uniforms: uniforms) {
            var uniforms = uniforms
            encoder.setRenderPipelineState(fieldPipeline)
            encoder.setVertexBuffer(sprites, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setScissorRect(scissor)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        }
        encoder.endEncoding()
        return field
    }

    /// `reach`, shaken as the frame is, and `margin` points around it, in the pixels of `target`; nil when that holds
    /// none of them.
    private func scissor(around reach: SIMD4<Float>?, margin: Float, in target: MTLTexture, uniforms: Uniforms) -> MTLScissorRect? {
        guard let reach else { return nil }
        let (width, height) = (Float(target.width), Float(target.height))
        let pixels = SIMD2(width, height) / uniforms.viewSize
        let low = (reach.lowHalf + uniforms.shake.lowHalf - margin) * pixels
        let high = (reach.highHalf + uniforms.shake.lowHalf + margin) * pixels
        let left = min(max(low.x.rounded(.down), 0), width)
        let right = min(max(high.x.rounded(.up), 0), width)
        let top = min(max((height - high.y).rounded(.down), 0), height)
        let bottom = min(max((height - low.y).rounded(.up), 0), height)
        guard right > left, bottom > top else { return nil }
        return MTLScissorRect(x: Int(left), y: Int(top), width: Int(right - left), height: Int(bottom - top))
    }

    /// What the Dock's strip last showed, to tell whether it would come out the same again: its piles, the light on them,
    /// and their snow's surface, bed and makeup, column by column.
    private var dockPiles: [PileLayer] = []
    private var dockLight: [SIMD4<Float>] = []
    private var dockColumns: [Float] = []

    private static func light(in uniforms: Uniforms) -> [SIMD4<Float>] {
        [uniforms.light, uniforms.shadowTint, uniforms.rim, uniforms.lantern, uniforms.shake,
         uniforms.pumpkins.0, uniforms.pumpkins.1, uniforms.pumpkins.2, uniforms.garland.0, uniforms.garland.1, uniforms.garland.2,
         SIMD4(uniforms.scale, uniforms.autumn, uniforms.blossom, uniforms.wilt)]
    }

    /// Whether the strip would show what it does already, but for its glints: its snow within a twentieth of a pixel, the
    /// rest the same.
    private func dockStands(_ piles: [PileLayer], light: [SIMD4<Float>], heights: MTLBuffer) -> Bool {
        guard piles.count == dockPiles.count, light == dockLight else { return false }
        let values = heights.contents().assumingMemoryBound(to: Float.self)
        return dockColumns.withUnsafeBufferPointer { shown in
            var start = 0
            for (pile, last) in zip(piles, dockPiles) {
                let count = pile.count * SnowLayer.rows
                guard pile.count == last.count, pile.bottom == last.bottom, pile.occluders == last.occluders, start + count <= shown.count,
                      abs(pile.origin.x - last.origin.x) < 0.05, abs(pile.origin.y - last.origin.y) < 0.05,
                      abs(pile.top - last.top) < 0.05, abs(pile.drift - last.drift) < 0.05 else { return false }
                let now = UnsafeRawPointer(values + pile.offset), then = UnsafeRawPointer(shown.baseAddress! + start)
                var i = 0
                while i + 8 <= count {
                    let at = i * MemoryLayout<Float>.stride
                    let change = now.loadUnaligned(fromByteOffset: at, as: SIMD8<Float>.self) - then.loadUnaligned(fromByteOffset: at, as: SIMD8<Float>.self)
                    if any((change .> 0.05) .| (change .< -0.05)) { return false }
                    i += 8
                }
                while i < count {
                    if abs(values[pile.offset + i] - shown[start + i]) > 0.05 { return false }
                    i += 1
                }
                start += count
            }
            return true
        }
    }

    private func keepDock(_ piles: [PileLayer], light: [SIMD4<Float>], heights: MTLBuffer) {
        dockPiles = piles
        dockLight = light
        let values = heights.contents().assumingMemoryBound(to: Float.self)
        dockColumns.removeAll(keepingCapacity: true)
        for pile in piles { dockColumns.append(contentsOf: UnsafeBufferPointer(start: values + pile.offset, count: pile.count * SnowLayer.rows)) }
    }

    private var dockDrawnAt: Float = 0
    /// With its snow lying still, the strip is drawn again only this often, in seconds, for its glints and the lights
    /// playing on it, which come and go far slower than that.
    private static let dockRefresh: Float = 1.0 / 32

    /// Draws the Dock's snow into its own strip below the Dock, and clears the strip once after the snow is gone.
    private func encodeDock(_ piles: [PileLayer], into commandBuffer: MTLCommandBuffer, uniforms: Uniforms, heights: MTLBuffer) {
        guard let dockOverlay, !piles.isEmpty || dockDrawn else { return }
        let light = Self.light(in: uniforms)
        if dockDrawn, !piles.isEmpty, uniforms.time >= dockDrawnAt, uniforms.time - dockDrawnAt < Self.dockRefresh, dockStands(piles, light: light, heights: heights) { return }
        let top = piles.map { CGFloat($0.origin.y + $0.top) + Self.crumbReach }.max()
        guard let frame = top.map({ dockOverlay.nextFrame(reaching: $0) }) ?? dockOverlay.emptyFrame(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: frame.pass) else { return }
        var uniforms = uniforms
        uniforms.viewSize = SIMD2(simulation.width, Float(dockOverlay.height))
        drawPiles(piles, with: encoder, uniforms: uniforms, heights: heights)
        encoder.endEncoding()
        commandBuffer.present(frame.drawable)
        dockDrawn = !piles.isEmpty
        keepDock(piles, light: light, heights: heights)
        dockDrawnAt = uniforms.time
        guard piles.isEmpty else { return }
        // The strip shrank to a line; its larger frames go only once another is handed out.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.handBack) { [weak self] in
            guard let self, !dockDrawn, let commandBuffer = queue.makeCommandBuffer() else { return }
            clearDock(into: commandBuffer)
            commandBuffer.commit()
        }
    }

    /// The wallpaper's light and nearness for the flakes falling in its picture, as a texture made again only when the
    /// wallpaper changes; one clear cell while there is none.
    private func pictureAir() -> MTLTexture? {
        guard airVersion != simulation.airVersion || airTexture == nil else { return airTexture }
        airVersion = simulation.airVersion
        let size = simulation.airSize
        let cells = size.width > 0 ? simulation.air : [255, 255, 255, 0]
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: max(size.width, 1), height: max(size.height, 1), mipmapped: false)
        descriptor.usage = .shaderRead
        airTexture = device.makeTexture(descriptor: descriptor)
        airTexture?.replace(region: MTLRegionMake2D(0, 0, descriptor.width, descriptor.height), mipmapLevel: 0, withBytes: cells, bytesPerRow: descriptor.width * 4)
        return airTexture
    }

    /// How far over the snow's surface its crumbs may stick out, in points.
    private static let crumbReach: CGFloat = 4

    private func drawPiles(_ piles: [PileLayer], with encoder: MTLRenderCommandEncoder, uniforms: Uniforms, heights: MTLBuffer) {
        guard !piles.isEmpty else { return }
        var uniforms = uniforms
        let uniformsLength = MemoryLayout<Uniforms>.stride
        encoder.setRenderPipelineState(pilePipeline)
        encoder.setFragmentTexture(SnowGrain.texture(for: device), index: 0)
        for pile in piles {
            uniforms.columnCount = Int32(pile.count)
            uniforms.pileTop = pile.top + Float(Self.crumbReach)
            uniforms.pileBottom = pile.bottom
            uniforms.origin = pile.origin
            uniforms.shake.z = pile.drift
            // Only the drift along the bottom of the screen starts in the very corner.
            uniforms.shake.w = pile.origin == .zero && pile.bottom == 0 && !pile.isDock ? 1 : 0
            uniforms.occluderCount = Int32(pile.occluders.count)
            var occluders = pile.occluders.isEmpty ? [SIMD4<Float>(repeating: 0)] : pile.occluders
            encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 0)
            encoder.setFragmentBuffer(heights, offset: pile.offset * MemoryLayout<Float>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setFragmentBytes(&occluders, length: occluders.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    private func drawSigns(_ signs: [SignSprite], with encoder: MTLRenderCommandEncoder, uniforms: Uniforms) {
        guard !signs.isEmpty else { return }
        var uniforms = uniforms
        encoder.setRenderPipelineState(signPipeline)
        for sign in signs {
            guard let picture = signPicture(sign.caption) else { continue }
            var shape = SignUniforms(anchor: sign.anchor, size: picture.size, angle: sign.angle, ground: sign.ground)
            encoder.setVertexBytes(&shape, length: MemoryLayout<SignUniforms>.stride, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&shape, length: MemoryLayout<SignUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentTexture(picture.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// The pumpkins go down before the snow, so the drift they sit in covers their bottoms.
    private func drawPumpkins(_ pumpkins: [PumpkinSprite], with encoder: MTLRenderCommandEncoder, uniforms: Uniforms) {
        guard !pumpkins.isEmpty, let pictures = pumpkinPictures ?? makePumpkinPictures() else { return }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pumpkinPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(pictures.shell, index: 0)
        encoder.setFragmentTexture(pictures.face, index: 1)
        for pumpkin in pumpkins {
            var shape = PumpkinUniforms(anchor: pumpkin.anchor, width: pumpkin.width, seed: pumpkin.seed)
            encoder.setVertexBytes(&shape, length: MemoryLayout<PumpkinUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&shape, length: MemoryLayout<PumpkinUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// Drawn large and mipmapped: the pumpkins are shown at a fraction of that, and smaller ones would shimmer.
    private func makePumpkinPictures() -> (shell: MTLTexture, face: MTLTexture)? {
        func texture(_ part: HalloweenPumpkin.Part) -> MTLTexture? {
            guard let context = HalloweenPumpkin.draw(part, scale: 2), let data = context.data else { return nil }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: context.width, height: context.height, mipmapped: true)
            descriptor.usage = .shaderRead
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            texture.replace(region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
            return texture
        }
        guard let shell = texture(.shell), let face = texture(.face),
              let commandBuffer = queue.makeCommandBuffer(), let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }
        blit.generateMipmaps(for: shell)
        blit.generateMipmaps(for: face)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        pumpkinPictures = (shell, face)
        return pumpkinPictures
    }

    private func signPicture(_ caption: Int) -> (texture: MTLTexture, size: SIMD2<Float>)? {
        if let picture = signPictures[caption] { return picture }
        guard let context = HalloweenSign.draw(HalloweenSign.captions[caption]), let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: context.width, height: context.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        let picture = (texture: texture, size: SIMD2(Float(context.width), Float(context.height)) / Float(HalloweenSign.scale))
        signPictures[caption] = picture
        return picture
    }

    private func reserve(sprites: Int, columns: Int) {
        if sprites > spriteCapacity || spriteBuffers.isEmpty {
            spriteCapacity = max(1024, sprites * 3 / 2)
            spriteBuffers = makeBuffers(length: spriteCapacity * MemoryLayout<Sprite>.stride)
        }
        if columns > heightCapacity || heightBuffers.isEmpty {
            heightCapacity = max(256, columns)
            heightBuffers = makeBuffers(length: heightCapacity * MemoryLayout<Float>.stride)
        }
    }

    private func makeBuffers(length: Int) -> [MTLBuffer] {
        (0..<framesInFlight).compactMap { _ in
            device.makeBuffer(length: length, options: [.storageModeShared, .cpuCacheModeWriteCombined])
        }
    }
}
