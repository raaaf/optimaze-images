import SwiftUI
import Observation
import UserNotifications
import OptimizerCore

struct OptimizeJob: Identifiable {
    enum Status { case waiting, running, done, optimal, failed }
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
        }
    }
    var statusColor: Color {
        switch status {
        case .waiting, .running: .secondary
        case .done: .green
        case .optimal: .blue
        case .failed: .red
        }
    }
}

/// Bounds how many optimize jobs run at once so encoders never oversubscribe the CPU.
actor ConcurrencyGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async {
        if active < limit { active += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { active -= 1 }
        else { waiters.removeFirst().resume() }
    }
}

@MainActor
@Observable
final class OptimizeModel {
    private(set) var jobs: [OptimizeJob] = []
    private(set) var summary: String?
    private(set) var isRunning = false

    private let optimizer: ImageOptimizer
    private let gate = ConcurrencyGate(limit: ProcessInfo.processInfo.activeProcessorCount)
    let engineReady: Bool

    private var totalOriginal = 0
    private var totalOptimized = 0
    private var pending = 0
    private var batchTasks: [Task<Void, Never>] = []

    /// Input formats the pipeline handles. (Output may differ in maximal mode.)
    private let supported: Set<ImageFormat> = [.jpeg, .png, .gif]

    init() {
        let engines: EngineLocator
        if let resourceURL = Bundle.main.resourceURL {
            engines = EngineLocator(searchPaths: [resourceURL.appendingPathComponent("bin", isDirectory: true)])
        } else {
            engines = EngineLocator(searchPaths: [])
        }
        let context = EncodeContext(runner: SystemProcessRunner(), engines: engines)
        let logURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            .map { $0.appendingPathComponent("OptimazeImages/jobs.log") }
        let log: JobLogging = logURL.map { FileJobLog(url: $0) } ?? NullJobLog()
        optimizer = ImageOptimizer(context: context, log: log)
        engineReady = engines.url(for: "jpegtran") != nil && engines.url(for: "oxipng") != nil
    }

    func add(_ urls: [URL]) {
        let images = urls.filter { url in
            guard let f = ImageFormat.from(url: url) else { return false }
            return supported.contains(f)
        }
        guard !images.isEmpty else { return }

        let destination = currentOutputDestination()
        let settings = currentOptimizeSettings()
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

    private func runOne(url: URL, at index: Int, destination: OutputDestination, settings: OptimizeSettings) async {
        // Skip the gate entirely if already cancelled, so no slot is held while suspended.
        if Task.isCancelled { jobs[index].status = .failed; jobs[index].detail = "abgebrochen"; finishOne(); return }
        await gate.acquire()
        defer { Task { await gate.release() } }

        if Task.isCancelled { jobs[index].status = .failed; jobs[index].detail = "abgebrochen"; finishOne(); return }
        jobs[index].status = .running
        do {
            let outcome = try await optimizer.optimize(input: url, destination: destination, settings: settings)
            apply(.success(outcome), at: index)
        } catch {
            apply(.failure(error), at: index)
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
            jobs[index].detail = "\(error)"
        }
        updateSummary()
    }

    private func notifyIfDone() {
        let done = jobs.filter { $0.status == .done }.count
        guard jobs.count >= 8 else { return }   // only for larger batches
        let content = UNMutableNotificationContent()
        content.title = "Optimierung fertig"
        content.body = summary ?? "\(done) Dateien verkleinert"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            if granted { center.add(request) }
        }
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
