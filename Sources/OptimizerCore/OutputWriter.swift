import Darwin
import Foundation

/// Where optimized files go. Overwrite is the default frictionless behavior.
public enum OutputDestination: Sendable, Equatable {
    /// Replace the original atomically (only after validation).
    case overwrite
    /// Write a sibling copy: `name.<suffix>.<ext>` (e.g. `photo.min.jpg`).
    case suffix(String)
    /// Write into a fixed folder, keeping the original file name (`name-2.ext`, ... if taken).
    case folder(URL)
}

public enum OutputWriterError: Error, Sendable {
    case writeFailed(String)
}

/// Places an optimized temp file at its final destination safely.
public struct OutputWriter: Sendable {
    public init() {}

    /// Moves `optimizedTemp` to its final location per `destination`. The bytes were already
    /// validated by the caller. Returns the final URL. For overwrite, the replacement is atomic.
    public func write(
        optimizedTemp: URL,
        original: URL,
        outputExtension: String,
        destination: OutputDestination
    ) throws -> URL {
        let fm = FileManager.default
        switch destination {
        case .overwrite:
            if original.pathExtension.lowercased() == outputExtension.lowercased() {
                // Same format: atomic in-place replacement, preserving the original's location.
                return try staging(optimizedTemp, in: original.deletingLastPathComponent(), fm: fm) { staged in
                    let result = try fm.replaceItemAt(original, withItemAt: staged)
                    return (result as URL?) ?? original
                }
            } else {
                // Format changed: write next to the original under a free name, then drop the old file.
                let dest = try moveToFreeName(
                    optimizedTemp, in: original.deletingLastPathComponent(),
                    stem: original.deletingPathExtension().lastPathComponent, extension: outputExtension, fm: fm)
                try? fm.removeItem(at: original)
                return dest
            }

        case .suffix(let rawSuffix):
            // Sanitize: a suffix is a filename fragment, never a path. Strip separators and dots
            // so it cannot redirect the write outside the original's directory (path traversal).
            let suffix = Self.sanitizeSuffix(rawSuffix)
            let base = original.deletingPathExtension().lastPathComponent
            let dir = original.deletingLastPathComponent()
            let dest = dir.appendingPathComponent("\(base).\(suffix).\(outputExtension)")
            try staging(optimizedTemp, in: dir, fm: fm) { try replace(at: dest, with: $0, fm: fm) }
            return dest

        case .folder(let folder):
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return try moveToFreeName(
                optimizedTemp, in: folder,
                stem: original.deletingPathExtension().lastPathComponent, extension: outputExtension, fm: fm)
        }
    }

    /// The temp file may sit on another volume, where neither `replaceItemAt` nor a rename works.
    /// Brings it into the destination directory under a hidden unique name, then runs `place`.
    private func staging<T>(_ temp: URL, in directory: URL, fm: FileManager, place: (URL) throws -> T) throws -> T {
        let staged = directory.appendingPathComponent(".optimize-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staged) }   // no-op once `place` has moved it
        try fm.moveItem(at: temp, to: staged)
        return try place(staged)
    }

    /// Moves `temp` to `directory/stem.ext`, else `stem-2.ext`, `stem-3.ext`, ... without ever
    /// replacing a file, also when parallel jobs want the same name.
    private func moveToFreeName(
        _ temp: URL, in directory: URL, stem: String, extension ext: String, fm: FileManager
    ) throws -> URL {
        try staging(temp, in: directory, fm: fm) { staged in
            var dest = directory.appendingPathComponent("\(stem).\(ext)")
            var number = 2
            while try !renameExclusively(staged, to: dest) {
                dest = directory.appendingPathComponent("\(stem)-\(number).\(ext)")
                number += 1
            }
            return dest
        }
    }

    /// False when the name is taken. `FileManager.moveItem` alone only checks and then renames.
    private func renameExclusively(_ source: URL, to dest: URL) throws -> Bool {
        if renamex_np(source.path, dest.path, UInt32(RENAME_EXCL)) == 0 { return true }
        let code = errno
        if code == ENOTSUP || code == EINVAL { return try claimAndRename(source, to: dest) }
        if code == EEXIST { return false }
        throw Self.failure(code)
    }

    /// For file systems without exclusive rename or hard links (exFAT, FAT32): an empty file
    /// created exclusively claims the name, then the rename replaces only that placeholder.
    func claimAndRename(_ source: URL, to dest: URL) throws -> Bool {
        let placeholder = open(dest.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        guard placeholder >= 0 else {
            let code = errno
            if code == EEXIST { return false }
            throw Self.failure(code)
        }
        close(placeholder)
        if rename(source.path, dest.path) == 0 { return true }
        let code = errno
        unlink(dest.path)
        throw Self.failure(code)
    }

    private static func failure(_ code: Int32) -> OutputWriterError {
        .writeFailed(String(cString: strerror(code)))
    }

    /// Keeps only filename-safe characters so a suffix cannot contain path separators or `..`.
    static func sanitizeSuffix(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = String(raw.unicodeScalars.filter { allowed.contains($0) })
        return cleaned.isEmpty ? "min" : cleaned
    }

    private func replace(at dest: URL, with temp: URL, fm: FileManager) throws {
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: dest)
        }
    }
}
