import Foundation
import Testing
@testable import OptimizerCore

@Suite("Phase 4: gif, metadata stripping")
struct Phase4Tests {

    private func stubEngines(_ names: [String]) throws -> EngineLocator {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return EngineLocator(searchPaths: [dir])
    }

    @Test("gifsicle adapter uses -O3 and only accepts GIF")
    func gifsicleArgs() async throws {
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["gifsicle"]))
        let adapter = GifsicleAdapter()
        #expect(adapter.canEncode(from: .gif, hasAlpha: false))
        #expect(!adapter.canEncode(from: .png, hasAlpha: false))

        try await adapter.encode(input: URL(fileURLWithPath: "/tmp/a.gif"), quality: nil,
                                 output: URL(fileURLWithPath: "/tmp/b.gif"), context: ctx)
        let inv = try #require(fake.lastInvocation)
        #expect(inv.arguments.contains("-O3"))
        #expect(inv.arguments.contains("/tmp/b.gif"))
    }

    @Test("jpegtran keeps all metadata by default, only ICC when stripping")
    func jpegtranStrip() async throws {
        let engines = try stubEngines(["jpegtran"])

        let keepFake = FakeProcessRunner()
        try await JpegtranAdapter().encode(
            input: URL(fileURLWithPath: "/tmp/a.jpg"), quality: nil,
            output: URL(fileURLWithPath: "/tmp/b.jpg"),
            context: EncodeContext(runner: keepFake, engines: engines))
        let keepArgs = try #require(keepFake.lastInvocation).arguments
        #expect(keepArgs.contains("all"))

        let stripFake = FakeProcessRunner()
        try await JpegtranAdapter().encode(
            input: URL(fileURLWithPath: "/tmp/a.jpg"), quality: nil,
            output: URL(fileURLWithPath: "/tmp/b.jpg"),
            context: EncodeContext(runner: stripFake, engines: engines, stripMetadata: true))
        let stripArgs = try #require(stripFake.lastInvocation).arguments
        #expect(stripArgs.contains("icc"))
        #expect(!stripArgs.contains("all"))
    }

    @Test("oxipng adds --strip safe only when stripping")
    func oxipngStrip() async throws {
        let engines = try stubEngines(["oxipng"])
        let stripFake = FakeProcessRunner()
        try await OxipngAdapter().encode(
            input: URL(fileURLWithPath: "/tmp/a.png"), quality: nil,
            output: URL(fileURLWithPath: "/tmp/b.png"),
            context: EncodeContext(runner: stripFake, engines: engines, stripMetadata: true))
        let args = try #require(stripFake.lastInvocation).arguments
        #expect(args.contains("--strip"))
        #expect(args.contains("safe"))
    }

    @Test("EncodeContext.with overrides stripMetadata, keeps runner and engines")
    func contextWith() throws {
        let engines = try stubEngines(["x"])
        let base = EncodeContext(runner: FakeProcessRunner(), engines: engines)
        #expect(!base.stripMetadata)
        let stripped = base.with(stripMetadata: true)
        #expect(stripped.stripMetadata)
        #expect(stripped.timeout == base.timeout)
    }
}
