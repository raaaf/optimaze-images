import SwiftUI
import UniformTypeIdentifiers
import OptimizerCore

struct ContentView: View {
    @State private var model = OptimizeModel()
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if model.jobs.isEmpty {
                dropPrompt
            } else {
                List(model.jobs) { job in
                    JobRowView(job: job)
                }
                .listStyle(.inset)
            }
            if model.summary != nil || model.isRunning {
                Divider()
                HStack {
                    Text(model.summary ?? "Verarbeite…")
                        .font(.callout.monospacedDigit())
                    Spacer()
                    if model.isRunning {
                        ProgressView().controlSize(.small)
                        Button("Abbrechen") { model.cancel() }
                    }
                }
                .padding(8)
            }
        }
        .background(isTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay(alignment: .top) {
            if !model.engineReady {
                Text("Engines nicht gefunden. scripts/fetch-binaries.sh ausführen.")
                    .font(.callout)
                    .padding(8)
                    .background(.red.opacity(0.85), in: .rect(cornerRadius: 6))
                    .foregroundStyle(.white)
                    .padding(8)
            }
        }
    }

    private var dropPrompt: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Bilder hierher ziehen")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct JobRowView: View {
    let job: OptimizeJob
    var body: some View {
        HStack {
            Image(systemName: job.statusSymbol)
                .foregroundStyle(job.statusColor)
            Text(job.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(job.detail)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .if(job.outputURL) { view, url in
            view.draggable(url)   // drag the optimized file out to Finder
        }
    }
}

private extension View {
    /// Applies a transform only when an optional value is present.
    @ViewBuilder
    func `if`<T, Content: View>(_ value: T?, transform: (Self, T) -> Content) -> some View {
        if let value { transform(self, value) } else { self }
    }
}
