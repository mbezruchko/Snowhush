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
    /// How far everything is jolted: x and y. For a pile, z is how far along its window its snow has drifted.
    var shake = SIMD4<Float>(0, 0, 0, 0)
    /// The pumpkins' candles: where each burns, how far its light reaches and how bright it is.
    var pumpkins = (SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(0, 0, 0, 0))
    /// How thick the fog shows.
    var fog: Float = 0
}

/// What the fog's air is told each step. The wider fields come first so that Swift and Metal lay it out alike.
struct FogUniforms {
    /// The Dock's shelf, left, bottom, right, top, which the air flows around.
    var dock: SIMD4<Float>
    /// The air's extent in points, and in cells.
    var extent: SIMD2<Float>
    var cells: SIMD2<Float>
    /// Where the cursor stirs the air and how fast it moves.
    var cursor: SIMD2<Float>
    var stir: SIMD2<Float>
    /// How fast the Dock's shelf moves.
    var dockMotion: SIMD2<Float>
    /// How many points a cell of air is across, and a pixel of the shaded fog.
    var cell: Float
    var shadeCell: Float
    var dt: Float
    var time: Float
    var wind: Float
    /// How much fog, from 0 to 1.
    var level: Float
    var windows: Float
    /// One on the step a set of the detail's coordinates starts over, and how much the second set shows.
    var resetA: Float
    var resetB: Float
    var phase: Float
    /// One on the first step, when the air is made from nothing.
    var fill: Float
    /// How many points a tile of the haze is across, and how many tiles go across the screen.
    var tile: Float
    var tileColumns: Float
    /// How round the Dock's corners are.
    var dockRadius: Float
    var tileRows: Float
    /// How much fog the screen should hold in all: the resting layer's, summed over the cells.
    var targetMass: Float

    static let none = FogUniforms(dock: .zero, extent: .zero, cells: .zero, cursor: .zero, stir: .zero, dockMotion: .zero, cell: 1, shadeCell: 1, dt: 0, time: 0, wind: 0, level: 0, windows: 0, resetA: 0, resetB: 0, phase: 0, fill: 0, tile: 1, tileColumns: 1, dockRadius: 0, tileRows: 1, targetMass: 1)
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
    var sceneLight: (CFTimeInterval) -> (light: SIMD3<Float>, shadowTint: SIMD4<Float>, rim: SIMD4<Float>, lantern: Float) = { _ in (SIMD3(repeating: 1), .zero, .zero, 0) }
    private var ambient: (light: SIMD3<Float>, shadowTint: SIMD4<Float>, rim: SIMD4<Float>, lantern: Float) = (SIMD3(repeating: 1), .zero, .zero, 0)
    private var lanternAt = SIMD2<Float>(-10_000, -10_000)

    private let simulation: SnowSimulation
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let spritePipeline: MTLRenderPipelineState
    private let pilePipeline: MTLRenderPipelineState
    private let signPipeline: MTLRenderPipelineState
    private let pumpkinPipeline: MTLRenderPipelineState
    /// Drops on the glass: their bumps added up into a field, and the glass drawn from it.
    private let fieldPipeline: MTLRenderPipelineState
    private let glassPipeline: MTLRenderPipelineState
    private var field: MTLTexture?
    /// The fog's air, worked out on a coarse grid of cells, and the fog shaded from it at half the frame's points.
    private var fogAir: FogAir?
    private let fogKernels: FogKernels
    private let hazePipeline: MTLRenderPipelineState
    private var fogTime: Float = 0
    private var fogDt: Float = 1.0 / 60
    private static let fogCell: Float = 4
    private static let fogShadeCell: Float = 2
    private static let fogTile: Float = 64
    private static let fogWindows = 32
    private static let fogPressureSteps = 8
    /// How long a set of the detail's coordinates is carried along before it starts over, in seconds.
    private static let fogDetailPeriod: Float = 9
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

