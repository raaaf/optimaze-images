import Foundation

public enum ValidationError: Error, Sendable, CustomStringConvertible {
    case unreadableOutput
    case dimensionMismatch(expected: (Int, Int), got: (Int, Int))
    case alphaLost
    case framesLost(expected: Int, got: Int)
    case auxiliaryDataLost
    case profileLost(String)
    case captureDateLost
    case gpsLost

    public var description: String {
        switch self {
        case .unreadableOutput: "Optimized file is not a decodable image."
        case .dimensionMismatch(let e, let g):
            "Dimension mismatch: expected \(e.0)x\(e.1), got \(g.0)x\(g.1)."
        case .alphaLost: "Alpha channel was lost during optimization."
        case .framesLost(let e, let g): "Images were lost: expected \(e), got \(g)."
        case .auxiliaryDataLost: "HDR or depth data was lost during optimization."
        case .profileLost(let name): "Color profile \(name) was lost during optimization."
        case .captureDateLost: "Capture date was lost during optimization."
        case .gpsLost: "GPS location was lost during optimization."
        }
    }
}

/// Guards the "never silently damage" invariant: an optimized file must be decodable, keep the
/// display dimensions, frames, color profile and (unless stripping) date/GPS, and not drop alpha.
public struct Validator: Sendable {
    let probe: ImageProbe

    public init(probe: ImageProbe = ImageProbe()) {
        self.probe = probe
    }

    public func validate(original: ImageProbeResult, output: URL, stripMetadata: Bool = false) throws {
        let out: ImageProbeResult
        do {
            out = try probe.probe(output)
        } catch {
            throw ValidationError.unreadableOutput
        }
        guard out.width == original.width, out.height == original.height else {
            throw ValidationError.dimensionMismatch(
                expected: (original.width, original.height), got: (out.width, out.height)
            )
        }
        // Dropping a present-but-opaque alpha channel is lossless; only real transparency loss is damage.
        if original.hasTransparency && !out.hasAlpha {
            throw ValidationError.alphaLost
        }
        guard out.frameCount >= original.frameCount else {
            throw ValidationError.framesLost(expected: original.frameCount, got: out.frameCount)
        }
        guard out.auxiliaryData.isSuperset(of: original.auxiliaryData) else {
            throw ValidationError.auxiliaryDataLost
        }
        // An sRGB profile may be dropped or swapped: untagged images are read as sRGB. ImageIO names
        // its default gray for untagged grayscale files too, so that one is not a profile to lose.
        if let name = original.profileName, !name.contains("sRGB"), !name.hasPrefix("Generic Gray"),
           out.profileName != name {
            throw ValidationError.profileLost(name)
        }
        guard !stripMetadata else { return }
        if original.hasCaptureDate && !out.hasCaptureDate { throw ValidationError.captureDateLost }
        if original.hasGPS && !out.hasGPS { throw ValidationError.gpsLost }
    }
}
