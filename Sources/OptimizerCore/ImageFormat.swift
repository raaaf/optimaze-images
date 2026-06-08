import Foundation

public enum ImageFormat: String, Sendable, CaseIterable {
    case jpeg, png, webp, avif, jxl, gif, svg, heic, tiff

    /// Best-effort detection from a file extension.
    public static func from(pathExtension ext: String) -> ImageFormat? {
        switch ext.lowercased() {
        case "jpg", "jpeg", "jpe": .jpeg
        case "png": .png
        case "webp": .webp
        case "avif": .avif
        case "jxl": .jxl
        case "gif": .gif
        case "svg": .svg
        case "heic", "heif": .heic
        case "tif", "tiff": .tiff
        default: nil
        }
    }

    public static func from(url: URL) -> ImageFormat? {
        from(pathExtension: url.pathExtension)
    }

    public var defaultExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .webp: "webp"
        case .avif: "avif"
        case .jxl: "jxl"
        case .gif: "gif"
        case .svg: "svg"
        case .heic: "heic"
        case .tiff: "tiff"
        }
    }
}

public enum EncoderID: String, Sendable {
    case jpegtran, mozjpeg, jpegli
    case oxipng, pngquant
    case cwebp
    case avifenc
    case cjxl
    case gifsicle
    case oxvg
}
