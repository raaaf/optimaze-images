import Foundation

public enum OptimizeMode: String, Sendable {
    /// Keep the input format; pick the best encoder for that format.
    case safe
    /// Allow switching to the smallest format (AVIF/JXL/WebP) at the same perceptual quality.
    case maximal
}

public struct OptimizeSettings: Sendable {
    /// Target SSIMULACRA2 score for the lossy path. `nil` = lossless only.
    public var targetScore: Double?
    /// Acceptance band around the target so the search does not oscillate at the boundary.
    public var tolerance: Double
    /// Hard cap on encode+score iterations per lossy encoder.
    public var maxIterations: Int
    /// Safe (keep format) or maximal (allow format change).
    public var mode: OptimizeMode
    /// Strip non-essential metadata (keeps ICC).
    public var stripMetadata: Bool

    public init(targetScore: Double? = nil, tolerance: Double = 1.0, maxIterations: Int = 6, mode: OptimizeMode = .safe, stripMetadata: Bool = false) {
        self.targetScore = targetScore
        self.tolerance = tolerance
        self.maxIterations = maxIterations
        self.mode = mode
        self.stripMetadata = stripMetadata
    }

    public static let lossless = OptimizeSettings(targetScore: nil)
}

public struct OptimizeOutcome: Sendable {
    public let input: URL
    public let outputURL: URL?
    public let originalBytes: Int
    public let optimizedBytes: Int
    public let usedEncoder: EncoderID?
    public let score: Double?
    public let didImprove: Bool
    public let probe: ImageProbeResult

    public init(input: URL, outputURL: URL?, originalBytes: Int, optimizedBytes: Int,
                usedEncoder: EncoderID?, score: Double?, didImprove: Bool, probe: ImageProbeResult) {
        self.input = input
        self.outputURL = outputURL
        self.originalBytes = originalBytes
        self.optimizedBytes = optimizedBytes
        self.usedEncoder = usedEncoder
        self.score = score
        self.didImprove = didImprove
        self.probe = probe
    }

    public var savings: Double {
        guard originalBytes > 0 else { return 0 }
        return 1.0 - Double(optimizedBytes) / Double(originalBytes)
    }
}

public enum OptimizerError: Error, Sendable, CustomStringConvertible {
    case unsupportedFormat(ImageFormat)
    public var description: String {
        switch self {
        case .unsupportedFormat(let f): "No encoder available for \(f.rawValue)."
        }
    }
}

/// The core: probe -> build per-format candidates (lossless + lossy) -> for each lossy encoder run
/// a perceptual binary search to the smallest quality that still meets the target score -> pick the
/// smallest valid file -> never-worsen check -> validate -> write safely.
public struct ImageOptimizer: Sendable {
    let context: EncodeContext
    let probe: ImageProbe
    let validator: Validator
    let writer: OutputWriter
    let metric: MetricService
    let log: JobLogging

    public init(
        context: EncodeContext,
        probe: ImageProbe = ImageProbe(),
        validator: Validator = Validator(),
        writer: OutputWriter = OutputWriter(),
        log: JobLogging = NullJobLog()
    ) {
        self.context = context
        self.probe = probe
        self.validator = validator
        self.writer = writer
        self.metric = MetricService(context: context)
        self.log = log
    }

    private struct Candidate {
        let id: EncoderID
        let url: URL
        let bytes: Int
        let score: Double?
        let outputFormat: ImageFormat
    }

