import Foundation

/// Computes the SSIMULACRA2 perceptual quality score between a reference and a distorted image
/// via the `ssimulacra2_rs` binary. Higher is better: 100 = identical, ~90 = visually lossless,
/// ~70 = acceptable.
public struct MetricService: Sendable {
    let context: EncodeContext
    let decoder: ImageDecoder

    /// SSIMULACRA2 never exceeds 100; a small margin tolerates rounding in CLI output.
    private static let scoreUpperBound = 100.5

    public init(context: EncodeContext, decoder: ImageDecoder = ImageDecoder()) {
        self.context = context
        self.decoder = decoder
    }

    /// Decodes `reference` to an 8-bit sRGB PNG for reuse across many score calls (the reference is
    /// constant during a binary search, so it should be decoded once, not per iteration).
    public func decodeReference(_ reference: URL, into dir: URL) throws -> URL {
        let refPNG = dir.appendingPathComponent("ref-\(UUID().uuidString).png")
        try decoder.decodeToSRGBPNG(reference, output: refPNG)
        return refPNG
    }

    /// Both sides are decoded to 8-bit sRGB PNG before scoring. This normalizes color space (so the
    /// score is honest for non-sRGB inputs) and lets us score formats ssimulacra2_rs cannot decode
    /// directly (AVIF, JXL), since ImageIO handles those.
    public func score(reference: URL, distorted: URL) async throws -> Double {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let refPNG = try decodeReference(reference, into: dir)
        return try await score(referencePNG: refPNG, distorted: distorted)
    }

    /// Scores an already-decoded sRGB reference PNG against `distorted` (decoded here).
    /// `scratchDir` is reused across calls (e.g. the optimizer's job temp dir) to avoid creating and
    /// deleting a directory on every binary-search iteration.
    public func score(referencePNG: URL, distorted: URL, scratchDir: URL? = nil) async throws -> Double {
        let binary = try context.engines.require("ssimulacra2_rs")

        // Both sides must be decoded by the SAME pipeline (ImageIO -> sRGB PNG); the reference is
        // pre-decoded that way, so the distorted side is too. Passing a JPEG straight to
        // ssimulacra2_rs would use its own decoder and skew the score (decoder mismatch).
        let dir = scratchDir ?? FileManager.default.temporaryDirectory
        let distPNG = dir.appendingPathComponent("dist-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: distPNG) }
        try decoder.decodeToSRGBPNG(distorted, output: distPNG)

        let result = try await context.runner.run(
            binary,
            arguments: ["image", referencePNG.path, distPNG.path],
            timeout: context.timeout
        )
        guard result.exitCode == 0 else {
            throw MetricError.engineFailed(code: result.exitCode, stderr: result.stderrString)
        }
        let combined = result.stdoutString + "\n" + result.stderrString
        guard let value = Self.parseScore(combined) else {
            throw MetricError.unparseableOutput(combined)
        }
        return value
    }

    /// Extracts the score from `ssimulacra2_rs` output. Prefers the value after a `Score:` label
    /// (the CLI's format); otherwise falls back to the last float. Rejects values above 100, which
    /// SSIMULACRA2 never exceeds, so stray numbers in unexpected output cannot pass as a score.
    public static func parseScore(_ output: String) -> Double? {
        // Prefer an explicit "Score:" line.
        for line in output.split(whereSeparator: \.isNewline) {
            if let range = line.range(of: "Score:") {
                if let v = firstFloat(in: String(line[range.upperBound...])), v <= scoreUpperBound {
                    return v
                }
            }
        }
        // Fallback: last float anywhere, bounded to a plausible score.
        var last: Double?
        var current = ""
        func flush() {
            if let d = Double(current), current.contains(where: \.isNumber), d <= scoreUpperBound { last = d }
            current = ""
        }
        for ch in output {
            if ch.isNumber || ch == "." || ch == "-" { current.append(ch) }
            else { flush() }
        }
        flush()
        return last
    }

    private static func firstFloat(in s: String) -> Double? {
        var current = ""
        for ch in s {
            if ch.isNumber || ch == "." || ch == "-" { current.append(ch) }
            else if !current.isEmpty { break }
        }
        return Double(current)
    }
}

public enum MetricError: Error, Sendable, CustomStringConvertible {
    case engineFailed(code: Int32, stderr: String)
    case unparseableOutput(String)

    public var description: String {
        switch self {
        case .engineFailed(let code, let stderr):
            "ssimulacra2_rs failed (exit \(code)): \(stderr)"
        case .unparseableOutput(let out):
            "Could not parse SSIMULACRA2 score from output: \(out)"
        }
    }
}
