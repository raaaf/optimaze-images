import Foundation

/// Quality level chosen in the UI, mapped here to a concrete SSIMULACRA2 target. Kept UI-free (no
/// labels/copy) so the mapping is testable in the core package; the app supplies the display text.
public enum QualityLevel: String, Sendable, CaseIterable {
    case highest      // lossless: no target score
    case recommended  // visually lossless
    case smallest     // smallest file, differences at most minimal
}

/// Output mode chosen in the UI, mapped here to an `OutputDestination`.
public enum OutputModeKind: String, Sendable, CaseIterable {
    case overwrite, suffix, folder
}

public extension OptimizeSettings {
    /// Maps a beginner-friendly quality level to a concrete settings value. The score thresholds
    /// (recommended = 90, smallest = 78) live here so they are covered by a core test.
    static func preset(_ level: QualityLevel, mode: OptimizeMode = .safe, stripMetadata: Bool = false) -> OptimizeSettings {
        switch level {
        case .highest:     OptimizeSettings(targetScore: nil, mode: mode, stripMetadata: stripMetadata)
        case .recommended: OptimizeSettings(targetScore: 90, mode: mode, stripMetadata: stripMetadata)
        case .smallest:    OptimizeSettings(targetScore: 78, mode: mode, stripMetadata: stripMetadata)
        }
    }
}

public extension OutputDestination {
    /// Resolves the chosen output mode to a destination, applying the safe fallbacks: an empty
    /// suffix becomes `min`, and a folder mode with no folder chosen falls back to sibling copies.
    static func resolve(mode: OutputModeKind, suffix: String, folderPath: String) -> OutputDestination {
        switch mode {
        case .overwrite:
            return .overwrite
        case .suffix:
            return .suffix(suffix.isEmpty ? "min" : suffix)
        case .folder:
            return folderPath.isEmpty ? .suffix("min") : .folder(URL(fileURLWithPath: folderPath))
        }
    }
}

public extension ImageFormat {
    /// Input formats the pipeline accepts (single source of truth, shared by the app's intake).
    static let supportedInputs: Set<ImageFormat> = [.jpeg, .png, .gif, .svg, .heic, .tiff, .webp, .avif, .jxl]

    /// True when the URL's extension maps to a supported input format.
    static func isSupportedInput(_ url: URL) -> Bool {
        guard let f = from(url: url) else { return false }
        return supportedInputs.contains(f)
    }
}

/// Coarse classification of an optimize failure, so the app can show plain language without
/// switching on internal error types itself. The score thresholds and error families are covered
/// by a core test; the app only maps a kind to a localized string.
public enum OptimizeFailureKind: String, Sendable {
    case unsupportedFormat, unsafeResult, encodeFailed, timedOut, unknown
}

/// Classifies an error thrown by `ImageOptimizer.optimize` into a user-facing kind.
public func classifyOptimizeFailure(_ error: Error) -> OptimizeFailureKind {
    if case OptimizerError.unsupportedFormat = error { return .unsupportedFormat }
    if error is ValidationError { return .unsafeResult }
    if error is EncoderError { return .encodeFailed }
    if case ProcessRunnerError.timedOut = error { return .timedOut }
    return .unknown
}
