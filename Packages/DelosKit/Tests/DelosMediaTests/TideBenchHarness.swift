import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DelosMedia

/// The DELOS Tide bench on this Mac's GPU, as Android's `TideDumpInstrumentation` runs it on the Odin: per case `id z a b
/// intervalMs t` of a cases file (a gap first, then z, a and b, so the pair (a, b) has a field before it for the pre-shift
/// and the camera's fast flag) the frame at t between a and b is written as `<id>_interp.png`. Runs only with
/// `DELOS_TIDE_BENCH` set to the folder that holds the cases file and `frames/`; `DELOS_TIDE_BENCH_CASES` names the cases
/// file (default `cases.txt`), `DELOS_TIDE_BENCH_OUT` the output folder (default `out-apple` next to that folder).
@Suite struct TideBenchHarness {
    static let folder = ProcessInfo.processInfo.environment["DELOS_TIDE_BENCH"]

    @Test(.enabled(if: folder != nil)) func interpolatesTheBenchCases() throws {
        let environment = ProcessInfo.processInfo.environment
        let push = URL(fileURLWithPath: try #require(Self.folder))
        let cases = try String(contentsOf: push.appendingPathComponent(environment["DELOS_TIDE_BENCH_CASES"] ?? "cases.txt"), encoding: .utf8)
        let out = URL(fileURLWithPath: environment["DELOS_TIDE_BENCH_OUT"]
            ?? push.deletingLastPathComponent().appendingPathComponent("out-apple").path)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var rig: TideRig?
        var count = 0, gpu: [Double] = []
        for line in cases.split(separator: "\n") {
            let f = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard f.count >= 6, let t = Float(f[5]) else { continue }
            let pictures = try f[1...3].map { try Self.load(push.appendingPathComponent("frames/\($0).png")) }
            let size = pictures[0]
            if rig == nil || rig?.width != size.width || rig?.height != size.height {
                rig = try TideRig(width: size.width, height: size.height)
            }
            let tide = try #require(rig)
            try tide.feed(pictures[0].bgra, anchor: nil, startedOver: true)
            try tide.feed(pictures[1].bgra, anchor: 0.5)
            try tide.feed(pictures[2].bgra, anchor: t)
            gpu.append(try tide.step(t))
            try Self.save(tide.pixels(), width: size.width, height: size.height, to: out.appendingPathComponent("\(f[0])_interp.png"))
            count += 1
        }
        let fast = rig?.tide.camera.map { "\($0.fastPairs) of \($0.pairs)" } ?? "off"
        print("Tide bench: \(count) cases into \(out.path); step GPU median \(gpu.sorted()[gpu.count / 2]) ms; camera search on \(fast) pairs")
        #expect(count > 0)
    }

    static func load(_ url: URL) throws -> (bgra: [UInt8], width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)
        return (bytes, width, height)
    }

    static func save(_ bgra: [UInt8], width: Int, height: Int, to url: URL) throws {
        var bytes = bgra
        let image = try bytes.withUnsafeMutableBytes { buffer -> CGImage in
            let context = try #require(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            return try #require(context.makeImage())
        }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
