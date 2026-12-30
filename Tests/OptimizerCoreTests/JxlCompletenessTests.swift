import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OptimizerCore

/// ImageIO decodes a cut-off JPEG XL without complaint, and a bare codestream (FF 0A) carries no
/// length to check it against. The fixtures are 32x32 `cjxl` outputs (ImageIO cannot write JXL).
@Suite("JPEG XL and box completeness")
struct JxlCompletenessTests {

    /// Boxed: signature, ftyp, jxlp 0, brob (Exif), final jxlp.
    private static let boxed = Data(base64Encoded: "AAAADEpYTCANCocKAAAAFGZ0eXBqeGwgAAAAAGp4bCAAAAATanhscAAAAAD/CkdAQnEhAAAAPWJyb2JFeGlmGzsAAATG4PqHgad58gkmWnTHOB7U1oXuwTYbPGR7I6AQygy9DeQWt6RIYn19r95SAAAAAedqeGxwgAAAAQATiAIAUAe1n+AljM32wiBhBorFRiAn21HatkCrQXDBIDhw4EDhwwVD+eYHjSj1vWBlObjnwJ23qyaHUSWHpdRcBoXv9ZH+kJ8lP97ZAdu+vAqjWY9PHr8VUzd0Utk4wkUrygwAqJCClQZbInm8y5sj744XUyugRIcAIDrL4Xg5vcKXB0vByGfprZZtGAwnNOgJI8EdHeGUckqogMQXpkIRmWHSkn8lBbBTg4dk1yEfMlhxiWrgu/b9s6/VaKlw3ybkv95jDL+HbjoIHti5KjcwU3TcFzzblFx8BIakMediIsFmhLQYKBDWO4OgnXfEOgvhoK0yH+YbzuZZQ6Ui2uVtHx8lrWZ4G4Nw+2IiGQJKRNbUea85BZw6TPuX+j1O2NwQdljOulFOAih1HG98SgrS5DCQzbhEJGTFcA4OUZfg6zg5yY2rHlXwN9X8D5CULorPaU6OpZPw2DqOXjoWjzJvoj4ZP7OQ+nGOuK46uUbUFOhhCAhgxl6bSmQD1F1/DrYWi0Z7Fpe5YMuiWT+riXcEeLsdX20GFR/+/c803b5iHRs4sglLSJzINAam/zwOLtA4t3FqFH5gNcroiUFlQ4qzTe04r9sJ+HiP+wBiHQ4qMMLRDoF4b2M5yxE=")!
    private static let bare = Data(base64Encoded: "/wpHQEJxIQATiAIAUAe1n+AljM32wiBhBorFRiAn21HatkCrQXDBIDhw4EDhwwVD+eYHjSj1vWBlObjnwJ23qyaHUSWHpdRcBoXv9ZH+kJ8lP97ZAdu+vAqjWY9PHr8VUzd0Utk4wkUrygwAqJCClQZbInm8y5sj744XUyugRIcAIDrL4Xg5vcKXB0vByGfprZZtGAwnNOgJI8EdHeGUckqogMQXpkIRmWHSkn8lBbBTg4dk1yEfMlhxiWrgu/b9s6/VaKlw3ybkv95jDL+HbjoIHti5KjcwU3TcFzzblFx8BIakMediIsFmhLQYKBDWO4OgnXfEOgvhoK0yH+YbzuZZQ6Ui2uVtHx8lrWZ4G4Nw+2IiGQJKRNbUea85BZw6TPuX+j1O2NwQdljOulFOAih1HG98SgrS5DCQzbhEJGTFcA4OUZfg6zg5yY2rHlXwN9X8D5CULorPaU6OpZPw2DqOXjoWjzJvoj4ZP7OQ+nGOuK46uUbUFOhhCAhgxl6bSmQD1F1/DrYWi0Z7Fpe5YMuiWT+riXcEeLsdX20GFR/+/c803b5iHRs4sglLSJzINAam/zwOLtA4t3FqFH5gNcroiUFlQ4qzTe04r9sJ+HiP+wBiHQ4qMMLRDoF4b2M5yxE=")!

    private func file(_ data: Data, _ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: url)
        return url
    }

    @Test("A bare codestream is never rewritten, cut off or not", arguments: [60, 100])
    func bareCodestream(percent: Int) throws {
        let url = try file(Self.bare.prefix(Self.bare.count * percent / 100), "a.jxl")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try ContainerCheck.inspect(url) == .unverifiable)
        #expect(try ImageProbe().probe(url).isUnverifiable)
    }

    @Test("A cut-off boxed file is refused, also when cut between two boxes", arguments: [112, 359, 593])
    func cutBoxed(length: Int) throws {
        let url = try file(Self.boxed.prefix(length), "a.jxl")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: ImageProbeError.self) { try ImageProbe().probe(url) }
    }

    @Test("A complete boxed file is accepted")
    func completeBoxed() throws {
        let url = try file(Self.boxed, "a.jxl")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try !ImageProbe().probe(url).isUnverifiable)
    }

    @Test("An AVIF cut right before its picture data is refused")
    func avifWithoutData() throws {
        let url = try file(Data(), "a.avif")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.avif" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        #expect(try ContainerCheck.inspect(url) == .complete)

        let full = try Data(contentsOf: url)
        let type = try #require(full.range(of: Data("mdat".utf8)))
        try full.prefix(type.lowerBound - 4).write(to: url)

        #expect(try ContainerCheck.inspect(url) == .truncated)
    }
}
