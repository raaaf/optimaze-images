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
        let tiff = try #require(try jpegExif(out))        // browsers ignore an orientation kept in XMP
        #expect(ifd0(tiff)[0x0112] == 6)
        #expect(ifd0(tiff)[0x8825] == nil)
        #expect(try ImageProbe().probe(out).width == 240)
        #expect(try image(out).dataProvider?.data == image(input).dataProvider?.data)
    }

    @Test("oxipng with stripping yields no candidate for an oriented PNG (orientation would end up in XMP)")
    func orientationStrippedPNG() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.png")
        try write(input, type: "public.png", orientation: 3)
        let out = dir.appendingPathComponent("o.png")

        await #expect(throws: EncoderError.self) {
            try await OxipngAdapter().encode(input: input, quality: nil, output: out, context: context(strip: true))
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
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

    // MARK: - truncated input

    @Test("A truncated file is never written back",
          arguments: [("public.heic", "heic"), ("public.jpeg", "jpg"), ("public.png", "png"),
                      ("public.avif", "avif"), ("public.tiff", "tif"), ("com.compuserve.gif", "gif")],
          [60, 99])
    func truncatedKept(format: (type: String, ext: String), percent: Int) async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.\(format.ext)")
        try write(input, type: format.type)
        _ = try ImageProbe().probe(input)                 // the complete file is accepted
        let full = try Data(contentsOf: input)
        try full.prefix(full.count * percent / 100).write(to: input)
        let before = try Data(contentsOf: input)

        #expect(throws: ImageProbeError.self) { try ImageProbe().probe(input) }
        _ = try? await ImageOptimizer(context: context()).optimize(
            input: input, destination: .overwrite, settings: OptimizeSettings(targetScore: 70))

        #expect(try Data(contentsOf: input) == before)
    }

    @Test("A truncated animation or a TIFF with the directory first or a cut profile is rejected")
    func truncatedDecodable() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let gif = dir.appendingPathComponent("a.gif")
        let dest = try #require(CGImageDestinationCreateWithURL(gif as CFURL, "com.compuserve.gif" as CFString, 4, nil))
        for _ in 0..<4 { CGImageDestinationAddImage(dest, try makeImage(width: 200, height: 200), nil) }
        try #require(CGImageDestinationFinalize(dest))

        // Little-endian 200x200 gray TIFF with one strip behind the directory, then an optional ICC profile.
        func grayTIFF(_ name: String, profile: Data = Data()) throws -> URL {
            var tiff = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])
            func u16(_ v: Int) { tiff.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
            func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16) }
            let count = profile.isEmpty ? 9 : 10
            let strip = 8 + 2 + count * 12 + 4
            var tags = [(256, 3, 1, 200), (257, 3, 1, 200), (258, 3, 1, 8), (259, 3, 1, 1), (262, 3, 1, 1),
                        (273, 4, 1, strip), (277, 3, 1, 1), (278, 3, 1, 200), (279, 4, 1, 40_000)]
            if !profile.isEmpty { tags.append((34675, 7, profile.count, strip + 40_000)) }
            u16(tags.count)
            for (tag, type, values, value) in tags { u16(tag); u16(type); u32(values); u32(value) }
            u32(0)
            tiff.append(Data(repeating: 90, count: 40_000))
            tiff.append(profile)
            let url = dir.appendingPathComponent(name)
            try tiff.write(to: url)
            return url
        }
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3)?.copyICCData()) as Data
        let first = try grayTIFF("b.tif")
        let profiled = try grayTIFF("c.tif", profile: p3)

        // The last cut ends inside the profile: strip and directory are whole.
        for (file, cut) in [(gif, nil), (first, nil), (profiled, 200 as Int?)] {
            _ = try ImageProbe().probe(file)
            let full = try Data(contentsOf: file)
            try full.prefix(cut.map { full.count - $0 } ?? full.count * 95 / 100).write(to: file)
            #expect(throws: ImageProbeError.self, "\(file.lastPathComponent)") { try ImageProbe().probe(file) }
        }
    }

    // MARK: - trailing payload

    @Test("A JPEG with appended data is left untouched, zero padding does not count",
          arguments: [(Data("ftypmp42 motion video".utf8), false), (Data(count: 64), true)])
    func trailingPayload(tail: Data, optimizes: Bool) async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("a.jpg")
        let dest = try #require(CGImageDestinationCreateWithURL(input as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try makeImage(), [
            kCGImageDestinationLossyCompressionQuality: 0.97,
            kCGImageDestinationEmbedThumbnail: true,      // has its own end marker inside APP1
        ] as CFDictionary)
        try #require(CGImageDestinationFinalize(dest))
        let before = try Data(contentsOf: input) + tail
        try before.write(to: input)

        let outcome = try await ImageOptimizer(context: context()).optimize(
            input: input, destination: .overwrite, settings: OptimizeSettings(targetScore: 70))

        #expect(outcome.didImprove == optimizes)
        #expect((try Data(contentsOf: input) == before) == !optimizes)
    }

    // MARK: - parallel jobs and folder output

    @Test("Parallel format changes sharing one stem all survive")
    func writerParallel() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let jobs = 8
        var lost = 0
        for round in 0..<50 {
            let sub = dir.appendingPathComponent("r\(round)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            for i in 0..<jobs {
                try Data("original".utf8).write(to: sub.appendingPathComponent("photo.e\(i)"))
                try Data("result \(i)".utf8).write(to: sub.appendingPathComponent("t\(i).tmp"))
            }
            // All threads leave the gate together, so they race for the same free name.
            let gate = NSCondition(), done = DispatchGroup()
            nonisolated(unsafe) var waiting = 0
            for i in 0..<jobs {
                done.enter()
                Thread.detachNewThread {
                    gate.lock()
                    waiting += 1
                    if waiting == jobs { gate.broadcast() }
                    while waiting < jobs { gate.wait() }
                    gate.unlock()
                    _ = try? OutputWriter().write(
                        optimizedTemp: sub.appendingPathComponent("t\(i).tmp"),
                        original: sub.appendingPathComponent("photo.e\(i)"),
                        outputExtension: "jpg", destination: .overwrite)
                    done.leave()
                }
            }
            done.wait()
            let results = try FileManager.default.contentsOfDirectory(atPath: sub.path)
                .filter { $0.hasSuffix(".jpg") }
                .map { try String(contentsOf: sub.appendingPathComponent($0), encoding: .utf8) }
            lost += jobs - Set(results).count
        }
        #expect(lost == 0)
    }

    @Test("Without exclusive rename, one of many callers gets the name and keeps its content")
    func claimExclusive() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let jobs = 8
        var wrong = 0
        for round in 0..<50 {
            let dest = dir.appendingPathComponent("r\(round).avif")
            let temps = (0..<jobs).map { dir.appendingPathComponent("r\(round)-\($0).tmp") }
            for (i, temp) in temps.enumerated() { try Data("result \(i)".utf8).write(to: temp) }
            // All threads leave the gate together, so they race for the same name.
            let gate = NSCondition(), lock = NSLock(), done = DispatchGroup()
            nonisolated(unsafe) var waiting = 0
            nonisolated(unsafe) var winners: [Int] = []
            nonisolated(unsafe) var refused = 0
            for i in 0..<jobs {
                done.enter()
                Thread.detachNewThread {
                    gate.lock()
                    waiting += 1
                    if waiting == jobs { gate.broadcast() }
                    while waiting < jobs { gate.wait() }
                    gate.unlock()
                    let claimed = try? OutputWriter().claimAndRename(temps[i], to: dest)
                    lock.withLock {
                        if claimed == true { winners.append(i) }
                        if claimed == false { refused += 1 }
                    }
                    done.leave()
                }
            }
            done.wait()
            let content = try String(contentsOf: dest, encoding: .utf8)
            if winners.count != 1 || refused != jobs - 1 || content != "result \(winners.first ?? -1)" { wrong += 1 }
        }
        #expect(wrong == 0)
    }

    @Test("Folder output never replaces a file with the same name")
    func folderCollision() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appendingPathComponent("out")
        var results: [URL] = []
        for source in ["a", "b", "out"] {                  // the last one lives in the output folder
            let sub = dir.appendingPathComponent(source)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let original = sub.appendingPathComponent("IMG_1.jpg")
            if source != "out" { try Data("original".utf8).write(to: original) }
            let temp = dir.appendingPathComponent("t.tmp")
            try Data("from \(source)".utf8).write(to: temp)
            results.append(try OutputWriter().write(
                optimizedTemp: temp, original: source == "out" ? results[0] : original,
                outputExtension: "jpg", destination: .folder(out)))
        }

        #expect(try results.map { try String(contentsOf: $0, encoding: .utf8) } == ["from a", "from b", "from out"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).count == 3)
    }

    // MARK: - raw container access

    /// TIFF block of the Exif APP1 segment, walking the header segments by length.
    private func jpegExif(_ url: URL) throws -> [UInt8]? {
        let b = [UInt8](try Data(contentsOf: url))
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF, b[i + 1] != 0xDA {
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if b[i + 1] == 0xE1, Array(b[(i + 4)..<(i + 10)]) == Array("Exif\0\0".utf8) {
                return Array(b[(i + 10)..<(i + 2 + length)])
            }
            i += 2 + length
        }
        return nil
    }

    /// Tag to inline value of a TIFF block's first directory.
    private func ifd0(_ t: [UInt8]) -> [Int: Int] {
        let little = t.first == 0x49
        func number(_ at: Int, _ size: Int) -> Int {
            let bytes = Array(t[at..<(at + size)])
            return (little ? bytes.reversed() : bytes).reduce(0) { $0 << 8 | Int($1) }
        }
        let start = number(4, 4)
        var tags: [Int: Int] = [:]
        for n in 0..<number(start, 2) {
            let entry = start + 2 + n * 12
            tags[number(entry, 2)] = number(entry + 8, number(entry + 2, 2) == 3 ? 2 : 4)
        }
        return tags
    }
}
