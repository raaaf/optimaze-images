import Foundation
import Testing
@testable import OptimizerCore

@Suite("Audit fixes")
struct AuditFixTests {

    @Test("Suffix is sanitized against path traversal")
    func suffixSanitization() {
        #expect(OutputWriter.sanitizeSuffix("min") == "min")
        #expect(OutputWriter.sanitizeSuffix("../../evil") == "evil")
        #expect(OutputWriter.sanitizeSuffix("a/b") == "ab")
        #expect(OutputWriter.sanitizeSuffix("..") == "min")     // empty after strip -> default
        #expect(OutputWriter.sanitizeSuffix("") == "min")
    }

    @Test("OutputWriter suffix with malicious value stays in the original directory")
    func suffixStaysInDir() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("photo.jpg")
        let temp = dir.appendingPathComponent("t.jpg")
        try Data([1, 2, 3]).write(to: original)
        try Data([9]).write(to: temp)

        let final = try OutputWriter().write(
            optimizedTemp: temp, original: original,
            outputExtension: "jpg", destination: .suffix("../../etc/evil"))
        #expect(final.deletingLastPathComponent().path == dir.path) // never escaped the directory
    }

    @Test("parseScore rejects values above the SSIMULACRA2 range")
    func parseScoreRange() {
        #expect(MetricService.parseScore("Score: 91.2") == 91.2)
        #expect(MetricService.parseScore("downloaded 12345 files\nScore: 88.0") == 88.0)
        // A stray huge number must not be accepted as a score.
        #expect(MetricService.parseScore("processed 999999 bytes") == nil)
    }

    @Test("parseScore prefers the labelled Score line over other numbers")
    func parseScorePrefersLabel() {
        #expect(MetricService.parseScore("iteration 3\nScore: 77.5\n") == 77.5)
    }
}
