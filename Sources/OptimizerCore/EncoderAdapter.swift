import Foundation

/// Context handed to an adapter so it can locate its binary and run it.
public struct EncodeContext: Sendable {
    public let runner: ProcessRunner
    public let engines: EngineLocator
    public let timeout: Duration
    /// When true, lossless adapters strip non-essential metadata (EXIF, comments). ICC is kept
    /// for color fidelity regardless.
    public let stripMetadata: Bool

    public init(runner: ProcessRunner, engines: EngineLocator, timeout: Duration = .seconds(120), stripMetadata: Bool = false) {
        self.runner = runner
        self.engines = engines
        self.timeout = timeout
        self.stripMetadata = stripMetadata
    }

    /// Returns a copy with `stripMetadata` overridden.
    public func with(stripMetadata: Bool) -> EncodeContext {
        EncodeContext(runner: runner, engines: engines, timeout: timeout, stripMetadata: stripMetadata)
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

public enum EncoderError: Error, Sendable, CustomStringConvertible {
    case unsupportedQuality
    case engineFailed(EncoderID, code: Int32, stderr: String)
    /// The encoder ran but could not produce a smaller result at the requested quality
    /// (e.g. pngquant exit 99). Distinct from a real failure so diagnostics stay clear.
    case qualityTooLow(EncoderID)

    public var description: String {
        switch self {
        case .unsupportedQuality:
            "This adapter does not take a quality parameter."
        case .engineFailed(let id, let code, let stderr):
            "Encoder \(id.rawValue) failed (exit \(code)): \(stderr)"
        case .qualityTooLow(let id):
            "Encoder \(id.rawValue): quality too low to produce a smaller file (no result)."
        }
    }
}