        self.device = device
        self.queue = queue
        self.simulation = simulation
        self.semaphore = DispatchSemaphore(value: framesInFlight)
        self.spritePipeline = try pipeline("spriteVertex", "spriteFragment")
        self.pilePipeline = try pipeline("pileVertex", "pileFragment")
        self.signPipeline = try pipeline("signVertex", "signFragment")
        self.pumpkinPipeline = try pipeline("pumpkinVertex", "pumpkinFragment")
        self.glassPipeline = try pipeline("glassVertex", "glassFragment")
        let field = MTLRenderPipelineDescriptor()
        field.vertexFunction = library.makeFunction(name: "spriteVertex")
        field.fragmentFunction = library.makeFunction(name: "fieldFragment")
        let adding = field.colorAttachments[0]!
        adding.pixelFormat = .rg16Float
        adding.isBlendingEnabled = true
        adding.sourceRGBBlendFactor = .one
        adding.destinationRGBBlendFactor = .one
        adding.sourceAlphaBlendFactor = .one
        adding.destinationAlphaBlendFactor = .one
        self.fieldPipeline = try device.makeRenderPipelineState(descriptor: field)
        self.fogKernels = try FogKernels(device: device, library: library)
        self.hazePipeline = try pipeline("hazeVertex", "hazeFragment")
        super.init()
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
        fogDt = dt

        ambient = sceneLight(now)
        if let update = windowSurfaces(now) {
            simulation.updateWindows(update.surfaces, interval: update.interval, parked: update.parked, elsewhere: update.elsewhere, sliding: update.sliding)
            if update.slideVelocity != 0 { simulation.spaceSlid(velocity: update.slideVelocity) }
        }
        simulation.setBorrowed(borrowedSnow())
        let cursor = cursorLocation()
        let changed = simulation.step(dt: dt, cursor: cursor)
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
        // A still pile only needs a slow refresh for its glints; the fog's air moves every frame.
        guard changed || lanternMoved || simulation.fog > 0 || ((simulation.hasSnow || !simulation.pumpkins.isEmpty) && idleFrames % 2 == 0) else { return }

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
        let uniformsLength = MemoryLayout<Uniforms>.stride

