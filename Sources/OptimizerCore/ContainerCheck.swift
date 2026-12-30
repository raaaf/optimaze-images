import Foundation

/// ImageIO decodes many cut-off files without complaint (blank or partial picture), so the
/// container itself has to say whether all of it is there. Formats are told apart by magic bytes.
/// Not covered: BigTIFF.
enum ContainerCheck {
    enum Verdict: Equatable {
        case complete
        case truncated
        /// A JPEG followed by more than zero padding (motion photo video, appended images).
        case trailingData
        /// Nothing says how long the file should be (bare JPEG XL codestream), so it is not rewritten.
        case unverifiable
    }

    static func inspect(_ url: URL) throws -> Verdict {
        try Data(contentsOf: url, options: .mappedIfSafe).withUnsafeBytes { inspect($0) }
    }

    private static func inspect(_ b: UnsafeRawBufferPointer) -> Verdict {
        func starts(_ text: String, at offset: Int = 0) -> Bool {
            b.count >= offset + text.utf8.count && text.utf8.enumerated().allSatisfy { b[offset + $0.offset] == $0.element }
        }
        if b.count > 2, b[0] == 0xFF, b[1] == 0xD8 { return jpeg(b) }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0x0A { return .unverifiable }   // bare JPEG XL
        if b.count > 8, b[0] == 0x89, starts("PNG", at: 1) { return png(b) }
        if starts("ftyp", at: 4) || starts("JXL ", at: 4) { return boxes(b) }
        if starts("RIFF"), starts("WEBP", at: 8) { return number(b, 4, 4, little: true) <= b.count - 8 ? .complete : .truncated }
        if starts("GIF8") { return gif(b) }
        if starts("II*\0") { return tiff(b, little: true) }
        if starts("MM\0*") { return tiff(b, little: false) }
        return .complete
    }

    /// Unsigned integer of `size` bytes. The caller has checked the bounds.
    private static func number(_ b: UnsafeRawBufferPointer, _ offset: Int, _ size: Int, little: Bool = false) -> Int {
        (0..<size).reduce(0) { $0 << 8 | Int(b[offset + (little ? size - 1 - $1 : $1)]) }
    }

    /// Segments are skipped by their length (an EXIF thumbnail has its own end marker). Entropy
    /// data has no length: stuffed bytes and restart markers are passed over until the next marker.
    private static func jpeg(_ b: UnsafeRawBufferPointer) -> Verdict {
        var i = 2
        while i < b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            while i < b.count, b[i] == 0xFF { i += 1 }
            guard i < b.count else { break }
            let marker = b[i]
            i += 1
            switch marker {
            case 0xD9:
                return b[i...].allSatisfy { $0 == 0 } ? .complete : .trailingData
            case 0x00, 0x01, 0xD0...0xD8:
                continue
            default:
                guard i + 2 <= b.count else { return .truncated }
                let length = number(b, i, 2)
                guard length >= 2, length <= b.count - i else { return .truncated }
                i += length
            }
        }
        return .truncated
    }

    private static func png(_ b: UnsafeRawBufferPointer) -> Verdict {
        var i = 8
        while i + 12 <= b.count {
            let length = number(b, i, 4)
            guard length <= b.count - i - 12 else { break }
            if number(b, i + 4, 4) == 0x4945_4E44 { return .complete }   // IEND
            i += 12 + length
        }
        return .truncated
    }

    /// ISO base media (HEIC, AVIF, JXL container): every top-level box must fit into the file, and
    /// the picture data must be among them (a cut between two boxes leaves only whole ones).
    private static func boxes(_ b: UnsafeRawBufferPointer) -> Verdict {
        var i = 0
        var hasData = false   // `mdat`, `jxlc`, or the `jxlp` part flagged as the last one
        while i < b.count {
            guard b.count - i >= 8 else {
                guard b[i...].allSatisfy({ $0 == 0 }) else { return .truncated }
                break
            }
            var size = number(b, i, 4)
            var header = 8
            let type = number(b, i + 4, 4)
            // Size 0 runs to the end of the file; for a JPEG XL codestream that leaves no length to check.
            if size == 0 { return type == 0x6A78_6C63 || type == 0x6A78_6C70 ? .unverifiable : .complete }
            if size == 1 {
                guard b.count - i >= 16 else { return .truncated }
                size = number(b, i + 8, 8)
                header = 16
            }
            guard size >= header, size <= b.count - i else { return .truncated }
            switch type {
            case 0x6D64_6174, 0x6A78_6C63: hasData = true   // mdat, jxlc
            case 0x6A78_6C70 where size > header: hasData = hasData || b[i + header] & 0x80 != 0   // jxlp
            default: break
            }
            i += size
        }
        return hasData ? .complete : .truncated
    }

    private static func gif(_ b: UnsafeRawBufferPointer) -> Verdict {
        func colorTable(_ flags: UInt8) -> Int { flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 7) + 1) }
        guard b.count > 13 else { return .truncated }
        var i = 13 + colorTable(b[10])
        while i < b.count {
            switch b[i] {
            case 0x3B: return .complete
            case 0x21: i += 2
            case 0x2C:
                guard i + 10 <= b.count else { return .truncated }
                i += 11 + colorTable(b[i + 9])
            default: return .truncated
            }
            while i < b.count, b[i] != 0 { i += Int(b[i]) + 1 }   // data sub-blocks
            i += 1
        }
        return .truncated
    }

    /// Bytes per value of each TIFF field type.
    private static let tiffTypeSizes = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4]

    /// Every directory in the main chain, the value blocks of its entries (ICC, EXIF, ...) and
    /// the strips or tiles it points to must be inside.
    private static func tiff(_ b: UnsafeRawBufferPointer, little: Bool) -> Verdict {
        func read(_ offset: Int, _ size: Int) -> Int { number(b, offset, size, little: little) }
        guard b.count >= 8 else { return .truncated }
        var directory = read(4, 4)
        var seen: Set<Int> = []
        while directory != 0, seen.insert(directory).inserted {
            guard directory + 2 <= b.count else { return .truncated }
            let end = directory + 2 + read(directory, 2) * 12
            guard end + 4 <= b.count else { return .truncated }
            var arrays: [Int: [Int]] = [:]
            for entry in stride(from: directory + 2, to: end, by: 12) {
                let tag = read(entry, 2)
                let type = read(entry + 2, 2)
                guard let size = tiffTypeSizes[type] else { continue }
                let count = read(entry + 4, 4)
                let start = count * size <= 4 ? entry + 8 : read(entry + 8, 4)
                guard count * size <= 4 || start + count * size <= b.count else { return .truncated }
                guard [273, 279, 324, 325].contains(tag) else { continue }
                arrays[tag] = (0..<count).map { read(start + $0 * size, size) }
            }
            for (offsets, lengths) in [(273, 279), (324, 325)] {
                for (offset, length) in zip(arrays[offsets] ?? [], arrays[lengths] ?? [])
                where offset + length > b.count {
                    return .truncated
                }
            }
            directory = read(end, 4)
        }
        return .complete
    }
}
