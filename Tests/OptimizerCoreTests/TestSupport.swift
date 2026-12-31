import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import Testing
@testable import OptimizerCore

/// Engines/bin resolved relative to this source file: Tests/OptimizerCoreTests/ -> repo root.
var enginesBin: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Engines/bin", isDirectory: true)
}

func locator() -> EngineLocator { EngineLocator(searchPaths: [enginesBin]) }

func has(_ names: String...) -> Bool {
    let loc = locator(); return names.allSatisfy { loc.url(for: $0) != nil }
}

/// Temp directory, removed by the caller's `defer`.
func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// Executable stubs so `EngineLocator.require` resolves a name without the real binary.
func stubEngines(_ names: [String]) throws -> EngineLocator {
    let dir = try tempDir()
    for name in names {
        let url = dir.appendingPathComponent(name)
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    return EngineLocator(searchPaths: [dir])
}

/// Writes an RGBA PNG. `transparent` puts real transparency on the left edge; otherwise fully opaque.
func writePNG(at url: URL, size: Int = 64, transparent: Bool) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for y in 0..<size {
        for x in 0..<size {
            let a = transparent ? Double(x) / Double(size) : 1.0
            ctx.setFillColor(CGColor(red: Double(x) / Double(size), green: Double(y) / Double(size), blue: 0.5, alpha: a))
            ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
    }
    let cg = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    #expect(CGImageDestinationFinalize(dest))
}

/// Writes a single-color (graphic) PNG: few distinct colors.
func writeGraphicPNG(at url: URL, size: Int = 64) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    let cg = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, nil)
    #expect(CGImageDestinationFinalize(dest))
}

func makePhotoJPEG(at url: URL, quality: Double = 0.97, size: Int = 320) throws {
    let bpr = size * 4
    var px = [UInt8](repeating: 0, count: bpr * size)
    for y in 0..<size {
        for x in 0..<size {
            let fx = Double(x) / Double(size), fy = Double(y) / Double(size)
            let o = y * bpr + x * 4
            px[o] = UInt8(255 * (0.5 + 0.5 * sin(fx * 25)))
            px[o + 1] = UInt8(255 * (0.5 + 0.5 * sin((fx + fy) * 18)))
            px[o + 2] = UInt8(255 * fy)
            px[o + 3] = 255
        }
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: bpr, space: cs,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!,
        [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
}
