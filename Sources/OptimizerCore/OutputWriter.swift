import Foundation

/// Where optimized files go. Overwrite is the default frictionless behavior.
public enum OutputDestination: Sendable, Equatable {
    /// Replace the original atomically (only after validation).
    case overwrite
    /// Write a sibling copy: `name.<suffix>.<ext>` (e.g. `photo.min.jpg`).
    case suffix(String)
    /// Write into a fixed folder, keeping the original file name.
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
                let result = try fm.replaceItemAt(original, withItemAt: optimizedTemp)
                return (result as URL?) ?? original
            } else {
                // Format changed: write next to the original under a free name, then drop the old file.
                let dest = try moveToFreeName(optimizedTemp, beside: original, extension: outputExtension, fm: fm)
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
            try replace(at: dest, with: optimizedTemp, fm: fm)
            return dest

        case .folder(let folder):
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = original.deletingPathExtension().lastPathComponent
            let dest = folder.appendingPathComponent("\(name).\(outputExtension)")
            try replace(at: dest, with: optimizedTemp, fm: fm)
            return dest
        }
    }

    /// Moves `temp` to `name.ext`, else `name-2.ext`, `name-3.ext`, ... `moveItem` fails when the
    /// target exists, so no existing file is replaced and there is no check-then-act gap.
    private func moveToFreeName(_ temp: URL, beside original: URL, extension ext: String, fm: FileManager) throws -> URL {
        let stem = original.deletingPathExtension()
        var dest = stem.appendingPathExtension(ext)
        var number = 2
        while true {
            do {
                try fm.moveItem(at: temp, to: dest)
                return dest
            } catch CocoaError.fileWriteFileExists {
                dest = stem.deletingLastPathComponent()
                    .appendingPathComponent("\(stem.lastPathComponent)-\(number).\(ext)")
                number += 1
            }
        }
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
