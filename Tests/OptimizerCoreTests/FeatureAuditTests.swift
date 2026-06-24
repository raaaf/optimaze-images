import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

/// Tests added by /feature-audit to close coverage gaps. Each test name carries the FEATURE_AUDIT.md
/// row `[id]` so results map back to the canonical feature table. All run without bundled binaries:
/// adapters use the fake runner + stub engines; image fixtures come from CoreGraphics/ImageIO.
@Suite("Feature audit: coverage gaps")
struct FeatureAuditTests {

    // MARK: - Fixtures

    /// Temp directory, removed by the caller's `defer`.
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Executable stubs so `EngineLocator.require` resolves a name without the real binary.
    private func stubEngines(_ names: [String]) throws -> EngineLocator {
        let dir = try tempDir()
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return EngineLocator(searchPaths: [dir])
    }

    /// Writes an RGBA PNG. `transparent` puts real transparency on the left edge; otherwise fully opaque.
    private func writePNG(at url: URL, size: Int = 64, transparent: Bool) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<size {
            for x in 0..<size {
                let a = transparent ? Double(x) / Double(size) : 1.0
                ctx.setFillColor(CGColor(red: Double(x) / Double(size), green: Double(y) / Double(size), blue: 0.5, alpha: a))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    /// Writes a single-color (graphic) PNG: few distinct colors.
    private func writeGraphicPNG(at url: URL, size: Int = 64) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    /// Writes an opaque JPEG (no alpha channel).
    private func writeJPEG(at url: URL, size: Int = 64) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for y in 0..<size {
            for x in 0..<size {
                ctx.setFillColor(CGColor(red: Double(x) / Double(size), green: Double(y) / Double(size), blue: 0.5, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    // MARK: - probe

    @Test("[probe-transparency] present-but-opaque alpha is not reported as transparency")
    func probeOpaqueAlpha() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("opaque.png")
        try writePNG(at: png, transparent: false)
        let r = try ImageProbe().probe(png)
        #expect(r.format == .png)
        // No pixel is below the opacity threshold, so dropping this alpha channel would be lossless.
        #expect(r.hasTransparency == false)
    }

    @Test("[probe-classify] a flat single-color image is classified as graphic, a busy gradient as photo")
    func probeClassify() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let graphic = dir.appendingPathComponent("flat.png")
        let photo = dir.appendingPathComponent("busy.png")
        try writeGraphicPNG(at: graphic)
        try writePNG(at: photo, size: 64, transparent: false)   // per-pixel gradient => many colors
        #expect(try ImageProbe().probe(graphic).imageClass == .graphic)
        #expect(try ImageProbe().probe(photo).imageClass == .photo)
    }

    @Test("[probe-special-handling] animated, CMYK and >8-bit inputs are flagged for special handling")
    func probeSpecialHandling() {
        func result(animated: Bool = false, color: ColorModel = .rgb, depth: Int = 8) -> ImageProbeResult {
            ImageProbeResult(format: .png, width: 1, height: 1, hasAlpha: false, hasTransparency: false,
                             bitDepth: depth, colorModel: color, frameCount: animated ? 2 : 1,
                             isAnimated: animated, imageClass: .photo)
        }
        #expect(result(animated: true).needsSpecialHandling)
        #expect(result(color: .cmyk).needsSpecialHandling)
        #expect(result(depth: 16).needsSpecialHandling)
        #expect(result().needsSpecialHandling == false)
    }

    // MARK: - format

    @Test("[format-default-ext] every format has a sensible default extension that round-trips")
    func formatDefaultExtension() {
        #expect(ImageFormat.jpeg.defaultExtension == "jpg")
        #expect(ImageFormat.png.defaultExtension == "png")
        for f in ImageFormat.allCases {
            // The default extension must map back to the same (or a same-family) format.
            #expect(ImageFormat.from(pathExtension: f.defaultExtension) == f)
        }
        // Common aliases also resolve.
        #expect(ImageFormat.from(pathExtension: "jpeg") == .jpeg)
        #expect(ImageFormat.from(pathExtension: "tif") == .tiff)
        #expect(ImageFormat.from(pathExtension: "heif") == .heic)
    }

    // MARK: - adapters

    @Test("[adapter-mozjpeg] cjpeg gets quality/optimize/progressive args, 4:4:4 on keepFullChroma, and rejects nil quality and alpha")
    func mozjpegAdapter() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("in.png")
        try writePNG(at: input, transparent: false)

        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["cjpeg"]))
        let adapter = MozjpegAdapter(keepFullChroma: true)
        try await adapter.encode(input: input, quality: 80, output: dir.appendingPathComponent("o.jpg"), context: ctx)

        let inv = try #require(fake.lastInvocation)
        #expect(inv.executable.lastPathComponent == "cjpeg")
        #expect(inv.arguments.contains("-quality"))
        #expect(inv.arguments.contains("80"))
        #expect(inv.arguments.contains("-optimize"))
        #expect(inv.arguments.contains("-progressive"))
        #expect(inv.arguments.contains("1x1"))   // 4:4:4 full chroma

        // JPEG has no alpha: never selected for images carrying real transparency.
        #expect(adapter.canEncode(from: .png, hasAlpha: false))
        #expect(!adapter.canEncode(from: .png, hasAlpha: true))

        await #expect(throws: EncoderError.self) {
            try await adapter.encode(input: input, quality: nil, output: dir.appendingPathComponent("x.jpg"), context: ctx)
        }
    }

