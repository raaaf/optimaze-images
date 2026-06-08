import SwiftUI
import UniformTypeIdentifiers
import OptimizerCore

struct ContentView: View {
    @State private var model = OptimizeModel()
    @State private var isTargeted = false

    var body: some View {
        Group {
            if model.jobs.isEmpty {
                dropZone
            } else {
                resultsView
            }
        }
        .frame(minWidth: 340, minHeight: 340)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .overlay(alignment: .top) {
            if !model.engineReady {
                Text("Engines fehlen. scripts/fetch-binaries.sh ausführen.")
                    .font(.callout).padding(8)
                    .background(.red.opacity(0.9), in: .rect(cornerRadius: 6))
                    .foregroundStyle(.white).padding(8)
            }
        }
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
                    .scaleEffect(isTargeted ? 1.08 : 1)
                Text("Bilder hierher ziehen")
                    .font(.title3.weight(.medium))
                Text("und sie werden automatisch kleiner")
                    .font(.callout).foregroundStyle(.secondary)
                Text("JPEG · PNG · GIF · HEIC · WebP · AVIF · SVG")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(24)
            .multilineTextAlignment(.center)
        }
        .padding(16)
        .animation(.easeInOut(duration: 0.15), value: isTargeted)
    }

    // MARK: - Results

    private var resultsView: some View {
        VStack(spacing: 0) {
            List(model.jobs) { job in
                JobRowView(job: job)
            }
            .listStyle(.inset)
            .frame(minHeight: 200)

            Divider()
            HStack(spacing: 10) {
                if let summary = model.summary {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                    Text(summary).font(.callout.monospacedDigit().weight(.medium))
                } else if model.isRunning {
                    Text("Verarbeite…").font(.callout)
                }
                Spacer()
                if model.isRunning {
                    ProgressView().controlSize(.small)
                    Button("Abbrechen") { model.cancel() }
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
            Text(job.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(job.detail)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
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
