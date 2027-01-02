#if DELOS_XBOX
import DelosCore
import Foundation
import Testing
@testable import DelosXbox

/// Writes down what the decoder is asked.
final class FakeDecoder: XboxDecoder, @unchecked Sendable {
    private let written = Box<[String]>([])
    var calls: [String] { written.value }
    /// Whether it takes pictures, or wants a keyframe.
    var takes = true
    /// The most lines this decoder takes.
    var lines = Int.max
    /// Whether the thread that cleaned up could wait for the decoder's own threads.
    var cleanupCouldWait = true

    func setup(width: Int, height: Int, framesPerSecond: Int) -> Bool {
        written.value += ["setup \(width)×\(height)@\(framesPerSecond)"]
        return height <= lines
    }

    func submit(_ frame: XboxVideoFrame) -> Bool {
        written.value += ["\(frame.number) \(frame.keyframe ? "key" : "delta") \(frame.data.count)"]
        return takes
    }

    func cleanup() {
        written.value += ["cleanup"]
        cleanupCouldWait = !XboxStop.isStopped
    }

    func take() -> [String] {
        defer { written.value = [] }
        return written.value
    }

    static func key(_ number: Int, _ width: Int, _ height: Int, us: Int64 = 2) -> XboxVideoFrame {
        XboxVideoFrame(data: Array(repeating: 0, count: 15), keyframe: true, width: width, height: height, number: number, firstUs: 1, completeUs: us)
    }

    static func delta(_ number: Int) -> XboxVideoFrame {
        XboxVideoFrame(data: Array(repeating: 0, count: 9), keyframe: false, width: 0, height: 0, number: number, firstUs: 1, completeUs: 2)
    }
}

extension XboxTests {
    /// What stands between the transport and the parts every stream shares: the decoder, the controller, the motors and the sound's frames
    /// (XboxStreamPartsTest of DELOS for Android).
    struct StreamPartsTests {
        private let decoder = FakeDecoder()
        private let starts = Box(0)

        private func video(refused: @escaping (Int, Int) -> Int? = { _, _ in nil }) -> XboxVideo {
            XboxVideo(decoder, framesPerSecond: { 60 }, log: XboxLog { _ in }, refused: refused) { [starts] in starts.value += 1 }
        }

        @Test func theFirstKeyframeSetsTheDecoderUpAndAnotherSizeChangesItBeforeItsPicture() throws {
            let video = video()
            #expect(try !video.picture(FakeDecoder.delta(1)), "without a keyframe there is nothing to start with")
            #expect(decoder.take() == [])
            #expect(try video.picture(FakeDecoder.key(2, 1920, 1080)))
            #expect(decoder.take() == ["setup 1920×1080@60", "2 key 15"])
            #expect(try video.picture(FakeDecoder.delta(3)))
            #expect(try video.picture(FakeDecoder.key(4, 1920, 1080)), "a keyframe of the same size is only a picture")
            #expect(decoder.take() == ["3 delta 9", "4 key 15"])
            #expect(try video.picture(FakeDecoder.key(5, 2560, 1440)))
            #expect(decoder.take() == ["setup 2560×1440@60", "5 key 15"])
            #expect(starts.value == 1, "the stream starts once")
            video.close()
            video.close()
            #expect(decoder.take() == ["cleanup"])
        }

        @Test func aDecoderThatWantsAKeyframeOrCannotStartSaysSo() throws {
            let video = video()
            _ = try video.picture(FakeDecoder.key(1, 1280, 720))
            decoder.takes = false
            #expect(try !video.picture(FakeDecoder.delta(2)))
            decoder.lines = 720
            #expect(throws: XboxException(.decoder, "video stream")) { try video.picture(FakeDecoder.key(3, 1920, 1080)) }
            let refused = self.video()
            _ = decoder.take()
            #expect(throws: XboxException(.decoder, "video stream")) { try refused.picture(FakeDecoder.key(1, 1920, 1080)) }
            refused.close()
            #expect(decoder.take() == ["setup 1920×1080@60"], "what never ran is not cleaned up")
        }

