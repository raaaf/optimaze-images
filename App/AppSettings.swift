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
    switch mode {
    case .overwrite:
        return .overwrite
    case .suffix:
        let suffix = defaults.string(forKey: SettingsKey.suffix) ?? "min"
        return .suffix(suffix.isEmpty ? "min" : suffix)
    case .folder:
        let path = defaults.string(forKey: SettingsKey.outputFolder) ?? ""
        return path.isEmpty ? .suffix("min") : .folder(URL(fileURLWithPath: path))
    }
}

@MainActor
func currentOptimizeSettings() -> OptimizeSettings {
    let defaults = UserDefaults.standard
    let preset = QualityPreset(rawValue: defaults.string(forKey: SettingsKey.qualityPreset) ?? "") ?? .recommended
    let strip = defaults.bool(forKey: SettingsKey.stripMetadata)
    let mode: OptimizeMode = defaults.bool(forKey: SettingsKey.modernFormats) ? .maximal : .safe
    switch preset {
    case .highest:
        return OptimizeSettings(targetScore: nil, mode: mode, stripMetadata: strip)
    case .recommended:
        return OptimizeSettings(targetScore: 90, mode: mode, stripMetadata: strip)
    case .smallest:
        return OptimizeSettings(targetScore: 78, mode: mode, stripMetadata: strip)
    }
}