        let glass = sprites > 0 && simulation.hasGlassDrops ? encodeField(sprites: spriteBuffer, count: sprites, into: commandBuffer, matching: pass, uniforms: uniforms) : nil
        if !simulation.hasGlassDrops { field = nil }
        let haze = simulation.fogShown > 0 ? encodeFog(into: commandBuffer, dt: fogDt) : nil
        if simulation.fog <= 0 { fogAir = nil }
        uniforms.fog = simulation.fogShown
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let haze, let air = fogAir {
            encoder.setRenderPipelineState(hazePipeline)
            encoder.setFragmentTexture(haze, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            var f = air.uniforms ?? FogUniforms.none
            encoder.setVertexBytes(&f, length: MemoryLayout<FogUniforms>.stride, index: 2)
            encoder.setVertexBuffer(air.tiles, offset: 0, index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: air.tileCount)
        }
        drawPumpkins(pumpkins, with: encoder, uniforms: uniforms)
        drawPiles(piles.filter { !$0.isDock }, with: encoder, uniforms: uniforms, heights: heightBuffer)
        drawSigns(simulation.signs, with: encoder, uniforms: uniforms)
        if sprites > 0 {
            encoder.setRenderPipelineState(spritePipeline)
            encoder.setVertexBuffer(spriteBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: sprites)
        }
        if let glass {
            encoder.setRenderPipelineState(glassPipeline)
            encoder.setFragmentTexture(glass, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        encodeDock(piles.filter(\.isDock), into: commandBuffer, uniforms: uniforms, heights: heightBuffer)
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
        var uniforms = uniforms
        encoder.setRenderPipelineState(fieldPipeline)
        encoder.setVertexBuffer(sprites, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        encoder.endEncoding()
        return field
    }

    /// Moves the fog's air on a step and shades the fog from it, for the haze to be stretched from.
    private func encodeFog(into commandBuffer: MTLCommandBuffer, dt: Float) -> MTLTexture? {
        let columns = Int((simulation.width / Self.fogCell).rounded(.up))
        let rows = Int((simulation.height / Self.fogCell).rounded(.up))
        let shadeWidth = Int((simulation.width / Self.fogShadeCell).rounded(.up))
        let shadeHeight = Int((simulation.height / Self.fogShadeCell).rounded(.up))
        let extent = SIMD2(Float(columns), Float(rows)) * Self.fogCell
        let tileColumns = Int((extent.x / Self.fogTile).rounded(.up))
        let tileRows = Int((extent.y / Self.fogTile).rounded(.up))
        guard columns > 1, rows > 1 else { return nil }
        if fogAir?.columns != columns || fogAir?.rows != rows {
            fogAir = FogAir(device: device, columns: columns, rows: rows, shade: (shadeWidth, shadeHeight), tiles: tileColumns * tileRows)
        }
        guard let air = fogAir else { return nil }
        // The largest windows shape the flow; small ones the air passes over.
        let obstacles = simulation.fogObstacles
        var pairs: [(frame: SIMD4<Float>, motion: SIMD4<Float>)] = stride(from: 0, to: obstacles.count, by: 2).map { (obstacles[$0], obstacles[$0 + 1]) }
        func area(_ frame: SIMD4<Float>) -> Float { (frame.z - frame.x) * (frame.w - frame.y) }
        pairs.sort { area($0.frame) > area($1.frame) }
        var windows: [SIMD4<Float>] = pairs.prefix(Self.fogWindows).flatMap { [$0.frame, $0.motion] }
        let count = windows.count / 2
        if windows.isEmpty { windows = [SIMD4<Float>.zero, SIMD4<Float>.zero] }
        let stir = simulation.fogStir
        let period = Self.fogDetailPeriod
        let before = fogTime
        fogTime += dt
        let cycleA = (before / period).rounded(.down) != (fogTime / period).rounded(.down)
        let cycleB = ((before + period / 2) / period).rounded(.down) != ((fogTime + period / 2) / period).rounded(.down)
        let along = (fogTime / period).truncatingRemainder(dividingBy: 1)
        var f = FogUniforms(
            dock: simulation.fogDock,
            extent: SIMD2(Float(columns), Float(rows)) * Self.fogCell,
            cells: SIMD2(Float(columns), Float(rows)),
            cursor: stir?.center ?? SIMD2(-10_000, -10_000),
            stir: stir?.velocity ?? .zero,
            dockMotion: simulation.fogDockMotion,
            cell: Self.fogCell,
            shadeCell: Self.fogShadeCell,
            dt: dt,
            time: fogTime,
            wind: simulation.fogWind,
            level: simulation.intensity,
            windows: Float(count),
            resetA: cycleA || air.fresh ? 1 : 0,
            resetB: cycleB || air.fresh ? 1 : 0,
            phase: abs(2 * along - 1),
            fill: air.fresh ? 1 : 0,
            tile: Self.fogTile,
            tileColumns: Float(tileColumns),
            dockRadius: simulation.fogDockRadius,
            tileRows: Float(tileRows),
            targetMass: Self.fogRestMass(columns: columns, rows: rows, level: simulation.intensity)
        )
        air.fresh = false
        air.uniforms = f
        let length = MemoryLayout<FogUniforms>.stride
        let windowsLength = windows.count * MemoryLayout<SIMD4<Float>>.stride
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        encoder.setBytes(&f, length: length, index: 0)
        encoder.setBytes(&windows, length: windowsLength, index: 1)

        encoder.setTexture(air.velocity[0], index: 0)
        encoder.setTexture(air.velocity[1], index: 1)
        encoder.setTexture(air.density[0], index: 2)
        fogKernels.dispatch(fogKernels.advect, with: encoder, width: columns, height: rows)

        encoder.setTexture(air.velocity[1], index: 0)
        encoder.setTexture(air.divergence, index: 1)
        fogKernels.dispatch(fogKernels.divergence, with: encoder, width: columns, height: rows)

        var pressure = 0
        encoder.setTexture(air.divergence, index: 2)
        for _ in 0..<Self.fogPressureSteps {
            encoder.setTexture(air.pressure[pressure], index: 0)
            encoder.setTexture(air.pressure[1 - pressure], index: 1)
            fogKernels.dispatch(fogKernels.pressure, with: encoder, width: columns, height: rows)
            pressure = 1 - pressure
        }

        encoder.setTexture(air.velocity[1], index: 0)
        encoder.setTexture(air.pressure[pressure], index: 1)
        encoder.setTexture(air.velocity[0], index: 2)
        encoder.setTexture(air.density[0], index: 3)
        encoder.setTexture(air.density[1], index: 4)
        encoder.setTexture(air.coords[0], index: 5)
        encoder.setTexture(air.coords[1], index: 6)
        encoder.setBuffer(air.budget, offset: 0, index: 4)
        fogKernels.dispatch(fogKernels.carry, with: encoder, width: columns, height: rows)
        air.density.swapAt(0, 1)
        air.coords.swapAt(0, 1)

        encoder.setTexture(air.density[0], index: 0)
        encoder.setBuffer(air.tiles, offset: 0, index: 2)
        encoder.setBuffer(air.sums, offset: 0, index: 3)
        fogKernels.dispatch(fogKernels.tiles, with: encoder, width: tileColumns, height: tileRows)
        fogKernels.dispatch(fogKernels.budget, with: encoder, width: 1, height: 1)

        encoder.setTexture(air.density[0], index: 0)
        encoder.setTexture(air.coords[0], index: 1)
        encoder.setTexture(air.shade, index: 2)
        fogKernels.dispatch(fogKernels.shade, with: encoder, width: air.shade.width, height: air.shade.height)
        encoder.endEncoding()
        return air.shade
    }

    /// How much fog the resting layer holds, summed over the cells: what `fogRest` in the shader comes to.
    private static func fogRestMass(columns: Int, rows: Int, level: Float) -> Float {
        let reach = 15 + 30 * level
        var column: Float = 0
        for row in 0..<rows {
            let y = (Float(row) + 0.5) * fogCell
            column += exp(-max(y - 8, 0) / reach)
        }
        return column * Float(columns) * (0.7 + 0.3 * level)
    }

    /// Draws the Dock's snow into its own strip below the Dock, and clears the strip once after the snow is gone.

    private func encodeDock(_ piles: [PileLayer], into commandBuffer: MTLCommandBuffer, uniforms: Uniforms, heights: MTLBuffer) {
        guard let dockOverlay, !piles.isEmpty || dockDrawn else { return }
        let top = piles.map { CGFloat($0.origin.y + $0.top + 2) }.max()
        guard let frame = top.map({ dockOverlay.nextFrame(reaching: $0) }) ?? dockOverlay.emptyFrame(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: frame.pass) else { return }
        var uniforms = uniforms
        uniforms.viewSize = SIMD2(simulation.width, Float(dockOverlay.height))
        drawPiles(piles, with: encoder, uniforms: uniforms, heights: heights)
        encoder.endEncoding()
        commandBuffer.present(frame.drawable)
        dockDrawn = !piles.isEmpty
        guard piles.isEmpty else { return }
        // The strip shrank to a line; its larger frames go only once another is handed out.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.handBack) { [weak self] in
            guard let self, !dockDrawn, let commandBuffer = queue.makeCommandBuffer() else { return }
            clearDock(into: commandBuffer)
            commandBuffer.commit()
        }
    }

    private func drawPiles(_ piles: [PileLayer], with encoder: MTLRenderCommandEncoder, uniforms: Uniforms, heights: MTLBuffer) {
        guard !piles.isEmpty else { return }
        var uniforms = uniforms
        let uniformsLength = MemoryLayout<Uniforms>.stride
        encoder.setRenderPipelineState(pilePipeline)
        for pile in piles {
            uniforms.columnCount = Int32(pile.count)
            uniforms.pileTop = pile.top + 2
            uniforms.pileBottom = pile.bottom
            uniforms.origin = pile.origin
            uniforms.shake.z = pile.drift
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

/// The fog's compute kernels: one step of its air, and the fog shaded from it.
private struct FogKernels {
    let advect: MTLComputePipelineState
    let divergence: MTLComputePipelineState
    let pressure: MTLComputePipelineState
    let carry: MTLComputePipelineState
    let tiles: MTLComputePipelineState
    let budget: MTLComputePipelineState
    let shade: MTLComputePipelineState

    init(device: MTLDevice, library: MTLLibrary) throws {
        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let function = library.makeFunction(name: name) else { throw RendererError.unavailable }
            return try device.makeComputePipelineState(function: function)
        }
        advect = try kernel("fogAdvect")
        divergence = try kernel("fogDivergence")
        pressure = try kernel("fogPressure")
        carry = try kernel("fogCarry")
        tiles = try kernel("fogTiles")
        budget = try kernel("fogBudget")
        shade = try kernel("fogShade")
    }

    func dispatch(_ pipeline: MTLComputePipelineState, with encoder: MTLComputeCommandEncoder, width: Int, height: Int) {
        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        encoder.setComputePipelineState(pipeline)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + w - 1) / w, height: (height + h - 1) / h, depth: 1),
            threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1)
        )
    }
}

