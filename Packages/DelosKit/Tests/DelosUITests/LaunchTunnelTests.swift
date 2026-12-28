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
        for i in 1...132 {
            time += 1.0 / 60
            let now = travel(Double(i) / 132), step = now - last
            #expect(step >= pace * 0.99 && step < pace * 4, "\(i): \(step)")
            if i == 1 { #expect(abs(step - pace) < pace * 0.1, "the exit begins at the tunnel's own speed") }
            last = now
        }
        #expect(LaunchTravel.exit(smoothed: 1, opening: 0) == 0)
    }

    @Test func theTunnelStepsBackWhereTheInformationIs() {
        let screen = CGSize(width: 1920, height: 1080)
        #expect(LaunchLook.textPlace(block: .zero, in: screen) == LaunchLook.textPlace)
        let phone = LaunchLook.textPlace(block: CGRect(x: 328, y: 260, width: 300, height: 110), in: CGSize(width: 956, height: 440))
        #expect(phone.x == 0 && phone.z == 0.46 && abs(phone.y - (315.0 / 440 - 0.5)) < 1e-4 && abs(phone.w - (55.0 / 440 + 0.015)) < 1e-4)
        let half = LaunchLook.textPlace(block: CGRect(x: 1000, y: 700, width: 400, height: 200), in: screen, half: true)
        #expect(half.x > 0 && half.z < 0.46)
    }

    /// A line that grows the block moves the place softly, never in one step.
    @Test func thePlaceFollowsTheInformationSoftly() {
        let run = LaunchTunnelRun(), first = SIMD4<Float>(0, 0.3, 0.46, 0.1), second = SIMD4<Float>(0, 0.2, 0.46, 0.2)
        #expect(run.place(first, at: 1) == first)
        let next = run.place(second, at: 1 + 1.0 / 60)
        #expect(next.y < 0.3 && next.y > 0.28)
        for i in 2...60 { _ = run.place(second, at: 1 + Double(i) / 60) }
        #expect(abs(run.place(second, at: 2.1).y - 0.2) < 0.001)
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
import ImageIO
import Metal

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
        let opening = try pixels(tunnel, Self.frame(progress: 1, time: 12, opening: 0.8))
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
            let place = LaunchLook.textPlace(block: block, in: CGSize(width: width, height: height))
            func contrast(_ colours: TunnelColours, _ time: Double, _ place: SIMD4<Float>) throws -> Double {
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
                    #expect(now >= LaunchLook.textContrast, "\(tunnel) \(name) \(side) \(time): \(now)")
                    worst = min(worst, now)
                    if own { bare = min(bare, try contrast(colours, time, SIMD4(9, 9, 0, 0))) }
                }
            }
        }
        print("TunnelText \(tunnel.rawValue): \(String(format: "%.2f", worst)):1, without stepping back \(String(format: "%.2f", bare)):1")
    }

    @Test func theSceneIsDrawnSmallerButNeverTiny() {
        #expect(TunnelRenderer.sceneSize(width: 1920, height: 1080) == (1152, 648))
        #expect(TunnelRenderer.sceneSize(width: 600, height: 300) == (480, 240))
    }

    /// `DELOS_TUNNEL_SHOTS=<folder>`: every tunnel on every side at the moments of Android's reference pictures
    /// (build/launch-tunnels there), over the preview's grey.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_TUNNEL_SHOTS"] != nil)) func shots() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DELOS_TUNNEL_SHOTS"] ?? "")
        let moments: [(String, Double, Double, Double)] = [
            ("rest", 0, 6, 0), ("mid", 0.5, 9, 0), ("full", 1, 12, 0), ("o35", 1, 12, 0.35), ("o60", 1, 12, 0.6), ("o80", 1, 12, 0.8)]
        let width = 1920, height = 1080, grey: [Double] = [0x3A, 0x34, 0x30]
        for side in Self.sides {
            for tunnel in LaunchTunnel.allCases {
                for (name, progress, time, opening) in moments {
                    var bytes = try pixels(tunnel, Self.frame(progress: progress, time: time, opening: opening), side.colours, width: width, height: height)
                    for i in stride(from: 0, to: bytes.count, by: 4) {
                        for c in 0..<3 { bytes[i + c] = UInt8(min(255, Double(bytes[i + c]) + grey[c] * (1 - Double(bytes[i + 3]) / 255))) }
                        bytes[i + 3] = 255
                    }
                    let provider = try #require(CGDataProvider(data: Data(bytes) as CFData)), space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                    let image = try #require(CGImage(
                        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
                    let url = folder.appendingPathComponent("\(tunnel.rawValue)-\(side.name)-\(name).png")
                    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                    CGImageDestinationAddImage(destination, image, nil)
                    #expect(CGImageDestinationFinalize(destination))
                }
            }
        }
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
