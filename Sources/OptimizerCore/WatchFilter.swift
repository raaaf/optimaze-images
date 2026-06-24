import Foundation

/// Pure decision logic for the folder watcher, split out of `WatchManager` so it is testable
/// without FSEvents. The watcher supplies already-resolved paths; this decides what to act on and
/// how to key a file so the watcher never reprocesses its own output.
public enum WatchFilter {
    /// True when the changed file is a direct child of the watched folder, is a supported input,
    /// and is not one of our own `.min` outputs.
    ///
    /// - `resolvedParentPath`: the file's symlink-resolved parent directory path.
    /// - `resolvedFolderPath`: the watched folder's symlink-resolved path.
    public static func accepts(url: URL, resolvedParentPath: String, resolvedFolderPath: String) -> Bool {
        // FSEvents reports the whole subtree; act only on direct children of the watched folder.
        guard resolvedParentPath == resolvedFolderPath else { return false }
        guard ImageFormat.isSupportedInput(url) else { return false }
        // Skip our own sibling copies (e.g. photo.min.jpg) so watching never loops on its output.
        if url.deletingPathExtension().lastPathComponent.hasSuffix(".min") { return false }
        return true
    }

    /// Identity of a file version: full path + sub-second mtime + size. A changed file yields a new
    /// key; our own in-place write yields a key we record so the resulting event is ignored.
    public static func fileKey(path: String, mtime: TimeInterval, size: Int) -> String {
        "\(path)|\(mtime)|\(size)"
    }
}
