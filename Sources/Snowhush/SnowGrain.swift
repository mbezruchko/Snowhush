import CoreGraphics
import Foundation
import ImageIO
import Metal

/// The grain every drift is drawn with: a tile of snow crumbs baked by scripts/bake-snow.py, so its light, shadows and
/// hollows cost a single look at a texture rather than being worked out for every pixel of every frame.
enum SnowGrain {
    /// Read once for each GPU and shared by every display's renderer.
    private static var made: [UInt64: MTLTexture] = [:]

    static func texture(for device: MTLDevice) -> MTLTexture? {
        if let texture = made[device.registryID] { return texture }
        let (width, height, texels) = picture() ?? (1, 1, average)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: texels, bytesPerRow: width * 4)
        made[device.registryID] = texture
        return texture
    }

    /// The whole tile's average: smooth snow, should the picture be missing.
    private static let average: [UInt8] = [96, 209, 128, 255]

    /// The tile at a pixel to the point, as the snow is drawn, from the two it is baked with.
    private static func picture() -> (width: Int, height: Int, texels: [UInt8])? {
        guard let url = Bundle.main.url(forResource: "snow", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let space = image.colorSpace else { return nil }
        let row = image.width * 4
        var fine = [UInt8](repeating: 0, count: row * image.height)
        // In the picture's own colour space, so its numbers come through as they are.
        guard let context = CGContext(data: &fine, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: row,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let width = image.width / 2, height = image.height / 2
        var texels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                for channel in 0..<3 {
                    let at = y * 2 * row + x * 8 + channel
                    let sum = Int(fine[at]) + Int(fine[at + 4]) + Int(fine[at + row]) + Int(fine[at + row + 4])
                    texels[(y * width + x) * 4 + channel] = UInt8((sum + 2) / 4)
                }
            }
        }
        return (width, height, texels)
    }
}
