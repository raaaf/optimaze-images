import Testing
import Foundation
import OptimizerCore
@testable import OptimazeImages

/// Folder-management orchestration of `WatchManager` with an ephemeral defaults suite and a no-op
/// monitor (no real FSEvents). Covers add/remove dedup, persistence across instances, and the
/// enabled flag. Run via `xcodebuild test`.
@MainActor
@Suite("WatchManager folder management")
struct WatchManagerTests {

    private final class NoopMonitor: FolderMonitoring {
        func start() {}
        func stop() {}
    }

    /// Turns `x.heic` into `x.jxl` like a format-changing overwrite and records every input.
    private final class ConvertingOptimizer: ImageOptimizing, @unchecked Sendable {
        private(set) var inputs: [String] = []

        func optimize(input: URL, destination: OutputDestination, settings: OptimizeSettings) async throws -> OptimizeOutcome {
            inputs.append(input.lastPathComponent)
            let output = input.deletingPathExtension().appendingPathExtension("jxl")
            try FileManager.default.moveItem(at: input, to: output)
            return OptimizeOutcome(outputURL: output, originalBytes: 2, optimizedBytes: 1,
                                   usedEncoder: .cjxl, score: nil, didImprove: false)
        }
    }

    @Test("[watch-loop] the output of a format change is not optimized again")
    func ownOutputIsIgnored() async throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let optimizer = ConvertingOptimizer()
        var report: (@Sendable ([String]) -> Void)?
        let manager = WatchManager(defaults: freshDefaults(),
                                   makeMonitor: { _, onPaths in report = onPaths; return NoopMonitor() },
                                   optimizer: optimizer)
        manager.enabled = true
        manager.addFolder(dir)

        let input = dir.appendingPathComponent("foo.heic")
        try Data("xx".utf8).write(to: input)
        report?([input.path])
        try await Task.sleep(for: .seconds(2))
        report?([dir.appendingPathComponent("foo.jxl").path])
        try await Task.sleep(for: .seconds(2))

        #expect(optimizer.inputs == ["foo.heic"])
    }

    private func freshDefaults() -> UserDefaults {
        let suite = "watchtest-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    private func makeManager(_ defaults: UserDefaults) -> WatchManager {
        WatchManager(defaults: defaults, makeMonitor: { _, _ in NoopMonitor() })
    }

    @Test("[watch-folders] adding a folder is idempotent on its path")
    func addIsIdempotent() {
        let m = makeManager(freshDefaults())
        m.addFolder(URL(fileURLWithPath: "/tmp/A"))
        m.addFolder(URL(fileURLWithPath: "/tmp/A"))   // duplicate path: no-op
        m.addFolder(URL(fileURLWithPath: "/tmp/B"))
        #expect(m.folders.map(\.path) == ["/tmp/A", "/tmp/B"])
    }

    @Test("[watch-folders] removing a folder drops it from the list")
    func removeDropsFolder() {
        let m = makeManager(freshDefaults())
        m.addFolder(URL(fileURLWithPath: "/tmp/A"))
        m.addFolder(URL(fileURLWithPath: "/tmp/B"))
        m.removeFolder(m.folders[0])
        #expect(m.folders.map(\.path) == ["/tmp/B"])
    }

    @Test("[watch-persistence] watched folders persist across instances")
    func foldersPersist() {
        let d = freshDefaults()
        let first = makeManager(d)
        first.addFolder(URL(fileURLWithPath: "/tmp/A"))
        first.addFolder(URL(fileURLWithPath: "/tmp/B"))

        let reloaded = makeManager(d)
        #expect(reloaded.folders.map(\.path) == ["/tmp/A", "/tmp/B"])
    }

    @Test("[watch-enabled] the enabled flag persists across instances")
    func enabledPersists() {
        let d = freshDefaults()
        let first = makeManager(d)
        #expect(first.enabled == false)   // default
        first.enabled = true

        let reloaded = makeManager(d)
        #expect(reloaded.enabled)
    }
}
