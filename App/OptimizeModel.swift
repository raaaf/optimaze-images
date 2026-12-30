import SwiftUI
import Observation
import OptimizerCore

struct OptimizeJob: Identifiable {
    enum Status { case waiting, running, done, optimal, failed, cancelled }
    let id = UUID()
    let name: String
    var status: Status
    var detail: String
    /// Final optimized file, for drag-out.
    var outputURL: URL?

    var statusSymbol: String {
        switch status {
        case .waiting: "clock"
        case .running: "circle.dotted"
        case .done: "checkmark.circle.fill"
        case .optimal: "equal.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .cancelled: "minus.circle.fill"
        }
    }
    var statusColor: Color {
        switch status {
        case .waiting, .running, .cancelled: .secondary
        case .done: .green
        case .optimal: .blue
        case .failed: .red
        }
    }
    /// Spoken description for VoiceOver.
    var statusDescription: String {
        switch status {
        case .waiting: "wartet"
        case .running: "wird verarbeitet"
        case .done: "fertig, \(detail)"
        case .optimal: "schon optimal"
        case .failed: "Fehler, \(detail)"
        case .cancelled: "abgebrochen"
        }
    }
}

@MainActor
@Observable
final class OptimizeModel {
    private(set) var jobs: [OptimizeJob] = []
    private(set) var summary: String?
    private(set) var isRunning = false

    private let optimizer: any ImageOptimizing
    private let destinationProvider: @MainActor () -> OutputDestination
    private let settingsProvider: @MainActor () -> OptimizeSettings
    private let notifier: @MainActor (String, String) -> Void
    private let gate = ConcurrencyGate(limit: ProcessInfo.processInfo.activeProcessorCount)
    let engineReady: Bool

    private var totalOriginal = 0
    private var totalOptimized = 0
    private var pending = 0
    private var batchTasks: [Task<Void, Never>] = []

    /// Production uses the real optimizer + live settings; tests inject a fake optimizer and fixed
    /// providers to exercise `add`/`cancel`/`reset` and the summary deterministically.
    init(optimizer: any ImageOptimizing = AppEngines.makeOptimizer(),
         engineReady: Bool = AppEngines.ready,
         destination: @escaping @MainActor () -> OutputDestination = currentOutputDestination,
         settings: @escaping @MainActor () -> OptimizeSettings = currentOptimizeSettings,
         notify: @escaping @MainActor (String, String) -> Void = NotificationManager.notify) {
        self.optimizer = optimizer
        self.engineReady = engineReady
        self.destinationProvider = destination
        self.settingsProvider = settings
        self.notifier = notify
    }

    func add(_ urls: [URL]) {
        var images: [URL] = []
        var unsupported: [URL] = []
        for url in urls {
            if AppEngines.isSupported(url) {
                images.append(url)
            } else {
                unsupported.append(url)
            }
        }

        // Surface skipped files instead of silently dropping them.
        for url in unsupported {
            let ext = url.pathExtension.isEmpty ? "?" : url.pathExtension.lowercased()
            jobs.append(OptimizeJob(name: url.lastPathComponent, status: .failed,
                                    detail: "nicht unterstützt (.\(ext))"))
        }

        guard !images.isEmpty else { return }

        let destination = destinationProvider()
        let settings = settingsProvider()
        isRunning = true
        pending += images.count
        for url in images {
            let index = jobs.count
            jobs.append(OptimizeJob(name: url.lastPathComponent, status: .waiting, detail: ""))
            let task = Task { [weak self] in
                guard let self else { return }
                await self.runOne(url: url, at: index, destination: destination, settings: settings)
            }
            batchTasks.append(task)
        }
    }

    func cancel() {
        batchTasks.forEach { $0.cancel() }
    }

    func reset() {
        guard !isRunning else { return }
        jobs.removeAll()
        summary = nil
        totalOriginal = 0
        totalOptimized = 0
        pending = 0
        batchTasks.removeAll()
    }

    private func runOne(url: URL, at index: Int, destination: OutputDestination, settings: OptimizeSettings) async {
        // Skip the gate entirely if already cancelled, so no slot is held while suspended.
        if Task.isCancelled { jobs[index].status = .cancelled; jobs[index].detail = "abgebrochen"; finishOne(); return }
        await gate.acquire()
        defer { Task { await gate.release() } }

        if Task.isCancelled { jobs[index].status = .cancelled; jobs[index].detail = "abgebrochen"; finishOne(); return }
        jobs[index].status = .running
        do {
            let outcome = try await optimizer.optimize(input: url, destination: destination, settings: settings)
            apply(.success(outcome), at: index)
        } catch {
            if Task.isCancelled {
                jobs[index].status = .cancelled
                jobs[index].detail = "abgebrochen"
            } else {
                apply(.failure(error), at: index)
            }
        }
        finishOne()
    }

    private func finishOne() {
        pending -= 1
        if pending <= 0 {
            pending = 0
            isRunning = false
            batchTasks.removeAll()
            notifyIfDone()
        }
    }

    private func apply(_ result: Result<OptimizeOutcome, Error>, at index: Int) {
        switch result {
        case .success(let outcome) where outcome.didImprove:
            let encoder = outcome.usedEncoder?.rawValue ?? ""
            let scoreText = outcome.score.map { " · \(encoder) \(Int($0.rounded()))" } ?? " · \(encoder)"
            jobs[index].status = .done
            jobs[index].detail = "\(format(outcome.originalBytes)) → \(format(outcome.optimizedBytes))  −\(percent(outcome.savings))\(scoreText)"
            jobs[index].outputURL = outcome.outputURL
            totalOriginal += outcome.originalBytes
            totalOptimized += outcome.optimizedBytes
        case .success:
            jobs[index].status = .optimal
            jobs[index].detail = "schon optimal"
        case .failure(let error):
            jobs[index].status = .failed
            jobs[index].detail = Self.friendlyError(error)
        }
        updateSummary()
    }

    /// Maps internal errors to plain language; avoids dumping raw error structs with internal paths.
    /// The error classification lives in the core (`classifyOptimizeFailure`, tested there); this is
    /// only the localized lookup.
    private static func friendlyError(_ error: Error) -> String {
        switch classifyOptimizeFailure(error) {
        case .unsupportedFormat: "Format wird nicht unterstützt"
        case .unsafeResult: "Ergebnis nicht sicher (übersprungen)"
        case .encodeFailed: "Konnte nicht verkleinert werden"
        case .timedOut: "Zeitüberschreitung"
        case .unknown: "Fehler beim Verarbeiten"
        }
    }

    private func notifyIfDone() {
        let done = jobs.filter { $0.status == .done }.count
        guard done >= 1 else { return }
        notifier("Fertig optimiert", summary ?? "\(done) Bilder verkleinert")
    }

    private func updateSummary() {
        guard totalOriginal > 0 else { summary = nil; return }
        let saved = 1.0 - Double(totalOptimized) / Double(totalOriginal)
        summary = "\(format(totalOriginal)) → \(format(totalOptimized))  (−\(percent(saved)))"
    }

    private func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }
}
