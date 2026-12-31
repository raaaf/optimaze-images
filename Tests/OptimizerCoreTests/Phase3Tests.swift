import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 3: cross-format adapters")
struct Phase3Tests {

    @Test("WebP/AVIF/JXL adapters target the right binary with a quality arg")
    func adapterArgs() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("in.png")
        try writeGraphicPNG(at: png, size: 48)

        for (adapter, binary): (EncoderAdapter, String) in [
            (WebpAdapter(), "cwebp"), (AvifAdapter(), "avifenc"), (JxlAdapter(), "cjxl"),
        ] {
            let fake = FakeProcessRunner()
            let ctx = EncodeContext(runner: fake, engines: try stubEngines([binary]))
            try await adapter.encode(input: png, quality: 80,
                                     output: dir.appendingPathComponent("out.\(adapter.outputFormat.defaultExtension)"),
                                     context: ctx)
            let inv = try #require(fake.lastInvocation)
            #expect(inv.executable.lastPathComponent == binary)
            #expect(inv.arguments.contains("80"))   // quality forwarded
        }
    }

    @Test("Cross-format adapters reject a nil quality")
    func crossFormatNeedsQuality() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("in.png")
        try writeGraphicPNG(at: png, size: 48)
        let ctx = EncodeContext(runner: FakeProcessRunner(), engines: try stubEngines(["cwebp"]))
        await #expect(throws: EncoderError.self) {
            try await WebpAdapter().encode(input: png, quality: nil,
                                           output: dir.appendingPathComponent("o.webp"), context: ctx)
        }
    }
}
