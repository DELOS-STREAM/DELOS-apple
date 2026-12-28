#if DELOS_XBOX
import CDelosXbox
import Foundation

/// ``XboxTransport`` over the C core `CDelosXbox` (NativeXboxTransport.kt and xs_jni.cpp of DELOS for Android). Every call goes through one lock,
/// so that nothing reaches the core after ``close()``; the events do not need it, and wait for nobody who may hold it.
final class NativeXboxTransport: XboxTransport, @unchecked Sendable {
    /// What the core's callbacks get: it lives as long as the core's transport.
    final class Peer {
        let media: (any XboxMedia)?
        let events: @Sendable (XboxEvent) -> Void
        /// The picture on its way, of the core's video thread; kept from picture to picture.
        var picture: [UInt8] = []

        init(_ media: (any XboxMedia)?, _ events: @escaping @Sendable (XboxEvent) -> Void) { (self.media, self.events) = (media, events) }

        static func of(_ user: UnsafeMutableRawPointer?) -> Peer { Unmanaged<Peer>.fromOpaque(user!).takeUnretainedValue() }
    }

    private let lock = NSLock()
    private var handle: OpaquePointer?
    private let peer: Peer

    static let factory: XboxTransportFactory = { request, media, events in NativeXboxTransport(request, media, events) }

    init?(_ request: XboxTransportRequest, _ media: (any XboxMedia)?, _ events: @escaping @Sendable (XboxEvent) -> Void) {
        peer = Peer(media, events)
        let user = Unmanaged.passUnretained(peer).toOpaque()
        let settings = request.settings
        handle = request.audioSection.withCString { audio in
            request.videoSection.withCString { video in
                withUnsafePointer(to: Self.media) { mediaCallbacks in
                    var config = xs_config()
                    config.audio_section = audio
                    config.video_section = video
                    config.bits_per_second = UInt32(settings.bitsPerSecond)
                    config.media = media == nil ? nil : mediaCallbacks
                    config.automatic_bitrate = settings.automaticBitrate
                    config.visible_loss_only = settings.visibleLossOnly
                    config.keyframe_at_gap = settings.keyframeAtGap
                    config.video_queue = UInt32(settings.videoQueue)
                    return withUnsafePointer(to: Self.events) { xs_create(&config, $0, user) }
                }
            }
        }
        if handle == nil { return nil }
    }

    deinit { close() }

    private func native<T>(_ otherwise: T, _ call: (OpaquePointer) -> T) -> T { lock.withLock { handle.map(call) ?? otherwise } }

    func offer() -> String? {
        native(nil) { handle in
            let text = String(unsafeUninitializedCapacity: Self.offerCapacity) { max(0, Int(xs_offer(handle, UnsafeMutableRawPointer($0.baseAddress!).assumingMemoryBound(to: CChar.self), $0.count))) }
            return text.isEmpty ? nil : text
        }
    }

    func setAnswer(_ sdp: String) -> Bool { native(false) { xs_set_answer($0, sdp) } }

    func addCandidate(_ candidate: XboxCandidate) -> Bool { native(false) { xs_add_remote_candidate($0, candidate.text, candidate.mid) } }

    func selectedPath() -> (ours: XboxCandidate, theirs: XboxCandidate)? {
        native(nil) { handle in
            var local = [CChar](repeating: 0, count: 512), remote = local
            guard xs_selected_path(handle, &local, local.count, &remote, remote.count) else { return nil }
            func text(_ chars: [CChar]) -> String { String(decoding: chars.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) }
            return (XboxCandidate(text(local)), XboxCandidate(text(remote)))
        }
    }

    func sendText(_ label: String, _ text: String) -> Bool {
        var text = text
        return text.withUTF8 { bytes in native(false) { xs_send($0, label, bytes.baseAddress, bytes.count, true) } }
    }

    func startInput() -> Bool { native(false) { xs_start_input($0) } }

    func setController(_ index: Int, present: Bool) { native(()) { xs_set_controller_present($0, Int32(index), present) } }

    func controller(_ index: Int, _ pad: XboxPad) {
        var state = xs_pad(buttons: pad.buttons, left_trigger: pad.leftTrigger, right_trigger: pad.rightTrigger, left_x: pad.leftX, left_y: pad.leftY,
                           right_x: pad.rightX, right_y: pad.rightY)
        native(()) { xs_set_controller($0, Int32(index), &state) }
    }

    func decodeTime(_ ms: Int) { native(()) { xs_set_decode_time($0, UInt32(max(0, ms))) } }

    func keepAwake() { native(()) { xs_keep_awake($0) } }

    func close() {
        lock.withLock {
            // No event comes after this, so the peer may go with this object
            if let handle { xs_destroy(handle) }
            handle = nil
        }
    }

    private static let offerCapacity = 16_384

    // MARK: - From the core's threads, one at a time; they only hand the event on

