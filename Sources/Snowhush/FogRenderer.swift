import Foundation
import Metal
import simd

/// What the fog needs to know of the wallpaper it hangs in.
struct FogBackdrop {
    let picture: Wallpaper.Picture
    /// How near things are, in its alpha; the snow's renderer has it. Nil without Deep Interaction: the fog then lies
    /// low in front of the whole picture, and only takes its colours.
    var relief: MTLTexture?
    /// The light in the picture, softened: fog takes it from all around.
    let glow: MTLTexture
    let haze: SIMD3<Float>
    /// The light along its bottom.
    let tone: SIMD3<Float>
    let span: SIMD2<Float>
    /// How high the ground lies at each of the banks' distances, as a share of the screen's height.
    let grounds: [Float]

    init?(picture: Wallpaper.Picture, scene: WallpaperScene, device: MTLDevice) {
        guard let (glow, tone) = Self.glow(width: scene.light.width, height: scene.light.height, pixels: [UInt8](scene.light.pixels), lift: 0, device: device) else { return nil }
        self.picture = picture
        self.glow = glow
        self.tone = tone
        let haze = scene.light.haze
        self.haze = haze.count == 3 ? SIMD3(haze[0], haze[1], haze[2]) : SIMD3(0.8, 0.82, 0.85)
        span = SIMD2(scene.terrain.far, scene.terrain.close)
        grounds = Self.grounds(of: scene.terrain)
    }

    /// Only the colours of `picture`, for fog without its depth. Not for the main thread: it opens the file.
    init?(coloursOf picture: Wallpaper.Picture, device: MTLDevice) {
        let cell: CGFloat = 16
        func small(_ v: CGFloat) -> CGFloat { v / cell }
        let place = picture.placement
        let tiny = Wallpaper.Picture(url: picture.url, size: CGSize(width: small(picture.size.width).rounded(.up), height: small(picture.size.height).rounded(.up)),
                                     placement: CGRect(x: small(place.minX), y: small(place.minY), width: small(place.width), height: small(place.height)),
                                     fill: picture.fill, modified: picture.modified, bytes: picture.bytes)
        guard let shown = Wallpaper.render(tiny), let (glow, tone) = Self.glow(width: shown.width, height: shown.height, pixels: shown.pixels, lift: 0.4, device: device) else { return nil }
        self.picture = picture
        self.glow = glow
        self.tone = tone
        haze = SIMD3(0.8, 0.82, 0.85)
        span = SIMD2(0, 1)
        grounds = Self.level
    }

    /// The ground under the banks where nothing tells how it lies.
    static let level = FogRenderer.nearness.map { 0.1 * (1 - $0) }

    /// Where the lowest of what is as near as each bank stands: the ground there, higher up the screen the farther off.
    private static func grounds(of terrain: WallpaperTerrain) -> [Float] {
        let nears = [UInt8](terrain.near), width = terrain.width, height = terrain.height
        let reach = max(terrain.close - terrain.far, 0.01)
        guard width > 0, height > 0, nears.count >= width * height else { return FogRenderer.nearness.map { _ in 0 } }
        var counts = [[Int]](repeating: [Int](repeating: 0, count: height), count: FogRenderer.nearness.count)
        for y in 0..<height {
            for x in 0..<width {
                let raw = Float(nears[y * width + x]) / 255
                guard raw > Wallpaper.ground else { continue }
                let near = (raw - terrain.far) / reach
                for (k, at) in FogRenderer.nearness.enumerated() where abs(near - at) < 0.09 { counts[k][height - 1 - y] += 1 }
            }
        }
        var grounds: [Float] = []
        for (k, rows) in counts.enumerated() {
            let total = rows.reduce(0, +)
            var ground: Float = 0.42 * (1 - FogRenderer.nearness[k])
            if total > width * height / 400 {
                var seen = 0
                let low = rows.firstIndex { seen += $0; return seen * 6 >= total } ?? 0
                ground = Float(low) / Float(height)
            }
            grounds.append(min(ground, 0.55))
        }
        // Nearer ground never lies higher than what is behind it, or the fog on it would float.
        for k in grounds.indices.dropFirst() { grounds[k] = min(grounds[k], grounds[k - 1]) }
        return grounds
    }

