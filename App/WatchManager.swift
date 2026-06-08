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
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            enabled ? startAll() : stopAll()
        }
    }
    private(set) var lastActivity: String?

    private var monitors: [String: FolderMonitor] = [:]
    private var seen: [String: Set<String>] = [:]      // folder path -> file keys already handled
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private let optimizer = AppEngines.makeOptimizer()

    private enum Keys {
        static let folders = "watchedFolders"
        static let enabled = "watchEnabled"
    }

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Keys.enabled)
        if let data = UserDefaults.standard.data(forKey: Keys.folders),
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
        seen[folder.path] = nil
        folders.removeAll { $0 == folder }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(data, forKey: Keys.folders)
        }
    }

    // MARK: - Monitoring

    private func startAll() { folders.forEach(startMonitoring) }
    private func stopAll() {
        monitors.values.forEach { $0.stop() }
        monitors.removeAll()
        debounceTasks.values.forEach { $0.cancel() }   // pending scans must not wake into a cleared baseline
        debounceTasks.removeAll()
        seen.removeAll()
    }

    private func startMonitoring(_ folder: WatchedFolder) {
        guard monitors[folder.path] == nil else { return }
        // Baseline: existing files are considered already handled, so only new ones get optimized.
        seen[folder.path] = Set(imageFiles(in: folder.url).map(fileKey))
        let path = folder.path
        let monitor = FolderMonitor(url: folder.url) {
            Task { @MainActor [weak self] in self?.scheduleScan(path) }
        }
        monitor.start()
        monitors[folder.path] = monitor
    }

    private func scheduleScan(_ folderPath: String) {
        guard debounceTasks[folderPath] == nil else { return }
        debounceTasks[folderPath] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))   // coalesce bursts, let copies finish
            self?.debounceTasks[folderPath] = nil
            if Task.isCancelled { return }
            await self?.scan(folderPath)
        }
    }

    private func scan(_ folderPath: String) async {
        let dir = URL(fileURLWithPath: folderPath)
        for url in imageFiles(in: dir) {
            let key = fileKey(url)
            if seen[folderPath]?.contains(key) == true { continue }
            // Only touch files that have stopped changing, so a half-written copy is never optimized.
            guard await isStable(url) else { continue }   // not marked seen -> retried on next event
            seen[folderPath, default: []].insert(key)
            await optimizeWatched(url, folderPath: folderPath)
        }
    }

    private func optimizeWatched(_ url: URL, folderPath: String) async {
        let settings = currentOptimizeSettings()
        do {
            let outcome = try await optimizer.optimize(input: url, destination: .overwrite, settings: settings)
            // Record the post-optimize key too, so our own in-place write does not re-trigger processing.
            seen[folderPath, default: []].insert(fileKey(url))
            if outcome.didImprove {
                let saved = Int((outcome.savings * 100).rounded())
                lastActivity = "\(url.lastPathComponent) −\(saved)%"
                NotificationManager.notify(title: "Automatisch verkleinert",
                                           body: "\(url.lastPathComponent) (−\(saved)%)")
            }
        } catch {
            // Leave the file as-is; nothing is destroyed (optimizer validates before writing).
        }
    }

    // MARK: - Helpers

    private func imageFiles(in dir: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])) ?? []
        return urls.filter { url in
            // Real files only (never follow a symlink that could point outside the folder), supported
            // format, and not one of our own ".min" outputs.
            let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard vals?.isSymbolicLink != true, vals?.isRegularFile == true else { return false }
            return AppEngines.isSupported(url) && !url.deletingPathExtension().lastPathComponent.hasSuffix(".min")
        }
    }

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

    private func fileKey(_ url: URL) -> String {
        let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = vals?.fileSize ?? 0
        return "\(url.lastPathComponent)|\(mtime)|\(size)"   // sub-second mtime + size, no collisions
    }
}
