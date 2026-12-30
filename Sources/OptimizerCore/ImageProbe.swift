import Foundation
import ImageIO
import CoreGraphics

public enum ColorModel: String, Sendable {
    case rgb, gray, cmyk, indexed, lab, unknown
}

public enum ImageClass: String, Sendable {
    /// Continuous-tone content (photos): many colors, soft gradients.
    case photo
    /// Synthetic content (logos, screenshots, UI): few colors, hard edges.
    case graphic
    case unknown
}

public struct ImageProbeResult: Sendable {
    public let format: ImageFormat
    /// Display dimensions: the EXIF orientation is already applied.
    public let width: Int
    public let height: Int
    /// True when the file has an alpha channel (may still be fully opaque).
    public let hasAlpha: Bool
    /// True when the alpha channel actually carries transparency (some pixel < fully opaque).
    /// Dropping a present-but-opaque alpha channel is lossless and allowed; dropping real
    /// transparency is damage.
    public let hasTransparency: Bool
    public let bitDepth: Int
    public let colorModel: ColorModel
    public let frameCount: Int
    public let isAnimated: Bool
    public let imageClass: ImageClass
    /// Name of the color profile, if the file reports one.
    public let profileName: String?
    public let hasCaptureDate: Bool
    public let hasGPS: Bool
    /// Extra image data only the original container carries, by ImageIO type: HDR gain map, depth, portrait matte.
    public let auxiliaryData: Set<String>
    /// A JPEG with a payload behind the picture that any rewrite would lose.
    public let hasTrailingData: Bool
    /// The container cannot show whether all of the file is there; a rewrite could destroy the rest.
    public let isUnverifiable: Bool

    public init(format: ImageFormat, width: Int, height: Int, hasAlpha: Bool, hasTransparency: Bool,
                bitDepth: Int, colorModel: ColorModel, frameCount: Int, isAnimated: Bool, imageClass: ImageClass,
                profileName: String? = nil, hasCaptureDate: Bool = false, hasGPS: Bool = false,
                auxiliaryData: Set<String> = [], hasTrailingData: Bool = false, isUnverifiable: Bool = false) {
        self.format = format
        self.width = width
        self.height = height
        self.hasAlpha = hasAlpha
        self.hasTransparency = hasTransparency
        self.bitDepth = bitDepth
        self.colorModel = colorModel
        self.frameCount = frameCount
        self.isAnimated = isAnimated
        self.imageClass = imageClass
        self.profileName = profileName
        self.hasCaptureDate = hasCaptureDate
        self.hasGPS = hasGPS
        self.auxiliaryData = auxiliaryData
        self.hasTrailingData = hasTrailingData
        self.isUnverifiable = isUnverifiable
    }

    /// True for inputs the lossy/metric path must not touch as-is (need conversion or lossless-only).
    public var needsSpecialHandling: Bool {
        isAnimated || frameCount > 1 || !auxiliaryData.isEmpty || colorModel == .cmyk || bitDepth > 8
    }
}

public enum ImageProbeError: Error, Sendable, CustomStringConvertible {
    case unreadable(URL)
    public var description: String {
        switch self {
        case .unreadable(let u): "Cannot read image: \(u.lastPathComponent)"
        }
    }
}

/// Inspects an image via ImageIO. This is the single source of truth for image properties;
/// the optimizer and metric service read from the probe result, never re-read the file.
public struct ImageProbe: Sendable {
    public init() {}

    public func probe(_ url: URL) throws -> ImageProbeResult {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ImageProbeError.unreadable(url)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw ImageProbeError.unreadable(url) }
        let container = try ContainerCheck.inspect(url)
        guard container != .truncated else { throw ImageProbeError.unreadable(url) }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let format = Self.detectFormat(source: source, url: url)

        let storedWidth = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let storedHeight = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let swapped = Self.swapsDimensions(Self.orientation(of: source))
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let bitDepth = props[kCGImagePropertyDepth] as? Int ?? 8
        let hasAlpha = props[kCGImagePropertyHasAlpha] as? Bool ?? false
        let colorModel = Self.colorModel(props[kCGImagePropertyColorModel] as? String)

