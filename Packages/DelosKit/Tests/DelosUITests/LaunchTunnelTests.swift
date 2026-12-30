import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Which tunnel a start gets (`LaunchTunnelTest.kt`).
@Suite struct LaunchTunnelTests {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func store() throws -> UserDefaults {
        let name = "LaunchTunnelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func allSixComeAndNeverTheSameTwiceInARow() throws {
        let defaults = try store()
        var random = Seeded(state: 7)
        // Nothing but the record on the device stands between two takes: a restart changes nothing
        let taken = (0..<400).map { _ in LaunchTunnels(defaults: defaults).take(random: &random) }
        #expect(Set(taken) == Set(LaunchTunnel.allCases) && LaunchTunnel.allCases.count == 6)
        #expect(!zip(taken, taken.dropFirst()).contains { $0 == $1 })
    }

    @Test func theOneMadeReadyIsTheOneThatComes() throws {
        let tunnels = LaunchTunnels(defaults: try store())
        for _ in 0..<50 {
            let next = tunnels.next()
            #expect(tunnels.next() == next)
            #expect(tunnels.take() == next)
            #expect(tunnels.next() != next)
        }
    }

    @Test func anUnknownNameOfAnotherVersionIsNoTunnel() throws {
        let defaults = try store()
        defaults.set("wormhole", forKey: LaunchTunnels.lastKey)
        defaults.set("wormhole", forKey: LaunchTunnels.nextKey)
        #expect(LaunchTunnel.allCases.contains(LaunchTunnels(defaults: defaults).take()))
        #expect(defaults.string(forKey: LaunchTunnels.lastKey) != "wormhole")
    }