    private static func event(_ user: UnsafeMutableRawPointer?, _ event: XboxEvent) { Peer.of(user).events(event) }

    static let events = xs_events(
        state: { user, state in
            // xs_state counts from 1 in the order of XboxLink
            let index = Int(state.rawValue) - 1
            if XboxLink.allCases.indices.contains(index) { event(user, .link(XboxLink.allCases[index])) }
        },
        local_candidate: { user, candidate, mid in
            guard let candidate else { event(user, .localCandidatesComplete); return }
            event(user, .localCandidate(XboxCandidate(String(cString: candidate), mid: mid.map { String(cString: $0) } ?? "0")))
        },
        channel_open: { user, label in event(user, .channelOpen(String(cString: label!))) },
        channel_text: { user, label, text, size in
            let bytes = UnsafeRawBufferPointer(start: text, count: size)
            event(user, .channelText(label: String(cString: label!), text: String(decoding: bytes, as: UTF8.self)))
        },
        second: { user, second in event(user, .second(XboxSecond(second!.pointee))) },
        rumble: { user, rumble in
            let r = rumble!.pointee
            event(user, .rumble(XboxRumble(pad: Int(r.pad), left: Int(r.left), right: Int(r.right), leftTrigger: Int(r.left_trigger), rightTrigger: Int(r.right_trigger),
                                           durationMs: Int(r.duration_ms), delayMs: Int(r.delay_ms), repeats: Int(r.`repeat`))))
        },
        input_revived: { user in event(user, .inputRevived) })

    static let media = xs_media(
        picture: { user, picture in
            let peer = Peer.of(user), p = picture!.pointee
            peer.picture.removeAll(keepingCapacity: true)
            peer.picture.reserveCapacity(p.sps_size + p.pps_size + p.size)
            if p.idr {
                peer.picture.append(contentsOf: UnsafeBufferPointer(start: p.sps, count: p.sps_size))
                peer.picture.append(contentsOf: UnsafeBufferPointer(start: p.pps, count: p.pps_size))
            }
            peer.picture.append(contentsOf: UnsafeBufferPointer(start: p.data, count: p.size))
            return peer.media!.picture(XboxVideoFrame(data: peer.picture, keyframe: p.idr, width: Int(p.format.width), height: Int(p.format.height),
                                                      number: Int(p.number), firstUs: p.first_us, completeUs: p.complete_us))
        },
        audio: { user, packet, size, sequence in Peer.of(user).media!.audio(UnsafeBufferPointer(start: packet, count: size), Int(sequence)) })
}

extension XboxSecond {
    init(_ s: xs_second) {
        func picture(_ sps: xs_sps) -> XboxPicture? { sps.width > 0 ? XboxPicture(width: Int(sps.width), height: Int(sps.height)) : nil }
        self.init(
            number: Int(s.second), durationMs: Int(s.duration_ms), frames: Int(s.frames), videoBytes: Int(s.video_bytes), packetsLost: Int(s.packets_lost),
            audioPackets: Int(s.audio_packets), audioPacketsTotal: Int(s.audio_packets_total), unknownPacketsTotal: Int(s.unknown_packets_total),
            keyframeRequestsTotal: Int(s.keyframe_requests_total), nacksTotal: Int(s.nacks_total), packetsTotal: Int(s.video.packets),
            bytesTotal: Int(s.video.bytes), framesTotal: Int(s.video.frames), framesDamagedTotal: Int(s.video.frames_damaged),
            packetsLostTotal: Int(s.video.packets_lost), packetsRecoveredTotal: Int(s.video.packets_recovered), keyframesTotal: Int(s.video.keyframes),
            firstPicture: picture(s.video.first_sps), picture: picture(s.video.sps), profile: Int(s.video.sps.profile_idc), level: Int(s.video.sps.level_idc),
            pictureChanges: Int(s.video.sps_changes),
            input: XboxInputCounts(metadata: Int(s.input.metadata), reports: Int(s.input.reports), heartbeats: Int(s.input.heartbeats), failures: Int(s.input.failures),
                                   restarts: Int(s.input.restarts), times: Int(s.input.times), rumbles: Int(s.rumbles_total)),
            rttMs: Int(s.rtt_ms), bitsAsked: Int(s.bits_asked), waitsTotal: Int(s.waits_total), picturesTotal: Int(s.pictures_total),
            rttSource: XboxRttSource(rawValue: s.rtt_source) ?? .none, behindTotal: Int(s.behind_total), refusedTotal: Int(s.refused_total),
            queueMost: Int(s.queue_most), submitMostMs: Int(s.submit_most_ms), gapMostMs: Int(s.gap_most_ms), packetsLateTotal: Int(s.video.packets_late),
            packetsTwiceTotal: Int(s.video.packets_twice), packetsSlowTotal: Int(s.video.packets_slow))
    }
}
#endif
