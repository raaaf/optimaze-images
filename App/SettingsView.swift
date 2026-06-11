import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.qualityPreset) private var qualityPreset = QualityPreset.recommended.rawValue
    @AppStorage(SettingsKey.outputMode) private var outputMode = OutputMode.overwrite.rawValue
    @AppStorage(SettingsKey.suffix) private var suffix = "min"
    @AppStorage(SettingsKey.outputFolder) private var folderPath = ""
    @AppStorage(SettingsKey.modernFormats) private var modernFormats = false
    @AppStorage(SettingsKey.stripMetadata) private var stripMetadata = false
    @State private var watch = WatchManager.shared

    private var preset: QualityPreset { QualityPreset(rawValue: qualityPreset) ?? .recommended }
    private var mode: OutputMode { OutputMode(rawValue: outputMode) ?? .overwrite }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section(
                    title: "Wie stark verkleinern?",
                    icon: "dial.medium"
                ) {
                    Picker("Wie stark verkleinern?", selection: $qualityPreset) {
                        ForEach(QualityPreset.allCases) { p in Text(p.title).tag(p.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(preset.explanation)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section(
                    title: "Was soll mit den Dateien passieren?",
                    icon: "tray.and.arrow.down"
                ) {
                    Picker("Was soll passieren?", selection: $outputMode) {
                        ForEach(OutputMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    Text(mode.explanation)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if mode == .folder {
                        HStack {
                            Text(folderPath.isEmpty ? "Noch kein Ordner gewählt" : folderPath)
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(folderPath.isEmpty ? .secondary : .primary)
                            Spacer()
                            Button("Ordner wählen…") { chooseFolder() }
                        }
                        .padding(.top, 2)
                        if folderPath.isEmpty {
                            Text("Solange kein Ordner gewählt ist, werden Kopien neben den Originalen abgelegt.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                section(
                    title: "Mehr",
                    icon: "slider.horizontal.3"
                ) {
                    Toggle(isOn: $modernFormats) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Modernere Bildformate erlauben")
                            Text("Spart oft noch mehr Platz, indem JPEG/PNG bei Bedarf in ein neueres Format umgewandelt wird. Diese öffnen sich überall auf neueren Geräten, in sehr alten Programmen evtl. nicht.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Toggle(isOn: $stripMetadata) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Zusatzinfos entfernen")
                            Text("Entfernt versteckte Daten wie Aufnahmeort, Kamera-Modell und Kommentare. Das Farbprofil bleibt erhalten.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                section(title: "Ordner automatisch überwachen", icon: "folder.badge.gearshape") {
                    Toggle("Eingeschaltet", isOn: Binding(
                        get: { watch.enabled }, set: { watch.enabled = $0 }))
                    Text("Neue Bilder, die in einen dieser Ordner gelegt werden, werden automatisch verkleinert (die Datei wird ersetzt). Bereits vorhandene Bilder bleiben unangetastet.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if watch.folders.isEmpty {
                        Text("Noch keine Ordner.").font(.callout).foregroundStyle(.tertiary)
                    } else {
                        ForEach(watch.folders) { folder in
                            HStack {
                                Image(systemName: "folder").accessibilityHidden(true)
                                Text(folder.name)
                                Text(folder.path).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button(role: .destructive) { watch.removeFolder(folder) } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Ordner \(folder.name) entfernen")
                            }
                        }
                    }
                    Button("Ordner hinzufügen…") { addWatchFolder() }
                }
            }
            .padding(24)
        }
        .frame(width: 460, height: 640)
    }

    private func addWatchFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { watch.addFolder(url) }
    }

    @ViewBuilder
    private func section<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { folderPath = url.path }
    }
}