    /// The particles of a tunnel fill it: one next to another has nothing to do with it in any of its numbers (`TunnelHashTest.kt`).
    @Test func theParticlesNumbersAreSpreadOverTheWholeRange() {
        let count = TunnelRecipe.dust
        let numbers = (0..<TunnelHash.perParticle).map { which in (0..<count).map { TunnelHash.particle($0, which) } }
        for values in numbers {
            #expect(values.allSatisfy { $0 >= 0 && $0 < 1 })
            for start in stride(from: 0, to: count - 64, by: 64) {
                let run = values[start..<start + 64]
                #expect((run.min() ?? 1) < 0.2 && (run.max() ?? 0) > 0.8 && Set(run).count >= 60)
            }
            let steps = zip(values, values.dropFirst()).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) } / Double(count - 1)
            #expect(abs(steps - 1 / 3) < 0.01, "a third apart on average, as chance has it")
        }
        for a in numbers.indices {
            for b in 0..<a {
                let products = zip(numbers[a], numbers[b]).reduce(0.0) { $0 + Double(($1.0 - 0.5) * ($1.1 - 0.5)) }
                #expect(abs(products / Double(count) * 12) < 0.04, "\(a) and \(b) do not depend on each other")
            }
        }
    }

    /// The zoom and its pace only ever grow; the stream shows from ``LaunchLook/opensAt`` on, from the middle, and never closes again
    /// (`HyperspaceTimelineTest.kt`).
    @Test func thePictureOpensFromTheMiddleAndNeverCloses() {
        let wide = 16.0 / 9, radii = stride(from: 0, through: 1, by: 0.05)
        let zooms = stride(from: 0, through: 1, by: 0.05).map { LaunchLook.zoom(opening: $0) }, steps = zip(zooms, zooms.dropFirst()).map { $1 - $0 }
        #expect(zooms[0] == 1 && zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 })
        for opening in [0, LaunchLook.infoFadeEnd, LaunchLook.opensAt] {
            #expect(radii.allSatisfy { LaunchLook.cover(opening: opening, radius: $0, aspect: wide) == 1 })
        }
        #expect(LaunchLook.cover(opening: LaunchLook.opensAt + 0.15, radius: 0, aspect: wide) < 1)
        for radius in radii {
            let covers = (0...1000).map { LaunchLook.cover(opening: Double($0) / 1000, radius: radius, aspect: wide) }
            #expect(zip(covers, covers.dropFirst()).allSatisfy { $1 <= $0 + 1e-9 })
        }
        // The last step to nothing must not be seen: the corner is clear by itself
        for aspect in [wide, 1 / wide, 1, 32.0 / 9] { #expect(LaunchLook.cover(opening: 0.999, radius: hypot(aspect, 1) / 2, aspect: aspect) < 0.01) }
        #expect(LaunchLook.infoAlpha(opening: LaunchLook.opensAt) == 0, "the information is gone before")
    }

    /// The share of the picture that shows at [opening].
    private func shown(_ opening: Double, _ aspect: Double) -> Double {
        var sum = 0.0
        for y in 0..<36 {
            for x in 0..<64 {
                let radius = hypot(((Double(x) + 0.5) / 64 - 0.5) * aspect, (Double(y) + 0.5) / 36 - 0.5)
                sum += 1 - LaunchLook.cover(opening: opening, radius: radius, aspect: aspect)
            }
        }
        return sum / (64 * 36)
    }

    /// The picture is already moving in the first hole that shows it, and rests only when the hole is whole (`HyperspaceConfigTest.kt`).
    @Test(arguments: [4.0 / 3, 16.0 / 9, 20.0 / 9]) func theSpringLastsAsLongAsTheHoleOpens(aspect: Double) throws {
        #expect(LaunchArrival.settleStart == LaunchLook.opensAt)
        let steps = (0...1000).map { step in
            let opening = Double(step) / 1000
            return (opening: opening, shown: shown(opening, aspect), pose: LaunchArrival.pose(opening: opening))
        }
        for part in [0.02...0.15, 0.15...0.4, 0.4...0.7, 0.7...0.95] {
            let swing = steps.filter { part.contains($0.shown) }.map { abs($0.pose.warp) }.max() ?? 0
            #expect(Double(swing) > 0.1 * LaunchArrival.warp, "\(part): \(swing)")
        }
        let first = try #require(steps.first { $0.shown > 0.005 }), half = try #require(steps.first { $0.shown >= 0.5 })
        #expect(abs(first.pose.warp) + first.pose.chromatic > 1, "it moves in the first hole")
        #expect(steps[1000].pose == .identity)
        // Half open its colours are still wide and its focus is not there yet
        #expect(half.pose.chromatic > 0.7 * steps.map(\.pose.chromatic).max()! && Double(half.pose.blur) > 0.2 * LaunchArrival.blur)
        #expect(LaunchArrival.activateAt < steps.first { $0.shown > 0 }!.opening, "drawn before it is seen")
    }

    @Test func theTravelGoesOnWithoutAJumpWhenTheExitBegins() {
        let run = LaunchTunnelRun(travel: 0, smoothed: 1)
        var time = 0.0
        func travel(_ opening: Double) -> Double {
            let frame = run.step(time: time, progress: 1, opening: opening)
            return frame.travel + LaunchTravel.exit(smoothed: frame.progress, opening: frame.opening)
        }
        var last = 0.0
        for _ in 0...30 { time += 1.0 / 60; last = travel(0) }
        let pace = LaunchTravel.speed(progress: 1) / 60
        var last0 = pace * 0.99
        let frames = Int(LaunchLook.openingSeconds * 60)
        for i in 1...frames {
            time += 1.0 / 60
            let now = travel(Double(i) / Double(frames)), step = now - last
            #expect(step >= last0 * 0.999 && step < pace * 4, "\(i): it only ever grows: \(step)")
            last0 = step
            if i == 1 { #expect(abs(step - pace) < pace * 0.1, "the exit begins at the tunnel's own speed") }
            last = now
        }
        #expect(LaunchTravel.exit(smoothed: 1, opening: 0) == 0)
    }

    @Test func theTunnelStepsBackWhereTheInformationIs() {
        let screen = CGSize(width: 1920, height: 1080)
        #expect(TunnelText(block: .zero, in: screen) == .usual)
        let phone = TunnelText(block: CGRect(x: 328, y: 260, width: 300, height: 110), in: CGSize(width: 956, height: 440))
        #expect(phone.x == 0 && abs(phone.halfWidth - (150.0 / 440 + 0.015)) < 1e-9 && abs(phone.y - (315.0 / 440 - 0.5)) < 1e-9
            && abs(phone.halfHeight - (55.0 / 440 + 0.015)) < 1e-9)
        #expect(TunnelText(block: CGRect(x: 1000, y: 700, width: 100, height: 200), in: screen).halfWidth == 0.2, "never narrower")
    }

    /// Whole under the lines, nothing at its bounds, and no edge between them (`TunnelText.behind`).
    @Test func theShadeUnderTheInformationHasNoEdge() {
        let text = TunnelText.usual
        #expect(text.behind(0, 0.312) == 1 && text.behind(0.2, 0.4) == 1)
        #expect(text.behind(0.3 + 0.30, 0.312) < 1e-9 && text.behind(0, 0.312 + 0.11 + 0.26) < 1e-9 && text.behind(0, 0.312 - 0.11 - 0.085) < 1e-9)
        for x in [0.0, 0.15, 0.3, 0.45] {
            let column = stride(from: -0.5, through: 0.5, by: 0.001).map { text.behind(x, $0) }
            #expect(zip(column, column.dropFirst()).allSatisfy { abs($0 - $1) < 0.02 })
        }
    }

    /// A line that grows the block moves the place softly, never in one step.
    @Test func thePlaceFollowsTheInformationSoftly() {
        let run = LaunchTunnelRun()
        let first = TunnelText(x: 0, y: 0.3, halfWidth: 0.46, halfHeight: 0.1), second = TunnelText(x: 0, y: 0.2, halfWidth: 0.46, halfHeight: 0.2)
        func place(_ text: TunnelText?, _ time: Double) -> TunnelText { run.step(time: time, progress: 0, opening: 0, text: text).text }
        #expect(place(nil, 0.9) == .usual && place(first, 1) == first)
        let next = place(second, 1 + 1.0 / 60)
        #expect(next.y < 0.3 && next.y > 0.28)
        for i in 2...60 { _ = place(second, 1 + Double(i) / 60) }
        #expect(abs(place(second, 2.1).y - 0.2) < 0.001)
    }

    /// Reduced motion and the light look keep the still scene, and draw no tunnel for it.
    @MainActor @Test func aStillStartHasNoTunnel() {
        let director = LaunchDirector(line: nil, reducedMotion: true)
        defer { director.stop() }
        #expect(director.tunnel == nil)
        #expect(LaunchDirector.tunnels(reducedMotion: false) == !LightLook.on)
    }
}

