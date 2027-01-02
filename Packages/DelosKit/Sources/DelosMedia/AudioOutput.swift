import AVFAudio
import DelosCore
import Foundation
import Synchronization
#if os(iOS) || os(tvOS)
import UIKit
#endif

/// Plays the stream's audio: the core's Opus packets are decoded on the core's audio thread into an ``AudioRing``,
/// and an `AVAudioEngine` source node pulls them on its render thread. The ring holds at most 60 ms (more with a
/// longer ``AudioIOBuffer`` and for a console, ``keepSound(ms:atMost:)``), so a burst from the network cannot build up delay. A surround stream takes the path its route needs (``AudioRendererPath``): every
/// channel through the engine, the engine's spatial mixer on the built-in speakers, or the system's renderer on
/// spatial headphones and on the Mac, which keeps every channel so the system can spatialize it; the path follows the
/// route, and the engine takes over if the system renderer keeps failing.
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

    /// Behind a lock: the statistics may ask while the stream ends.
    private var ring: AudioRing? {
        get { currentRing.withLock { $0 } }
        set { currentRing.withLock { $0 = newValue } }
    }
    private let currentRing = Mutex<AudioRing?>(nil)
    private var decoding: Decoding?
    /// Takes the backlog a network stall leaves in the ring out of the sound again; belongs to the decoder thread.
    private var catchUp: AudioCatchUp?
    /// Silent behind a start's launch scene; belongs to the decoder thread.
    private var fade = LaunchFade()
    private var keptSoundMs = 0
    /// The most the source may hold in the ring (``keepSound(ms:atMost:)``).
    private let heldSoundMs = Atomic<Int>(0)
    /// The same for a network that pauses again and again; `stalls` belongs to the thread that decodes.
    private let stalledSoundMs = Atomic<Int>(0)
    private var stalls = AudioStalls()
    private var toldPauses = false
    /// Called once, from the thread that decodes, when the network turns out to pause again and again (``AudioStalls``).
    private let onPauses = Mutex<(@Sendable () -> Void)?>(nil)
    public func whenNetworkPauses(_ tell: @escaping @Sendable () -> Void) { onPauses.withLock { $0 = tell } }
    private var engine: AVAudioEngine?
    /// The system renderer of a surround stream (``AudioRendererPath/system``); it stays allocated after a fallback to the
    /// engine, which ``usesSystem`` marks for the decoder thread.
    private var system: SystemAudioRenderer?
    private let usesSystem = Atomic<Bool>(false)
    /// The engine renders through the spatial mixer (``AudioRendererPath/spatialMixer``).
    private let spatialMixer = Atomic<Bool>(false)
    /// Rebuilds of the system renderer this stream; after ``systemRebuildLimit`` the engine plays instead.
    private var systemRebuilds = 0
    static let systemRebuildLimit = 3
    private var sampleRate = 48000
    private var restarter: AudioRestarter?
    private var observers: [any NSObjectProtocol] = []
    private var retryTimer: (any DispatchSourceTimer)?
    /// The engine's health line; touched only on ``notifications``.
    private var engineHealth = EngineAudioHealth()
    /// The notifications arrive here, one after another, never on the core's threads.
    private let notifications: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "io.github.meitoncz.delos.audio.restart"
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let managesAudioSession: Bool
    private let outputGate: AudioOutputGate?
    /// The I/O buffer asked of the session, raised while the output misses cycles.
    private let ioBuffer = Atomic<AudioIOBuffer>(.initial)
    private var ioWatch = AudioIOWatch()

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
        let ring = AudioRing(channels: channels, capacityFrames: opus.sampleRate / 4, maxFrames: ioBuffer.load(ordering: .relaxed).ringFrames(sampleRate: opus.sampleRate))
        self.ring = ring
        catchUp = AudioCatchUp(keepMs: 0, rate: opus.sampleRate, channels: channels)
        fade = LaunchFade()
        decoding = Decoding(decoder: decoder, pcm: [Float](repeating: 0, count: opus.samplesPerFrame * channels * 2))

        #if !os(macOS)
        if managesAudioSession {
            let session = AVAudioSession.sharedInstance()
            do {
                try AudioSessionChanges.during {
                    try session.setCategory(.playback, mode: .moviePlayback)
                    try session.setPreferredIOBufferDuration(ioBuffer.load(ordering: .relaxed).seconds)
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
        let path = AudioRendererPath.choose(channels: channels, route: .current)
        if path == .system, let system = SystemAudioRenderer(sampleRate: opus.sampleRate, channels: channels) {
            self.system = system
            usesSystem.store(true, ordering: .releasing)
            Self.announceMultichannel(true)
            DiagLog.i("Audio", "Audio renderer: system, channels=\(channels) \(SystemAudioRenderer.routeText())")
        } else {
            let spatial = path == .spatialMixer
            self.engine = Self.makeEngine(format: format, ring: ring, gate: outputGate, spatial: spatial)
            spatialMixer.store(spatial, ordering: .releasing)
            DiagLog.i("Audio", "Audio renderer: engine, channels=\(channels) spatial=\(spatial ? 1 : 0) \(SystemAudioRenderer.routeText())")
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

    private static func makeEngine(format: AVAudioFormat, ring: AudioRing, gate: AudioOutputGate?, spatial: Bool) -> AVAudioEngine {
        let engine = AVAudioEngine()
        let source = AVAudioSourceNode(format: format, renderBlock: renderBlock(ring: ring, gate: gate))
        engine.attach(source)
        routeOutput(of: engine, channels: ring.channels, spatial: spatial)
        return engine
    }

    /// Starts the stopped [engine] with the sound of now: what the ring kept from before (an interruption, minutes in which the system renderer
    /// played) is left out, and the sound that comes while the engine starts is its buffer, as at the stream's first start, which finds the ring
    /// empty.
    static func start(_ engine: AVAudioEngine, ring: AudioRing) throws {
        let old = ring.dropQueued()
        if old > 0 { DiagLog.i("Audio", "Left out \(old) frames that waited while the engine stood still") }
        try engine.start()
    }

    /// Gives the stream's speakers to the output (Android's `AudioTrack` with `CHANNEL_OUT_5POINT1` or
    /// `CHANNEL_OUT_7POINT1_SURROUND`, AndroidAudioRenderer.java:72-92): the route is asked for up to [channels]
    /// channels (HDMI and AirPlay receivers have more than two only when asked), and the main mixer feeds the output in
    /// a format that names the route's speakers. The mixer then places each channel of the stream by its label; on a
    /// route with fewer speakers (headphones) it mixes the layout down to them, as Android's audio framework mixes a
    /// 5.1 track down to stereo. With [spatial] the stream goes through the spatial mixer first
    /// (``connectSource(_:in:spatial:)``). Called again when the route changes.
    static func routeOutput(of engine: AVAudioEngine, channels: Int, spatial: Bool) {
        var speakers: [AudioChannelLabel] = []
        #if !os(macOS)
        let session = AVAudioSession.sharedInstance()
        AudioSessionChanges.during {
            try? session.setPreferredOutputNumberOfChannels(min(channels, max(session.maximumOutputNumberOfChannels, 1)))
        }
        speakers = session.currentRoute.outputs.flatMap { $0.channels ?? [] }.map(\.channelLabel)
        #endif
        if let source = engine.attachedNodes.lazy.compactMap({ $0 as? AVAudioSourceNode }).first {
            connectSource(source, in: engine, spatial: spatial && channels > 2)
        }
        if let output = outputFormat(hardware: engine.outputNode.outputFormat(forBus: 0), speakers: speakers) {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: output)
        }
    }

    /// Connects the stream's source to the main mixer, or with [spatial] through Apple's spatial mixer
    /// (`AVAudioEnvironmentNode`, AUSpatialMixer; Apple sample "Generating spatial audio from a multichannel audio stream"):
    /// every channel is a far-field source of an ambience bed placed by the stream's layout, and the automatic rendering
    /// algorithm with the automatic output type renders it for the output (the built-in speakers' virtual surround,
    /// binaural on headphones). Its two channels then go to the main mixer at the stream's rate.
    static func connectSource(_ source: AVAudioSourceNode, in engine: AVAudioEngine, spatial: Bool) {
        let format = source.outputFormat(forBus: 0)
        let attached = engine.attachedNodes.lazy.compactMap { $0 as? AVAudioEnvironmentNode }.first
        guard spatial, let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2) else {
            if let attached { engine.detach(attached) }
            engine.connect(source, to: engine.mainMixerNode, format: format)
            return
        }
        let environment = attached ?? AVAudioEnvironmentNode()
        if attached == nil { engine.attach(environment) }
        engine.connect(source, to: environment, format: format)
        source.sourceMode = .ambienceBed
        source.renderingAlgorithm = .auto
        environment.outputType = .auto
        engine.connect(environment, to: engine.mainMixerNode, format: stereo)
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

    /// The path a stream of [channels] wants on the current route (``AudioRendererPath/choose``); the system renderer
    /// is given up after ``systemRebuildLimit`` rebuilds.
    private func wantedPath(channels: Int) -> AudioRendererPath {
        guard channels > 2 else { return .engine }
        let path = AudioRendererPath.choose(channels: channels, route: .current)
        return path == .system && systemRebuilds > Self.systemRebuildLimit ? .engine : path
    }

    /// Starts the engine again when the system stopped it (route or device change, interruption); the new route gets
    /// the stream's speakers first (``routeOutput(of:channels:spatial:)``). A route that wants another path (the speakers
    /// after AirPods, or back) reads as stopped, so the restart moves the stream there. The system renderer follows the
    /// route itself; it is rebuilt when it failed, its clock stalled or media services were reset, and after
    /// ``systemRebuildLimit`` rebuilds the engine plays instead.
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
            let path = self.wantedPath(channels: ring.channels)
            let usesSystem = self.usesSystem.load(ordering: .acquiring)
            if (path == .system) != usesSystem { return false }
            if usesSystem { return self.system?.isRunning == true }
            if (path == .spatialMixer) != self.spatialMixer.load(ordering: .acquiring) { return false }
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
            guard let self else { return false }
            let path = self.wantedPath(channels: ring.channels)
            if path == .system,
               let system = self.system ?? SystemAudioRenderer(sampleRate: self.sampleRate, channels: ring.channels) {
                if !self.usesSystem.load(ordering: .acquiring) {
                    self.engine?.stop()
                    self.system = system
                    self.usesSystem.store(true, ordering: .releasing)
                    Self.announceMultichannel(true)
                    DiagLog.i("Audio", "Audio renderer now: system \(SystemAudioRenderer.routeText())")
                }
                system.start()
                return system.isRunning
            }
            if self.usesSystem.load(ordering: .acquiring) {
                self.system?.stop()
                self.usesSystem.store(false, ordering: .releasing)
                Self.announceMultichannel(false)
            }
            let spatial = path == .spatialMixer
            let engine = self.engine ?? Self.makeEngine(format: format, ring: ring, gate: outputGate, spatial: spatial)
            self.engine = engine
            if self.spatialMixer.exchange(spatial, ordering: .acquiringAndReleasing) != spatial {
                DiagLog.i("Audio", "Audio renderer now: engine spatial=\(spatial ? 1 : 0) \(SystemAudioRenderer.routeText())")
            }
            outputGate?.updateFromCurrentRoute()
            // A route change can leave the engine running in the old graph
            if engine.isRunning { engine.stop() }
            Self.routeOutput(of: engine, channels: ring.channels, spatial: spatial)
            do {
                #if os(macOS)
                MacAudioDevice.setBlock(of: engine, seconds: self.ioBuffer.load(ordering: .relaxed).seconds)
                #endif
                try Self.start(engine, ring: ring)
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
                    try session.setPreferredIOBufferDuration(self.ioBuffer.load(ordering: .relaxed).seconds)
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
                let spatial = self.wantedPath(channels: ring.channels) == .spatialMixer
                let engine = Self.makeEngine(format: format, ring: ring, gate: outputGate, spatial: spatial)
                self.spatialMixer.store(spatial, ordering: .releasing)
                self.engine = engine
                #if os(macOS)
                MacAudioDevice.setBlock(of: engine, seconds: self.ioBuffer.load(ordering: .relaxed).seconds)
                #endif
                try Self.start(engine, ring: ring)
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
            // Spatial audio turned on or off can move a surround stream to another path
            return .routeChange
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
            queue.addOperation { [weak self] in
                if let self, self.usesSystem.load(ordering: .acquiring), let system = self.system {
                    let activity = system.activity
                    restarter.handle(.probe(samples: activity.submitted, callbacks: activity.progress))
                } else {
                    let activity = ring.activity
                    if let self {
                        let buffer = self.ioBuffer.load(ordering: .relaxed)
                        if self.ioWatch.misses(at: DispatchTime.now().uptimeNanoseconds, askedFrames: ring.askedFrames, sampleRate: self.sampleRate),
                           let longer = buffer.longer {
                            self.ioBuffer.store(longer, ordering: .relaxed)
                            ring.keep(frames: longer.ringFrames(sampleRate: self.sampleRate, held: self.mostSoundMs))
                            #if os(macOS)
                            // A running engine keeps its block: it takes the longer one as it starts again
                            restarter.handle(.configurationChange)
                            #else
                            AudioSessionChanges.during { try? session.setPreferredIOBufferDuration(longer.seconds) }
                            #endif
                            DiagLog.w("Audio", "The output misses cycles; I/O buffer \(buffer.rawValue) ms -> \(longer.rawValue) ms")
                        }
                    }
                    if let self, let line = self.engineHealth.line(
                        at: DispatchTime.now().uptimeNanoseconds, channels: ring.channels, sampleRate: self.sampleRate,
                        activity: activity, health: ring.health, queuedFrames: ring.queuedFrames) {
                        #if os(macOS)
                        DiagLog.i("Audio", line + String(format: " silence-ms=%.1f", Double(ring.takeSilentFrames()) * 1000 / Double(self.sampleRate)))
                        #else
                        DiagLog.i("Audio", line + String(format: " silence-ms=%.1f io-buffer-ms=%.1f", Double(ring.takeSilentFrames()) * 1000 / Double(self.sampleRate), session.ioBufferDuration * 1000))
                        #endif
                    }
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
        let silent = StreamAb.silent
        return { _, _, frameCount, buffers -> OSStatus in
            ring.renderCallback(frames: Int(frameCount))
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            let frames = min(Int(frameCount), maxFrames)
            let interleaved = UnsafeMutableBufferPointer(rebasing: holder.buffer[0..<(frames * channels)])
            let count = ring.read(into: interleaved)
            // Still drain the ring while muted: escaping a USB route must not replay stale game sound.
            let muted = silent || gate?.isMuted == true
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
        spatialMixer.store(false, ordering: .releasing)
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
        let spatial = spatialMixer.load(ordering: .acquiring)
        return AudioPlaybackState(channels: ring.channels, path: spatial ? .spatialMixer : .engine, spatial: spatial,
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

    /// The backlog a source wants to keep in the ring (the chosen buffer of a console stream), and the most it may hold there: what a stall held back
    /// comes at once, and the ring would cut it. Called on the thread that decodes, before each packet; returns what the ring keeps at most, in ms.
    @discardableResult
    public func keepSound(ms: Int, atMost: Int) -> Int {
        keptSoundMs = ms
        heldSoundMs.store(atMost, ordering: .relaxed)
        // With every packet: a longer I/O buffer raises the limit from another thread
        return keepMost() * 1000 / sampleRate
    }

    /// The most sound the ring holds for the source and for a network that pauses again and again (``AudioStalls``).
    private var mostSoundMs: Int { max(heldSoundMs.load(ordering: .relaxed), stalledSoundMs.load(ordering: .relaxed)) }

    @discardableResult
    private func keepMost() -> Int {
        let frames = ioBuffer.load(ordering: .relaxed).ringFrames(sampleRate: sampleRate, held: mostSoundMs)
        ring?.keep(frames: frames)
        return frames
    }

    public func decodeAndPlay(_ packet: UnsafeRawBufferPointer?, countUnit: Bool) {
        guard let ring, let decoding else { return }
        if countUnit { ring.receiveUnit() }
        if stalls.isRegular, !toldPauses {
            toldPauses = true
            onPauses.withLock { $0 }?()
        }
        if stalls.packet(nowMs: Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)) {
            // Room for the whole burst on top of what is kept
            stalledSoundMs.store(stalls.reserveMs > 0 ? stalls.reserveMs + 20 : 0, ordering: .relaxed)
            keepMost()
            DiagLog.i("Audio", stalls.reserveMs > 0 ? "The network pauses again and again: \(stalls.reserveMs) ms of sound are kept waiting" : "The network is steady again")
        }
        let frames = decoding.pcm.withUnsafeMutableBufferPointer { out in
            (try? decoding.decoder.decode(packet, into: out)) ?? 0
        }
        guard frames > 0 else { return }
        decoding.pcm.withUnsafeMutableBufferPointer {
            fade.apply(UnsafeMutableBufferPointer(rebasing: $0.prefix(frames * ring.channels)), channels: ring.channels, rate: sampleRate,
                       now: DispatchTime.now().uptimeNanoseconds)
        }
        if usesSystem.load(ordering: .acquiring), let system {
            // Straight to the renderer as soon as it is decoded; muted on a rejected DualSense route as the engine is
            let muted = StreamAb.silent || outputGate?.isMuted == true
            decoding.pcm.withUnsafeMutableBufferPointer { system.enqueue(UnsafeMutableBufferPointer(rebasing: $0.prefix(frames * ring.channels)), muted: muted) }
            return
        }
        let lowest = ring.takeLowestFrames()
        // One block of the output and 5 ms of the network's jitter stay, or what the source asked for
        catchUp?.keepMs = Float(max(5 + ioBuffer.load(ordering: .relaxed).rawValue, keptSoundMs, stalls.reserveMs))
        catchUp?.scarceMs = Float(ioBuffer.load(ordering: .relaxed).rawValue + 1)
        decoding.pcm.withUnsafeMutableBufferPointer {
            let samples = UnsafeMutableBufferPointer(rebasing: $0.prefix(frames * ring.channels))
            let backlogMs = lowest.map { Float($0) * 1000 / Float(sampleRate) }, now = Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)
            var played = catchUp?.play(samples, backlogMs: backlogMs, ranDry: lowest == 0, nowMs: now) ?? frames
            played = catchUp?.refill($0, frames: played, backlogMs: backlogMs, nowMs: now) ?? played
            ring.write(UnsafeBufferPointer(rebasing: $0.prefix(played * ring.channels)))
        }
        if let caughtUp = catchUp?.takeFinishedMs(), caughtUp > 0 {
            DiagLog.i("Audio", "Caught up \(caughtUp) ms that a stall had left waiting")
        }
    }
}

/// How much sound the output takes at once, in milliseconds. A short buffer keeps the latency low, but every cycle must be rendered
/// in time: an Apple TV 4K (2nd generation) with 5.1 over HDMI missed about a quarter of its 5 ms cycles during a 4K stream, so the
/// sound crackled and the ring threw the rest away (DELOS-apple#104). HDMI adds about 80 ms by itself, so an Apple TV starts longer.
public enum AudioIOBuffer: Int, AtomicRepresentable, Sendable {
    case short = 5, medium = 10, long = 20

    #if os(tvOS)
    public static let initial = medium
    #else
    public static let initial = short
    #endif

    public var seconds: Double { Double(rawValue) / 1000 }
    /// What the ring keeps with it: 60 ms with 5 ms blocks, and as much more as the block is longer; more for a source that asks for `held` ms.
    func ringFrames(sampleRate: Int, held: Int = 0) -> Int { sampleRate * (max(55, held) + rawValue) / 1000 }
    /// The next longer one.
    var longer: AudioIOBuffer? {
        switch self {
        case .short: .medium
        case .medium: .long
        case .long: nil
        }
    }
}

/// Tells when the output misses cycles: it asks for clearly less sound than the time holds, two checks (about a second apart) in a row.
struct AudioIOWatch {
    /// The share of the sound that has to be asked for; a clock that runs a little slow stays far above it.
    static let healthy = 0.95
    private var last: (time: UInt64, frames: Int)?
    private var short = 0

    /// Whether to take a longer buffer now. A check in which nothing was asked for (stopped, interrupted) counts as a new start, and so
    /// does the one after a change.
    mutating func misses(at time: UInt64, askedFrames: Int, sampleRate: Int) -> Bool {
        defer { last = (time, askedFrames) }
        guard let last, time > last.time, askedFrames > last.frames, sampleRate > 0 else {
            self.last = nil
            short = 0
            return false
        }
        let share = Double(askedFrames - last.frames) / (Double(time - last.time) / 1_000_000_000 * Double(sampleRate))
        short = share < Self.healthy ? short + 1 : 0
        guard short >= 2 else { return false }
        short = 0
        return true
    }
}

/// The engine's health in the log, every ``interval`` while its render thread asks for sound: what ``AudioRing`` counted since
/// the last line. It tells a crackle's causes apart (DELOS-apple#104): fewer packets than the time holds (the network), all of
/// them but gaps and stale drops together (they came late: a stall of the network or of the decoding thread), or gaps with a
/// `block-ms` near the ring's 60 ms (the output asks for more at once than the ring keeps).
struct EngineAudioHealth {
    typealias Activity = (units: Int, submitted: Int, written: Int, callbacks: Int)
    typealias Health = (underruns: Int, staleFrames: Int, overflowFrames: Int)

    static let interval: UInt64 = 10_000_000_000
    private var last: (time: UInt64, activity: Activity, health: Health)?

    /// The line due at [time] (uptime, nanoseconds), nil in between, before the first interval has passed, and where nothing was
    /// rendered in it. `block-ms`: the sound of one render callback on average.
    mutating func line(at time: UInt64, channels: Int, sampleRate: Int, activity: Activity, health: Health, queuedFrames: Int) -> String? {
        guard let last else {
            self.last = (time, activity, health)
            return nil
        }
        guard time - last.time >= Self.interval else { return nil }
        self.last = (time, activity, health)
        let callbacks = activity.callbacks - last.activity.callbacks
        guard callbacks > 0, sampleRate > 0 else { return nil }
        let elapsed = Double(time - last.time) / 1_000_000
        func milliseconds(_ frames: Int) -> Double { Double(frames) * 1000 / Double(sampleRate) }
        return String(
            format: "Engine audio %.0f s: channels=%d packets=%d underruns=%d dropped-stale-ms=%.0f dropped-full-ms=%.0f queued-ms=%.1f block-ms=%.1f",
            elapsed / 1000, channels, activity.units - last.activity.units, health.underruns - last.health.underruns,
            milliseconds(health.staleFrames - last.health.staleFrames),
            milliseconds(health.overflowFrames - last.health.overflowFrames), milliseconds(queuedFrames),
            elapsed / Double(callbacks))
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
