import SwiftUI
import UniformTypeIdentifiers
import OptimizerCore

struct ContentView: View {
    @State private var model = OptimizeModel()
    @State private var isTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.jobs.isEmpty {
                dropZone
            } else {
                resultsView
            }
        }
        .animation(reduceMotion ? nil : .default, value: model.jobs.isEmpty)
        .frame(minWidth: 340, minHeight: 340)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay(alignment: .top) {
            if !model.engineReady {
                Text("Die App ist unvollständig installiert. Bitte neu installieren.")
                    .font(.callout).padding(8)
                    .background(.red.opacity(0.9), in: .rect(cornerRadius: 6))
                    .foregroundStyle(.white).padding(8)
            }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    // MARK: - Empty state: the drop zone

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22)
                .fill(isTargeted ? Color.accentColor.opacity(0.14) : Color(nsColor: .windowBackgroundColor))
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 2, dash: [9, 7]))
            VStack(spacing: 14) {
                Image(systemName: "photo.badge.arrow.down")
                    .font(.system(size: 54, weight: .light))
                    .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)
                    .scaleEffect(isTargeted && !reduceMotion ? 1.08 : 1)
                    .accessibilityHidden(true)
                Text("Bilder hierher ziehen")
                    .font(.title3.weight(.medium))
                Text("und sie werden automatisch kleiner")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Dateien auswählen…") { chooseFiles() }
                    .padding(.top, 2)
                Text("JPEG · PNG · GIF · HEIC · WebP · AVIF · SVG")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(24)
            .multilineTextAlignment(.center)
        }
        .padding(16)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isTargeted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ablagebereich für Bilder")
        .accessibilityHint("Ziehe Bilder hierher oder wähle Dateien aus, um sie zu verkleinern")
    }

    // MARK: - Results

    private var resultsView: some View {
        VStack(spacing: 0) {
            List(model.jobs) { job in
                JobRowView(job: job)
            }
            .listStyle(.inset)
            .frame(minHeight: 200, maxHeight: 420)   // scroll internally instead of growing the window

            Divider()
            HStack(spacing: 10) {
                if let summary = model.summary {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(summary).font(.callout.monospacedDigit().weight(.medium))
                        .accessibilityAddTraits(.updatesFrequently)
                } else if model.isRunning {
                    Text("Verarbeite…").font(.callout)
                }
                Spacer()
                if model.isRunning {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Verarbeitung läuft")
                    Button("Abbrechen") { model.cancel() }
                } else {
                    Button("Leeren") { model.reset() }
                }
            }
            .padding(10)
        }
        .background(isTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
    }
}

private struct JobRowView: View {
    let job: OptimizeJob
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: job.statusSymbol)
                .foregroundStyle(job.statusColor)
                .accessibilityHidden(true)
            Text(job.name).lineLimit(1).truncationMode(.middle)
                .help(job.name)
            Spacer()
            Text(job.detail)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(job.name), \(job.statusDescription)")
        .if(job.outputURL) { view, url in
            view.draggable(url)
        }
    }
}

private extension View {
    @ViewBuilder
    func `if`<T, Content: View>(_ value: T?, transform: (Self, T) -> Content) -> some View {
        if let value { transform(self, value) } else { self }
    }
}
