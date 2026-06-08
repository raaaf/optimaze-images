import Foundation
import Testing
@testable import OptimizerCore

@Suite("Phase 1: probe, output, optimizer")
struct Phase1Tests {

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func stubEngines(_ names: [String]) throws -> EngineLocator {
        let dir = try tempDir()
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return EngineLocator(searchPaths: [dir])
    }

    @Test("oxipng adapter builds expected lossless args and only accepts PNG")
    func oxipngAdapter() async throws {
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["oxipng"]))
        let adapter = OxipngAdapter()
        #expect(adapter.canEncode(from: .png, hasAlpha: true))
        #expect(!adapter.canEncode(from: .jpeg, hasAlpha: false))

        try await adapter.encode(
            input: URL(fileURLWithPath: "/tmp/a.png"), quality: nil,
            output: URL(fileURLWithPath: "/tmp/b.png"), context: ctx
        )
        let inv = try #require(fake.lastInvocation)
        #expect(inv.arguments.contains("max"))
        #expect(inv.arguments.contains("--threads"))
        #expect(inv.arguments.contains("/tmp/b.png"))
    }

    @Test("OutputWriter suffix copy lands next to original")
    func outputWriterSuffix() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.jpg")
        let temp = dir.appendingPathComponent("temp-out.jpg")
        try Data(repeating: 1, count: 10).write(to: original)
        try Data(repeating: 2, count: 5).write(to: temp)

        let writer = OutputWriter()
        let final = try writer.write(
            optimizedTemp: temp, original: original,
            outputExtension: "jpg", destination: .suffix("min")
        )
        #expect(final.lastPathComponent == "photo.min.jpg")
        #expect(FileManager.default.fileExists(atPath: final.path))
        #expect(FileManager.default.fileExists(atPath: original.path)) // original untouched
    }

    @Test("OutputWriter overwrite replaces original atomically")
    func outputWriterOverwrite() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.jpg")
        let temp = dir.appendingPathComponent("temp-out.jpg")
        try Data(repeating: 1, count: 10).write(to: original)
        try Data(repeating: 2, count: 5).write(to: temp)

        let writer = OutputWriter()
        let final = try writer.write(
            optimizedTemp: temp, original: original,
            outputExtension: "jpg", destination: .overwrite
        )
        #expect(final.path == original.path)
        let size = try FileManager.default.attributesOfItem(atPath: final.path)[.size] as? Int
        #expect(size == 5) // now holds the optimized bytes
    }
}
