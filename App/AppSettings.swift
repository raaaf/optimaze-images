import Foundation
import OptimizerCore

/// Beginner-friendly quality presets. No metric jargon in the UI.
enum QualityPreset: String, CaseIterable, Identifiable {
    case highest    // lossless where possible
    case recommended
    case smallest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .highest: "Höchste Qualität"
        case .recommended: "Empfohlen"
        case .smallest: "Kleinste Datei"
        }
    }
    var explanation: String {
        switch self {
        case .highest: "Das Bild bleibt exakt gleich. Etwas weniger Ersparnis."
        case .recommended: "Mit bloßem Auge nicht vom Original zu unterscheiden. Gute Ersparnis."
        case .smallest: "Kleinstmögliche Datei. Unterschiede sind höchstens minimal sichtbar."
        }
    }
    /// Core quality level driving the actual score target (rawValues match 1:1).
    var level: QualityLevel { QualityLevel(rawValue: rawValue) ?? .recommended }
}

enum OutputMode: String, CaseIterable, Identifiable {
    case overwrite, suffix, folder
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overwrite: "Originale ersetzen"
        case .suffix: "Kopien anlegen"
        case .folder: "In einen Ordner speichern"
        }
    }
    var explanation: String {
        switch self {
        case .overwrite: "Die Originaldateien werden durch die kleineren ersetzt."
        case .suffix: "Neben jedem Bild entsteht eine Kopie (z.B. foto.min.jpg). Originale bleiben."
        case .folder: "Alle optimierten Bilder landen in einem festen Ordner."
        }
    }
    /// Core output-mode kind driving destination resolution (rawValues match 1:1).
    var kind: OutputModeKind { OutputModeKind(rawValue: rawValue) ?? .overwrite }
}

enum SettingsKey {
    static let qualityPreset = "qualityPreset"
    static let outputMode = "outputMode"
    static let outputFolder = "outputFolderPath"
    static let suffix = "outputSuffix"
    static let modernFormats = "modernFormats"
    static let stripMetadata = "stripMetadata"
}

@MainActor
func currentOutputDestination() -> OutputDestination {
    let defaults = UserDefaults.standard
    let mode = OutputMode(rawValue: defaults.string(forKey: SettingsKey.outputMode) ?? "") ?? .overwrite
    return .resolve(
        mode: mode.kind,
        suffix: defaults.string(forKey: SettingsKey.suffix) ?? "min",
        folderPath: defaults.string(forKey: SettingsKey.outputFolder) ?? ""
    )
}

@MainActor
func currentOptimizeSettings() -> OptimizeSettings {
    let defaults = UserDefaults.standard
    let preset = QualityPreset(rawValue: defaults.string(forKey: SettingsKey.qualityPreset) ?? "") ?? .recommended
    let strip = defaults.bool(forKey: SettingsKey.stripMetadata)
    let mode: OptimizeMode = defaults.bool(forKey: SettingsKey.modernFormats) ? .maximal : .safe
    return .preset(preset.level, mode: mode, stripMetadata: strip)
}
