#if DEBUG
import CoreVideo
import DelosCore
import DelosData
import DelosHost
import DelosInput
import DelosMedia
import Foundation
import QuartzCore
import Synchronization

/// DEBUG only: the demo PC's stream (`-DelosScreen stream`, or a game of the demo library). Everything but the PC and the core is
/// the real one: ``StreamScreen``, ``StreamController``, the renderer, the sound output with its session, the input and the navigation, so
/// leaving a stream can be looked at in a simulator (DELOS-apple#112). The picture is made here, the sound is silence.
///   -DelosDemoStreamStop <seconds|never>       how long stopping the connection takes (default 0.3)
///   -DelosDemoStreamQuit <seconds|never|fail>  how long the PC's answer to Quit app takes (default 0.3), or that it refuses
///   -DelosDemoStreamEnds <seconds>             the PC ends the stream itself that long after it started
///   -DelosDemoStreamFails <seconds>            the connection breaks that long after it started: the result screen
///   -DelosDemoStreamLuma <16...235>            how bright the grey picture is (default 90; 235 is white), for what is drawn over it
///   -DelosDemoStreamSettings "<key>=<value> ..."  stream settings by their stored keys, over the demo profile's
///                                              ("checkbox_geranos=true", "checkbox_show_onscreen_controls=true")
@MainActor
final class DemoStreamSteps: StreamSteps {
    let pcName = "Meiton-PC"
    let appName: String
    let events: AsyncStream<StreamEvent>
    /// A session that is never started: what is sent goes nowhere.
    let input: (any StreamInputSink)?
    let statisticsSource: StreamStatisticsSource?
    let negotiatedVideo: NegotiatedVideo?
    private let continuation: AsyncStream<StreamEvent>.Continuation
    private let picture: DemoStreamPicture
    /// The sound as ``LiveStream`` sets it up with "Sound on this device" on, the default.
    private let audioSession = PlayStationAudioSession(soundOnDevice: true)
    private let sound = DemoStreamSound()

    /// [width] × [height]: the resolution the settings ask for.
    init(appID: Int, renderer: any VideoRenderer, width: Int, height: Int) {
        appName = DemoHarness.apps.first { $0.id == appID }?.title ?? "Desktop"
        let session = StreamSession(), watchdog = WatchdogVideoRenderer(renderer: renderer)
        input = session
        picture = DemoStreamPicture(renderer: renderer, width: width, height: height)
        negotiatedVideo = NegotiatedVideo(format: .h264, width: width, height: height)
        statisticsSource = StreamStatisticsSource(video: picture.statistics, renderer: renderer, session: session, watchdog: watchdog)
        (events, continuation) = AsyncStream.makeStream()
    }

    /// [settings] with `-DelosDemoStreamSettings` over them.
    static func settings(_ settings: StreamSettings) -> StreamSettings {
        guard DemoHarness.on, let text = UserDefaults.standard.string(forKey: "DelosDemoStreamSettings") else { return settings }
        var settings = settings
        for pair in text.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let key = SettingKey(rawValue: parts[0]) else { continue }
            settings.set(key, Bool(parts[1]).map(StoredSetting.bool) ?? Int(parts[1]).map(StoredSetting.int) ?? .text(parts[1]))
        }
        return settings
    }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        try? await Task.sleep(for: .milliseconds(300))
    }

    func connect() async throws(StreamError) {
        for stage in StreamStage.allCases {
            continuation.yield(.stageStarting(stage))
            try? await Task.sleep(for: .milliseconds(40))
        }
        guard !Task.isCancelled else { throw .cancelled }
        try? await audioSession.prepare(microphone: false)
        picture.start()
        sound.start()
        continuation.yield(.connectionStarted)
        let end = UserDefaults.standard.double(forKey: "DelosDemoStreamEnds"), failure = UserDefaults.standard.double(forKey: "DelosDemoStreamFails")
        guard end > 0 || failure > 0 else { return }
        Task { [continuation] in
            try? await Task.sleep(for: .seconds(end > 0 ? end : failure))
            continuation.yield(.terminated(end > 0 ? .graceful : .error(-1)))
        }
    }

    func stop() async {
        await Self.wait(UserDefaults.standard.string(forKey: "DelosDemoStreamStop"))
        // The core's order: the sound, then the picture, on a thread of its own
        await runOnCoreThread("DELOS demo stop") { [sound, picture] in
            sound.stop()
            picture.stop()
        }
        await audioSession.restore()
        continuation.finish()
    }

    func quitApp() async -> Bool {
        let answer = UserDefaults.standard.string(forKey: "DelosDemoStreamQuit")
        await Self.wait(answer)
        return answer != "fail"
    }

    /// [time]: seconds, or `never`: the step does not return.
    private static func wait(_ time: String?) async {
        if time == "never" { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
        try? await Task.sleep(for: .seconds(time.flatMap(Double.init) ?? 0.3))
    }
}

