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

    /// The tunnel steps back where Android's does, and further up only where the information stands higher.
    @Test func theTunnelStepsBackBehindTheInformation() {
        let screen = CGSize(width: 1920, height: 1080)
        #expect(LaunchLook.textPlace(block: .zero, in: screen) == LaunchLook.textPlace)
        #expect(LaunchLook.textPlace(block: CGRect(x: 460, y: 780, width: 1000, height: 200), in: screen) == LaunchLook.textPlace)
        let phone = LaunchLook.textPlace(block: CGRect(x: 100, y: 260, width: 700, height: 110), in: CGSize(width: 956, height: 440))
        #expect(abs(phone.y - phone.w - (260.0 / 440 - 0.5 - 0.1)) < 1e-4 && abs(phone.y + phone.w - 0.48) < 1e-4)
        let half = LaunchLook.textPlace(block: CGRect(x: 1000, y: 700, width: 400, height: 200), in: screen, half: true)
        #expect(half.x > 0 && half.w >= 0.15)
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
    private static let sides: [(name: String, colours: TunnelColours)] = [
        ("pc", TunnelColours(DelosColors(palette: .delos, dark: true))), ("playstation", .playStation)]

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