    /// The colours softened, brought toward white by `lift`: the snow's light is that of the whitest things about, plain
    /// pixels are darker than the fog hanging among them.
    private static func glow(width: Int, height: Int, pixels: [UInt8], lift: Float, device: MTLDevice) -> (MTLTexture, SIMD3<Float>)? {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }
        var colors = (0..<(width * height)).map { SIMD3(Float(pixels[4 * $0]), Float(pixels[4 * $0 + 1]), Float(pixels[4 * $0 + 2])) * (1 - lift) + 235 * lift }
        func blur(count: Int, lines: Int, step: Int, stride: Int) {
            let reach = 4
            for line in 0..<lines {
                let row = (0..<count).map { colors[line * stride + $0 * step] }
                for k in 0..<count {
                    var sum = SIMD3<Float>(repeating: 0)
                    for j in (k - reach)...(k + reach) { sum += row[min(max(j, 0), count - 1)] }
                    colors[line * stride + k * step] = sum / Float(2 * reach + 1)
                }
            }
        }
        for _ in 0..<2 {
            blur(count: width, lines: height, step: 1, stride: width)
            blur(count: height, lines: width, step: width, stride: 1)
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for (k, color) in colors.enumerated() {
            for channel in 0..<3 { bytes[4 * k + channel] = UInt8(min(max(color[channel], 0), 255)) }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        // Brought halfway to white: the mist hangs in front of the picture, in the room's light too.
        let bottom = colors.suffix(width * max(height / 8, 1))
        let tone = bottom.reduce(SIMD3<Float>(repeating: 0), +) / Float(bottom.count) / 255
        return (texture, tone * 0.6 + SIMD3(0.92, 0.94, 0.97) * 0.4)
    }
}

/// What stirs the fog over a step.
struct FogStir {
    var from = SIMD2<Float>(repeating: 0)
    var to = SIMD2<Float>(repeating: 0)
    var velocity = SIMD2<Float>(repeating: 0)
    /// What else is on the move, windows and the Dock: where each is and how fast it goes. `heap` over none heaps the
    /// fog it pushes away up around it, under none it leaves a hollow the fog closes over.
    var pushes: [(frame: SIMD4<Float>, velocity: SIMD2<Float>, heap: Float)] = []
    var still: Bool { simd_length_squared(velocity) < 1 && pushes.isEmpty }
}

/// A window or the Dock with mist lying on it.
struct FogLedge {
    var frame: SIMD4<Float>
    var radius: Float
    var strength: Float
    var seed: Float
}

/// The fog of one display as a frame shows it.
struct FogFrame {
    var size: SIMD2<Float>
    var time: Float
    var amount: Float
    var presence: Float
    var shown: Float
    var drift: SIMD2<Float>
    var light: SIMD3<Float>
    var ledges: [FogLedge] = []
}

/// Draws the fog: four banks of it at different depths in the wallpaper, mist lying on the windows, both behind every
/// window, and a breath of mist along the bottom of the screen in front of them. The air it
/// hangs in is worked out only while something stirs it.
final class FogRenderer {
    /// How near each bank hangs, from the farthest to the nearest.
    static let nearness: [Float] = [0.1, 0.32, 0.58, 0.88]

    private struct Uniforms {
        var banks: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        var thickness: SIMD4<Float>
        var light: SIMD4<Float>
        var haze: SIMD4<Float>
        var size: SIMD2<Float>
        var drift: SIMD2<Float>
        var time: Float
        var presence: Float
        var shown: Float
        var flow: Float
        var span: SIMD2<Float>
        var sky: Float
        var amount: Float
        var tone: SIMD4<Float>
    }

    private struct AirUniforms {
        var size: SIMD2<Float>
        var cells: SIMD2<Float>
        var stroke: SIMD4<Float>
        var stir: SIMD2<Float>
        var cell: Float
        var dt: Float
        var wind: Float = 0
        var pushes: Float
        var padding: SIMD2<Float> = .zero
    }

    private struct LedgeUniforms {
        var frame: SIMD4<Float>
        var radius: Float
        var strength: Float
        var seed: Float
        var padding: Float = 0
    }

    /// What every display's fog shares on one GPU: built once, off the main thread, the first time there is fog.
    final class Kit {
        let banks, picture, mist, ledge: MTLRenderPipelineState
        let force, divergence, pressure, carry: MTLComputePipelineState
        let noise: MTLTexture
        private static let noiseSize = 512

