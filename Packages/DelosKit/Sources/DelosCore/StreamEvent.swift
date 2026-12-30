// What a stream session reports while it connects and runs.
import CDelosCommon

/// The steps of a connection, in the order the core runs them (`STAGE_*`).
public enum StreamStage: Int32, Sendable, CaseIterable {
    case platformInit = 1
    case nameResolution = 2
    case audioStreamInit = 3
    case rtspHandshake = 4
    case controlStreamInit = 5
    case videoStreamInit = 6
    case inputStreamInit = 7
    case controlStreamStart = 8
    case videoStreamStart = 9
    case audioStreamStart = 10
    case inputStreamStart = 11

    /// The core's English name of the stage, for logs and error details.
    public var name: String { String(cString: LiGetStageName(rawValue)) }
}

/// Network quality as the core judges it from packet loss.
public enum ConnectionStatus: Sendable, Equatable {
    case okay
    case poor
}

/// Why a running stream ended.
public enum StreamTermination: Sendable, Equatable {
    /// The host ended the stream normally (the game quit or the host stopped streaming).
    case graceful
    case noVideoTraffic
    case noVideoFrame
    case unexpectedEarlyTermination
    /// The host shows protected content it may not stream.
    case protectedContent
    case frameConversion
    /// Another error code of the core or the host.
    case error(Int32)

    init(errorCode: Int32) {
        switch errorCode {
        case ML_ERROR_GRACEFUL_TERMINATION: self = .graceful
        case ML_ERROR_NO_VIDEO_TRAFFIC: self = .noVideoTraffic
        case ML_ERROR_NO_VIDEO_FRAME: self = .noVideoFrame
        case ML_ERROR_UNEXPECTED_EARLY_TERMINATION: self = .unexpectedEarlyTermination
        case ML_ERROR_PROTECTED_CONTENT: self = .protectedContent
        case ML_ERROR_FRAME_CONVERSION: self = .frameConversion
        default: self = .error(errorCode)
        }
    }
}

/// The steps of a PlayStation console's start (Android `PsConnection.STAGE_WAKE`, `STAGE_STREAM`).
public enum ConsoleStage: Sendable, Equatable {
    /// Waking the console and opening its control session, up to the session id.
    case wake
    /// The network test and the Remote Play stream's handshake, up to the first picture's format.
    case session
    /// A step of internet play by its stage name (PsRemoteStep.stage of DELOS for Android, e.g. "ps internet nat").
    case internet(String)
    /// A step of another console's start by its name: the loader's lines know it.
    case named(String)
}

/// One report of the core, in the order the core made them.
public enum StreamEvent: Sendable, Equatable {
    case stageStarting(StreamStage)
    case stageComplete(StreamStage)
    case stageFailed(StreamStage, errorCode: Int32)
    /// A console stream's own step (it has no core stages): the loader's next line.
    case consoleStage(ConsoleStage)
    /// A message for the player while the stream starts or runs (a console's metered network or handover; Android's
    /// `displayMessage`).
    case notice(String)
    /// All stages are done; video and audio flow.
    case connectionStarted
    case connectionStatus(ConnectionStatus)
    /// The player used an input the PC does not allow this device (``StreamSession/inputPermission(_:)``); once per session and input.
    case inputDenied(HostInput)
    /// The stream ended without `StreamSession.stop()`; the last event of the session.
    case terminated(StreamTermination)
    case hdrMode(enabled: Bool)
    case rumble(controller: UInt16, lowFrequency: UInt16, highFrequency: UInt16)
    /// The motor levels a console's DualSense haptics were reduced to: pads that play the waveform itself skip them.
    case hapticsRumble(controller: UInt16, lowFrequency: UInt16, highFrequency: UInt16)
    /// One unit of DualSense haptics as PCM (signed 16-bit little-endian stereo) at `sampleRate`: a console's 6 kHz units,
    /// or a Vibepollo PC's 48 kHz units (control message 0x5601), for a pad that plays the waveform itself (a Kishi V3 Pro XL).
    case hapticsWaveform(controller: UInt16, pcm: [UInt8], sampleRate: Int)
    case triggerRumble(controller: UInt16, left: UInt16, right: UInt16)
    /// The host wants motion events of `motionType` (`LI_MOTION_TYPE_*`) at `reportRateHz`; 0 stops them.
    case motionEventState(controller: UInt16, motionType: UInt8, reportRateHz: UInt16)
    case controllerLED(controller: UInt16, red: UInt8, green: UInt8, blue: UInt8)
    /// DualSense adaptive trigger effects (`DS_EFFECT_*` flags, 10-byte payloads).
    case adaptiveTriggers(
        controller: UInt16, eventFlags: UInt8, typeLeft: UInt8, typeRight: UInt8, left: [UInt8], right: [UInt8])
}

/// Why `StreamSession.start` failed.
public enum StreamError: Error, Sendable, Equatable {
    /// Another session of this process is starting or running; the core supports one at a time.
    case anotherSessionActive
    /// This session was started before; a session runs once.
    case alreadyStarted
    /// The core rejected the configuration or server information before the first stage (code of
    /// `LiStartConnection`).
    case rejected(code: Int32)
    /// A stage failed with the core's error code (often an `errno` or a host status).
    case stageFailed(StreamStage, errorCode: Int32)
    /// The PlayStation console refused its control session; retain the HTTP and application codes for Details.
    case playStationRefused(status: Int, reason: UInt64?, detail: String)
    /// Internet play stopped: [stage] names the step and the reason, in the player's language (PsInternetRoute.failedStage
    /// of DELOS for Android).
    case playStationInternet(stage: String, detail: String)
    /// A console's stream that is a part of its own did not start: the step it stopped at and the technical line for Details.
    case consoleFailed(stage: String, detail: String)
    /// The starting task was cancelled or `stop()` was called during the start.
    case cancelled
}
