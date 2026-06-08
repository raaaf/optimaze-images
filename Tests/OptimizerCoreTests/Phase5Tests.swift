import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

@Suite("Phase 5: SVG + decode-only formats")
struct Phase5Tests {

    private var enginesBin: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Engines/bin", isDirectory: true)
    }
    private func locator() -> EngineLocator { EngineLocator(searchPaths: [enginesBin]) }
    private func has(_ names: String...) -> Bool {
        let loc = locator(); return names.allSatisfy { loc.url(for: $0) != nil }
    }
    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func stub(_ names: [String]) throws -> EngineLocator {
        let dir = try tempDir()
        for n in names {
            let u = dir.appendingPathComponent(n)
            try Data("#!/bin/sh\n".utf8).write(to: u)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        }
        return EngineLocator(searchPaths: [dir])
    }

    @Test("SvgAdapter calls oxvg optimise with input and output")
    func svgAdapterArgs() async throws {
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stub(["oxvg"]))
        try await SvgAdapter().encode(input: URL(fileURLWithPath: "/tmp/a.svg"), quality: nil,
                                      output: URL(fileURLWithPath: "/tmp/b.svg"), context: ctx)
        let inv = try #require(fake.lastInvocation)
        #expect(inv.executable.lastPathComponent == "oxvg")
        #expect(inv.arguments.first == "optimise")
        #expect(inv.arguments.contains("/tmp/b.svg"))
    }

    @Test("End-to-end: SVG is minified and stays valid")
    func svgEndToEnd() async throws {
        try #require(has("oxvg"), "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let svg = dir.appendingPathComponent("logo.svg")
        let verbose = "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\"><!-- a comment --><rect x=\"10.0000\" y=\"10.0\" width=\"80\" height=\"80\" fill=\"#ff0000\"/></svg>"
        try Data(verbose.utf8).write(to: svg)
        let originalBytes = try svg.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        let optimizer = ImageOptimizer(context: EncodeContext(runner: SystemProcessRunner(), engines: locator()))
        let outcome = try await optimizer.optimize(input: svg, destination: .suffix("min"))
        #expect(outcome.didImprove)
        #expect(outcome.optimizedBytes < originalBytes)
        let out = try #require(outcome.outputURL)
        let content = try String(contentsOf: out, encoding: .utf8)
        #expect(content.contains("<svg"))   // still a valid SVG
    }

    @Test("SVG never overwrites the original, even when overwrite is requested")
    func svgNeverOverwrites() async throws {
        try #require(has("oxvg"), "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let svg = dir.appendingPathComponent("logo.svg")
        let verbose = "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"100\"><!-- keep --><rect x=\"10.0000\" y=\"10.0\" width=\"80\" height=\"80\" fill=\"#ff0000\"/></svg>"
        try Data(verbose.utf8).write(to: svg)
        let originalContent = try Data(contentsOf: svg)

        let optimizer = ImageOptimizer(context: EncodeContext(runner: SystemProcessRunner(), engines: locator()))
        let outcome = try await optimizer.optimize(input: svg, destination: .overwrite)

        // Original is byte-for-byte intact; the result went to a sibling copy.
        #expect(try Data(contentsOf: svg) == originalContent)
        if outcome.didImprove {
            let out = try #require(outcome.outputURL)
            #expect(out.path != svg.path)
            #expect(out.lastPathComponent.contains(".min."))
        }
    }

    @Test("HEIC input is re-encoded to a modern format, decodable and not larger")
    func heicReencode() async throws {
        try #require(has("avifenc", "cjxl", "cwebp", "ssimulacra2_rs"), "run scripts/fetch-binaries.sh")
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let heic = dir.appendingPathComponent("photo.heic")
        try makeHEIC(at: heic)
        guard FileManager.default.fileExists(atPath: heic.path) else {
            return  // platform cannot encode HEIC; skip
        }
        let originalBytes = try heic.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

        let optimizer = ImageOptimizer(context: EncodeContext(runner: SystemProcessRunner(), engines: locator()))
        let outcome = try await optimizer.optimize(
            input: heic, destination: .suffix("min"),
            settings: OptimizeSettings(targetScore: 90))

        if outcome.didImprove {
            let out = try #require(outcome.outputURL)
            let p = try ImageProbe().probe(out)
            #expect(p.width == 256 && p.height == 256)
            #expect(outcome.optimizedBytes <= originalBytes)
        }
    }

    private func makeHEIC(at url: URL, size: Int = 256) throws {
        let bpr = size * 4
        var px = [UInt8](repeating: 0, count: bpr * size)
        for y in 0..<size {
            for x in 0..<size {
                let o = y * bpr + x * 4
                px[o] = UInt8(x % 256); px[o + 1] = UInt8(y % 256)
                px[o + 2] = UInt8((x + y) % 256); px[o + 3] = 255
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: bpr, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let cg = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.heic" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, cg, nil)
        _ = CGImageDestinationFinalize(dest)
    }
}
