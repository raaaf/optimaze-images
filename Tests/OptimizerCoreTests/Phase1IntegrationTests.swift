import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 1 integration, real binaries")
struct Phase1IntegrationTests {

    @Test("ImageProbe reads PNG dimensions, alpha and format")
    func probePNG() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("g.png")
        try writePNG(at: png, size: 128, transparent: true)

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
        try writePNG(at: png, size: 128, transparent: true)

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
