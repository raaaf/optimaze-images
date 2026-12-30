import Foundation
import Observation
import OptimizerCore

struct WatchedFolder: Identifiable, Codable, Equatable {
    var id: String { path }
    let path: String
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
}

/// Watches user-chosen folders and auto-optimizes image files that appear after watching starts.
/// Existing files are baselined (not touched); only new/changed files are optimized, in place.
@MainActor
@Observable
final class WatchManager {
    static let shared = WatchManager()

    private(set) var folders: [WatchedFolder] = []
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Keys.enabled)
            enabled ? startAll() : stopAll()
        }
    }

    private var monitors: [String: any FolderMonitoring] = [:]
    private var resolvedFolder: [String: String] = [:]  // folder path -> symlink-resolved path
    private var seen: Set<String> = []                  // file keys already handled (incl. our outputs)
    private var pendingPaths: [String: Set<String>] = [:]
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private let optimizer: any ImageOptimizing
    private let defaults: UserDefaults
    private let makeMonitor: (URL, @escaping @Sendable ([String]) -> Void) -> any FolderMonitoring

    private enum Keys {
        static let folders = "watchedFolders"
        static let enabled = "watchEnabled"
    }

    /// Production uses standard defaults + real FSEvents monitors; tests inject an ephemeral defaults
    /// suite and a no-op monitor factory to exercise add/remove/persist/enable without FSEvents.
    init(defaults: UserDefaults = .standard,
         makeMonitor: @escaping (URL, @escaping @Sendable ([String]) -> Void) -> any FolderMonitoring
            = { FolderMonitor(url: $0, onPaths: $1) },
         optimizer: any ImageOptimizing = AppEngines.makeOptimizer()) {
        self.optimizer = optimizer
        self.defaults = defaults
        self.makeMonitor = makeMonitor
        enabled = defaults.bool(forKey: Keys.enabled)
        if let data = defaults.data(forKey: Keys.folders),
           let decoded = try? JSONDecoder().decode([WatchedFolder].self, from: data) {
            folders = decoded
        }
        if enabled { startAll() }
    }

    // MARK: - Folder management

    func addFolder(_ url: URL) {
        let folder = WatchedFolder(path: url.path)
        guard !folders.contains(folder) else { return }
        folders.append(folder)
        persist()
        if enabled { startMonitoring(folder) }
    }

    func removeFolder(_ folder: WatchedFolder) {
        monitors[folder.path]?.stop()
        monitors[folder.path] = nil
        debounceTasks[folder.path]?.cancel()
        debounceTasks[folder.path] = nil
        pendingPaths[folder.path] = nil
        resolvedFolder[folder.path] = nil
        folders.removeAll { $0 == folder }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(folders) {
            defaults.set(data, forKey: Keys.folders)
        }
    }

    // MARK: - Monitoring

    private func startAll() { folders.forEach(startMonitoring) }
    private func stopAll() {
        monitors.values.forEach { $0.stop() }
        monitors.removeAll()
        debounceTasks.values.forEach { $0.cancel() }
        debounceTasks.removeAll()
        pendingPaths.removeAll()
        resolvedFolder.removeAll()
        seen.removeAll()
    }

    private func startMonitoring(_ folder: WatchedFolder) {
        guard monitors[folder.path] == nil else { return }
        let folderPath = folder.path
        resolvedFolder[folderPath] = folder.url.resolvingSymlinksInPath().path
        // FSEvents (since-now) reports only changes after start, so existing files are never touched
        // and there is no baseline directory scan.
        let monitor = makeMonitor(folder.url) { paths in
            Task { @MainActor [weak self] in self?.enqueue(paths, folderPath: folderPath) }
        }
        monitor.start()
        monitors[folderPath] = monitor
    }

    private func enqueue(_ paths: [String], folderPath: String) {
        guard let resolved = resolvedFolder[folderPath] else { return }
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let parent = url.resolvingSymlinksInPath().deletingLastPathComponent().path
            guard WatchFilter.accepts(url: url, resolvedParentPath: parent, resolvedFolderPath: resolved) else { continue }
            pendingPaths[folderPath, default: []].insert(path)
        }
        guard pendingPaths[folderPath]?.isEmpty == false else { return }
        scheduleProcess(folderPath)
    }

    private func scheduleProcess(_ folderPath: String) {
        guard debounceTasks[folderPath] == nil else { return }
        debounceTasks[folderPath] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))   // coalesce bursts, let copies finish
            guard let self, !Task.isCancelled else { self?.debounceTasks[folderPath] = nil; return }
            await self.processPending(folderPath)
            self.debounceTasks[folderPath] = nil
            // Events die waehrend der Verarbeitung kamen, bekommen ihren eigenen Debounce-Zyklus.
            if self.pendingPaths[folderPath]?.isEmpty == false { self.scheduleProcess(folderPath) }
        }
    }

    private func processPending(_ folderPath: String) async {
        let paths = pendingPaths[folderPath] ?? []
        pendingPaths[folderPath] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard let vals = try? url.resourceValues(
                    forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                  vals.isSymbolicLink != true, vals.isRegularFile == true else { continue }
            let key = fileKey(url, vals: vals)
            if seen.contains(key) { continue }
            // Only touch files that have stopped changing, so a half-written copy is never optimized.
            guard await isStable(url) else { continue }   // not marked seen -> retried on next event
            seen.insert(key)
            await optimizeWatched(url)
        }
    }

    private func optimizeWatched(_ url: URL) async {
        let settings = currentOptimizeSettings()
        do {
            let outcome = try await optimizer.optimize(input: url, destination: .overwrite, settings: settings)
            // Record the post-optimize keys too, so our own write does not re-trigger processing:
            // the input, and the output, which has a new name after a format change.
            seen.insert(fileKey(url))
            if let output = outcome.outputURL { seen.insert(fileKey(output)) }
            if outcome.didImprove {
                let saved = Int((outcome.savings * 100).rounded())
                NotificationManager.notify(title: "Automatisch verkleinert",
                                           body: "\(url.lastPathComponent) (−\(saved)%)")
            }
        } catch {
            // Datei bleibt unveraendert; nichts wird zerstoert (Optimizer validiert vor dem Schreiben).
        }
    }

    // MARK: - Helpers

    /// True if the file's size and mtime are unchanged across a short interval (i.e. not mid-write).
    private func isStable(_ url: URL) async -> Bool {
        func snapshot() -> (Int, Date)? {
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = v.fileSize, let date = v.contentModificationDate else { return nil }
            return (size, date)
        }
        guard let first = snapshot() else { return false }
        try? await Task.sleep(for: .milliseconds(400))
        guard let second = snapshot() else { return false }
        return first == second
    }

    private func fileKey(_ url: URL, vals: URLResourceValues? = nil) -> String {
        let v = vals ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]))
        let mtime = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = v?.fileSize ?? 0
        return WatchFilter.fileKey(path: url.path, mtime: mtime, size: size)
    }
}
