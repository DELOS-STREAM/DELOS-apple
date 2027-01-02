#if os(macOS)
import AppKit
import DelosData
import DelosHost
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import DelosUI

/// What a fling over Home's row draws: nothing. The covers in its faded edges are pictures that Core Animation moves (``DissolveSlices``).
extension CountedDrawing {
@MainActor @Suite(.serialized) struct HomeFlingTests {
    private static let games = (1...64).map { HostApp(id: $0, title: "Game \($0)") }

    private static func picture(frames: Int) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, frames, nil))
        for frame in 0..<frames {
            var bitmap = try #require(Bitmap(width: 60, height: 90))
            for i in stride(from: 0, to: bitmap.pixels.count, by: 4) { (bitmap.pixels[i], bitmap.pixels[i + 1 + frame % 2], bitmap.pixels[i + 3]) = (90, 200, 255) }
            CGImageDestinationAddImage(destination, try #require(bitmap.image()),
                                       [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A picture taken while a game's menu dims the library is of the cover as it looks once the menu has closed.
    @Test func aPictureTakenUnderAMenuIsNotDimmed() async throws {
        let shell = ShellHarness(apps: Array(Self.games.prefix(8)), key: "key", picture: try Self.picture(frames: 1))
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        for _ in 0..<8 where await !shell.host.until({ shell.navigator.focus.registeredFrames.count >= 8 }) {}
        shell.letGatesPass()
        shell.press(.options)
        #expect(shell.layers.isOpen)
        // The art comes, and its pictures are taken, under the menu
        await shell.fx.actions.downloadArtwork(hostID: ShellFixture.hostID, refresh: false, quiet: true)
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(500))
            await DissolveStudio.shared.finish()
        }
        shell.press(.back)
        #expect(!shell.layers.isOpen)
        func sharp(_ layer: CALayer) -> [CGImage] {
            (layer.contents.map { $0 as! CGImage }.map { [$0] } ?? []) + (layer.sublayers ?? []).filter { !$0.isHidden }.flatMap(sharp)
        }
        func pictures(_ view: NSView) -> [CGImage] {
            String(describing: type(of: view)) == "SlicesView" ? Array((view.layer.map(sharp) ?? []).prefix(1)) : view.subviews.flatMap(pictures)
        }
        for _ in 0..<20 where pictures(shell.host.content).count < 7 { try await Task.sleep(for: .milliseconds(200)) }
        let seen = pictures(shell.host.content)
        #expect(seen.count == 7)
        for image in seen {
            // In the middle of the cover, one color all over
            let bytes = try MetalPicture.bytes(image), green = bytes[(image.height / 2 * image.width + image.width / 2) * 4 + 1]
            #expect(green > 150, "\(green)")
        }
    }

    private func row(_ view: NSView) -> NSScrollView? {
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(view).max { ($0.documentView?.frame.width ?? 0) < ($1.documentView?.frame.width ?? 0) }
    }

    @Test func aFlingOver64CoversDrawsNone() async throws {
        let shell = ShellHarness(apps: Self.games, key: "key", picture: try Self.picture(frames: 1), animated: try Self.picture(frames: 4), moves: true)
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        BodyCount.start(of: shell.navigator.focus)
        defer { BodyCount.stop() }
        for _ in 0..<8 where await !shell.host.until({ shell.navigator.focus.registeredFrames.count >= Self.games.count }) {}
        shell.letGatesPass()
        await shell.fx.actions.downloadArtwork(hostID: ShellFixture.hostID, refresh: false, quiet: true)
        // The covers' art, and the pictures that stand for all but the one with the focus
        func pictures(_ view: NSView) -> Int { (String(describing: type(of: view)) == "SlicesView" ? 1 : 0) + view.subviews.reduce(0) { $0 + pictures($1) } }
        for _ in 0..<60 where pictures(shell.host.content) < Self.games.count - 1 {
            try await Task.sleep(for: .milliseconds(500))
            await DissolveStudio.shared.finish()
        }
        #expect(pictures(shell.host.content) == Self.games.count - 1, "\(pictures(shell.host.content)) covers have pictures")
        let art = Self.games.count { shell.fx.homeArt.cachedCard(hostID: ShellFixture.hostID, app: $0, wide: false) != nil }
        #expect(art > 50, "\(art) covers have their art")
        let row = try #require(row(shell.host.content)), end = (row.documentView?.frame.width ?? 0) - row.contentView.bounds.width
        #expect(end > 5000)
        func frame(_ x: CGFloat) async {
            row.contentView.scroll(to: CGPoint(x: x, y: 0))
            row.reflectScrolledClipView(row.contentView)
            var turns = 0
            await shell.host.until { turns += 1; return turns > 1 }
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(BodyCount.take()["art-frame", default: 0] > 0, "The art that plays goes onto its pictures")
        for x in stride(from: 60.0, through: 300, by: 60) { await frame(x) }
        let began = BodyCount.take()
        for x in stride(from: 360.0, through: end, by: 240) { await frame(x) }
        let flying = BodyCount.take()
        // Where the row rests, its art plays on, and no cover is drawn for it
        try await Task.sleep(for: RowSpots.stand + .milliseconds(400))
        var turns = 0
        await shell.host.until { turns += 1; return turns > 10 }
        let rested = BodyCount.take()
        for (name, counted) in [("began", began), ("flying", flying), ("rested", rested)] {
            #expect(["strip-shader", "cover", "cover-copy"].allSatisfy { counted[$0, default: 0] <= (name == "rested" && $0 == "cover" ? 1 : 0) }, "\(name): \(counted)")
            // The focused cover, which no picture stands for, is told of its strip, and that it has left the view
            #expect(counted["strip", default: 0] <= (name == "flying" ? 0 : 1), "\(name): \(counted)")
        }
        #expect(flying["blurs"] == nil && flying["art-frame"] == nil, "\(flying)")
        #expect(rested["art-frame", default: 0] > 0, "\(rested)")
    }
}
}
#endif
