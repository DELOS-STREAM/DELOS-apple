import AVFAudio
import DelosCore
import Foundation
import Synchronization
#if os(iOS) || os(tvOS)
import UIKit
#endif

/// Plays the stream's audio: the core's Opus packets are decoded on the core's audio thread into an ``AudioRing``,
/// and an `AVAudioEngine` source node pulls them on its render thread. The ring holds at most 60 ms, so a burst from
/// the network cannot build up delay. A surround stream on iOS, iPadOS and tvOS goes to the system's renderer instead
/// (``SystemAudioRenderer``, ``AudioRendererPath``), which keeps every channel so the system can spatialize it; the engine
/// takes over if that renderer keeps failing.
///
/// The core calls `setup`, `start`, `decodeAndPlay`, `stop` and `cleanup` one after another, never at the same time
/// (its audio thread, after the start on another thread has finished `setup`); the state they share is therefore
/// unsynchronized. The ring, which the render thread reads, has no lock either: one writer and one reader share it
/// through atomic positions, so the render thread never waits for the decoder.
public final class AudioOutput: AudioSampleSink, @unchecked Sendable {
    public var capabilities: AudioRendererCapabilities { [] }

    private final class Decoding {
        let decoder: OpusMultistreamDecoder
        var pcm: [Float]

        init(decoder: consuming OpusMultistreamDecoder, pcm: [Float]) {
            self.decoder = decoder
            self.pcm = pcm
        }
    }

    private var ring: AudioRing?
    private var decoding: Decoding?
    private var engine: AVAudioEngine?
    /// The system renderer of a surround stream (``AudioRendererPath/system``); it stays allocated after a fallback to the
    /// engine, which ``usesSystem`` marks for the decoder thread.
    private var system: SystemAudioRenderer?
    private let usesSystem = Atomic<Bool>(false)
    /// Rebuilds of the system renderer this stream; after ``systemRebuildLimit`` the engine plays instead.
    private var systemRebuilds = 0
    static let systemRebuildLimit = 3
    private var sampleRate = 48000
    private var restarter: AudioRestarter?
    private var observers: [any NSObjectProtocol] = []
    private var retryTimer: (any DispatchSourceTimer)?
    /// The notifications arrive here, one after another, never on the core's threads.
    private let notifications: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "io.github.meitoncz.delos.audio.restart"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let managesAudioSession: Bool
    private let outputGate: AudioOutputGate?

    /// PlayStation rejects the USB DualSense audio endpoint while its session moves sound back to the iPad.
    public init(managesAudioSession: Bool = true, avoidsDualSenseOutput: Bool = false) {
        self.managesAudioSession = managesAudioSession
        outputGate = avoidsDualSenseOutput ? AudioOutputGate() : nil
    }

