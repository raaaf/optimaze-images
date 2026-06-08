import Foundation
import OptimizerCore

enum OutputMode: String, CaseIterable, Identifiable {
    case overwrite, suffix, folder
    var id: String { rawValue }
    var label: String {
        switch self {
        case .overwrite: "Original überschreiben"
        case .suffix: "Kopie mit Suffix (.min)"
        case .folder: "Fester Ausgabeordner"
        }
    }
}

enum SettingsKey {
    static let outputMode = "outputMode"
    static let outputFolder = "outputFolderPath"
    static let suffix = "outputSuffix"
    static let targetScore = "targetScore"
    static let losslessOnly = "losslessOnly"
    static let maximalMode = "maximalMode"
    static let stripMetadata = "stripMetadata"
}

/// Maps the quality preference to an OptimizeSettings. Lossless-only disables the lossy path.
@MainActor
func currentOptimizeSettings() -> OptimizeSettings {
    let defaults = UserDefaults.standard
    let strip = defaults.bool(forKey: SettingsKey.stripMetadata)
    if defaults.bool(forKey: SettingsKey.losslessOnly) {
        return OptimizeSettings(targetScore: nil, stripMetadata: strip)
    }
    // Default target: SSIMULACRA2 90 (visually lossless).
    let target = (defaults.object(forKey: SettingsKey.targetScore) as? Double) ?? 90.0
    let mode: OptimizeMode = defaults.bool(forKey: SettingsKey.maximalMode) ? .maximal : .safe
    return OptimizeSettings(targetScore: target, mode: mode, stripMetadata: strip)
}

/// Reads the current output destination from UserDefaults (set via the Settings window).
@MainActor
func currentOutputDestination() -> OutputDestination {
    let defaults = UserDefaults.standard
    let mode = OutputMode(rawValue: defaults.string(forKey: SettingsKey.outputMode) ?? "") ?? .overwrite
    switch mode {
    case .overwrite:
        return .overwrite
    case .suffix:
        let suffix = defaults.string(forKey: SettingsKey.suffix) ?? "min"
        return .suffix(suffix.isEmpty ? "min" : suffix)
    case .folder:
        let path = defaults.string(forKey: SettingsKey.outputFolder) ?? ""
        if !path.isEmpty {
            return .folder(URL(fileURLWithPath: path))
        }
        return .suffix("min") // safe fallback if no folder configured yet
    }
}
