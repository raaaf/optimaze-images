import Foundation
import CoreServices

/// Start/stop seam over a directory monitor, so `WatchManager` can be tested with a no-op monitor
/// instead of real FSEvents.
protocol FolderMonitoring: AnyObject {
    func start()
    func stop()
}

/// Watches a directory and reports the specific file paths that change, via FSEvents with
/// file-level granularity. Only events after `start()` are delivered (existing files are never
/// reported), and only the changed paths are passed on — no full directory re-listing.
final class FolderMonitor: FolderMonitoring, @unchecked Sendable {
    private let url: URL
    private let onPaths: @Sendable ([String]) -> Void
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "de.rafaelalex.OptimazeImages.folder-monitor")

    init(url: URL, onPaths: @escaping @Sendable ([String]) -> Void) {
        self.url = url
        self.onPaths = onPaths
    }

    func start() {
        guard stream == nil else { return }
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<FolderMonitor>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
            monitor.onPaths(paths)
        }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        // UseCFTypes is required so eventPaths is a CFArray of CFString (castable to [String]);
        // without it the callback receives a C char** and the cast crashes.
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags)
        else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}