    deinit {
        restarter?.setWanted(false)
        retryTimer?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    public func setup(configuration: AudioConfiguration, opus: OpusMultistreamConfiguration) -> Bool {
        guard let decoder = try? OpusMultistreamDecoder(configuration: opus) else { return false }
        let channels = opus.channelCount
        let ring = AudioRing(channels: channels, capacityFrames: opus.sampleRate / 4, maxFrames: opus.sampleRate * 60 / 1000)
        self.ring = ring
        decoding = Decoding(decoder: decoder, pcm: [Float](repeating: 0, count: opus.samplesPerFrame * channels * 2))

        #if !os(macOS)
        if managesAudioSession {
            let session = AVAudioSession.sharedInstance()
            do {
                try AudioSessionChanges.during {
                    try session.setCategory(.playback, mode: .moviePlayback)
                    try session.setPreferredIOBufferDuration(0.005)
                    try session.setActive(true)
                }
            } catch {
                // start() and the recovery probe retry activation; setup must not permanently lose audio.
                DiagLog.e("Audio", "Audio session setup failed: \(error)")
            }
        }
        #endif
        sampleRate = opus.sampleRate
        // The engine's mixer takes the standard format only (non-interleaved float): an interleaved format made
        // AVAudioEngine.connect raise an exception and the app crash at the stream start (owner's iPad, 2026-11-16).
        // The ring stays interleaved, as the decoder writes it; the render block splits it into the channels.
        guard let format = Self.format(sampleRate: Double(opus.sampleRate), channels: channels) else { return false }
        outputGate?.updateFromCurrentRoute()
        if AudioRendererPath.choose(channels: channels) == .system,
           let system = SystemAudioRenderer(sampleRate: opus.sampleRate, channels: channels) {
            self.system = system
            usesSystem.store(true, ordering: .releasing)
            Self.announceMultichannel(true)
            DiagLog.i("Audio", "Audio renderer: system, channels=\(channels) \(SystemAudioRenderer.routeText())")
        } else {
            self.engine = Self.makeEngine(format: format, ring: ring, gate: outputGate)
            DiagLog.i("Audio", "Audio renderer: engine, channels=\(channels)")
        }
        observe(ring: ring, format: format)
        return true
    }

    /// Tells the system the stream is multichannel content it may spatialize (the Control Center spatial audio choice).
    /// Only iOS, iPadOS and tvOS have it; the Mac spatializes the renderer's multichannel content without being told.
    private static func announceMultichannel(_ on: Bool) {
        #if os(iOS) || os(tvOS)
        AudioSessionChanges.during {
            do {
                try AVAudioSession.sharedInstance().setSupportsMultichannelContent(on)
            } catch {
                DiagLog.w("Audio", "Multichannel content flag failed: \(error)")
            }
        }
        #endif
    }

    private static func makeEngine(format: AVAudioFormat, ring: AudioRing, gate: AudioOutputGate?) -> AVAudioEngine {
        let engine = AVAudioEngine()
        let source = AVAudioSourceNode(format: format, renderBlock: renderBlock(ring: ring, gate: gate))
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        routeOutput(of: engine, channels: ring.channels)
        return engine
    }

    /// Gives the stream's speakers to the output (Android's `AudioTrack` with `CHANNEL_OUT_5POINT1` or
    /// `CHANNEL_OUT_7POINT1_SURROUND`, AndroidAudioRenderer.java:72-92): the route is asked for up to [channels]
    /// channels (HDMI and AirPlay receivers have more than two only when asked), and the main mixer feeds the output in
    /// a format that names the route's speakers. The mixer then places each channel of the stream by its label; on a
    /// route with fewer speakers (built-in speakers, headphones) it mixes the layout down to them, as Android's audio
    /// framework mixes a 5.1 track down to stereo. Called again when the route changes.
    static func routeOutput(of engine: AVAudioEngine, channels: Int) {
        var speakers: [AudioChannelLabel] = []
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        AudioSessionChanges.during {
            try? session.setPreferredOutputNumberOfChannels(min(channels, max(session.maximumOutputNumberOfChannels, 1)))
        }
        speakers = session.currentRoute.outputs.flatMap { $0.channels ?? [] }.map(\.channelLabel)
        #endif
        if let output = outputFormat(hardware: engine.outputNode.outputFormat(forBus: 0), speakers: speakers) {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: output)
        }
    }

