#if os(macOS)
import AVFAudio
import DelosData
import DelosPlayStation
import Foundation
import Synchronization
import Testing
@testable import DelosMedia
@testable import DelosUI

/// A PlayStation's microphone and the system's permission, which the player can take back outside the app (PsMicrophoneRowTest of DELOS for Android).
@MainActor struct PlayStationMicrophoneTests {
    /// The system's answer now, and what the player answers when he is asked.
    private final class System: Sendable {
        let granted: Mutex<Bool>
        let answer: Mutex<Bool>
        init(granted: Bool, answer: Bool = true) {
            self.granted = Mutex(granted)
            self.answer = Mutex(answer)
        }
        var permission: MicrophonePermission {
            MicrophonePermission(isGranted: { self.granted.withLock { $0 } }, request: {
                let answer = self.answer.withLock { $0 }
                self.granted.withLock { $0 = answer }
                return answer
            })
        }
    }

    private final class Microphone: MicrophoneInput, @unchecked Sendable {
        let running = Mutex(false)
        let refused = Mutex(false)
        var isRunning: Bool { running.withLock { $0 } }
        var hardware: AVAudioFormat? { AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) }
        func open(_ tap: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat { hardware! }
        func start() throws {
            if refused.withLock({ $0 }) { throw MicrophoneFailure.noInput }
            running.withLock { $0 = true }
        }
        func close() { running.withLock { $0 = false } }
    }

    private let fixture = ShellFixture()
    private var settings: PlayStationSettings { fixture.playStationSettings }

    private func row(_ console: ConsoleSettings) throws -> (SettingRow, on: Bool, StreamSettingsForm) {
        let form = console.form(device: .current)
        let row = try #require(console.rows(form, status: StatusInks()).rows(.audio).first { $0.id == "ps_microphone" })
        guard case .toggle(let on) = row.value else { throw CancellationError() }
        return (row, on, form)
    }

    private func eventually(_ condition: () -> Bool) async {
        // Turns, not seconds: in the full run every test shares the main actor, and one turn takes its time
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func target(_ permission: MicrophonePermission) -> PlayStationStreamTarget {
        PlayStationStreamTarget.make(
            record: PSConsoleRecord(id: "a", name: "PS5", address: "192.0.2.5", mac: [2, 0, 0, 0, 0, 5], targetRawValue: "1.0", nickname: nil),
            console: PSRegisteredConsole(target: .ps5v1, registKey: [1], morning: Array(repeating: 1, count: 16), mac: [2, 0, 0, 0, 0, 5]),
            settings: settings, microphone: permission)
    }

    @Test func theRowIsOnOnlyWhileTheSystemPermitsIt() async throws {
        let system = System(granted: true)
        settings.microphone = true
        let console = ConsoleSettings.playStation(ps5: true, settings: settings, actions: fixture.actions, microphone: system.permission)
        #expect(try row(console).on)
        // Taken back in the system's settings; the app is in front again
        system.granted.withLock { $0 = false }
        console.microphoneChanged()
        #expect(try !row(console).on, "the console hears nothing")
        #expect(settings.microphone, "the choice stays")

        // Pressed, it asks: refused it stays off and says where to allow it
        system.answer.withLock { $0 = false }
        var pressed = try row(console)
        #expect(!console.step(pressed.0, by: 1, pressed.2))
        await eventually { fixture.toasts.current?.text == L("ps_microphone_denied") }
        #expect(fixture.toasts.current?.text == L("ps_microphone_denied"))
        #expect(try !row(console).on)

        system.answer.withLock { $0 = true }
        pressed = try row(console)
        #expect(!console.step(pressed.0, by: 1, pressed.2))
        await eventually { (try? row(console).on) == true }
        pressed = try row(console)
        #expect(pressed.on)
        // And off is the player's choice, which asks nobody
        #expect(console.step(pressed.0, by: 1, pressed.2))
        #expect(try !row(console).on && !settings.microphone)
    }

    /// The stream's sound keeps the playback session, and no microphone is opened (PsConnection.startMicrophone).
    @Test func aStreamIsSetUpWithTheMicrophoneOnlyWhileTheSystemPermitsIt() {
        settings.microphone = true
        #expect(target(System(granted: true).permission).microphone)
        #expect(!target(System(granted: false).permission).microphone)
        settings.microphone = false
        #expect(!target(System(granted: true).permission).microphone)
    }

    @Test func theStreamMenuHasNoMicrophoneWhileNothingRecords() throws {
        let target = target(System(granted: true).permission), microphone = Microphone()
        let stream = PlayStationLiveStream(
            host: target.host, console: target.console, name: target.name, request: target.request, plan: target.plan, audioBufferFrames: target.audioBuffer,
            microphone: true, renderer: DisplayLayerRenderer())
        #expect(!stream.microphoneAvailable)
        let capture = MicrophoneCapture(microphone, permitted: { true }, activate: { true }) { _ in }
        try capture.start()
        defer { capture.stop() }
        stream.microphone = capture
        #expect(stream.microphoneAvailable)
        microphone.running.withLock { $0 = false }
        microphone.refused.withLock { $0 = true }
        capture.tell(.configurationChange)
        capture.settle()
        #expect(!stream.microphoneAvailable)
        microphone.refused.withLock { $0 = false }
        capture.tell(.appBecameActive)
        capture.settle()
        #expect(stream.microphoneAvailable)
    }
}
#endif