        init(device: MTLDevice) throws {
            let library = try device.makeLibrary(source: fogShaderSource, options: nil)
            func pipeline(_ vertex: String, _ fragment: String, formats: [MTLPixelFormat], blended: Bool) throws -> MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: vertex)
                descriptor.fragmentFunction = library.makeFunction(name: fragment)
                for (k, format) in formats.enumerated() {
                    let attachment = descriptor.colorAttachments[k]!
                    attachment.pixelFormat = format
                    attachment.isBlendingEnabled = blended
                    attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                return try device.makeRenderPipelineState(descriptor: descriptor)
            }
            func kernel(_ name: String) throws -> MTLComputePipelineState {
                guard let function = library.makeFunction(name: name) else { throw RendererError.unavailable }
                return try device.makeComputePipelineState(function: function)
            }
            banks = try pipeline("fogVertex", "fogBanks", formats: [.rgba16Float, .rgba8Unorm], blended: false)
            picture = try pipeline("fogVertex", "fogInPicture", formats: [.bgra8Unorm], blended: false)
            mist = try pipeline("fogVertex", "mistFragment", formats: [.bgra8Unorm], blended: false)
            ledge = try pipeline("ledgeVertex", "ledgeFragment", formats: [.bgra8Unorm], blended: true)
            force = try kernel("fogForce")
            divergence = try kernel("fogDivergence")
            pressure = try kernel("fogPressure")
            carry = try kernel("fogCarry")
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Self.noiseSize, height: Self.noiseSize, mipmapped: true)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            let bake = try kernel("fogBake")
            guard let noise = device.makeTexture(descriptor: descriptor), let queue = device.makeCommandQueue(), let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeComputeCommandEncoder() else { throw RendererError.unavailable }
            encoder.setTexture(noise, index: 0)
            FogRenderer.dispatch(bake, over: noise, with: encoder)
            encoder.endEncoding()
            guard let blit = commands.makeBlitCommandEncoder() else { throw RendererError.unavailable }
            blit.generateMipmaps(for: noise)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            self.noise = noise
        }

        private static var kits: [UInt64: Kit] = [:]
        private static var waiting: [UInt64: [(Kit) -> Void]] = [:]

