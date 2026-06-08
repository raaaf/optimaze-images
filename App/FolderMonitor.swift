import Foundation

/// Watches a single directory for content changes via a kernel file-system event source.
/// Fires `onChange` (on a background queue) whenever files are added/removed/renamed in it.
final class FolderMonitor: @unchecked Sendable {
    private let url: URL
    private let onChange: @Sendable () -> Void
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "de.rafaelalex.OptimazeImages.folder-monitor")

    init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
    }

    func start() {
        guard source == nil else { return }
        fileDescriptor = open(url.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor, eventMask: [.write, .extend, .rename], queue: queue)
        let handler = onChange
        src.setEventHandler { handler() }
        src.setCancelHandler { [fd = fileDescriptor] in close(fd) }
        source = src
        src.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }

    deinit { source?.cancel() }
}
