import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 3 integration: maximal mode (format change)")
struct Phase3IntegrationTests {

    @Test("Maximal mode on a photo produces a smaller, decodable result")
    func maximalPhoto() async throws {
        try #require(has("cjpeg", "jpegtran", "avifenc", "cjxl", "ssimulacra2_rs"),
                     "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpg = dir.appendingPathComponent("photo.jpg")
        try makePhotoJPEG(at: jpg)
        let originalBytes = try jpg.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        let context = EncodeContext(runner: SystemProcessRunner(), engines: locator())
        let optimizer = ImageOptimizer(context: context)
        let outcome = try await optimizer.optimize(
            input: jpg, destination: .suffix("min"),
            settings: OptimizeSettings(targetScore: 90, mode: .maximal)
        )

        #expect(outcome.didImprove)
        #expect(outcome.optimizedBytes < originalBytes)
        let out = try #require(outcome.outputURL)
        // The result is decodable and keeps dimensions (validated).
        let p = try ImageProbe().probe(out)
        #expect(p.width == 320 && p.height == 320)
        // Winner is one of the competing encoders.
        let allowed: Set<EncoderID> = [.mozjpeg, .jpegtran, .avifenc, .cjxl, .cwebp]
        #expect(allowed.contains(try #require(outcome.usedEncoder)))
    }
}
