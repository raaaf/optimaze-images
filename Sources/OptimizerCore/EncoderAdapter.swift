import Foundation

/// Context handed to an adapter so it can locate its binary and run it.
public struct EncodeContext: Sendable {
    public let runner: ProcessRunner
    public let engines: EngineLocator
    public let timeout: Duration
    /// When true, lossless adapters strip non-essential metadata (EXIF, comments). ICC is kept
    /// for color fidelity regardless.
    public let stripMetadata: Bool
    /// Encoder input PNG prepared once per job; adapters decode their own when nil.
    let preparedSource: URL?

    public init(runner: ProcessRunner, engines: EngineLocator, timeout: Duration = .seconds(120), stripMetadata: Bool = false) {
        self.init(runner: runner, engines: engines, timeout: timeout,
                  stripMetadata: stripMetadata, preparedSource: nil)
    }

    private init(runner: ProcessRunner, engines: EngineLocator, timeout: Duration,
                 stripMetadata: Bool, preparedSource: URL?) {
        self.runner = runner
        self.engines = engines
        self.timeout = timeout
        self.stripMetadata = stripMetadata
        self.preparedSource = preparedSource
    }

    /// Returns a copy with `stripMetadata` overridden.
    public func with(stripMetadata: Bool) -> EncodeContext {
        EncodeContext(runner: runner, engines: engines, timeout: timeout,
                      stripMetadata: stripMetadata, preparedSource: preparedSource)
    }

    func with(preparedSource: URL?) -> EncodeContext {
        EncodeContext(runner: runner, engines: engines, timeout: timeout,
                      stripMetadata: stripMetadata, preparedSource: preparedSource)
    }

    /// Runs `body` with the upright encoder input PNG for `input`.
    func withSourcePNG<T>(for input: URL, beside output: URL, decoder: ImageDecoder,
                          _ body: (URL) async throws -> T) async throws -> T {
        if let preparedSource { return try await body(preparedSource) }
        let png = output.deletingLastPathComponent().appendingPathComponent("src-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: png) }
        try decoder.decodeForEncoder(input, output: png, keepMetadata: !stripMetadata)
        return try await body(png)
    }
}

/// One adapter wraps one engine binary. Adding an encoder means adding an adapter, nothing else.
public protocol EncoderAdapter: Sendable {
    var id: EncoderID { get }
    var outputFormat: ImageFormat { get }

    /// `nil` means the adapter is lossless-only (no quality parameter).
    var qualityRange: ClosedRange<Int>? { get }

    func canEncode(from source: ImageFormat, hasAlpha: Bool) -> Bool

    /// Encodes `input` to `output`. `quality` is nil for lossless adapters.
    func encode(input: URL, quality: Int?, output: URL, context: EncodeContext) async throws
}

extension EncoderAdapter {
    /// Runs `engine` on the upright encoder input PNG for `input`.
    func encodeFromPNG(_ engine: String, input: URL, output: URL, context: EncodeContext,
                       arguments: (URL) -> [String]) async throws {
        let binary = try context.engines.require(engine)
        let result = try await context.withSourcePNG(for: input, beside: output, decoder: ImageDecoder()) { png in
            try await context.runner.run(binary, arguments: arguments(png), timeout: context.timeout)
        }
        try result.checkExit(of: id)
    }
}

extension ProcessResult {
    /// A non-zero exit of an encoder is `engineFailed`.
    func checkExit(of id: EncoderID) throws {
        guard exitCode == 0 else {
            throw EncoderError.engineFailed(id, code: exitCode, stderr: stderrString)
        }
    }
}

public enum EncoderError: Error, Sendable, CustomStringConvertible {
    case unsupportedQuality
    case engineFailed(EncoderID, code: Int32, stderr: String)
    /// The encoder ran but could not produce a smaller result at the requested quality
    /// (e.g. pngquant exit 99). Distinct from a real failure so diagnostics stay clear.
    case qualityTooLow(EncoderID)
    /// Stripping would leave the orientation in a form browsers ignore.
    case orientationNotPreservable(EncoderID)

    public var description: String {
        switch self {
        case .unsupportedQuality:
            "This adapter does not take a quality parameter."
        case .engineFailed(let id, let code, let stderr):
            "Encoder \(id.rawValue) failed (exit \(code)): \(stderr)"
        case .qualityTooLow(let id):
            "Encoder \(id.rawValue): quality too low to produce a smaller file (no result)."
        case .orientationNotPreservable(let id):
            "Encoder \(id.rawValue): cannot strip metadata and keep the orientation."
        }
    }
}