/// The fog's air on its grid: velocity and pressure, the fog's density and the coordinates its detail is drawn
/// with, each in two textures that take turns.
private final class FogAir {
    let columns: Int
    let rows: Int
    var velocity: [MTLTexture]
    var pressure: [MTLTexture]
    let divergence: MTLTexture
    var density: [MTLTexture]
    var coords: [MTLTexture]
    let shade: MTLTexture
    /// One for each tile of the screen that holds fog this step, for the haze to be drawn over those alone.
    let tiles: MTLBuffer
    let tileCount: Int
    /// How much fog each tile holds, and all of them together.
    let sums: MTLBuffer
    let budget: MTLBuffer
    /// What the air was told on its last step, for the haze to be drawn by.
    var uniforms: FogUniforms?
    /// Still to be filled on its first step.
    var fresh = true

    init?(device: MTLDevice, columns: Int, rows: Int, shade: (width: Int, height: Int), tiles: Int) {
        func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        guard let v0 = texture(.rg16Float, columns, rows), let v1 = texture(.rg16Float, columns, rows),
              let p0 = texture(.r16Float, columns, rows), let p1 = texture(.r16Float, columns, rows),
              let divergence = texture(.r16Float, columns, rows),
              let d0 = texture(.r16Float, columns, rows), let d1 = texture(.r16Float, columns, rows),
              let c0 = texture(.rgba16Float, columns, rows), let c1 = texture(.rgba16Float, columns, rows),
              let shaded = texture(.r16Float, shade.width, shade.height),
              let flags = device.makeBuffer(length: max(1, tiles) * MemoryLayout<UInt32>.stride, options: .storageModePrivate),
              let sums = device.makeBuffer(length: max(1, tiles) * MemoryLayout<Float>.stride, options: .storageModePrivate),
              let budget = device.makeBuffer(length: 16, options: .storageModePrivate) else { return nil }
        self.columns = columns
        self.rows = rows
        velocity = [v0, v1]
        pressure = [p0, p1]
        self.divergence = divergence
        density = [d0, d1]
        coords = [c0, c1]
        self.shade = shaded
        self.tiles = flags
        self.tileCount = tiles
        self.sums = sums
        self.budget = budget
    }
}