#if os(macOS)
import CoreGraphics
import CoreText
import ImageIO
import Metal
import VideoToolbox
@testable import DelosMedia

/// The tunnels as Metal draws them.
@Suite(.serialized) struct TunnelRendererTests {
    private static let sides: [(name: String, colours: TunnelColours)] = {
        var sides = [("pc", TunnelColours(DelosColors(palette: .delos, dark: true))), ("playstation", TunnelColours.playStation)]
        #if DELOS_XBOX
        sides.append(("xbox", .xbox))
        #endif
        return sides
    }()

    /// The prototype's `LOADER.shot`: flown at this speed since the start.
    private static func frame(progress: Double, time: Double, opening: Double) -> TunnelFrame {
        TunnelFrame(time: time, travel: time * LaunchTravel.speed(progress: progress), progress: progress, opening: opening)
    }

    private func pixels(_ tunnel: LaunchTunnel, _ frame: TunnelFrame, _ colours: TunnelColours = Self.sides[0].colours,
                        width: Int = 480, height: Int = 270) throws -> [UInt8] {
        let texture = try TunnelRenderer.shared.picture(tunnel, colours, frame, width: width, height: height).texture
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    @Test(arguments: LaunchTunnel.allCases) func aTunnelIsWholeUntilItOpensAndLeavesNothingBehind(tunnel: LaunchTunnel) throws {
        let flying = try pixels(tunnel, Self.frame(progress: 1, time: 12, opening: 0))
        #expect(stride(from: 3, to: flying.count, by: 4).allSatisfy { flying[$0] == 255 }, "nothing of the stream shows through")
        #expect(flying.contains { $0 > 200 && $0 < 255 }, "it shines")
        #expect(try pixels(tunnel, Self.frame(progress: 1, time: 12, opening: LaunchLook.opensAt)).enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 255 },
                "it does not open before its moment")
        let opening = try pixels(tunnel, Self.frame(progress: 1, time: 12, opening: 0.7))
        let middle = (135 * 480 + 240) * 4
        #expect(opening[middle..<middle + 4].allSatisfy { $0 == 0 }, "the middle is open")
        #expect(opening[3] == 255, "the corner is not yet")
        #expect(try pixels(tunnel, Self.frame(progress: 1, time: 12, opening: 1)).allSatisfy { $0 == 0 })
    }

