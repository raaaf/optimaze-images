import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 3: cross-format adapters")
struct Phase3Tests {

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func stubEngines(_ names: [String], in dir: URL) throws -> EngineLocator {
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return EngineLocator(searchPaths: [dir])
    }
    private func makePNG(at url: URL, size: Int = 48) throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        _ = CGImageDestinationFinalize(dest)
    }

    @Test("WebP/AVIF/JXL adapters target the right binary with a quality arg")
    func adapterArgs() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = dir.appendingPathComponent("in.png")
        try makePNG(at: png)

        for (adapter, binary): (EncoderAdapter, String) in [
            (WebpAdapter(), "cwebp"), (AvifAdapter(), "avifenc"), (JxlAdapter(), "cjxl"),
        ] {
            let fake = FakeProcessRunner()
            let ctx = EncodeContext(runner: fake, engines: try stubEngines([binary], in: try tempDir()))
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
        try makePNG(at: png)
        let ctx = EncodeContext(runner: FakeProcessRunner(), engines: try stubEngines(["cwebp"], in: try tempDir()))
        await #expect(throws: EncoderError.self) {
            try await WebpAdapter().encode(input: png, quality: nil,
                                           output: dir.appendingPathComponent("o.webp"), context: ctx)
        }
    }
}