        let animatableFormats: Set<ImageFormat> = [.gif, .png, .webp]
        let isAnimated = count > 1 && animatableFormats.contains(format)

        let scan = Self.scan(source: source)

        return ImageProbeResult(
            format: format,
            width: swapped ? storedHeight : storedWidth,
            height: swapped ? storedWidth : storedHeight,
            hasAlpha: hasAlpha,
            hasTransparency: hasAlpha && scan.hasTransparency,
            bitDepth: bitDepth,
            colorModel: colorModel,
            frameCount: count,
            isAnimated: isAnimated,
            imageClass: scan.imageClass,
            profileName: props[kCGImagePropertyProfileName] as? String,
            hasCaptureDate: exif?[kCGImagePropertyExifDateTimeOriginal] != nil,
            hasGPS: props[kCGImagePropertyGPSDictionary] != nil,
            auxiliaryData: Self.auxiliaryData(of: source),
            hasTrailingData: container == .trailingData,
            isUnverifiable: container == .unverifiable
        )
    }

    private static func auxiliaryData(of source: CGImageSource) -> Set<String> {
        let types = [
            kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap,
            kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity,
            kCGImageAuxiliaryDataTypePortraitEffectsMatte,
        ]
        return Set(types.filter { CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil }.map { $0 as String })
    }

    /// EXIF orientation (1...8) of the first image; 1 when absent or unreadable.
    static func orientation(of source: CGImageSource) -> Int {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return props?[kCGImagePropertyOrientation] as? Int ?? 1
    }

    static func orientation(of url: URL) -> Int {
        CGImageSourceCreateWithURL(url as CFURL, nil).map { orientation(of: $0) } ?? 1
    }

    static func swapsDimensions(_ orientation: Int) -> Bool {
        (5...8).contains(orientation)
    }

    private static func detectFormat(source: CGImageSource, url: URL) -> ImageFormat {
        if let uti = CGImageSourceGetType(source) as String? {
            switch uti {
            case "public.jpeg": return .jpeg
            case "public.png": return .png
            case "org.webmproject.webp", "public.webp": return .webp
            case "public.avif", "public.avis": return .avif
            case "public.jpeg-xl": return .jxl
            case "com.compuserve.gif": return .gif
            case "public.svg-image": return .svg
            case "public.heic", "public.heif": return .heic
            case "public.tiff": return .tiff
            default: break
            }
        }
        return ImageFormat.from(url: url) ?? .png
    }

    private static func colorModel(_ raw: String?) -> ColorModel {
        // ImageIO reports these as plain strings: "RGB", "Gray", "CMYK", "Lab", "Indexed".
        switch raw {
        case "RGB": .rgb
        case "Gray": .gray
        case "CMYK": .cmyk
        case "Lab": .lab
        case "Indexed": .indexed
        default: .unknown
        }
    }

    /// One thumbnail pixel pass that yields both the photo/graphic class (distinct-color count)
    /// and whether the alpha channel actually carries transparency.
    private static func scan(source: CGImageSource) -> (imageClass: ImageClass, hasTransparency: Bool) {
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return (.unknown, false)
        }
        let w = thumb.width, h = thumb.height
        guard w > 0, h > 0 else { return (.unknown, false) }

        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        // CGContext supports premultiplied (not straight) alpha; the alpha byte itself is intact,
        // which is all we need to detect transparency.
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return (.unknown, false) }
        ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: w, height: h))

        var colors = Set<UInt32>()
        var hasTransparency = false
        var i = 0
        let sampleCount = w * h
        while i < pixels.count {
            let rgba = UInt32(pixels[i]) << 24 | UInt32(pixels[i + 1]) << 16
                | UInt32(pixels[i + 2]) << 8 | UInt32(pixels[i + 3])
            colors.insert(rgba)
            if pixels[i + 3] < 250 { hasTransparency = true }
            i += 4
        }
        let uniqueRatio = Double(colors.count) / Double(max(sampleCount, 1))
        // Few distinct colors (flat regions, limited palette) => graphic.
        let imageClass: ImageClass = (colors.count <= 256 || uniqueRatio < 0.20) ? .graphic : .photo
        return (imageClass, hasTransparency)
    }
}
