import Foundation
import ImageIO

/// EXIF/GPS/IPTC/XMP handling around the encoders.
enum ImageMetadata {
    /// All of the source's metadata, with the orientation reset because the pixels were rotated.
    static func upright(from source: CGImageSource) -> CGImageMetadata? {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let copy = CGImageMetadataCreateMutableCopy(metadata) else { return nil }
        setOrientation(1, in: copy)
        return copy
    }

    static func orientationOnly(_ orientation: Int) -> CGImageMetadata {
        let metadata = CGImageMetadataCreateMutable()
        setOrientation(orientation, in: metadata)
        return metadata
    }

    /// Rewrites the metadata of a JPEG or PNG without re-encoding its pixels. The ICC profile stays.
    static func rewrite(_ file: URL, metadata: CGImageMetadata, merge: Bool) throws {
        // An encoder that wrote nothing is left for the caller's size check to report.
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let temp = file.deletingLastPathComponent().appendingPathComponent("meta-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let type = CGImageSourceGetType(source),
              let dest = CGImageDestinationCreateWithURL(temp as CFURL, type, 1, nil)
        else { throw ImageDecoderError.encodeFailed }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: merge,
        ]
        guard CGImageDestinationCopyImageSource(dest, source, options as CFDictionary, nil) else {
            throw ImageDecoderError.encodeFailed
        }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: temp)
    }

    /// Re-adds the orientation tag a stripping lossless encoder removed (nothing else comes back).
    static func restoreOrientation(of input: URL, in output: URL) throws {
        let orientation = ImageProbe.orientation(of: input)
        guard orientation != 1 else { return }
        try rewrite(output, metadata: orientationOnly(orientation), merge: false)
    }

    private static func setOrientation(_ orientation: Int, in metadata: CGMutableImageMetadata) {
        CGImageMetadataSetValueMatchingImageProperty(
            metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, orientation as CFNumber)
    }
}
