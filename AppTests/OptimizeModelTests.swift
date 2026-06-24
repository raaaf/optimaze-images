import Testing
import Foundation
@testable import OptimazeImages
import OptimizerCore

/// Behaviour of the app's batch model with an injected fake optimizer. Covers the intake partition,
/// per-job status mapping, the savings summary, and reset, i.e. the logic behind the drop UI that
/// the `swift test` core suite cannot reach. Run via `xcodebuild test`.
@MainActor
@Suite("OptimizeModel batch behaviour")
struct OptimizeModelTests {

    private func makeModel(_ fake: FakeOptimizer, level: QualityLevel = .recommended,
                           notify: @escaping @MainActor (String, String) -> Void = { _, _ in }) -> OptimizeModel {
        OptimizeModel(optimizer: fake, engineReady: true,
                      destination: { .suffix("min") }, settings: { .preset(level) }, notify: notify)
    }

    /// Collects notifier calls for assertions (main-actor isolated, matching the notifier closure).
    @MainActor private final class NotifyRecorder { var titles: [String] = [] }

    /// Polls the main actor until the batch finishes (bounded so a hang fails fast).
    private func waitUntilIdle(_ m: OptimizeModel) async {
        for _ in 0..<500 {
            if !m.isRunning { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("[app-intake-partition] unsupported files are surfaced as failed; supported ones are queued")
    func partition() async {
        let m = makeModel(FakeOptimizer())
        m.add([URL(fileURLWithPath: "/x/notes.txt"), URL(fileURLWithPath: "/x/a.jpg")])
        // The unsupported file is failed synchronously, before any optimization runs.
        #expect(m.jobs.count == 2)
        #expect(m.jobs.contains { $0.status == .failed && $0.detail.contains("nicht unterstützt") })
        await waitUntilIdle(m)
        #expect(m.jobs.contains { $0.status == .done })
    }

    @Test("[app-job-status] an improved file becomes done")
    func improved() async {
        let m = makeModel(FakeOptimizer())
        m.add([URL(fileURLWithPath: "/x/a.jpg"), URL(fileURLWithPath: "/x/b.png")])
        #expect(m.isRunning)
        await waitUntilIdle(m)
        #expect(m.jobs.filter { $0.status == .done }.count == 2)
    }

    @Test("[app-job-status] a file that cannot shrink is marked optimal")
    func optimal() async {
        let m = makeModel(FakeOptimizer(outcome: { auditOutcome(input: $0, didImprove: false) }), level: .highest)
        m.add([URL(fileURLWithPath: "/x/a.jpg")])
        #expect(m.isRunning)
        await waitUntilIdle(m)
        #expect(m.jobs.first?.status == .optimal)
    }

    @Test("[app-job-status] an optimize error is shown in plain language")
    func failure() async {
        let m = makeModel(FakeOptimizer(error: OptimizerError.unsupportedFormat(.tiff)))
        m.add([URL(fileURLWithPath: "/x/a.jpg")])
        #expect(m.isRunning)
        await waitUntilIdle(m)
        #expect(m.jobs.first?.status == .failed)
        #expect(m.jobs.first?.detail == "Format wird nicht unterstützt")
    }

    @Test("[app-batch-summary] the savings summary appears only when something improved")
    func summary() async {
        let improving = makeModel(FakeOptimizer())
        improving.add([URL(fileURLWithPath: "/x/a.jpg")])
        await waitUntilIdle(improving)
        #expect(improving.summary != nil)

        let optimal = makeModel(FakeOptimizer(outcome: { auditOutcome(input: $0, didImprove: false) }), level: .highest)
        optimal.add([URL(fileURLWithPath: "/x/b.jpg")])
        await waitUntilIdle(optimal)
        #expect(optimal.summary == nil)
    }

    @Test("[app-notify] a finished batch with an improved file fires one completion notification")
    func notifiesOnCompletion() async {
        let rec = NotifyRecorder()
        let m = makeModel(FakeOptimizer(), notify: { title, _ in rec.titles.append(title) })
        m.add([URL(fileURLWithPath: "/x/a.jpg")])
        await waitUntilIdle(m)
        #expect(rec.titles == ["Fertig optimiert"])
    }

    @Test("[app-notify] a batch where nothing improved fires no notification")
    func noNotifyWhenNothingImproved() async {
        let rec = NotifyRecorder()
        let m = makeModel(FakeOptimizer(outcome: { auditOutcome(input: $0, didImprove: false) }),
                          level: .highest, notify: { title, _ in rec.titles.append(title) })
        m.add([URL(fileURLWithPath: "/x/a.jpg")])
        await waitUntilIdle(m)
        #expect(rec.titles.isEmpty)
    }

    @Test("[app-reset] reset clears jobs and summary when idle")
    func reset() async {
        let m = makeModel(FakeOptimizer())
        m.add([URL(fileURLWithPath: "/x/a.jpg")])
        await waitUntilIdle(m)
        m.reset()
        #expect(m.jobs.isEmpty)
        #expect(m.summary == nil)
    }
}
