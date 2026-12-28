#if DELOS_XBOX
import CDelosXbox
import DelosMedia
import Foundation
import Testing
@testable import DelosXbox

extension XboxTests {
    /// The way between Swift and the C core. The core's own tests, a stream over loopback among them, are tools/xbox/test-transport.sh.
    struct NativeTransportTests {
        private final class Media: XboxMedia, @unchecked Sendable {
            var frames: [XboxVideoFrame] = []
            var sound: [String] = []
            var takes = true
            func picture(_ frame: XboxVideoFrame) -> Bool { frames.append(frame); return takes }
            func audio(_ packet: UnsafeBufferPointer<UInt8>, _ sequence: Int) { sound.append("\(sequence) \(Array(packet))") }
        }

        private let events = BlockingQueue<XboxEvent>()
        private func request() -> XboxTransportRequest {
            XboxTransportRequest(audioSection: XboxOffer.audioSection(), videoSection: XboxOffer.videoSection(.browser, 20_000_000), settings: XboxStreamSettings())
        }

        @Test func anOfferHasTheCredentialsAndTheEndStopsEverything() throws {
            let made = NativeXboxTransport(request(), Media(), { [events] in events.put($0) })
            let transport = try #require(made)
            let text = try #require(transport.offer())
            let offer = XboxDescription(text)
            #expect(offer.usernameFragment?.isEmpty == false && offer.password?.isEmpty == false)
            #expect(offer.fingerprint?.hasPrefix("sha-256 ") == true)
            #expect(offer.media.map(\.kind) == ["audio", "video", "application"])
            var complete = false
            while !complete {
                guard let event = events.poll(ms: 20_000) else { Issue.record("no end of the candidates"); break }
                if case .localCandidatesComplete = event { complete = true }
                if case .localCandidate(let candidate) = event { #expect(candidate.valid) }
            }
            #expect(!transport.setAnswer("nonsense"))
            #expect(!transport.sendText("message", "x"), "no channel is open")
            #expect(!transport.startInput())
            #expect(transport.selectedPath() == nil)
            transport.setController(0, present: true)
            transport.controller(0, XboxPad(buttons: XboxButton.a))
            transport.decodeTime(-1)
            transport.keepAwake()
            transport.close()
            transport.close()
            #expect(transport.offer() == nil)
            #expect(!transport.addCandidate(XboxCandidate("candidate:1 1 UDP 100 127.0.0.1 9 typ host")))
        }

        @Test func whatTheCoreTellsArrivesAsItIs() throws {
            let media = Media()
            let peer = NativeXboxTransport.Peer(media) { [events] in events.put($0) }
            withExtendedLifetime(peer) {
                let user = Unmanaged.passUnretained(peer).toOpaque()
                let told = NativeXboxTransport.events
                told.state(user, XS_PATH_FOUND)
                told.state(user, xs_state(rawValue: 99))
                told.local_candidate(user, "candidate:1 1 UDP 100 192.0.2.1 9 typ host", "1")
                told.local_candidate(user, nil, nil)
                told.channel_open(user, "control")
                told.channel_text(user, "message", "{}rest", 2)
                var second = xs_second()
                second.second = 7
                second.duration_ms = 1001
                second.rtt_ms = -1
                second.rtt_source = 99
                second.video.packets = 5
                second.video.sps.width = 1920
                second.video.sps.height = 1080
                second.input.times = 3
                second.gap_most_ms = 17
                told.second(user, &second)
                var rumble = xs_input_feedback()
                rumble.pad = 2
                rumble.left_trigger = 40
                rumble.duration_ms = 2550
                rumble.repeat = 235
                told.rumble(user, &rumble)
                told.input_revived(user)

            }
            var all: [XboxEvent] = []
            while let event = events.poll() { all.append(event) }
            try #require(all.count == 8)
            guard case .link(.pathFound) = all[0], case .localCandidate(let candidate) = all[1], case .localCandidatesComplete = all[2],
                  case .channelOpen("control") = all[3], case .channelText("message", "{}") = all[4], case .second(let s) = all[5], case .rumble(let r) = all[6],
                  case .inputRevived = all[7] else {
                Issue.record("another event, or another order")
                return
            }
            #expect(candidate.mid == "1")
            #expect(s == XboxSecond(number: 7, durationMs: 1001, packetsTotal: 5, picture: XboxPicture(width: 1920, height: 1080), input: XboxInputCounts(times: 3), gapMostMs: 17))
            #expect(r == XboxRumble(pad: 2, leftTrigger: 40, durationMs: 2550, repeats: 235))
        }

        @Test func aPictureIsOneAccessUnitWithItsParameterSetsFirst() {
            let media = Media()
            let peer = NativeXboxTransport.Peer(media) { _ in }
            withExtendedLifetime(peer) {
                let user = Unmanaged.passUnretained(peer).toOpaque()
                let sps: [UInt8] = [1, 2], pps: [UInt8] = [3], data: [UInt8] = [4, 5, 6]
                sps.withUnsafeBufferPointer { sps in pps.withUnsafeBufferPointer { pps in data.withUnsafeBufferPointer { data in
                    var picture = xs_picture()
                    (picture.data, picture.size) = (data.baseAddress, data.count)
                    (picture.sps, picture.sps_size, picture.pps, picture.pps_size) = (sps.baseAddress, sps.count, pps.baseAddress, pps.count)
                    (picture.idr, picture.number, picture.first_us, picture.complete_us) = (true, 9, 10, 20)
                    (picture.format.width, picture.format.height) = (1280, 720)
                    #expect(NativeXboxTransport.media.picture(user, &picture))
                    picture.idr = false
                    media.takes = false
                    #expect(!NativeXboxTransport.media.picture(user, &picture))
                    NativeXboxTransport.media.audio(user, data.baseAddress, data.count, 65535)
                } } }
            }
            #expect(media.frames.map(\.data) == [[1, 2, 3, 4, 5, 6], [4, 5, 6]])
            let first = media.frames[0]
            #expect(first.keyframe && first.width == 1280 && first.height == 720 && first.number == 9 && first.firstUs == 10 && first.completeUs == 20)
            #expect(media.sound == ["65535 [4, 5, 6]"])
        }

        @Test func aTimeOfTheCoreIsOnTheRenderersClock() {
            let raw = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000)
            let before = DispatchTime.now().uptimeNanoseconds / 1000
            let converted = XboxVideoOutput.uptimeUs(raw - 5_000)
            #expect(converted > before - 6_000 && converted < before + 100_000)
            // Nothing comes from the future
            #expect(XboxVideoOutput.uptimeUs(raw + 60_000_000) <= DispatchTime.now().uptimeNanoseconds / 1000)
        }

        @Test func theCountersComeFromTheLastReading() async {
            let reading = Box<VideoPresentationCounters?>(nil)
            let counters = XboxCounters { reading.value }
            await counters.refresh()
            #expect(counters.read() == nil)
            var now = VideoPresentationCounters(totalFrames: 60, droppedFrames: 2, accumulatedDelaySeconds: 0)
            now.decodedFrames = 58
            now.accumulatedDecodeSeconds = 0.58
            reading.value = now
            await counters.refresh()
            #expect(counters.read().map { [$0.decoded, $0.shown, $0.decodeMs] } == [58, 58, 10])
            now.decodedFrames = 118
            now.accumulatedDecodeSeconds = 0.88
            reading.value = now
            await counters.refresh()
            #expect(counters.read()?.decodeMs == 5, "the time of the last window, not of the whole stream")
            // A display layer that decodes itself
            reading.value = VideoPresentationCounters(totalFrames: 200, droppedFrames: 0, accumulatedDelaySeconds: 0)
            await counters.refresh()
            #expect(counters.read()?.decoded == 200)
        }
    }
}
#endif
