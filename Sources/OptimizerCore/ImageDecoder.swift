import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public enum ImageDecoderError: Error, Sendable {
    case decodeFailed
    case encodeFailed
}

/// Decodes any ImageIO-readable image to an 8-bit sRGB PNG. Used to hand encoders that only take
/// pixel input (e.g. cjpeg) a normalized, color-managed source, and to normalize before scoring.
public struct ImageDecoder: Sendable {
    public init() {}

    public func decodeToSRGBPNG(_ input: URL, output: URL) throws {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0,
                        [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw ImageDecoderError.decodeFailed }

        let w = cg.width, h = cg.height
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ImageDecoderError.decodeFailed }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let normalized = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ImageDecoderError.encodeFailed }

        CGImageDestinationAddImage(dest, normalized, nil)
        guard CGImageDestinationFinalize(dest) else { throw ImageDecoderError.encodeFailed }
    }
}