    @Test("[adapter-pngquant] pngquant gets a 0-Q quality ceiling and only accepts PNG")
    func pngquantAdapter() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["pngquant"]))
        let adapter = PngquantAdapter()
        try await adapter.encode(input: dir.appendingPathComponent("in.png"), quality: 70,
                                 output: dir.appendingPathComponent("o.png"), context: ctx)

        let inv = try #require(fake.lastInvocation)
        #expect(inv.executable.lastPathComponent == "pngquant")
        #expect(inv.arguments.contains("--quality=0-70"))
        #expect(adapter.canEncode(from: .png, hasAlpha: true))
        #expect(!adapter.canEncode(from: .jpeg, hasAlpha: false))
    }

    // MARK: - output writer

    @Test("[output-folder] folder destination writes into the folder keeping the original's name")
    func outputFolder() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.jpeg")
        try Data("orig".utf8).write(to: original)
        let temp = dir.appendingPathComponent("temp-out.jpg")
        try Data("optimized".utf8).write(to: temp)
        let outFolder = dir.appendingPathComponent("optimized-out", isDirectory: true)

        let result = try OutputWriter().write(optimizedTemp: temp, original: original,
                                              outputExtension: "jpg", destination: .folder(outFolder))
        #expect(result.deletingLastPathComponent().lastPathComponent == "optimized-out")
        #expect(result.lastPathComponent == "photo.jpg")
        #expect(FileManager.default.fileExists(atPath: result.path))
        #expect(FileManager.default.fileExists(atPath: original.path))   // original untouched
    }

    // MARK: - validator

    @Test("[validate-guards] validation rejects unreadable output, a dimension change, and alpha loss")
    func validateGuards() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }

        // Unreadable: bytes that are not a decodable image.
        let garbage = dir.appendingPathComponent("garbage.png")
        try Data("not an image".utf8).write(to: garbage)
        let original = ImageProbeResult(format: .png, width: 64, height: 64, hasAlpha: true, hasTransparency: true,
                                        bitDepth: 8, colorModel: .rgb, frameCount: 1, isAnimated: false, imageClass: .photo)
        #expect(throws: ValidationError.self) { try Validator().validate(original: original, output: garbage) }

        // Dimension change: original 128x128 vs a 64x64 output.
        let smaller = dir.appendingPathComponent("small.png")
        try writePNG(at: smaller, size: 64, transparent: false)
        let big = ImageProbeResult(format: .png, width: 128, height: 128, hasAlpha: false, hasTransparency: false,
                                   bitDepth: 8, colorModel: .rgb, frameCount: 1, isAnimated: false, imageClass: .photo)
        #expect(throws: ValidationError.self) { try Validator().validate(original: big, output: smaller) }

        // Alpha loss: original carries real transparency, output is an opaque JPEG of the same size.
        let opaque = dir.appendingPathComponent("opaque.jpg")
        try writeJPEG(at: opaque, size: 64)
        let transparent = ImageProbeResult(format: .png, width: 64, height: 64, hasAlpha: true, hasTransparency: true,
                                           bitDepth: 8, colorModel: .rgb, frameCount: 1, isAnimated: false, imageClass: .photo)
        #expect(throws: ValidationError.self) { try Validator().validate(original: transparent, output: opaque) }

        // A faithful copy (same dims, alpha kept) passes.
        let good = dir.appendingPathComponent("good.png")
        try writePNG(at: good, size: 64, transparent: true)
        let goodOriginal = ImageProbeResult(format: .png, width: 64, height: 64, hasAlpha: true, hasTransparency: true,
                                            bitDepth: 8, colorModel: .rgb, frameCount: 1, isAnimated: false, imageClass: .photo)
        try Validator().validate(original: goodOriginal, output: good)
    }

    // MARK: - engine locator

    @Test("[engine-locator] locator resolves an executable on the search path and require throws when missing")
    func engineLocator() throws {
        let loc = try stubEngines(["jpegtran"])
        #expect(loc.url(for: "jpegtran") != nil)
        #expect(loc.url(for: "does-not-exist") == nil)
        #expect(throws: EngineLocatorError.self) { _ = try loc.require("does-not-exist") }
        #expect(try loc.require("jpegtran").lastPathComponent == "jpegtran")
    }

    // MARK: - decoder

    @Test("[decode-srgb-png] decodeToSRGBPNG produces a decodable PNG with the source dimensions")
    func decodeSRGBPNG() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = dir.appendingPathComponent("in.jpg")
        try writeJPEG(at: jpeg, size: 48)
        let out = dir.appendingPathComponent("out.png")
        try ImageDecoder().decodeToSRGBPNG(jpeg, output: out)

        let p = try ImageProbe().probe(out)
        #expect(p.format == .png)
        #expect(p.width == 48 && p.height == 48)
    }

    // MARK: - app-logic mappings (extracted into core)

    @Test("[app-quality-preset] quality level maps to the right SSIMULACRA2 target and carries mode/strip")
    func qualityPreset() {
        #expect(OptimizeSettings.preset(.highest).targetScore == nil)
        #expect(OptimizeSettings.preset(.recommended).targetScore == 90)
        #expect(OptimizeSettings.preset(.smallest).targetScore == 78)
        let s = OptimizeSettings.preset(.recommended, mode: .maximal, stripMetadata: true)
        #expect(s.mode == .maximal)
        #expect(s.stripMetadata)
    }

    @Test("[app-output-destination] output mode resolves to a destination with safe fallbacks")
    func outputDestinationResolve() {
        #expect(OutputDestination.resolve(mode: .overwrite, suffix: "min", folderPath: "") == .overwrite)
        #expect(OutputDestination.resolve(mode: .suffix, suffix: "small", folderPath: "") == .suffix("small"))
        // Empty suffix falls back to "min".
        #expect(OutputDestination.resolve(mode: .suffix, suffix: "", folderPath: "") == .suffix("min"))
        // Folder mode with no folder chosen falls back to sibling copies.
        #expect(OutputDestination.resolve(mode: .folder, suffix: "min", folderPath: "") == .suffix("min"))
        #expect(OutputDestination.resolve(mode: .folder, suffix: "min", folderPath: "/tmp/out")
                == .folder(URL(fileURLWithPath: "/tmp/out")))
    }

    @Test("[app-supported-inputs] only known image extensions are accepted as input")
    func supportedInputs() {
        #expect(ImageFormat.isSupportedInput(URL(fileURLWithPath: "/a/photo.JPG")))
        #expect(ImageFormat.isSupportedInput(URL(fileURLWithPath: "/a/icon.svg")))
        #expect(ImageFormat.isSupportedInput(URL(fileURLWithPath: "/a/shot.heic")))
        #expect(!ImageFormat.isSupportedInput(URL(fileURLWithPath: "/a/notes.txt")))
        #expect(!ImageFormat.isSupportedInput(URL(fileURLWithPath: "/a/noext")))
    }

    @Test("[app-failure-classify] optimize errors are classified into user-facing kinds")
    func failureClassify() {
        #expect(classifyOptimizeFailure(OptimizerError.unsupportedFormat(.gif)) == .unsupportedFormat)
        #expect(classifyOptimizeFailure(ValidationError.alphaLost) == .unsafeResult)
        #expect(classifyOptimizeFailure(EncoderError.qualityTooLow(.pngquant)) == .encodeFailed)
        #expect(classifyOptimizeFailure(ProcessRunnerError.timedOut) == .timedOut)
        struct Other: Error {}
        #expect(classifyOptimizeFailure(Other()) == .unknown)
    }

    @Test("[concurrency-gate] the gate bounds concurrency and resumes waiters in FIFO order")
    func concurrencyGate() async {
        let gate = ConcurrencyGate(limit: 1)
        await gate.acquire()                 // gate is now full

        let order = Counter()
        // Start waiter 1, then give it time to suspend in acquire() before waiter 2 exists, so the
        // queue order is causally fixed (not a scheduling coin-flip).
        let w1 = Task { await gate.acquire(); await order.append(1) }
        try? await Task.sleep(for: .milliseconds(40))
        let w2 = Task { await gate.acquire(); await order.append(2) }
        try? await Task.sleep(for: .milliseconds(40))

        // Both are queued behind the held slot: nothing has run (the bound is enforced).
        #expect(await order.values.isEmpty)

        await gate.release()                 // hands the slot to the FIFO head (waiter 1)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(await order.values == [1])

        await gate.release()                 // then waiter 2
        _ = await (w1.value, w2.value)
        #expect(await order.values == [1, 2])
    }

    /// Async-safe ordered collector for the FIFO assertion.
    private actor Counter {
        private(set) var values: [Int] = []
        func append(_ v: Int) { values.append(v) }
    }

    // MARK: - folder-watch decision logic

    @Test("[watch-decision] only supported, non-.min direct children of the watched folder are accepted")
    func watchDecision() {
        let folder = "/Users/me/Pictures"
        func accepts(_ name: String, parent: String = "/Users/me/Pictures") -> Bool {
            WatchFilter.accepts(url: URL(fileURLWithPath: "\(parent)/\(name)"),
                                resolvedParentPath: parent, resolvedFolderPath: folder)
        }
        #expect(accepts("photo.jpg"))
        #expect(accepts("logo.PNG"))
        // Our own output is skipped, so watching never loops.
        #expect(!accepts("photo.min.jpg"))
        // Non-image is ignored.
        #expect(!accepts("notes.txt"))
        // A file in a subdirectory is not a direct child.
        #expect(!accepts("photo.jpg", parent: "/Users/me/Pictures/sub"))
    }

    @Test("[watch-file-key] the file key changes with path, mtime or size")
    func watchFileKey() {
        let base = WatchFilter.fileKey(path: "/a/b.jpg", mtime: 100, size: 2048)
        #expect(WatchFilter.fileKey(path: "/a/b.jpg", mtime: 100, size: 2048) == base) // stable
        #expect(WatchFilter.fileKey(path: "/a/c.jpg", mtime: 100, size: 2048) != base) // path
        #expect(WatchFilter.fileKey(path: "/a/b.jpg", mtime: 200, size: 2048) != base) // mtime
        #expect(WatchFilter.fileKey(path: "/a/b.jpg", mtime: 100, size: 4096) != base) // size
    }

    // MARK: - process runner

    @Test("[runner-timeout] a process exceeding its timeout is terminated and reported as timedOut")
    func runnerTimeout() async {
        let sh = URL(fileURLWithPath: "/bin/sh")
        let runner = SystemProcessRunner(libraryFallbackPaths: [])
        do {
            _ = try await runner.run(sh, arguments: ["-c", "sleep 5"], timeout: .milliseconds(300))
            Issue.record("expected the run to time out")
        } catch let error as ProcessRunnerError {
            guard case .timedOut = error else {
                Issue.record("expected .timedOut, got \(error)"); return
            }
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("[runner-dyld] the DYLD fallback path lists configured dirs first, then any existing value")
    func dyldMerge() {
        #expect(SystemProcessRunner.mergedFallbackPath([], existing: nil) == nil)
        #expect(SystemProcessRunner.mergedFallbackPath([], existing: "/x") == nil)   // no fallbacks -> untouched
        #expect(SystemProcessRunner.mergedFallbackPath(["/a", "/b"], existing: nil) == "/a:/b")
        #expect(SystemProcessRunner.mergedFallbackPath(["/a"], existing: "/x:/y") == "/a:/x:/y") // fallbacks first
    }

    @Test("[runner-timeout] a fast process returns its real exit code")
    func runnerFastExit() async throws {
        let sh = URL(fileURLWithPath: "/bin/sh")
        let runner = SystemProcessRunner(libraryFallbackPaths: [])
        let result = try await runner.run(sh, arguments: ["-c", "exit 3"], timeout: .seconds(5))
        #expect(result.exitCode == 3)
    }

    // MARK: - pngquant diagnostics

    @Test("[adapter-pngquant] exit code 99 maps to qualityTooLow, not a generic failure")
    func pngquantQualityTooLow() async throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let fake = FakeProcessRunner { _, _ in ProcessResult(exitCode: 99, stdout: Data(), stderr: Data()) }
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["pngquant"]))
        let adapter = PngquantAdapter()
        await #expect(throws: EncoderError.self) {
            try await adapter.encode(input: dir.appendingPathComponent("in.png"), quality: 50,
                                     output: dir.appendingPathComponent("o.png"), context: ctx)
        }
        // Specifically the qualityTooLow case.
        do {
            try await adapter.encode(input: dir.appendingPathComponent("in.png"), quality: 50,
                                     output: dir.appendingPathComponent("o.png"), context: ctx)
            Issue.record("expected qualityTooLow to be thrown")
        } catch EncoderError.qualityTooLow(let id) {
            #expect(id == .pngquant)
        }
    }
}
