import Foundation
import ImageIO
import CoreGraphics
import Testing
@testable import OptimizerCore

@Suite("Data loss: orientation, metadata, multi-image, clobbering")
struct DataLossTests {

    private var enginesBin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Engines/bin", isDirectory: true)
    }
    private func context(strip: Bool = false) -> EncodeContext {
        EncodeContext(runner: SystemProcessRunner(), engines: EngineLocator(searchPaths: [enginesBin]),
                      stripMetadata: strip)
    }
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: - fixtures

    /// Noisy gradient (photo-like) in Display P3 with a solid marker in the stored top-left corner.
    private func makeImage(width: Int = 320, height: Int = 240) throws -> CGImage {
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: p3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        var rng = SystemRandomNumberGenerator()
        for y in 0..<height {
            for x in 0..<width {
                let n = Double.random(in: -0.03...0.03, using: &rng)
                ctx.setFillColor(try #require(CGColor(colorSpace: p3, components: [
                    0.1, 0.2 + 0.6 * Double(x) / Double(width) + n, 0.2 + 0.6 * Double(y) / Double(height) + n, 1])))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        ctx.setFillColor(try #require(CGColor(colorSpace: p3, components: [0.8, 0.2, 0.2, 1])))
        ctx.fill(CGRect(x: 0, y: height - 64, width: 64, height: 64))   // CG origin is bottom-left
        return try #require(ctx.makeImage())
    }

    private func write(_ url: URL, type: String, orientation: Int = 1, pages: Int = 1) throws {
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImageDestinationLossyCompressionQuality: 0.97,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:03:02 10:11:12"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestCam"],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 49.45, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 11.07, kCGImagePropertyGPSLongitudeRef: "E",
            ],
        ]
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, pages, nil))
        let image = try makeImage()
        for _ in 0..<pages { CGImageDestinationAddImage(dest, image, properties as CFDictionary) }
        try #require(CGImageDestinationFinalize(dest))
    }

    private func image(_ url: URL) throws -> CGImage {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    }

    private func properties(_ url: URL) throws -> [CFString: Any] {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
    }

    private func orientation(_ url: URL) throws -> Int {
        try properties(url)[kCGImagePropertyOrientation] as? Int ?? 1
    }

    private func hasGPS(_ url: URL) throws -> Bool {
        try properties(url)[kCGImagePropertyGPSDictionary] != nil
    }

    private func captureDate(_ url: URL) throws -> String? {
        (try properties(url)[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String
    }

    /// Stored (not orientation-corrected) RGB value, in the image's own color space.
    private func pixel(_ url: URL, x: Int, y: Int) throws -> [Int] {
        let cg = try image(url)
        let own = try #require(cg.colorSpace)
        let space = own.baseColorSpace ?? own   // a context cannot be indexed (pngquant)
        let ctx = try #require(CGContext(
            data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let data = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        let o = (y * cg.width + x) * 4
        return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2])]
    }

    private func isMarker(_ rgb: [Int]) -> Bool { rgb[0] > 150 && rgb[1] < 100 }

    // MARK: - orientation

    @Test("Orientation 6 JPEG stays upright through the lossy path")
    func orientationLossy() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        try write(input, type: "public.jpeg", orientation: 6)

        let outcome = try await ImageOptimizer(context: context()).optimize(
            input: input, destination: .suffix("min"), settings: OptimizeSettings(targetScore: 70))

        #expect(outcome.usedEncoder == .mozjpeg)
        let out = try #require(outcome.outputURL)
        #expect(try image(out).width == 240)
        #expect(try orientation(out) == 1)
        #expect(isMarker(try pixel(out, x: 210, y: 30)))   // stored top-left is displayed top-right
    }

    @Test("Mirrored orientation 7 is applied to the decoded pixels")
    func orientationMirrored() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        try write(input, type: "public.jpeg", orientation: 7)
        let out = dir.appendingPathComponent("o.png")

        try ImageDecoder().decodeToSRGBPNG(input, output: out)

        #expect(try image(out).width == 240)
        #expect(isMarker(try pixel(out, x: 210, y: 290)))  // transverse: top-left moves bottom-right
        #expect(!isMarker(try pixel(out, x: 30, y: 30)))
    }

    @Test("Stripping an oriented JPEG keeps orientation and ICC but no GPS, losslessly")
    func orientationStripped() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        try write(input, type: "public.jpeg", orientation: 6)

        let outcome = try await ImageOptimizer(context: context()).optimize(
            input: input, destination: .suffix("min"), settings: OptimizeSettings(stripMetadata: true))

        let out = try #require(outcome.outputURL)
        #expect(try orientation(out) == 6)
        #expect(try !hasGPS(out))
        #expect(try captureDate(out) == nil)
        #expect(try ImageProbe().probe(out).width == 240)
        #expect(try image(out).dataProvider?.data == image(input).dataProvider?.data)
    }

    @Test("oxipng with stripping keeps the orientation of a PNG")
    func orientationStrippedPNG() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.png")
        try write(input, type: "public.png", orientation: 3)
        let out = dir.appendingPathComponent("o.png")

        try await OxipngAdapter().encode(input: input, quality: nil, output: out, context: context(strip: true))

        #expect(try orientation(out) == 3)
        #expect(try !hasGPS(out))
    }

    @Test("pngquant output of an oriented PNG is upright")
    func orientationPngquant() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.png")
        try write(input, type: "public.png", orientation: 3)
        let out = dir.appendingPathComponent("o.png")

        try await PngquantAdapter().encode(input: input, quality: 90, output: out, context: context())

        #expect(try orientation(out) == 1)
        #expect(isMarker(try pixel(out, x: 290, y: 210)))  // rotated by 180 degrees
    }

    // MARK: - metadata and color profile

    private var lossyAdapters: [any EncoderAdapter] {
        [MozjpegAdapter(), AvifAdapter(), WebpAdapter(), JxlAdapter()]
    }

    @Test("Every lossy format keeps Display P3, GPS and capture date")
    func metadataKept() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.heic")
        try write(input, type: "public.heic", orientation: 6)
        let original = try ImageProbe().probe(input)

        for adapter in lossyAdapters {
            let out = dir.appendingPathComponent("o.\(adapter.outputFormat.defaultExtension)")
            try await adapter.encode(input: input, quality: 90, output: out, context: context())

            try Validator().validate(original: original, output: out)
            #expect(try properties(out)[kCGImagePropertyProfileName] as? String == "Display P3", "\(adapter.id)")
            #expect(try hasGPS(out), "\(adapter.id)")
            #expect(try captureDate(out) == "2024:03:02 10:11:12", "\(adapter.id)")
            #expect(try orientation(out) == 1, "\(adapter.id)")
            // P3 pixel values, not sRGB-converted ones (those would be about 221, 31, 46).
            let marker = try pixel(out, x: 210, y: 30)
            #expect(abs(marker[0] - 204) < 9 && abs(marker[1] - 51) < 9, "\(adapter.id) \(marker)")
        }
    }

    @Test("Every lossy format drops GPS and date but keeps Display P3 when stripping")
    func metadataStripped() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        try write(input, type: "public.jpeg")

        for adapter in lossyAdapters {
            let out = dir.appendingPathComponent("o.\(adapter.outputFormat.defaultExtension)")
            try await adapter.encode(input: input, quality: 90, output: out, context: context(strip: true))

            #expect(try properties(out)[kCGImagePropertyProfileName] as? String == "Display P3", "\(adapter.id)")
            #expect(try !hasGPS(out), "\(adapter.id)")
            #expect(try captureDate(out) == nil, "\(adapter.id)")
        }
    }

    @Test("Validator rejects a candidate that lost the profile, the capture date or GPS")
    func validatorMetadata() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        try write(input, type: "public.jpeg")
        let original = try ImageProbe().probe(input)

        // Same size, converted to sRGB, no metadata.
        let converted = dir.appendingPathComponent("srgb.png")
        try ImageDecoder().decodeToSRGBPNG(input, output: converted)
        #expect(throws: ValidationError.self) { try Validator().validate(original: original, output: converted) }

        // Profile intact, metadata gone: only acceptable when stripping was asked for.
        let bare = dir.appendingPathComponent("bare.png")
        let dest = try #require(CGImageDestinationCreateWithURL(bare as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try image(input), nil)
        try #require(CGImageDestinationFinalize(dest))
        #expect(throws: ValidationError.self) { try Validator().validate(original: original, output: bare) }
    }

    @Test("An untagged grayscale source may be converted to sRGB")
    func validatorUntaggedGray() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let ctx = try #require(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let input = dir.appendingPathComponent("g.jpg")
        let dest = try #require(CGImageDestinationCreateWithURL(input as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
        try #require(CGImageDestinationFinalize(dest))
        let converted = dir.appendingPathComponent("srgb.png")
        try ImageDecoder().decodeToSRGBPNG(input, output: converted)

        try Validator().validate(original: try ImageProbe().probe(input), output: converted)
    }

    // MARK: - HDR gain map

    @Test("A photo keeps its HDR gain map: HEIC skips the lossy path, a JPEG candidate without it is rejected",
          arguments: [("public.heic", "heic"), ("public.jpeg", "jpg")])
    func gainMapKept(type: String, ext: String) async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.\(ext)")
        let dest = try #require(CGImageDestinationCreateWithURL(input as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try makeImage(), [kCGImageDestinationLossyCompressionQuality: 0.97] as CFDictionary)
        let info: [CFString: Any] = [
            kCGImageAuxiliaryDataInfoData: Data(repeating: 128, count: 160 * 120),
            kCGImageAuxiliaryDataInfoDataDescription: [
                "Width": 160, "Height": 120, "BytesPerRow": 160,
                "PixelFormat": 0x4C303038,   // 'L008'
            ],
        ]
        CGImageDestinationAddAuxiliaryDataInfo(dest, kCGImageAuxiliaryDataTypeHDRGainMap, info as CFDictionary)
        try #require(CGImageDestinationFinalize(dest))
        #expect(try hasGainMap(input))

        let outcome = try await ImageOptimizer(context: context()).optimize(
            input: input, destination: .overwrite, settings: OptimizeSettings(targetScore: 70))

        #expect(try hasGainMap(outcome.outputURL ?? input))
    }

    private func hasGainMap(_ url: URL) throws -> Bool {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
    }

    // MARK: - multi-image

    @Test("A multi-page TIFF is left untouched")
    func multiPageTIFF() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.tif")
        try write(input, type: "public.tiff", pages: 3)
        let before = try Data(contentsOf: input)

        let outcome = try await ImageOptimizer(context: context()).optimize(
            input: input, destination: .overwrite, settings: OptimizeSettings(targetScore: 70))

        #expect(!outcome.didImprove)
        #expect(try Data(contentsOf: input) == before)
    }

    @Test("Validator rejects an output with fewer frames")
    func validatorFrames() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.tif")
        try write(input, type: "public.tiff", pages: 2)
        let single = dir.appendingPathComponent("one.tif")
        try write(single, type: "public.tiff")

        let original = try ImageProbe().probe(input)
        #expect(throws: ValidationError.self) { try Validator().validate(original: original, output: single) }
    }

    // MARK: - clobbering

    @Test("A format change never replaces an unrelated file and takes the next free name")
    func writerCollision() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.heic")
        let unrelated = dir.appendingPathComponent("photo.jpg")
        let second = dir.appendingPathComponent("photo-2.jpg")
        let temp = dir.appendingPathComponent("t.tmp")
        try Data("original".utf8).write(to: original)
        try Data("unrelated".utf8).write(to: unrelated)
        try Data("also unrelated".utf8).write(to: second)
        try Data("optimized".utf8).write(to: temp)

        let final = try OutputWriter().write(
            optimizedTemp: temp, original: original, outputExtension: "jpg", destination: .overwrite)

        #expect(final.lastPathComponent == "photo-3.jpg")
        #expect(try Data(contentsOf: unrelated) == Data("unrelated".utf8))
        #expect(try Data(contentsOf: second) == Data("also unrelated".utf8))
        #expect(try Data(contentsOf: final) == Data("optimized".utf8))
        #expect(!FileManager.default.fileExists(atPath: original.path))
    }

    @Test("A format change uses the free name directly")
    func writerFreeName() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.heic")
        let temp = dir.appendingPathComponent("t.tmp")
        try Data("original".utf8).write(to: original)
        try Data("optimized".utf8).write(to: temp)

        let final = try OutputWriter().write(
            optimizedTemp: temp, original: original, outputExtension: "jpg", destination: .overwrite)

        #expect(final.lastPathComponent == "photo.jpg")
        #expect(!FileManager.default.fileExists(atPath: original.path))
    }
}