    public func optimize(
        input: URL,
        destination: OutputDestination,
        settings: OptimizeSettings = .lossless
    ) async throws -> OptimizeOutcome {
        // SVG is XML, not raster: it bypasses the probe/metric pipeline entirely.
        if ImageFormat.from(url: input) == .svg {
            return try await optimizeSVG(input: input, destination: destination,
                                         ctx: context.with(stripMetadata: settings.stripMetadata))
        }
        let p = try probe.probe(input)
        let originalBytes = try fileSize(input)
        let ctx = context.with(stripMetadata: settings.stripMetadata)

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let (lossless, lossy) = candidates(for: p, settings: settings)
        var found: [Candidate] = []

        // Lossless candidates (no score needed; they are pixel-identical).
        for adapter in lossless where adapter.canEncode(from: p.format, hasAlpha: p.hasAlpha) {
            let tmp = tmpDir.appendingPathComponent("\(adapter.id.rawValue)-\(UUID().uuidString).\(adapter.outputFormat.defaultExtension)")
            do {
                try await adapter.encode(input: input, quality: nil, output: tmp, context: ctx)
                let bytes = try fileSize(tmp)
                log.log("lossless \(adapter.id.rawValue) bytes=\(bytes) (orig \(originalBytes))")
                if bytes > 0, bytes < originalBytes {
                    try validator.validate(original: p, output: tmp, stripMetadata: settings.stripMetadata)
                    found.append(Candidate(id: adapter.id, url: tmp, bytes: bytes, score: nil, outputFormat: adapter.outputFormat))
                } else {
                    try? FileManager.default.removeItem(at: tmp)
                }
            } catch {
                log.log("lossless \(adapter.id.rawValue) failed/invalid: \(error)")
                try? FileManager.default.removeItem(at: tmp)
            }
        }

        // Lossy candidates via perceptual binary search.
        if let target = settings.targetScore {
            let applicable = lossy.filter { $0.canEncode(from: p.format, hasAlpha: p.hasAlpha) }
            // Decode the reference once; it is constant across every iteration and encoder.
            let referencePNG = applicable.isEmpty ? nil : try? metric.decodeReference(input, into: tmpDir)
            if !applicable.isEmpty, referencePNG == nil {
                log.log("reference decode failed for \(input.lastPathComponent); lossy path skipped")
            }
            // The encoder input is constant too. If preparing fails, each adapter reports it.
            var lossyCtx = ctx
            if referencePNG != nil {
                let png = tmpDir.appendingPathComponent("source-\(UUID().uuidString).png")
                if (try? ImageDecoder().decodeForEncoder(input, output: png, keepMetadata: !settings.stripMetadata)) != nil {
                    lossyCtx = ctx.with(preparedSource: png)
                }
            }
            // Smallest valid result so far; an encoder that can't beat it at max compression is skipped.
            var bestBytes = found.map(\.bytes).min() ?? originalBytes
            for adapter in applicable {
                guard let referencePNG else { break }
                if let c = try await binarySearch(adapter: adapter, referencePNG: referencePNG, target: target, settings: settings, tmpDir: tmpDir, ctx: lossyCtx, input: input, bestBytes: bestBytes) {
                    do {
                        if c.bytes < originalBytes {
                            try validator.validate(original: p, output: c.url, stripMetadata: settings.stripMetadata)
                            found.append(c)
                            bestBytes = min(bestBytes, c.bytes)
                        } else {
                            try? FileManager.default.removeItem(at: c.url)
                        }
                    } catch {
                        log.log("lossy \(c.id.rawValue) invalid: \(error)")
                        try? FileManager.default.removeItem(at: c.url)
                    }
                }
            }
        }

        guard let winner = found.min(by: { $0.bytes < $1.bytes }) else {
            return OptimizeOutcome(
                input: input, outputURL: nil,
                originalBytes: originalBytes, optimizedBytes: originalBytes,
                usedEncoder: nil, score: nil, didImprove: false, probe: p
            )
        }

        let outputExtension = winner.outputFormat == p.format
            ? (input.pathExtension.isEmpty ? p.format.defaultExtension : input.pathExtension)
            : winner.outputFormat.defaultExtension
        let finalURL = try writer.write(
            optimizedTemp: winner.url, original: input,
            outputExtension: outputExtension, destination: destination
        )
        log.log("WINNER \(winner.id.rawValue) bytes=\(winner.bytes) score=\(winner.score.map { "\($0)" } ?? "lossless") -> \(finalURL.lastPathComponent)")

        return OptimizeOutcome(
            input: input, outputURL: finalURL,
            originalBytes: originalBytes, optimizedBytes: winner.bytes,
            usedEncoder: winner.id, score: winner.score, didImprove: true, probe: p
        )
    }

