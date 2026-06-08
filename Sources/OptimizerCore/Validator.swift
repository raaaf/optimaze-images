import Foundation

public enum ValidationError: Error, Sendable, CustomStringConvertible {
    case unreadableOutput
    case dimensionMismatch(expected: (Int, Int), got: (Int, Int))
    case alphaLost

    public var description: String {
        switch self {
        case .unreadableOutput: "Optimized file is not a decodable image."
        case .dimensionMismatch(let e, let g):
            "Dimension mismatch: expected \(e.0)x\(e.1), got \(g.0)x\(g.1)."
        case .alphaLost: "Alpha channel was lost during optimization."
        }
    }
}

/// Guards the "never silently damage" invariant: an optimized file must be decodable, keep the
/// original dimensions, and not drop an alpha channel the original had.
public struct Validator: Sendable {
    let probe: ImageProbe

    public init(probe: ImageProbe = ImageProbe()) {
        self.probe = probe
    }

    public func validate(original: ImageProbeResult, output: URL) throws {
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
    }
}
