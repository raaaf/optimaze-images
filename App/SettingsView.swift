import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage(SettingsKey.outputMode) private var outputMode = OutputMode.overwrite.rawValue
    @AppStorage(SettingsKey.suffix) private var suffix = "min"
    @AppStorage(SettingsKey.outputFolder) private var folderPath = ""
    @AppStorage(SettingsKey.targetScore) private var targetScore = 90.0
    @AppStorage(SettingsKey.losslessOnly) private var losslessOnly = false
    @AppStorage(SettingsKey.maximalMode) private var maximalMode = false
    @AppStorage(SettingsKey.stripMetadata) private var stripMetadata = false

    private var mode: OutputMode { OutputMode(rawValue: outputMode) ?? .overwrite }

    private var qualityZone: String {
        switch targetScore {
        case 95...: "Perfekt"
        case 88..<95: "Visually Lossless"
        case 75..<88: "Web"
        default: "Aggressiv"
        }
    }

    var body: some View {
        Form {
            Toggle("Nur verlustfrei", isOn: $losslessOnly)
                .help("Keine perzeptuelle Optimierung, nur garantiert verlustfreie Verkleinerung.")

            if !losslessOnly {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Qualität: \(qualityZone)")
                        Spacer()
                        Text("SSIMULACRA2 \(Int(targetScore))")
                            .foregroundStyle(.secondary).font(.callout.monospacedDigit())
                    }
                    Slider(value: $targetScore, in: 60...100, step: 1)
                    Text("90+ = nicht erkennbar · 75-89 = minimal sichtbar · <75 = deutlich")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Toggle("Maximal: bestes Format wählen (AVIF/JXL/WebP)", isOn: $maximalMode)
                    .help("Erlaubt Formatwechsel für kleinste Datei bei gleicher Wahrnehmungsqualität. Sonst bleibt das Format erhalten.")
            }

            Divider()

            Picker("Ausgabe", selection: $outputMode) {
                ForEach(OutputMode.allCases) { m in
                    Text(m.label).tag(m.rawValue)
                }
            }
            .pickerStyle(.radioGroup)

            if mode == .suffix {
                TextField("Suffix", text: $suffix)
                    .help("Dateiname wird zu name.<suffix>.ext")
            }

            if mode == .folder {
                HStack {
                    Text(folderPath.isEmpty ? "Kein Ordner gewählt" : folderPath)
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(folderPath.isEmpty ? .secondary : .primary)
                    Spacer()
                    Button("Wählen…") { chooseFolder() }
                }
            }

            if mode == .overwrite {
                Text("Originale werden nach Validierung atomar ersetzt. Wird eine Datei nicht kleiner, bleibt das Original unangetastet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()
            Toggle("Metadaten entfernen (EXIF, Kommentare)", isOn: $stripMetadata)
                .help("ICC-Farbprofil bleibt für die Farbtreue immer erhalten.")
        }
        .padding(20)
        .frame(width: 440)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            folderPath = url.path
        }
    }
}