    /// SVG-specific lossless flow (oxvg). No probe, no metric: minify the XML, keep it only if it is
    /// smaller and still a valid SVG.
    private func optimizeSVG(input: URL, destination: OutputDestination, ctx: EncodeContext) async throws -> OptimizeOutcome {
        let originalBytes = try fileSize(input)
        let svgProbe = ImageProbeResult(
            format: .svg, width: 0, height: 0, hasAlpha: false, hasTransparency: false,
            bitDepth: 8, colorModel: .unknown, frameCount: 1, isAnimated: false, imageClass: .graphic)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let tmp = tmpDir.appendingPathComponent("out.svg")

        try await SvgAdapter().encode(input: input, quality: nil, output: tmp, context: ctx)
        let optimizedBytes = try fileSize(tmp)
        // Require both an opening and a closing svg tag, so a truncated/garbled output is rejected.
        let content = (try? String(contentsOf: tmp, encoding: .utf8)) ?? ""
        let stillValid = content.contains("<svg") && content.contains("</svg")

        guard optimizedBytes > 0, optimizedBytes < originalBytes, stillValid else {
            return OptimizeOutcome(input: input, outputURL: nil, originalBytes: originalBytes,
                                   optimizedBytes: originalBytes, usedEncoder: nil, score: nil,
                                   didImprove: false, probe: svgProbe)
        }
        // SVG optimization (oxvg) can make semantic changes that a byte/parse check cannot verify as
        // visually identical, so we NEVER overwrite the original SVG. Overwrite is downgraded to a
        // sibling copy; the user keeps the original and decides.
        let safeDestination: OutputDestination = (destination == .overwrite) ? .suffix("min") : destination
        let ext = input.pathExtension.isEmpty ? "svg" : input.pathExtension
        let finalURL = try writer.write(optimizedTemp: tmp, original: input, outputExtension: ext, destination: safeDestination)
        log.log("WINNER oxvg bytes=\(optimizedBytes) -> \(finalURL.lastPathComponent)")
        return OptimizeOutcome(input: input, outputURL: finalURL, originalBytes: originalBytes,
                               optimizedBytes: optimizedBytes, usedEncoder: .oxvg, score: nil,
                               didImprove: true, probe: svgProbe)
    }

    /// Smallest quality whose score still meets `target`. Returns the kept best candidate file.
    /// `input` is the encoder source; `referencePNG` is the pre-decoded reference used for scoring.
    private func binarySearch(
        adapter: EncoderAdapter, referencePNG: URL, target: Double,
        settings: OptimizeSettings, tmpDir: URL, ctx: EncodeContext, input: URL, bestBytes: Int
    ) async throws -> Candidate? {
        guard let range = adapter.qualityRange else { return nil }

        // Probe maximum compression (lowest quality) first. Higher quality only ever produces a
        // LARGER file, so if even this floor cannot beat the current best, this encoder is hopeless.
        let lowTmp = tmpDir.appendingPathComponent("\(adapter.id.rawValue)-floor-\(UUID().uuidString).\(adapter.outputFormat.defaultExtension)")
        do {
            try await adapter.encode(input: input, quality: range.lowerBound, output: lowTmp, context: ctx)
        } catch {
            log.log("lossy \(adapter.id.rawValue) floor encode failed: \(error)")
            try? FileManager.default.removeItem(at: lowTmp)
            return nil
        }
        let lowBytes = try fileSize(lowTmp)
        if lowBytes >= bestBytes {
            log.log("lossy \(adapter.id.rawValue) pruned: floor \(lowBytes) >= best \(bestBytes)")
            try? FileManager.default.removeItem(at: lowTmp)
            return nil
        }
        let lowScore = try await metric.score(referencePNG: referencePNG, distorted: lowTmp, scratchDir: tmpDir)
        log.log("lossy \(adapter.id.rawValue) q=\(range.lowerBound) score=\(String(format: "%.2f", lowScore)) bytes=\(lowBytes)")
        if lowScore >= target - settings.tolerance {
            // Max compression already meets the target -> nothing smaller is possible.
            return Candidate(id: adapter.id, url: lowTmp, bytes: lowBytes, score: lowScore, outputFormat: adapter.outputFormat)
        }
        // Floor fails the target; search higher quality. Discard the floor candidate.
        try? FileManager.default.removeItem(at: lowTmp)

        var lo = range.lowerBound + 1
        var hi = range.upperBound
        var best: Candidate?
        var iterations = 1   // floor probe counts as one

        while lo <= hi, iterations < settings.maxIterations {
            iterations += 1
            let mid = (lo + hi) / 2
            let tmp = tmpDir.appendingPathComponent("\(adapter.id.rawValue)-q\(mid)-\(UUID().uuidString).\(adapter.outputFormat.defaultExtension)")

            let encoded: Bool
            do {
                try await adapter.encode(input: input, quality: mid, output: tmp, context: ctx)
                encoded = true
            } catch {
                // Encode failure is not "too aggressive"; narrowing the search would skip valid
                // qualities. Stop this encoder and keep whatever it produced so far.
                log.log("lossy \(adapter.id.rawValue) q=\(mid) encode failed: \(error)")
                try? FileManager.default.removeItem(at: tmp)
                encoded = false
            }
            if !encoded { break }

            let score = try await metric.score(referencePNG: referencePNG, distorted: tmp, scratchDir: tmpDir)
            let bytes = try fileSize(tmp)
            log.log("lossy \(adapter.id.rawValue) q=\(mid) score=\(String(format: "%.2f", score)) bytes=\(bytes)")

            if score >= target - settings.tolerance {
                // Acceptable: a lower quality (smaller file) might still pass; keep this, go lower.
                if let prev = best { try? FileManager.default.removeItem(at: prev.url) }
                best = Candidate(id: adapter.id, url: tmp, bytes: bytes, score: score, outputFormat: adapter.outputFormat)
                hi = mid - 1
            } else {
                try? FileManager.default.removeItem(at: tmp)
                lo = mid + 1
            }
        }
        return best
    }