    @Test func eachTunnelHasASceneOfItsOwn() throws {
        let pictures = try LaunchTunnel.allCases.map { try pixels($0, Self.frame(progress: 0.5, time: 9, opening: 0)) }
        for a in pictures.indices { for b in pictures.indices where a < b { #expect(pictures[a] != pictures[b]) } }
    }

    /// Every line of the information keeps 4.5:1 over the brightest pixel behind it, particles included: every tunnel, side, palette and shape of
    /// screen, a whole flight long (owner's rule: the background steps back, never the text).
    @Test(arguments: LaunchTunnel.allCases) func theInformationIsLegibleOverTheBrightestMoment(tunnel: LaunchTunnel) throws {
        let shapes: [(name: String, width: Int, height: Int, block: CGRect)] = [
            ("16:9", 1280, 720, CGRect(x: 400, y: 516, width: 480, height: 138)), ("phone", 1434, 660, CGRect(x: 560, y: 392, width: 312, height: 152)),
            ("portrait", 660, 1434, CGRect(x: 170, y: 1080, width: 320, height: 160)), ("4:3", 1032, 774, CGRect(x: 330, y: 560, width: 372, height: 140))]
        let palettes = Palette.allCases.map { ("\($0)", TunnelColours(DelosColors(palette: $0, dark: true))) }
        var worst = 100.0, bare = 100.0
        for (name, width, height, block) in shapes {
            let place = TunnelText(block: block, in: CGSize(width: width, height: height))
            func contrast(_ colours: TunnelColours, _ time: Double, _ place: TunnelText) throws -> Double {
                var frame = Self.frame(progress: 1, time: time, opening: 0)
                frame.text = place
                let bytes = try pixels(tunnel, frame, colours, width: width, height: height), ink = Legibility.luminance(colours.ink)
                var least = 100.0
                for y in Int(block.minY)..<Int(block.maxY) {
                    for x in Int(block.minX)..<Int(block.maxX) {
                        let i = (y * width + x) * 4
                        // Cheap first: only a pixel this bright can be the worst one
                        guard bytes[i] > 50 || bytes[i + 1] > 50 || bytes[i + 2] > 50 else { continue }
                        least = min(least, Legibility.contrast(ink, Legibility.luminance(
                            red: Double(bytes[i + 2]) / 255, green: Double(bytes[i + 1]) / 255, blue: Double(bytes[i]) / 255)))
                    }
                }
                return least
            }
            for (side, colours) in Self.sides + palettes {
                let own = Self.sides.contains { $0.name == side }
                for time in stride(from: 0.5, through: 6, by: own ? 0.5 : 2.5) {
                    let now = try contrast(colours, time, place)
                    #expect(now >= TunnelText.contrast, "\(tunnel) \(name) \(side) \(time): \(now)")
                    worst = min(worst, now)
                    if own { bare = min(bare, try contrast(colours, time, TunnelText(x: 9, y: 9, halfWidth: 0.2, halfHeight: 0.1))) }
                }
            }
        }
        print("TunnelText \(tunnel.rawValue): \(String(format: "%.2f", worst)):1, without stepping back \(String(format: "%.2f", bare)):1")
    }

    @Test func theSceneIsDrawnSmallerButNeverTiny() {
        #expect(TunnelRenderer.sceneSize(width: 1920, height: 1080) == (1152, 648))
        #expect(TunnelRenderer.sceneSize(width: 600, height: 300) == (480, 240))
    }

    private struct Reference: Decodable {
        let file, tunnel, side: String
        let time, travel, progress, opening: Double
        let text: [Double]
    }

    /// `DELOS_TUNNEL_SHOTS=<folder> DELOS_TUNNEL_FRAMES=<frames.json>`: the prototype's reference pictures (`build/tunely-1/ref` of DELOS for
    /// Android), drawn here over black.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_TUNNEL_SHOTS"] != nil)) func shots() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["DELOS_TUNNEL_SHOTS"] ?? "")
        let references = try JSONDecoder().decode([Reference].self, from: Data(contentsOf: URL(fileURLWithPath: environment["DELOS_TUNNEL_FRAMES"] ?? "")))
        let width = 1920, height = 1080
        for reference in references {
            guard let side = Self.sides.first(where: { $0.name == reference.side || $0.name == "playstation" && reference.side == "ps" }) else { continue }
            let tunnel = try #require(LaunchTunnel(rawValue: reference.tunnel))
            var frame = TunnelFrame(time: reference.time, travel: reference.travel, progress: reference.progress, opening: reference.opening)
            frame.text = TunnelText(x: reference.text[0], y: reference.text[1], halfWidth: reference.text[2], halfHeight: reference.text[3])
            var bytes = try pixels(tunnel, frame, side.colours, width: width, height: height)
            for i in stride(from: 3, to: bytes.count, by: 4) { bytes[i] = 255 }
            try write(bytes, width: width, height: height, to: folder.appendingPathComponent(reference.file))
        }
    }

    private func write(_ bytes: [UInt8], width: Int, height: Int, to url: URL) throws {
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData)), space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// `DELOS_ARRIVAL_SHOTS=<folder>`: the opening over a detailed picture of a stream, which goes through the renderer's own arrival pass
    /// (`TunnelPreview.kt · ArrivalPicture`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_ARRIVAL_SHOTS"] != nil)) func arrival() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DELOS_ARRIVAL_SHOTS"] ?? ""), width = 1920, height = 1080
        let picture = try testPicture(width: width, height: height), drawer = try #require(MetalFrameDrawer())
        let conversion = try #require(ColorConversion(pixelBuffer: picture))
        for opening in [0.40, 0.44, 0.48, 0.52, 0.6, 0.68, 0.76, 0.84, 0.92] {
            let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            description.usage = [.renderTarget, .shaderRead]
            description.storageMode = .shared
            let target = try #require(drawer.device.makeTexture(descriptor: description)), command = try #require(drawer.queue.makeCommandBuffer())
            #expect(drawer.draw(picture, conversion: conversion, into: target, commandBuffer: command, arrival: LaunchArrival.pose(opening: opening)))
            command.commit()
            command.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            let tunnel = try pixels(.classic, Self.frame(progress: 1, time: 12, opening: opening), .playStation, width: width, height: height)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let through = 1 - Double(tunnel[i + 3]) / 255
                for c in 0..<3 { bytes[i + c] = UInt8(min(255, Double(tunnel[i + c]) + Double(bytes[i + c]) * through)) }
                bytes[i + 3] = 255
            }
            try write(bytes, width: width, height: height, to: folder.appendingPathComponent("arrival-\(opening).png"))
        }
    }

    /// Fine lines, letters and hard edges, on which zoom, warp, blur and colour fringes show.
    private func testPicture(width: Int, height: Int) throws -> CVPixelBuffer {
        func buffer(_ format: OSType) throws -> CVPixelBuffer {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
            return try #require(made)
        }
        let drawn = try buffer(kCVPixelFormatType_32BGRA)
        CVPixelBufferLockBaseAddress(drawn, [])
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: CVPixelBufferGetBaseAddress(drawn), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(drawn),
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        let colours = [CGColor(red: 0.15, green: 0.31, blue: 0.07, alpha: 1), CGColor(red: 0.44, green: 0.66, blue: 0.86, alpha: 1)]
        let ground = try #require(CGGradient(colorsSpace: space, colors: colours as CFArray, locations: nil))
        context.drawLinearGradient(ground, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        context.setStrokeColor(.white)
        context.setLineWidth(3)
        for x in stride(from: 0, through: width, by: 80) { context.move(to: CGPoint(x: x, y: 0)); context.addLine(to: CGPoint(x: x, y: height)) }
        for y in stride(from: 0, through: height, by: 80) { context.move(to: CGPoint(x: 0, y: y)); context.addLine(to: CGPoint(x: width, y: y)) }
        context.strokePath()
        for i in 0..<56 {
            let text = NSAttributedString(string: "DELOS \(i)", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 34, nil)])
            context.textPosition = CGPoint(x: 20 + i % 8 * 240, y: height - 130 - i / 8 * 160)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        context.setStrokeColor(CGColor(red: 0.88, green: 0.4, blue: 0.4, alpha: 1))
        context.setLineWidth(10)
        for r in stride(from: 100, through: 500, by: 100) { context.strokeEllipse(in: CGRect(x: width / 2 - r, y: height / 2 - r, width: 2 * r, height: 2 * r)) }
        CVPixelBufferUnlockBaseAddress(drawn, [])
        let video = try buffer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        var session: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
        #expect(VTPixelTransferSessionTransferImage(try #require(session), from: drawn, to: video) == noErr)
        return video
    }

    /// `DELOS_TUNNEL_BENCH=1`: the GPU's time per frame of every tunnel at full speed (`TunnelBenchmark` of Android's preview).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_TUNNEL_BENCH"] != nil)) func benchmark() throws {
        for (width, height) in [(1920, 1080), (2868, 1320), (2752, 2064), (3840, 2160)] {
            for tunnel in LaunchTunnel.allCases {
                var times: [Double] = []
                for i in 0..<180 {
                    let time = Double(i) / 60
                    let gpu = try TunnelRenderer.shared.picture(tunnel, .playStation, Self.frame(progress: 1, time: time, opening: 0), width: width, height: height).gpu
                    if i >= 60 { times.append(gpu * 1000) }
                }
                times.sort()
                print("TunnelBenchmark \(tunnel.rawValue) \(width)x\(height): avg \(String(format: "%.2f", times.reduce(0, +) / Double(times.count))) p95 \(String(format: "%.2f", times[times.count * 95 / 100])) ms")
            }
        }
    }
}
#endif

@Suite struct TunnelFramesTests {
    /// The handlers may come out of order; a frame's time is the step to the next one shown.
    @Test func theLineTellsAverageLateAndWorst() {
        let frames = TunnelFrames()
        #expect(frames.isEmpty && frames.line == "0x0: frame not known, GPU not known")
        for at in [0.030, 0.010, 0.020, 0.060] { frames.shown(at: at) }
        for gpu in [0.002, 0.004, 0] { frames.gpu(gpu) }
        #expect(frames.line == "0x0: frame avg 16.67 p95 30.00 worst 30.00 ms (3), GPU avg 3.00 p95 4.00 worst 4.00 ms (2)")
    }
}
