import Foundation
import OptimizerCore

/// Beginner-friendly display text. No metric jargon in the UI. The raw values are what is stored.
extension QualityLevel {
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

extension OutputModeKind {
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
    let mode = OutputModeKind(rawValue: defaults.string(forKey: SettingsKey.outputMode) ?? "") ?? .overwrite
    return .resolve(
        mode: mode,
        suffix: defaults.string(forKey: SettingsKey.suffix) ?? "min",
        folderPath: defaults.string(forKey: SettingsKey.outputFolder) ?? ""
    )
}

@MainActor
func currentOptimizeSettings() -> OptimizeSettings {
    let defaults = UserDefaults.standard
    let preset = QualityLevel(rawValue: defaults.string(forKey: SettingsKey.qualityPreset) ?? "") ?? .recommended
    let strip = defaults.bool(forKey: SettingsKey.stripMetadata)
    let mode: OptimizeMode = defaults.bool(forKey: SettingsKey.modernFormats) ? .maximal : .safe
    return .preset(preset, mode: mode, stripMetadata: strip)
}
