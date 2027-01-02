#if os(macOS)
import DelosHost
import Observation
import SwiftUI
import Testing
@testable import DelosUI

/// What a frame costs in which one point of the shell moves and nothing of a screen does (``OwnGraph``), in instructions: they stay within a few
/// percent whatever else the machine does, which no time does.
@MainActor @Suite struct OwnGraphTests {
    @Observable final class World {
        var label = "a"
        var tint = 1.0
        @ObservationIgnored var frames: [String: CGRect] = [:]
        @ObservationIgnored var seen: [String] = []
    }

    private struct Probe: View {
        let name: String
        let world: World
        @Environment(\.displayScale) private var scale
        @Environment(World.self) private var passed
        @Environment(\.reducedMotion) private var reduced
        @Environment(\.glassFlat) private var flat

        var body: some View {
            let _ = world.seen.append("\(name) \(passed.label) \(reduced)\(flat ? " flat" : "")")
            Color.clear.frame(width: 40, height: 10)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { world.frames[name] = $0 }
        }
    }

    private struct Pair: View {
        let world: World
        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                Probe(name: "in the shell's", world: world)
                OwnGraph { Probe(name: "in its own", world: world) }
                OwnGraph(fills: true) { Probe(name: "filling", world: world).transformEnvironment(\.glassFlat) { $0 = true }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }.frame(width: 100, height: 20)
            }
            .padding(.leading, 31).padding(.top, 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(world)
            .environment(\.reducedMotion, world.tint > 1)
        }
    }

    /// Its content is as large as in the shell's graph, `.global` is the window's, and the surroundings reach it, a change too.
    @Test func itsContentIsLaidOutAndSurroundedAsInTheShell() async {
        let world = World()
        let host = ScreenHost(size: CGSize(width: 400, height: 300)) { Pair(world: world) }
        await host.until { world.frames.count == 3 }
        #expect(world.frames["in the shell's"] == CGRect(x: 31, y: 13, width: 40, height: 10))
        #expect(world.frames["in its own"] == CGRect(x: 31, y: 30, width: 40, height: 10))
        #expect(world.frames["filling"] == CGRect(x: 31, y: 47, width: 40, height: 10))
        world.seen = []
        world.tint = 2
        world.label = "b"
        await host.until { world.seen.contains("in its own b true") && world.seen.contains("filling b true flat") }
        #expect(world.seen.contains("in its own b true") && world.seen.contains("filling b true flat"), "\(world.seen)")
    }
}

extension CountedDrawing {
@MainActor @Suite(.serialized) struct OwnGraphCostTests {
    private static func instructions() -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_instructions : 0
    }

    /// What such a frame costs, in thousands of instructions, of [count] the tenth cheapest in a hundred: the process' other suites run on the same
    /// main loop and only add to it.
    private func tick(_ shell: ShellHarness, _ count: Int = 200) -> Int {
        let each = (0..<count).map { _ in
            let before = Self.instructions()
            shell.tick.count += 1
            shell.host.content.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: .now)
            return Int((Self.instructions() - before) / 1000)
        }
        return each.sorted()[count / 10]
    }

    private func library(_ count: Int) async -> ShellHarness {
        let games = (0..<count).map { HostApp(id: $0 + 1, title: "Game \($0 + 1)") }
        let shell = ShellHarness(apps: games)
        shell.fx.seedMetadata()
        await shell.host.until { shell.navigator.commandCapture != nil }
        shell.navigator.openHome(hostID: ShellFixture.hostID)
        for _ in 0..<8 where await !shell.host.until({ games.allSatisfy { shell.navigator.focus.registeredFrames[GameLibrary.id($0)] != nil } }) {}
        shell.letGatesPass()
        try? await Task.sleep(for: .milliseconds(1500))
        return shell
    }

    /// Neither the library nor Settings kept beside it is paid for by a movement of the shell.
    @Test func aFrameOfTheShellCostsNothingOfTheScreens() async {
        let small = await library(12), few = tick(small)
        let shell = await library(64), many = tick(shell)
        #expect(many < few * 5 / 4, "64 games \(many), 12 games \(few)")
        shell.navigator.openFromNavigation(.settings, focus: SettingsScreen.initialFocus)
        await shell.host.until { shell.focused == SettingsScreen.firstRow(.stream) && shell.navigator.focus.registeredFrames.count > 8 }
        try? await Task.sleep(for: .milliseconds(1500))
        // The tabs beside the one shown are not made meanwhile (``SettingsKeptTabs``)
        shell.navigator.playerRest.disturbed()
        let open = tick(shell)
        #expect(open < few * 3 / 2, "Settings over the library \(open), the library \(few)")
        shell.navigator.back()
        try? await Task.sleep(for: .milliseconds(1500))
        let kept = tick(shell)
        #expect(shell.navigator.resting != nil && kept < few * 3 / 2, "Settings kept \(kept), the library \(few)")
    }
}
}
#endif