        @Test func aPictureTooLargeForTheDecoderIsLetGoUntilASmallerOneComes() throws {
            decoder.lines = 1080
            let asked = Box<[String]>([])
            let video = video { asked.value += ["\($0)×\($1)"]; return 1920 * 1080 }
            #expect(try !video.picture(FakeDecoder.key(1, 2560, 1440, us: 1_000_000)))
            #expect(try !video.picture(FakeDecoder.key(2, 2560, 1440, us: 2_000_000)))
            #expect(try !video.picture(FakeDecoder.delta(3)), "no decoder yet")
            #expect(try video.picture(FakeDecoder.key(4, 1920, 1080, us: 3_000_000)))
            #expect(asked.value == ["2560×1440"], "asked once")
            #expect(decoder.take() == ["setup 2560×1440@60", "setup 1920×1080@60", "4 key 15"], "the large ones never reach the decoder")
            #expect(starts.value == 1)
            // A larger one in the middle of the stream: the pictures around it go on, and its time is counted anew
            #expect(try !video.picture(FakeDecoder.key(5, 2560, 1440, us: 50_000_000)))
            #expect(try video.picture(FakeDecoder.key(6, 1920, 1080, us: 51_000_000)))
            #expect(try !video.picture(FakeDecoder.key(7, 2560, 1440, us: 70_000_000)))
            #expect(decoder.take() == ["6 key 15"])
            #expect(throws: XboxException(.decoder, "video stream", nil, "no_smaller_picture")) {
                try video.picture(FakeDecoder.key(8, 2560, 1440, us: 70_000_001 + XboxVideo.smallerLimitUs))
            }
        }

