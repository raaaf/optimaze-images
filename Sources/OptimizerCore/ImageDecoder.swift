import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public enum ImageDecoderError: Error, Sendable {
    case decodeFailed
    case encodeFailed
}

/// Decodes any ImageIO-readable image to an upright 8-bit PNG (the EXIF orientation is applied to
/// the pixels). Used to hand encoders pixel input, and to normalize before scoring.
public struct ImageDecoder: Sendable {
    public init() {}

    /// sRGB and without metadata: the metric reference and distorted side.
    public func decodeToSRGBPNG(_ input: URL, output: URL) throws {
        try decode(input, output: output, keepColorSpace: false, keepMetadata: false)
    }

    /// Encoder input: stays in the source's RGB color space (so the ICC profile and pixel values
    /// survive) and, if `keepMetadata`, carries EXIF/GPS/IPTC/XMP.
    public func decodeForEncoder(_ input: URL, output: URL, keepMetadata: Bool) throws {
        try decode(input, output: output, keepColorSpace: true, keepMetadata: keepMetadata)
    }

    private func decode(_ input: URL, output: URL, keepColorSpace: Bool, keepMetadata: Bool) throws {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0,
                        [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        else { throw ImageDecoderError.decodeFailed }

        // Indexed images cannot back a context, but their base space can.
        let own = cg.colorSpace.flatMap { $0.baseColorSpace ?? $0 }
        let source = keepColorSpace && own?.model == .rgb ? own : nil
        let orientation = ImageProbe.orientation(of: src)

        // A color space a context cannot use (e.g. extended range) falls back to sRGB.
        guard let upright = source.flatMap({ Self.draw(cg, orientation: orientation, in: $0) })
                ?? Self.draw(cg, orientation: orientation, in: srgb),
              let dest = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ImageDecoderError.decodeFailed }

        if keepMetadata, let metadata = ImageMetadata.upright(from: src) {
            CGImageDestinationAddImageAndMetadata(dest, upright, metadata, nil)
        } else {
            CGImageDestinationAddImage(dest, upright, nil)
        }
        guard CGImageDestinationFinalize(dest) else { throw ImageDecoderError.encodeFailed }
    }

    private static func draw(_ cg: CGImage, orientation: Int, in space: CGColorSpace) -> CGImage? {
        let w = cg.width, h = cg.height
        let swapped = ImageProbe.swapsDimensions(orientation)
        guard let ctx = CGContext(
            data: nil, width: swapped ? h : w, height: swapped ? w : h, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let fw = CGFloat(w), fh = CGFloat(h)
        // Maps the stored image to its display position (bottom-left origin), per EXIF value.
        let transform: CGAffineTransform = switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: fw, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: fw, ty: fh)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: fh)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: fh, ty: fw)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: fw)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: fh, ty: 0)
        default: .identity
        }
        ctx.concatenate(transform)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