        /// Hands over the GPU's kit on the main thread, at once if it is there already.
        static func ready(for device: MTLDevice, then use: @escaping (Kit) -> Void) {
            let id = device.registryID
            if let kit = kits[id] {
                use(kit)
                return
            }
            waiting[id, default: []].append(use)
            guard waiting[id]?.count == 1 else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let kit = try? Kit(device: device)
                DispatchQueue.main.async {
                    kits[id] = kit
                    let uses = waiting.removeValue(forKey: id) ?? []
                    if let kit { uses.forEach { $0(kit) } }
                }
            }
        }
    }

    /// How many points a pixel of the banks is across; of the picture they are laid over it is two.
    private static let bankCell: Float = 4
    static let pixel: Float = 2
    private static let airCell: Float = 8
    private static let pressureSteps = 10
    /// How long the air goes on swirling once nothing stirs it, and how long its last trace takes to fade.
    private static let calmAfter: Float = 9
    private static let calmFade: Float = 3

    private let device: MTLDevice
    private let kit: Kit
    private var depths: MTLTexture?
    private var lights: MTLTexture?
    private var air: Air?
    /// Seconds since the air was last stirred.
    private var calm: Float = 1000
    var stirred: Bool { calm < Self.calmAfter + Self.calmFade }
    private let blank: MTLTexture
    var backdrop: FogBackdrop?

    private struct Air {
        var flow: [MTLTexture]
        var pressure: [MTLTexture]
        let divergence: MTLTexture
        var fog: [MTLTexture]
    }

    init?(device: MTLDevice, kit: Kit) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let blank = device.makeTexture(descriptor: descriptor) else { return nil }
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4)
        self.device = device
        self.kit = kit
        self.blank = blank
    }

    // MARK: - The air

    /// Moves the air on, while something stirs it or did a moment ago. For a still air it costs nothing.
    func step(_ stir: FogStir, dt: Float, size: SIMD2<Float>, into commands: MTLCommandBuffer) {
        calm = stir.still ? calm + dt : 0
        guard stirred else {
            air = nil
            return
        }
        let columns = Int((size.x / Self.airCell).rounded(.up)), rows = Int((size.y / Self.airCell).rounded(.up))
        if air == nil || air?.divergence.width != columns || air?.divergence.height != rows { air = makeAir(columns: columns, rows: rows, commands: commands) }
        guard var air, let encoder = commands.makeComputeCommandEncoder() else { return }
        var uniforms = AirUniforms(size: size, cells: SIMD2(Float(columns), Float(rows)), stroke: SIMD4(lowHalf: stir.from, highHalf: stir.to), stir: stir.velocity,
                                   cell: Self.airCell, dt: dt, pushes: Float(min(stir.pushes.count, 8)))
        var pushes = stir.pushes.prefix(8).flatMap { [$0.frame, SIMD4($0.velocity.x, $0.velocity.y, $0.heap, 0)] }
        if pushes.isEmpty { pushes = [.zero, .zero] }
        encoder.setBytes(&uniforms, length: MemoryLayout<AirUniforms>.stride, index: 0)
        encoder.setBytes(&pushes, length: pushes.count * MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setTextures([air.flow[0], air.flow[1]], range: 0..<2)
        Self.dispatch(kit.force, over: air.divergence, with: encoder)
        encoder.setTextures([air.flow[1], air.divergence], range: 0..<2)
        Self.dispatch(kit.divergence, over: air.divergence, with: encoder)
        encoder.setTexture(air.divergence, index: 2)
        for _ in 0..<Self.pressureSteps {
            encoder.setTextures([air.pressure[0], air.pressure[1]], range: 0..<2)
            Self.dispatch(kit.pressure, over: air.divergence, with: encoder)
            air.pressure.swapAt(0, 1)
        }
        encoder.setTextures([air.flow[1], air.pressure[0], air.flow[0], air.fog[0], air.fog[1]], range: 0..<5)
        Self.dispatch(kit.carry, over: air.divergence, with: encoder)
        air.fog.swapAt(0, 1)
        encoder.endEncoding()
        self.air = air
    }

    private func makeAir(columns: Int, rows: Int, commands: MTLCommandBuffer) -> Air? {
        func texture(_ format: MTLPixelFormat, clear: MTLClearColor) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: columns, height: rows, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            commands.makeRenderCommandEncoder(descriptor: Self.pass(into: [texture], clear: clear))?.endEncoding()
            return texture
        }
        let none = MTLClearColorMake(0, 0, 0, 0), all = MTLClearColorMake(0, 0, 1, 0)
        guard let flow = texture(.rg16Float, clear: none), let flow2 = texture(.rg16Float, clear: none),
              let pressure = texture(.r16Float, clear: none), let pressure2 = texture(.r16Float, clear: none), let divergence = texture(.r16Float, clear: none),
              let fog = texture(.rgba16Float, clear: all), let fog2 = texture(.rgba16Float, clear: all) else { return nil }
        return Air(flow: [flow, flow2], pressure: [pressure, pressure2], divergence: divergence, fog: [fog, fog2])
    }

    fileprivate static func dispatch(_ pipeline: MTLComputePipelineState, over texture: MTLTexture, with encoder: MTLComputeCommandEncoder) {
        let group = MTLSize(width: 8, height: 8, depth: 1)
        encoder.setComputePipelineState(pipeline)
        encoder.dispatchThreadgroups(MTLSize(width: (texture.width + 7) / 8, height: (texture.height + 7) / 8, depth: 1), threadsPerThreadgroup: group)
    }

    // MARK: - Drawing

    private static func pass(into textures: [MTLTexture], clear: MTLClearColor = MTLClearColorMake(0, 0, 0, 0)) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        for (k, texture) in textures.enumerated() {
            pass.colorAttachments[k].texture = texture
            pass.colorAttachments[k].loadAction = .clear
            pass.colorAttachments[k].clearColor = clear
            pass.colorAttachments[k].storeAction = .store
        }
        return pass
    }

    /// Each bank: how near it hangs, the ground under it, how high it reaches over that, and what a tile of the noise
    /// covers of it, in points.
    private func banks(amount: Float, height: Float) -> [SIMD4<Float>] {
        let grounds = backdrop?.grounds ?? FogBackdrop.level
        let rise = 0.36 + 0.7 * Self.thick(amount)
        return zip(Self.nearness, grounds).map { near, ground in
            // The same fog looks smaller far off: lower, its billows finer.
            SIMD4(near, ground * height, height * (0.05 + 0.065 * near) * rise, 620 + 900 * near)
        }
    }

    /// The first of the slider already brings in fog enough to see.
    private static func thick(_ amount: Float) -> Float { pow(amount, 0.75) }

    /// How far up stirred air can heave the fog's tops, in points.
    private static let heave: Float = 120
    /// How high the fog reaches, in points: over the tops of the highest bank there is none.
    func top(amount: Float, height: Float) -> Float {
        min(banks(amount: amount, height: height).map { $0.y + $0.z * 3.6 }.max() ?? height, height)
    }

    private func uniforms(for frame: FogFrame) -> Uniforms {
        let amount = Self.thick(frame.amount)
        let banks = banks(amount: frame.amount, height: frame.size.y)
        return Uniforms(
            banks: (banks[0], banks[1], banks[2], banks[3]),
            // With nothing in the picture to hide it, as much fog would lie there as a solid bank.
            thickness: SIMD4<Float>(2.1, 1.7, 1.25, 0.8) * (0.1 + 0.85 * amount) * (backdrop?.relief == nil ? 0.28 : 1),
            // The picture lends the fog its colour already: of the hour's it takes the brightness, and only a hint of the tint.
            light: SIMD4(frame.light * 0.35 + SIMD3(repeating: simd_dot(frame.light, SIMD3(0.2126, 0.7152, 0.0722)) * 0.65), 1),
            haze: backdrop.map { SIMD4($0.haze, $0.relief == nil ? 0 : 1) } ?? .zero,
            size: frame.size,
            drift: frame.drift,
            time: frame.time,
            presence: frame.presence,
            shown: frame.shown,
            flow: air == nil ? 0 : min(max((Self.calmAfter + Self.calmFade - calm) / Self.calmFade, 0), 1),
            span: backdrop?.span ?? SIMD2(0, 1),
            sky: Wallpaper.ground,
            amount: amount,
            tone: SIMD4(backdrop?.tone ?? SIMD3(0.92, 0.94, 0.97), backdrop == nil ? 0 : 1)
        )
    }

    /// Draws the fog hanging in the wallpaper into `target`, and the mist on the windows over it.
    func drawInPicture(_ frame: FogFrame, into target: MTLTexture, with commands: MTLCommandBuffer) {
        let width = Int((frame.size.x / Self.bankCell).rounded(.up)), height = Int((frame.size.y / Self.bankCell).rounded(.up))
        if depths?.width != width || depths?.height != height {
            func texture(_ format: MTLPixelFormat) -> MTLTexture? {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .private
                return device.makeTexture(descriptor: descriptor)
            }
            depths = texture(.rgba16Float)
            lights = texture(.rgba8Unorm)
        }
        guard let depths, let lights else { return }
        var uniforms = uniforms(for: frame)
        let length = MemoryLayout<Uniforms>.stride
        var part = SIMD4<Float>(0, 0, frame.size.x, min(top(amount: frame.amount, height: frame.size.y) + (air == nil ? 0 : Self.heave), frame.size.y))
        let corners = MemoryLayout<SIMD4<Float>>.stride
        if let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(into: [depths, lights])) {
            encoder.setRenderPipelineState(kit.banks)
            encoder.setVertexBytes(&uniforms, length: length, index: 0)
            encoder.setVertexBytes(&part, length: corners, index: 1)
            encoder.setFragmentBytes(&uniforms, length: length, index: 0)
            encoder.setFragmentTexture(kit.noise, index: 0)
            encoder.setFragmentTexture(air?.fog[0] ?? blank, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
        }
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(into: [target])) else { return }
        encoder.setRenderPipelineState(kit.picture)
        encoder.setVertexBytes(&uniforms, length: length, index: 0)
        encoder.setVertexBytes(&part, length: corners, index: 1)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentTextures([depths, lights, backdrop?.relief ?? blank, backdrop?.glow ?? blank], range: 0..<4)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        drawLedges(frame.ledges, with: encoder)
        encoder.endEncoding()
    }

    /// The mist on the windows, over the fog and behind the windows themselves.
    private func drawLedges(_ ledges: [FogLedge], with encoder: MTLRenderCommandEncoder) {
        guard !ledges.isEmpty else { return }
        encoder.setRenderPipelineState(kit.ledge)
        encoder.setFragmentTexture(kit.noise, index: 0)
        encoder.setFragmentTexture(air?.fog[0] ?? blank, index: 1)
        for ledge in ledges {
            var shape = LedgeUniforms(frame: ledge.frame, radius: ledge.radius, strength: ledge.strength, seed: ledge.seed)
            encoder.setVertexBytes(&shape, length: MemoryLayout<LedgeUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&shape, length: MemoryLayout<LedgeUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// Draws the breath of mist in front into `target`, a strip `height` points high along the bottom of the screen.
    func drawInFront(_ frame: FogFrame, height: Float, into target: MTLTexture, with commands: MTLCommandBuffer) {
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(into: [target])) else { return }
        var height = height
        var uniforms = uniforms(for: frame)
        // The strip's window holds the bottom of the screen alone: what is over it falls outside.
        var stretched = uniforms
        stretched.size.y = height
        var band = SIMD4<Float>(0, 0, frame.size.x, height)
        let length = MemoryLayout<Uniforms>.stride
        encoder.setRenderPipelineState(kit.mist)
        encoder.setVertexBytes(&stretched, length: length, index: 0)
        encoder.setVertexBytes(&band, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentBytes(&height, length: MemoryLayout<Float>.stride, index: 1)
        encoder.setFragmentTexture(kit.noise, index: 0)
        encoder.setFragmentTexture(air?.fog[0] ?? blank, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
    }

    /// Lets go of what is only needed while there is fog in the picture to draw.
    func releaseBanks() {
        depths = nil
        lights = nil
    }
}