/// A bar that moves over a grey picture, 60 decoded pictures a second into the stream's renderer from a thread of its own. A frame along its
/// edges shows what is cut off, a circle whether it is stretched.
private final class DemoStreamPicture: Sendable {
    private let renderer: any VideoRenderer
    private let output: VideoOutput
    private let width: Int, height: Int
    private let running = Mutex(false)
    var statistics: VideoStatistics { output.statistics }

    init(renderer: any VideoRenderer, width: Int, height: Int) {
        self.renderer = renderer
        self.width = width
        self.height = height
        output = VideoOutput(renderer: renderer, supportedFormats: .h264)
    }

    func start() {
        running.withLock { $0 = true }
        let thread = Thread { [self] in
            let pictures = (0..<30).compactMap { Self.make(step: $0, of: 30, width: width, height: height) }
            guard !pictures.isEmpty, output.setup(format: .h264, width: width, height: height, frameRate: 60) else { return }
            var index = 0
            while running.withLock({ $0 }) {
                _ = renderer.enqueue(decoded: pictures[index % pictures.count], sourceTime: Double(index) / 60, decodeSeconds: 0.002,
                                     completeAt: CACurrentMediaTime())
                index += 1
                Thread.sleep(forTimeInterval: 1.0 / 60)
            }
        }
        thread.name = "DELOS demo picture"
        thread.start()
    }

    func stop() {
        running.withLock { $0 = false }
        Thread.sleep(forTimeInterval: 0.05)
        output.stop()
        output.cleanup()
    }

    private static func make(step: Int, of steps: Int, width: Int, height: Int) -> CVPixelBuffer? {
        let attributes = [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:]] as [CFString: Any]
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &made)
        guard let picture = made else { return nil }
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(picture, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(picture, 1) else { return nil }
        let bar = width * step / steps
        let gray = UserDefaults.standard.object(forKey: "DelosDemoStreamLuma") == nil ? 90 : UserDefaults.standard.integer(forKey: "DelosDemoStreamLuma")
        let edge = max(height / 180, 2), radius = Double(height) * 0.3
        for row in 0..<height {
            let line = luma + row * CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
            memset(line, Int32(gray), width)
            memset(line + bar, 200, min(width / 24, width - bar))
            // The circle's two arcs in this row
            let y = Double(row) - Double(height) / 2
            if abs(y) < radius {
                let outer = (radius * radius - y * y).squareRoot(), within = radius - Double(edge)
                let inner = abs(y) < within ? (within * within - y * y).squareRoot() : 0
                let arc = max(Int(outer - inner), 1)
                memset(line + width / 2 - Int(outer), 150, min(arc, Int(outer) + 1))
                memset(line + width / 2 + Int(inner), 150, arc)
            }
            if row < edge || row >= height - edge { memset(line, 235, width) } else {
                memset(line, 235, edge)
                memset(line + width - edge, 235, edge)
            }
        }
        memset(chroma, 128, CVPixelBufferGetBytesPerRowOfPlane(picture, 1) * height / 2)
        return picture
    }
}

/// Silence through the stream's own ``AudioOutput``, set up on a thread as the core does it.
private final class DemoStreamSound: Sendable {
    private let output = AudioOutput(managesAudioSession: false, avoidsDualSenseOutput: true)
    private let running = Mutex(false)

    func start() {
        running.withLock { $0 = true }
        let thread = Thread { [self] in
            let stereo = OpusMultistreamConfiguration(
                sampleRate: 48000, channelCount: 2, streams: 1, coupledStreams: 1, samplesPerFrame: 240, mapping: [0, 1])
            guard output.setup(configuration: .stereo, opus: stereo) else { return }
            output.start()
            while running.withLock({ $0 }) {
                output.decodeAndPlay(nil)
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        thread.name = "DELOS demo sound"
        thread.start()
    }

    func stop() {
        output.stop()
        running.withLock { $0 = false }
        Thread.sleep(forTimeInterval: 0.02)
        output.cleanup()
    }
}
#endif
