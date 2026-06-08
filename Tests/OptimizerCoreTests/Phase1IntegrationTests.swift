import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 1 integration, real binaries")
struct Phase1IntegrationTests {

    private var enginesBin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Engines/bin", isDirectory: true)
    }
    private func locator() -> EngineLocator { EngineLocator(searchPaths: [enginesBin]) }
    private func has(_ names: String...) -> Bool {
        let loc = locator(); return names.allSatisfy { loc.url(for: $0) != nil }
    }

    /// Writes a PNG with an alpha channel and some structure.
    private func makePNG(at url: URL, size: Int = 128) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }
        for y in 0..<size {
            for x in 0..<size {
                // Real transparency on the left edge so oxipng must keep the alpha channel.
                ctx.setFillColor(CGColor(
                    red: Double(x) / Double(size), green: Double(y) / Double(size),
                    blue: 0.5, alpha: Double(x) / Double(size)))
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("ImageProbe reads PNG dimensions, alpha and format")
    func probePNG() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("g.png")
        try makePNG(at: png)

        let result = try ImageProbe().probe(png)
        #expect(result.format == .png)
        #expect(result.width == 128 && result.height == 128)
        #expect(result.hasAlpha)
        #expect(result.hasTransparency) // left edge is transparent
    }

    @Test("End-to-end: PNG optimized via oxipng, dimensions preserved, original kept (suffix)")
    func optimizePNGEndToEnd() async throws {
        try #require(has("oxipng"), "run scripts/fetch-binaries.sh")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("g.png")
        try makePNG(at: png)

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let optimizer = ImageOptimizer(context: context)
        let outcome = try await optimizer.optimize(input: png, destination: .suffix("min"))

        // Original is always preserved with the suffix destination.
        #expect(FileManager.default.fileExists(atPath: png.path))
        if outcome.didImprove {
            let out = try #require(outcome.outputURL)
            let p = try ImageProbe().probe(out)
            #expect(p.width == 128 && p.height == 128) // validated, no damage
            #expect(p.hasAlpha)                         // alpha preserved
            #expect(outcome.optimizedBytes < outcome.originalBytes)
        }
    }
}
