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
    private var seen: [String: Set<String>] = [:]      // folder path -> {"name|mtime"}
    private var pendingScan: Set<String> = []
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
        seen.removeAll()
    }

    private func startMonitoring(_ folder: WatchedFolder) {
        guard monitors[folder.path] == nil else { return }
        // Baseline: existing files are considered already handled, so only new ones get optimized.
        seen[folder.path] = currentKeys(in: folder.url)
        let path = folder.path
        let monitor = FolderMonitor(url: folder.url) { [weak self] in
            Task { @MainActor in self?.scheduleScan(path) }
        }
        monitor.start()
        monitors[folder.path] = monitor
    }

    private func scheduleScan(_ folderPath: String) {
        guard !pendingScan.contains(folderPath) else { return }
        pendingScan.insert(folderPath)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))   // coalesce bursts, let copies finish
            pendingScan.remove(folderPath)
            await scan(folderPath)
        }
    }

    private func scan(_ folderPath: String) async {
        let dir = URL(fileURLWithPath: folderPath)
        let files = imageFiles(in: dir)
        for url in files {
            let key = fileKey(url)
            if seen[folderPath]?.contains(key) == true { continue }
            seen[folderPath, default: []].insert(key)
            await optimizeWatched(url, folderPath: folderPath)
        }
    }

    private func optimizeWatched(_ url: URL, folderPath: String) async {
        let settings = currentOptimizeSettings()
        do {
            let outcome = try await optimizer.optimize(input: url, destination: .overwrite, settings: settings)
            // Record the post-optimize key too, so our own write does not re-trigger processing.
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
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        // Skip our own suffix outputs (e.g. *.min.svg) to avoid reprocessing loops.
        return urls.filter { AppEngines.isSupported($0) && !$0.deletingPathExtension().lastPathComponent.hasSuffix(".min") }
    }

    private func currentKeys(in dir: URL) -> Set<String> {
        Set(imageFiles(in: dir).map(fileKey))
    }

    private func fileKey(_ url: URL) -> String {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        return "\(url.lastPathComponent)|\(Int(mtime))"
    }
}
