import Foundation
import Testing
@testable import OptimizerCore

@Suite("Core, no real binaries")
struct CoreTests {

    /// Creates a temp dir with executable stub files for the given engine names, so
    /// `EngineLocator.require` resolves them without needing the real binaries.
    private func stubEngines(_ names: [String]) throws -> EngineLocator {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return EngineLocator(searchPaths: [dir])
    }

    @Test("MetricService parses a bare float score")
    func parseBareScore() {
        #expect(MetricService.parseScore("87.45\n") == 87.45)
    }

    @Test("MetricService parses a labelled score and takes the last float")
    func parseLabelledScore() {
        #expect(MetricService.parseScore("computing...\nScore: 91.2\n") == 91.2)
    }

    @Test("MetricService rejects output with no number")
    func parseNoNumber() {
        #expect(MetricService.parseScore("error: file not found") == nil)
    }

    @Test("jpegtran adapter builds the expected lossless arguments")
    func jpegtranArgs() async throws {
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["jpegtran"]))
        let adapter = JpegtranAdapter()
        let input = URL(fileURLWithPath: "/tmp/in put.jpg")   // space on purpose
        let output = URL(fileURLWithPath: "/tmp/out.jpg")

        try await adapter.encode(input: input, quality: nil, output: output, context: ctx)

        let inv = try #require(fake.lastInvocation)
        #expect(inv.executable.lastPathComponent == "jpegtran")
        #expect(inv.arguments.contains("-optimize"))
        #expect(inv.arguments.contains("-progressive"))
        // Filename with a space survives as a single argument (no shell, no injection).
        #expect(inv.arguments.contains("/tmp/in put.jpg"))
        #expect(inv.arguments.contains("/tmp/out.jpg"))
    }

    @Test("jpegtran adapter rejects a quality parameter")
    func jpegtranRejectsQuality() async throws {
        let fake = FakeProcessRunner()
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["jpegtran"]))
        let adapter = JpegtranAdapter()
        await #expect(throws: EncoderError.self) {
            try await adapter.encode(
                input: URL(fileURLWithPath: "/tmp/a.jpg"),
                quality: 80,
                output: URL(fileURLWithPath: "/tmp/b.jpg"),
                context: ctx
            )
        }
    }

    @Test("jpegtran adapter only accepts JPEG input")
    func jpegtranAcceptance() {
        let adapter = JpegtranAdapter()
        #expect(adapter.canEncode(from: .jpeg, hasAlpha: false))
        #expect(!adapter.canEncode(from: .png, hasAlpha: false))
    }

    @Test("ImageFormat detection from extension")
    func formatDetection() {
        #expect(ImageFormat.from(pathExtension: "JPG") == .jpeg)
        #expect(ImageFormat.from(pathExtension: "png") == .png)
        #expect(ImageFormat.from(pathExtension: "xyz") == nil)
    }

    @Test("Optimizer keeps original when encoder output is not smaller")
    func optimizerNeverWorsens() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let input = tmp.appendingPathComponent("in.jpg")
        let output = tmp.appendingPathComponent("out.jpg")
        // Original is small; fake "encoder" will write a bigger file.
        try Data(repeating: 0, count: 100).write(to: input)

        let fake = FakeProcessRunner { _, args in
            // Mimic the encoder writing to the -outfile path with a LARGER file.
            if let i = args.firstIndex(of: "-outfile"), i + 1 < args.count {
                let outPath = args[i + 1]
                try? Data(repeating: 1, count: 500).write(to: URL(fileURLWithPath: outPath))
            }
            return ProcessResult(exitCode: 0, stdout: Data(), stderr: Data())
        }
        let ctx = EncodeContext(runner: fake, engines: try stubEngines(["jpegtran"]))
        let optimizer = LosslessOptimizer(adapter: JpegtranAdapter(), context: ctx)

        let result = try await optimizer.optimize(input: input, output: output)
        #expect(result.didImprove == false)
        #expect(result.optimizedBytes == 100)
        #expect(!FileManager.default.fileExists(atPath: output.path)) // bigger output discarded
    }
}