    /// Per-format candidate encoders. Lossy is skipped for inputs that need special handling
    /// (animated, CMYK, >8-bit) where the metric path is unsafe.
    private func candidates(for p: ImageProbeResult, settings: OptimizeSettings)
        -> (lossless: [EncoderAdapter], lossy: [EncoderAdapter])
    {
        let allowLossy = settings.targetScore != nil && !p.needsSpecialHandling
        let cross = (allowLossy && settings.mode == .maximal) ? crossFormatCandidates(for: p, policy: .boundedAugment) : []

        // Every candidate would drop the appended payload, so there is none.
        if p.hasTrailingData { return ([], []) }

        switch p.format {
        case .jpeg:
            let lossy = allowLossy
                ? [MozjpegAdapter(keepFullChroma: p.imageClass == .graphic)] + cross
                : []
            return ([JpegtranAdapter()], lossy)
        case .png:
            // pngquant preserves alpha; skip it only for >8-bit / animated where palette is unsafe.
            let lossy = allowLossy ? [PngquantAdapter()] + cross : []
            return ([OxipngAdapter()], lossy)
        case .gif:
            // GIF stays GIF (lossless). Animated-GIF cross-format would need gif2webp; deferred.
            return ([GifsicleAdapter()], [])
        case .heic, .tiff, .webp, .avif, .jxl:
            // No same-format re-encoder is bundled for these; optimize by re-encoding to the best
            // modern format via the full competition. Output format changes (which is the point).
            return ([], allowLossy ? crossFormatCandidates(for: p, policy: .fullCompetition) : [])
        default:
            return ([], [])
        }
    }

    /// How many cross-format encoders to enter into the competition.
    private enum CrossFormatPolicy {
        /// Decode-only inputs have no same-format fallback, so try every modern format:
        /// JPEG (opaque only), AVIF, JXL, WebP.
        case fullCompetition
        /// Maximal mode already has a same-format lossy candidate, so add only the 2 strongest
        /// cross-format encoders per image class to keep the competition bounded.
        case boundedAugment
    }

    /// Cross-format lossy candidates. Both policies key off the photo/graphic class (which selects
    /// 4:4:4 vs 4:2:0 chroma); a single entry point keeps the two selections from drifting apart.
    private func crossFormatCandidates(for p: ImageProbeResult, policy: CrossFormatPolicy) -> [EncoderAdapter] {
        let graphic = p.imageClass == .graphic
        switch policy {
        case .fullCompetition:
            var set: [EncoderAdapter] = []
            // JPEG only when there is no real transparency; a present-but-opaque alpha is safe to drop.
            if !p.hasTransparency { set.append(MozjpegAdapter(keepFullChroma: graphic)) }
            set.append(AvifAdapter(keepFullChroma: graphic))
            set.append(JxlAdapter())
            set.append(WebpAdapter())
            return set
        case .boundedAugment:
            // Synthetic content: WebP and 4:4:4 AVIF handle flat regions and edges.
            // Photos: AVIF (libaom tune=iq) and JXL lead.
            return graphic ? [WebpAdapter(), AvifAdapter(keepFullChroma: true)] : [AvifAdapter(), JxlAdapter()]
        }
    }

    private func fileSize(_ url: URL) throws -> Int {
        try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }
}