    /// The format between the main mixer and an output of more than two channels that does not name its speakers (no
    /// layout, or a discrete or unknown one): the output's channels with the [speakers] of the route as their labels.
    /// Nil when the engine's own connection is right: one or two channels, an output that names its speakers itself
    /// (the Mac's device layout), or speakers the route does not name (the engine then keeps its own order).
    static func outputFormat(hardware: AVAudioFormat, speakers: [AudioChannelLabel]) -> AVAudioFormat? {
        let channels = Int(hardware.channelCount)
        guard channels > 2, hardware.sampleRate > 0, !namesSpeakers(hardware.channelLayout), speakers.count == channels,
              !speakers.contains(where: { $0 == kAudioChannelLabel_Unknown || $0 == kAudioChannelLabel_Unused }) else {
            return nil
        }
        let size = MemoryLayout<AudioChannelLayout>.size + (channels - 1) * MemoryLayout<AudioChannelDescription>.stride
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioChannelLayout>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let layout = raw.bindMemory(to: AudioChannelLayout.self, capacity: 1)
        layout.pointee.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions
        layout.pointee.mNumberChannelDescriptions = UInt32(channels)
        let descriptions = (raw + MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!)
            .bindMemory(to: AudioChannelDescription.self, capacity: channels)
        for (index, label) in speakers.enumerated() { descriptions[index].mChannelLabel = label }
        return AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channelLayout: AVAudioChannelLayout(layout: layout))
    }

    /// Whether [layout] says which speaker each channel is for (not a discrete or unknown layout).
    static func namesSpeakers(_ layout: AVAudioChannelLayout?) -> Bool {
        guard let tag = layout?.layoutTag else { return false }
        let kind = tag & 0xFFFF_0000
        return kind != kAudioChannelLayoutTag_DiscreteInOrder && kind != kAudioChannelLayoutTag_Unknown
    }

    /// Starts the engine again when the system stopped it (route or device change, interruption); the new route gets
    /// the stream's speakers first (``routeOutput(of:channels:)``). The system renderer follows the route itself; it is
    /// rebuilt when it failed, its clock stalled or media services were reset, and after ``systemRebuildLimit`` rebuilds
    /// the engine plays instead.
    private func observe(ring: AudioRing, format: AVAudioFormat) {
        let outputGate = outputGate
        #if !os(macOS)
        // Capture the stream owner's category, including PlayStation's microphone mode, before a services reset.
        let session = AVAudioSession.sharedInstance()
        let category = session.category
        let mode = session.mode
        let options = session.categoryOptions
        #endif
        let restarter = AudioRestarter(isRunning: { [weak self] in
            guard let self else { return false }
            if self.usesSystem.load(ordering: .acquiring) { return self.system?.isRunning == true }
            return self.engine?.isRunning == true
        }, activate: {
            #if !os(macOS)
            do {
                // The console owns the category, not activation after an interruption.
                try AudioSessionChanges.during { try AVAudioSession.sharedInstance().setActive(true) }
            } catch {
                DiagLog.w("Audio", "Audio session activation failed: \(error)")
                return false
            }
            #endif
            return true
        }, restart: { [weak self] in
            if let self, self.usesSystem.load(ordering: .acquiring), let system = self.system {
                system.start()
                return system.isRunning
            }
            guard let engine = self?.engine else { return false }
            outputGate?.updateFromCurrentRoute()
            Self.routeOutput(of: engine, channels: ring.channels)
            do {
                try engine.start()
                return engine.isRunning
            } catch {
                DiagLog.e("Audio", "Audio engine start failed: \(error)")
                return false
            }
        }, rebuild: { [weak self] in
            guard let self else { return false }
            self.engine?.stop()
            self.engine = nil
            do {
                #if !os(macOS)
                try AudioSessionChanges.during {
                    if self.managesAudioSession { try session.setCategory(category, mode: mode, options: options) }
                    #if os(iOS)
                    if category == .playAndRecord {
                        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    }
                    #endif
                    try session.setPreferredIOBufferDuration(0.005)
                    try session.setActive(true)
                }
                #endif
                outputGate?.updateFromCurrentRoute()
                if self.usesSystem.load(ordering: .acquiring), let system = self.system {
                    self.systemRebuilds += 1
                    if self.systemRebuilds <= Self.systemRebuildLimit {
                        let running = system.rebuild()
                        DiagLog.i("Audio", "Rebuilt system audio renderer (\(self.systemRebuilds))")
                        return running
                    }
                    // The system renderer keeps failing: the engine plays the stream, mixed down to the route as before
                    DiagLog.w("Audio", "System audio renderer failed \(Self.systemRebuildLimit) times; falling back to the engine")
                    system.stop()
                    self.usesSystem.store(false, ordering: .releasing)
                    Self.announceMultichannel(false)
                }
                let engine = Self.makeEngine(format: format, ring: ring, gate: outputGate)
                self.engine = engine
                try engine.start()
                DiagLog.i("Audio", "Rebuilt audio engine and source node")
                return engine.isRunning
            } catch {
                DiagLog.e("Audio", "Audio engine rebuild failed: \(error)")
                return false
            }
        }, diagnose: { [weak self] in
            let activity = ring.activity
            var detail = "units=\(activity.units) samples=\(activity.written) submitted=\(activity.submitted) callbacks=\(activity.callbacks) fill=\(ring.queuedFrames) running=\(self?.engine?.isRunning == true)"
            if let self, let state = self.playbackState {
                detail += String(format: " path=%@ channels=%d spatial=%d delay=%.1f ms", state.path.rawValue, state.channels,
                                 state.spatial ? 1 : 0, state.delayMilliseconds ?? -1)
            }
            #if !os(macOS)
            let route = session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")
            detail += " category=\(session.category.rawValue) mode=\(session.mode.rawValue) route=\(route) silenced=\(session.secondaryAudioShouldBeSilencedHint)"
            #endif
            DiagLog.d("Audio", detail)
        })
        self.restarter = restarter
        let center = NotificationCenter.default
        let queue = notifications
        func watch(_ name: Notification.Name, object: Any?, _ event: @escaping @Sendable (Notification) -> AudioRestarter.Event?) {
            // Never block the thread posting an engine notification: engine.start() can itself post one while
            // the restarter holds its state lock. Only the small, Sendable event crosses to the control queue.
            observers.append(center.addObserver(forName: name, object: object, queue: nil) { notification in
                if let event = event(notification) { queue.addOperation { restarter.handle(event) } }
            })
        }
        watch(.AVAudioEngineConfigurationChange, object: nil) { _ in
            outputGate?.updateFromCurrentRoute()
            DiagLog.i("Audio", "Engine configuration changed")
            return .configurationChange
        }
        #if !os(macOS)
        watch(AVAudioSession.routeChangeNotification, object: session) { notification in
            // Gate synchronously, before either control queue restarts an engine on the changed hardware route.
            outputGate?.updateFromCurrentRoute()
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            DiagLog.i("Audio", "Route changed (reason=\(reason.map { String($0) } ?? "unspecified"))")
            return .routeChange
        }
        watch(AVAudioSession.mediaServicesWereResetNotification, object: session) { _ in
            DiagLog.w("Audio", "Media services reset; rebuilding audio engine and session")
            return .mediaServicesReset
        }
        watch(AVAudioSession.interruptionNotification, object: session) { notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let reason = notification.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            let detail = "reason=\(reason.map { String($0) } ?? "unspecified"), shouldResume=\(shouldResume)"
            switch raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
            case .began:
                DiagLog.i("Audio", "Interruption began (\(detail))")
                return .interruptionBegan
            case .ended:
                DiagLog.i("Audio", "Interruption ended (\(detail))")
                return .interruptionEnded(shouldResume: shouldResume)
            default: return nil
            }
        }
        watch(AVAudioSession.spatialPlaybackCapabilitiesChangedNotification, object: session) { _ in
            DiagLog.i("Audio", "Spatial playback capabilities changed: \(SystemAudioRenderer.routeText())")
            return nil
        }
        #endif
        #if os(iOS) || os(tvOS)
        watch(UIApplication.didBecomeActiveNotification, object: nil) { _ in
            DiagLog.i("Audio", "App became active; checking audio engine")
            return .appBecameActive
        }
        #endif
        // Notifications are not guaranteed when the system stops an engine (nor when an interruption ends).
        // Nothing touches the engine on the decode/render paths: one cheap check per second on the notification queue.
        let timer = DispatchSource.makeTimerSource()
        timer.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            queue.addOperation {
                if let self, self.usesSystem.load(ordering: .acquiring), let system = self.system {
                    let activity = system.activity
                    restarter.handle(.probe(samples: activity.submitted, callbacks: activity.progress))
                } else {
                    let activity = ring.activity
                    restarter.handle(.probe(samples: activity.submitted, callbacks: activity.callbacks))
                }
            }
        }
        retryTimer = timer
        timer.resume()
    }

    /// The standard format for the stream's channels. Surround needs a channel layout: the host sends Windows' order
    /// (front left, front right, center, LFE, then the back and side pairs), which is WAVE's.
    static func format(sampleRate: Double, channels: Int) -> AVAudioFormat? {
        let tag: AudioChannelLayoutTag
        switch channels {
        case 1, 2: return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))
        case 6: tag = kAudioChannelLayoutTag_WAVE_5_1_A
        case 8: tag = kAudioChannelLayoutTag_WAVE_7_1
        default: return nil
        }
        guard let layout = AVAudioChannelLayout(layoutTag: tag) else { return nil }
        return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
    }

    /// The render block: reads interleaved samples from the ring into a scratch buffer made once, then writes each
    /// channel into its own buffer of the list. No allocation on the render thread up to `maxFrames` per call.
    static func renderBlock(ring: AudioRing, maxFrames: Int = 4096, gate: AudioOutputGate? = nil) -> AVAudioSourceNodeRenderBlock {
        let channels = ring.channels
        let scratch = UnsafeMutableBufferPointer<Float>.allocate(capacity: maxFrames * channels)
        let holder = ScratchHolder(scratch)
        return { _, _, frameCount, buffers -> OSStatus in
            ring.renderCallback()
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            let frames = min(Int(frameCount), maxFrames)
            let interleaved = UnsafeMutableBufferPointer(rebasing: holder.buffer[0..<(frames * channels)])
            let count = ring.read(into: interleaved)
            // Still drain the ring while muted: escaping a USB route must not replay stale game sound.
            let muted = gate?.isMuted == true
            for (channel, buffer) in list.enumerated() where channel < channels {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<frames {
                    let index = frame * channels + channel
                    data[frame] = !muted && index < count ? interleaved[index] : 0
                }
                for frame in frames..<Int(frameCount) { data[frame] = 0 }
            }
            return noErr
        }
    }

    /// Owns the render block's scratch buffer and frees it with the block.
    private final class ScratchHolder: @unchecked Sendable {
        let buffer: UnsafeMutableBufferPointer<Float>
        init(_ buffer: UnsafeMutableBufferPointer<Float>) { self.buffer = buffer }
        deinit { buffer.deallocate() }
    }

    public func start() {
        if usesSystem.load(ordering: .acquiring) { system?.start() }
        restarter?.setWanted(true)
        restarter?.handle(.start)
    }

    public func stop() {
        restarter?.setWanted(false)
        engine?.stop()
        system?.stop()
    }

    public func cleanup() {
        restarter?.setWanted(false)
        retryTimer?.cancel()
        retryTimer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        restarter = nil
        engine?.stop()
        system?.stop()
        if usesSystem.load(ordering: .acquiring) { Self.announceMultichannel(false) }
        usesSystem.store(false, ordering: .releasing)
        #if !os(macOS)
        // Give the sound back to what played before the stream
        if managesAudioSession {
            AudioSessionChanges.during { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
        #endif
        engine = nil
        decoding = nil
        ring = nil
    }

    /// Counts incoming network units before PlayStation's jitter buffer releases or conceals them.
    public func receiveAudioUnit() { ring?.receiveUnit() }

    /// Underruns, stale and overflow frames since setup (``AudioRing/health``, or the system renderer's
    /// ``AudioTimeline``); nil without a set-up output.
    public var playbackHealth: (underruns: Int, staleFrames: Int, overflowFrames: Int)? {
        guard let ring else { return nil }
        if usesSystem.load(ordering: .acquiring), let system { return system.playbackHealth }
        return ring.health
    }

    /// The renderer, channels, spatial state and delay of the stream's sound (the statistics overlay's audio readings);
    /// nil without a set-up output.
    public var playbackState: AudioPlaybackState? {
        guard let ring else { return nil }
        if usesSystem.load(ordering: .acquiring), let system {
            return AudioPlaybackState(channels: ring.channels, path: .system, spatial: Self.routeSpatializesMultichannel,
                                      delayMilliseconds: system.delayMilliseconds)
        }
        // The engine: what waits in the ring plus the session's I/O buffer
        var delay = Double(ring.queuedFrames) * 1000 / Double(sampleRate)
        #if !os(macOS)
        delay += AVAudioSession.sharedInstance().ioBufferDuration * 1000
        #endif
        return AudioPlaybackState(channels: ring.channels, path: .engine, spatial: false,
                                  delayMilliseconds: ring.activity.callbacks > 0 ? delay : nil)
    }

    /// The current route can spatialize multichannel content and the user allows it
    /// (`AVAudioSessionPortDescription.isSpatialAudioEnabled`).
    static var routeSpatializesMultichannel: Bool {
        #if os(iOS) || os(tvOS)
        AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: \.isSpatialAudioEnabled)
        #else
        false
        #endif
    }

    public func decodeAndPlay(_ packet: UnsafeRawBufferPointer?) {
        decodeAndPlay(packet, countUnit: true)
    }

    public func decodeAndPlay(_ packet: UnsafeRawBufferPointer?, countUnit: Bool) {
        guard let ring, let decoding else { return }
        if countUnit { ring.receiveUnit() }
        let frames = decoding.pcm.withUnsafeMutableBufferPointer { out in
            (try? decoding.decoder.decode(packet, into: out)) ?? 0
        }
        guard frames > 0 else { return }
        if usesSystem.load(ordering: .acquiring), let system {
            // Straight to the renderer as soon as it is decoded; muted on a rejected DualSense route as the engine is
            let muted = outputGate?.isMuted == true
            decoding.pcm.withUnsafeMutableBufferPointer { system.enqueue(UnsafeMutableBufferPointer(rebasing: $0.prefix(frames * ring.channels)), muted: muted) }
            return
        }
        decoding.pcm.withUnsafeBufferPointer { ring.write(UnsafeBufferPointer(rebasing: $0.prefix(frames * ring.channels))) }
    }
}

/// The render callback only reads an atomic flag; route discovery stays off the real-time thread.
final class AudioOutputGate: Sendable {
    private let muted = Atomic<Bool>(false)
    var isMuted: Bool { muted.load(ordering: .acquiring) }
    func setMuted(_ value: Bool) { muted.store(value, ordering: .releasing) }

    func updateFromCurrentRoute() {
        #if os(iOS)
        let rejected = AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            $0.portType == .usbAudio && $0.portName.localizedCaseInsensitiveContains("DualSense")
        }
        setMuted(rejected)
        #endif
    }
}