        @Test func everyButtonAndTheEndsOfEveryAxisArriveAsTheConsoleTakesThem() {
            let pairs: [(ControllerButtons, UInt16)] = [
                (.a, 0x10), (.b, 0x20), (.x, 0x40), (.y, 0x80), (.up, 0x100), (.down, 0x200), (.left, 0x400), (.right, 0x800), (.leftShoulder, 0x1000),
                (.rightShoulder, 0x2000), (.leftStick, 0x4000), (.rightStick, 0x8000), (.play, 4), (.back, 8), (.special, 2), (.touchpad, 0)]
            for (button, mask) in pairs { #expect(XboxPads.of(ControllerState(buttons: button)) == XboxPad(buttons: mask)) }
            #expect(XboxPads.of(ControllerState(buttons: ControllerButtons(pairs.map(\.0)))).buttons == pairs.reduce(0) { $0 | $1.1 })
            let ends = XboxPads.of(ControllerState(leftTrigger: 255, rightTrigger: 1, leftStickX: .min, leftStickY: .max, rightStickX: -5))
            #expect(ends == XboxPad(leftTrigger: 65535, rightTrigger: 257, leftX: -32767, leftY: 32767, rightX: -5))
        }

        private struct Rumbles {
            let clock = FakeClock()
            let played = Box<[String]>([])
            let player: XboxRumblePlayer

            init() {
                let start = clock.now()
                player = XboxRumblePlayer(clock) { [clock, played] pad, l, r, lt, rt in played.value += ["\(clock.now() - start): \(pad) \(l) \(r) \(lt) \(rt)"] }
            }
        }

        @Test func aRumbleEndsByItselfAndRepeatsAfterItsPause() throws {
            let r = Rumbles()
            r.player.rumble(XboxRumble(left: 100, right: 50, rightTrigger: 10, durationMs: 200, delayMs: 100, repeats: 1))
            try r.clock.sleep(5_000)
            #expect(r.played.value == ["0: 0 65535 32767 0 6553", "200: 0 0 0 0 0", "300: 0 65535 32767 0 6553", "500: 0 0 0 0 0"])
        }

        @Test func aRumbleUntilTheNextOneIsHeldWithoutStartingAnewEveryTime() throws {
            let r = Rumbles()
            r.player.rumble(XboxRumble(left: 40, durationMs: 2550, repeats: 235))
            try r.clock.sleep(700_000)
            let on = r.played.value.dropLast()
            #expect(on.count == 24, "once in 26 s, before the app's motors stop by themselves")
            #expect(on.allSatisfy { $0.hasSuffix(": 0 26214 0 0 0") })
            let times = on.map { Int($0.prefix { $0 != ":" })! }
            #expect(zip(times, times.dropFirst()).allSatisfy { (2550...60_000).contains($1 - $0) })
            #expect(r.played.value.last == "\(2550 * 236): 0 0 0 0 0", "and over after all its repeats")
        }

        @Test func aNewRumbleTakesThePlaceOfTheOldAndZeroStops() throws {
            let r = Rumbles()
            r.player.rumble(XboxRumble(pad: 1, left: 100, durationMs: 2550, repeats: 235))
            try r.clock.sleep(1500)
            r.player.rumble(XboxRumble(pad: 1, durationMs: 2550, repeats: 235))
            try r.clock.sleep(5_000)
            #expect(r.played.value == ["0: 1 65535 0 0 0", "1500: 1 0 0 0 0"], "a stop with a duration is still a stop")
            r.played.value = []
            r.player.rumble(XboxRumble(pad: 9, left: 100, durationMs: 1000))
            r.player.rumble(XboxRumble(left: 100, durationMs: 1000))
            r.player.close()
            r.player.rumble(XboxRumble(left: 100, durationMs: 1000))
            try r.clock.sleep(5_000)
            #expect(r.played.value == ["6500: 0 65535 0 0 0", "6500: 0 0 0 0 0"], "the end stops the motors, and an unknown controller has none")
        }

        @Test func theFirstOpusPacketTellsTheLengthOfAFrame() {
            for (bytes, samples) in [
                ([31 << 3], 960), ([16 << 3], 120), ([3 << 3], 2880), ([12 << 3 | 1], 960), ([29 << 3 | 3, 3], 720),
                // Nothing, a missing count, more than a packet may hold
                ([], nil), ([3], nil), ([3 << 3 | 3, 48], nil),
            ] as [([UInt8], Int?)] { #expect(XboxSound.samples(bytes) == samples, "\(bytes)") }
        }
    }

    /// From the first packet to the output (XboxSoundTest of DELOS for Android).
    struct SoundTests {
        private final class Speaker: XboxSpeaker, @unchecked Sendable {
            let calls = Box<[String]>([])
            let opens: Box<Bool>
            init(opens: Bool = true) { self.opens = Box(opens) }
            func open(samples: Int, swapChannels: Bool) -> Bool { calls.value += ["open \(samples)\(swapChannels ? " swapped" : "")"]; return opens.value }
            func received() { calls.value += ["received"] }
            let held = Box<[Int]>([])
            func hold(keepMs: Int, atMostMs: Int) -> Int { held.value = [keepMs, atMostMs]; return atMostMs + 5 }
            func play(_ units: [[UInt8]?]) { if !units.isEmpty { calls.value += ["play \(units.map { $0.map { "\($0[1])" } ?? "-" }.joined(separator: " "))"] } }
            func close() { calls.value += ["close"] }
        }

        private let lines = Lines()
        private let prefs: UserDefaults

        init() {
            let suite = "xbox-sound-tests"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            prefs = XboxPrefs.prepared(UserDefaults(suiteName: suite)!)
        }

        /// CELT, 20 ms; its second byte is `n`.
        private func offer(_ sound: XboxSound, _ n: Int, _ head: UInt8 = 31 << 3) { [head, UInt8(n)].withUnsafeBufferPointer { sound.offer($0, n) } }

        @Test func theSoundPlaysInTheFramesThePacketsHave() {
            let speaker = Speaker()
            prefs.set(true, forKey: "ps_swap_channels")
            let sound = XboxSound(speaker, prefs, lines.log)
            [1, 2, 3, 5, 6].forEach { offer(sound, $0) }
            sound.close()
            offer(sound, 7)
            sound.close()
            #expect(speaker.calls.value.filter { $0 != "received" } == ["open 960 swapped", "play 1", "play 2", "play 3", "play - 5", "play 6", "close"])
            #expect(speaker.held.value == [20, 140], "six frames and the next one, whatever is chosen")
            #expect(lines.all == ["sound: frames of 20 ms, buffer 20 to 120 ms, ring 145 ms"])
        }

        @Test func anOutputThatWasNotThereIsTriedAgainAfterAWhile() {
            let time = Box<Int64>(0)
            let busy = Speaker(opens: false)
            let sound = XboxSound(busy, prefs, lines.log) { time.value }
            func offered() { (0..<5).forEach { offer(sound, $0) }; sound.settle() }
            offered()
            #expect(lines.all == ["sound: no output"], "not at every packet")
            for n in 1...9 { time.value = Int64(n) * 3_000; offered() }
            #expect(busy.calls.value.count == 10)
            time.value += 29_000
            offered()
            #expect(busy.calls.value.count == 10, "then not so often")
            time.value += 1_000
            busy.opens.value = true
            offered()
            sound.close()
            #expect(busy.calls.value.filter { $0 != "received" } == Array(repeating: "open 960", count: 11) + ["play 0", "play 1", "play 2", "play 3", "play 4", "close"],
                    "but as long as the stream plays")
        }

        /// A packet of a code that counts its frames, without the count, and an empty one: they tell no length, the next one does.
        @Test func anUnreadablePacketOnlyLeavesItselfOut() {
            let speaker = Speaker()
            let sound = XboxSound(speaker, prefs, lines.log)
            for packet in [[3], []] as [[UInt8]] { packet.withUnsafeBufferPointer { sound.offer($0, 1) } }
            sound.settle()
            #expect(lines.all == ["sound: unreadable packet"], "once")
            #expect(speaker.calls.value == [])
            offer(sound, 2)
            sound.close()
            #expect(speaker.calls.value == ["open 960", "received", "play 2", "close"])
        }
    }
}
#endif
