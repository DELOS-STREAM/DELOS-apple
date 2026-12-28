#if os(macOS)
import SwiftUI
import Testing
@testable import DelosUI

/// Where a status line's dot stands, as it is drawn.
@MainActor @Suite struct StatusLineTests {
    /// The runs of columns with solid ink in [view], drawn [width] points wide at one pixel a point.
    private func runs(_ view: some View, width: Int) throws -> [ClosedRange<Int>] {
        _ = DelosFonts.register()
        let renderer = ImageRenderer(content: view.environment(\.stage, Stage(size: CGSize(width: 1920, height: 1080)))
            .environment(\.delosColors, .playStation(dark: false)).frame(width: CGFloat(width), height: 60))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: width * 60 * 4)
        let context = try #require(CGContext(data: &bytes, width: width, height: 60, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: 60))
        let inked = (0..<width).filter { x in (0..<60).contains { bytes[($0 * width + x) * 4 + 3] > 215 } }
        return inked.reduce(into: []) { runs, x in
            if let last = runs.last, last.upperBound == x - 1 { runs[runs.count - 1] = last.lowerBound...x } else { runs.append(x...x) }
        }
    }

    /// The dot stands beside its label, the two centred as one group, however wide the place is (Android `StatusLine`: 12 px apart).
    @Test(arguments: [true, false]) func aStatusLinesDotStandsBesideItsLabel(on: Bool) throws {
        let runs = try runs(StatusLine(on: on, label: "Internet play", note: on ? nil : "Optional"), width: 1600)
        let dot = try #require(runs.first), text = try #require(runs.dropFirst().first), end = try #require(runs.last)
        #expect((12...16).contains(dot.count), "the dot is \(dot)")
        #expect((10...16).contains(text.lowerBound - dot.upperBound), "\(dot) to \(text)")
        #expect(abs((dot.lowerBound + end.upperBound) / 2 - 800) <= 4, "\(dot) to \(end) is not in the middle")
    }
}
#endif
