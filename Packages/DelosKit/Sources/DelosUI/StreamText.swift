import DelosCore
import Foundation

/// The words of the result overlay (`ResultText` in DELOS for Android): a short title, one calm sentence, and the
/// technical details behind Details.
struct ResultText: Equatable, Sendable {
    let title: String
    let sentence: String
    let details: String?

    /// The same with one more technical line under the details; nil: none.
    func adding(_ detail: String?) -> ResultText {
        detail.map { ResultText(title: title, sentence: sentence, details: (details.map { $0 + "\n\n" } ?? "") + $0) } ?? self
    }
}

/// Why a stream could not start before the streaming core connected: the PC's answers to the launch (the messages of
/// DELOS for Android's `NvConnection.startApp`).
enum LaunchFailure: Error, Equatable, Sendable {
    case offline
    case notPaired
    case appNotFound
    /// The PC did not let DELOS start the app (status 403).
    case denied
    /// The PC refused this device's client certificate (status 401): it no longer has an enabled pairing for it.
    case unauthorized
    /// The running session belongs to another device (status 470).
    case resumeForeign(code: Int)
    /// The running app is minimized on the PC (status 525).
    case appMinimized
    case resumeFailed(detail: String)
    /// Another app than the one asked for runs on the PC: it is not quit without the player's choice.
    case otherAppRunning
    case launchFailed(detail: String)
    /// The PC's server did not answer the launch even after the waits for an unlocking PC (NvConnection.java:436-457): a
    /// time-out (-408) or a network that blocks its [ports] ([blocked]).
    case unreachable(errorCode: Int32, ports: String, blocked: Bool)
}

/// What the player reads when a stream failed (`describeStreamFailure` and the launch messages of DELOS for Android).
enum StreamText {
    static func launchFailure(_ failure: LaunchFailure, pcName: String, appName: String) -> ResultText {
        let title = L("stream_result_start_title")
        switch failure {
        case .offline:
            return ResultText(title: title, sentence: L("stream_result_offline", pcName), details: L("stream_result_offline_details"))
        case .notPaired:
            return ResultText(title: title, sentence: L("stream_result_unpaired", pcName), details: L("stream_result_unpaired_details"))
        case .appNotFound:
            return ResultText(title: title, sentence: L("conn_app_not_found", appName), details: nil)
        case .denied:
            return ResultText(title: title, sentence: L("stream_result_denied"), details: L("stream_result_denied_details"))
        case .unauthorized:
            return stageFailure(stage: appName, errorCode: 401)
        case .resumeForeign(let code):
            return ResultText(title: title, sentence: L("conn_resume_foreign", Int32(clamping: code)), details: nil)
        case .appMinimized:
            return ResultText(title: title, sentence: L("conn_app_minimized"), details: nil)
        case .resumeFailed(let detail):
            return ResultText(title: title, sentence: L("conn_resume_failed"), details: detail)
        case .otherAppRunning:
            return ResultText(title: title, sentence: L("scut_other_game_running"), details: nil)
        case .launchFailed(let detail):
            return ResultText(title: title, sentence: L("conn_launch_failed"), details: detail)
        case let .unreachable(errorCode, ports, blocked):
            return stageFailure(stage: appName, errorCode: errorCode, ports: ports, blocked: blocked)
        }
    }

    /// A connection stage that failed with the core's error code (an errno, a host status, or -408 for a time-out)
    /// (`describeStreamFailure`, StreamResult.kt:112-180). [ports] are the ports to check (nil: none), [blocked] says the connection
    /// test found this network blocking them, [decoderFailed] that the video decoder could not start.
    static func stageFailure(stage: String, errorCode: Int32, ports: String? = nil, blocked: Bool = false, decoderFailed: Bool = false) -> ResultText {
        var details = L("stream_result_failed_stage", stage, errorCode)
        let sentence: String
        switch errorCode {
        case 401:
            // The host's HTTPS server refused this device's client certificate: it was unpaired or disabled on the host
            sentence = L("stream_result_unauthorized")
            details += "\n\n" + L("stream_result_unauthorized_details")
        case 403:
            sentence = L("stream_result_denied")
            details += "\n\n" + L("stream_result_denied_details")
        case -408:
            sentence = L("stream_result_timeout")
            details += "\n\n" + L("stream_result_timeout_details")
        default:
            if blocked {
                sentence = L("stream_result_blocked")
            } else if decoderFailed {
                sentence = L("stream_result_decoder")
                details += "\n\n" + L("stream_result_decoder_details")
            } else {
                sentence = L("stream_result_connecting")
            }
        }
        if blocked { details += "\n\n" + L("stream_result_blocked_hint") }
        return ResultText(title: L("stream_result_start_title"), sentence: sentence, details: details + portsHint(ports))
    }

    /// No frame was shown ``StreamController/noFrameMs`` after the connection started: the result of a video decoder that could
    /// not start at the video stream stage (`describeNoVideoFrame`, StreamResult.kt of DELOS for Android).
    static func noVideoFrame() -> ResultText {
        stageFailure(stage: StreamStage.videoStreamStart.name, errorCode: StreamTermination.noVideoFrame.errorCode, decoderFailed: true)
    }

    /// The ports to check under the details, one per line (`stream_result_ports_hint`); nothing without ports.
    private static func portsHint(_ ports: String?) -> String {
        guard let ports, !ports.isEmpty else { return "" }
        return "\n\n" + L("stream_result_ports_hint") + "\n" + ports
    }

    /// A failed `StreamSession.start`; nil when it was cancelled (the player left). A failed video stage is the decoder's
    /// (Android blames it when its surface was still valid, DelosStreamActivity.java:1676; the stream's surface always is here).
    static func startFailure(_ error: StreamError, ports: String? = nil, blocked: Bool = false, pcName: String = "", cloud: Bool = false) -> ResultText? {
        switch error {
        case .cancelled:
            return nil
        #if DELOS_XBOX
        case let .consoleFailed(stage, detail):
            // Nothing about a PC (`describeConsoleStreamFailure`), and for a game of the cloud nothing about a console
            return ResultText(title: L("stream_result_start_title"), sentence: L(cloud ? "xbox_problem_cloud" : "stream_result_connecting_console"),
                              details: L("stream_result_failed_stage", stage, -1) + "\n\n" + detail)
        #else
        case .consoleFailed: return nil
        #endif
        case let .playStationInternet(stage, detail):
            // Internet play names its step and the reason (PsInternetRoute.failedStage of DELOS for Android)
            let text = stageFailure(stage: stage, errorCode: -1)
            return ResultText(title: text.title, sentence: text.sentence, details: (text.details ?? "") + "\n\n" + detail)
        case let .playStationRefused(status, reason, detail):
            let fallback = stageFailure(stage: StreamStage.controlStreamStart.name, errorCode: -1)
            let details = "\(detail)\nHTTP \(status)"
                + (reason.map { "\nRP-Application-Reason: 0x" + String($0, radix: 16) } ?? "")
            guard status == 403 else {
                return ResultText(title: fallback.title, sentence: fallback.sentence, details: details)
            }
            switch reason {
            case 0x80108b10:
                return ResultText(title: L("ps_error_in_use_title", pcName), sentence: L("ps_error_in_use"), details: details)
            case 0x80108b15:
                return ResultText(title: fallback.title, sentence: L("ps_error_crashed"), details: details)
            case 0x80108b11:
                return ResultText(title: fallback.title, sentence: L("ps_error_rp_version"), details: details)
            default:
                return ResultText(title: fallback.title, sentence: fallback.sentence, details: details)
            }
        case let .stageFailed(stage, errorCode):
            let video = stage == .videoStreamInit || stage == .videoStreamStart
            return stageFailure(stage: stage.name, errorCode: errorCode, ports: ports, blocked: blocked, decoderFailed: video)
        case let .rejected(code):
            return stageFailure(stage: StreamStage.platformInit.name, errorCode: code)
        case .anotherSessionActive, .alreadyStarted:
            return stageFailure(stage: StreamStage.platformInit.name, errorCode: -1)
        }
    }

    #if DELOS_XBOX
    /// A console's running stream, or one of the `cloud`, that was lost (`describeConsoleStreamFailure` without a stage); nil for a normal end.
    static func consoleTermination(_ termination: StreamTermination, cloud: Bool = false) -> ResultText? {
        if termination == .graceful { return nil }
        guard let text = self.termination(termination) else { return nil }
        return ResultText(title: L("stream_result_lost_title"), sentence: L(cloud ? "xbox_cloud_ended" : "stream_result_ended_console"), details: text.details)
    }
    #endif

    /// A running stream that ended without the player; nil for a normal end (the PC closed the game or the stream). A network
    /// the connection test found [blocked] supersedes any other explanation (StreamResult.kt:136-140).
    static func termination(_ termination: StreamTermination, ports: String? = nil, blocked: Bool = false) -> ResultText? {
        let lost = L("stream_result_lost_title"), closed = L("stream_result_closed_title")
        let text: ResultText
        switch termination {
        case .graceful:
            return nil
        case _ where blocked:
            text = ResultText(title: lost, sentence: L("stream_result_blocked"), details: L("stream_result_blocked_hint"))
        case .noVideoTraffic:
            text = ResultText(title: lost, sentence: L("stream_result_no_video"), details: L("stream_result_no_video_details"))
        case .noVideoFrame:
            text = ResultText(title: lost, sentence: L("stream_result_slow"), details: L("stream_result_slow_details"))
        case .unexpectedEarlyTermination, .protectedContent:
            text = ResultText(title: closed, sentence: L("stream_result_host_error"), details: L("stream_result_host_error_details"))
        case .frameConversion:
            text = ResultText(title: closed, sentence: L("stream_result_encoding"), details: L("stream_result_encoding_details"))
        case .error(let code):
            text = ResultText(title: lost, sentence: L("stream_result_ended"), details: L("stream_result_terminated_details", errorCode(code)))
        }
        return ResultText(title: text.title, sentence: text.sentence, details: (text.details ?? "") + portsHint(ports))
    }

    /// Android shows large codes in hexadecimal (`Integer.toHexString`: the 32-bit two's complement).
    static func errorCode(_ code: Int32) -> String {
        abs(Int(code)) > 1000 ? String(UInt32(bitPattern: code), radix: 16) : String(code)
    }

    /// The PC was asked to quit the game and did not (`stream_quit_failed`); without a name the plain "Failed to quit"
    /// (`applist_quit_fail`, DelosStreamActivity.java:1824-1830).
    static func quitFailure(appName: String) -> String {
        appName.isEmpty ? L("applist_quit_fail") : L("stream_quit_failed", appName)
    }

    /// The stream before this one did not stop (``StreamStops/patience``).
    static func previousStream() -> ResultText {
        ResultText(title: L("stream_result_start_title"), sentence: L("stream_result_previous_stream"), details: nil)
    }

    /// The exit scene's label of Quit game (StreamExit.kt:79-83): the game's name, or "Quitting the app" without one.
    static func quitting(appName: String) -> String {
        appName.isEmpty ? L("stream_exit_quitting_game") : L("stream_exit_quitting", appName)
    }

    /// The PC quit the game: the name after the success text when there is one (`applist_quit_success`), the generic
    /// "Successfully quit the app" without one (`stream_quit_success_generic`, DelosStreamActivity.java:1802-1808).
    static func quitSuccess(appName: String) -> String {
        appName.isEmpty ? L("stream_quit_success_generic") : L("applist_quit_success") + " " + appName
    }
}

/// The status lines told while a stream connects (`StreamLoader` of DELOS for Android): for each connection stage one
/// of a few funny sentences, in turn, starting at a random one.
@MainActor
enum StageLines {
    enum Group: CaseIterable {
        case platform, nameResolution, rtsp, controlStream, videoStream, audioStream, inputStream
        /// The PC did not answer the launch yet and is asked again (`unlocking_or_starting`, DelosStreamActivity.java:1663).
        case unlocking
        /// The stream before this one still stops (``StreamStops``); Android waits without a word.
        case previousStream
        /// A console: woken and asked for its session (Android `PsConnection.STAGE_WAKE`), then the stream opened (`STAGE_STREAM`).
        case playStationWake, playStationSession
        /// Internet play's steps (PsRemoteStep.stage, StreamLoader.STAGE_LINES of DELOS for Android); both holes share theirs.
        case internetSignIn, internetFind, internetSession, internetNat, internetWake, internetHole, internetRegister, internetCtrl,
             internetSwitch
        #if DELOS_XBOX
        case xboxSession, xboxWake, xboxConnection
        #if DELOS_XBOX_CLOUD
        case xboxCloudSignIn, xboxCloudQueue, xboxCloudMachine, xboxCloudConnection
        #endif
        #endif

        /// The name of the stage it tells of (``ConsoleStage/named(_:)``); nil: the group is not found by a name.
        var stage: String? {
            switch self {
            case .videoStream: "video stream"
            #if DELOS_XBOX
            case .xboxSession: "xbox session"
            case .xboxWake: "xbox wake"
            case .xboxConnection: "xbox connection"
            #if DELOS_XBOX_CLOUD
            case .xboxCloudSignIn: "xbox cloud sign-in"
            case .xboxCloudQueue: "xbox cloud queue"
            case .xboxCloudMachine: "xbox cloud machine"
            case .xboxCloudConnection: "xbox cloud connection"
            #endif
            #endif
            default: nil
            }
        }
    }

    private static var told: [Group: Int] = [:]

    static func group(_ stage: StreamStage) -> Group {
        switch stage {
        case .platformInit: .platform
        case .nameResolution: .nameResolution
        case .rtspHandshake: .rtsp
        case .controlStreamInit, .controlStreamStart: .controlStream
        case .videoStreamInit, .videoStreamStart: .videoStream
        case .audioStreamInit, .audioStreamStart: .audioStream
        case .inputStreamInit, .inputStreamStart: .inputStream
        }
    }

    static func group(_ stage: ConsoleStage) -> Group {
        switch stage {
        case .wake: .playStationWake
        case .session: .playStationSession
        case .internet(let name): internetGroup(name)
        case .named(let name): Group.allCases.first { name.lowercased() == $0.stage } ?? .playStationSession
        }
    }

    /// The group of an internet play stage name: the first key it contains, in Android's order (StreamLoader.STAGE_LINES).
    static func internetGroup(_ name: String) -> Group {
        let keys: [(String, Group)] = [
            ("ps internet sign-in", .internetSignIn), ("ps internet find", .internetFind), ("ps internet session", .internetSession),
            ("ps internet nat", .internetNat), ("ps internet wake", .internetWake), ("ps internet hole", .internetHole),
            ("ps internet registration", .internetRegister), ("ps internet ctrl", .internetCtrl), ("ps internet switch", .internetSwitch),
        ]
        let m = name.lowercased()
        return keys.first { m.contains($0.0) }?.1 ?? .playStationWake
    }

    static func options(_ group: Group, pcName pc: String) -> [String] {
        switch group {
        case .platform:
            [L("stream_loader_lines_platform_0", pc), L("stream_loader_lines_platform_1", pc), L("stream_loader_lines_platform_2", pc)]
        case .nameResolution:
            [L("stream_loader_lines_name_resolution_0", pc), L("stream_loader_lines_name_resolution_1", pc),
             L("stream_loader_lines_name_resolution_2", pc)]
        case .rtsp:
            [L("stream_loader_lines_rtsp_0", pc), L("stream_loader_lines_rtsp_1", pc), L("stream_loader_lines_rtsp_2", pc)]
        case .controlStream:
            [L("stream_loader_lines_control_stream_0", pc), L("stream_loader_lines_control_stream_1", pc),
             L("stream_loader_lines_control_stream_2", pc)]
        case .videoStream:
            [L("stream_loader_lines_video_stream_0", pc), L("stream_loader_lines_video_stream_1", pc),
             L("stream_loader_lines_video_stream_2", pc)]
        case .audioStream:
            [L("stream_loader_lines_audio_stream_0", pc), L("stream_loader_lines_audio_stream_1", pc),
             L("stream_loader_lines_audio_stream_2", pc)]
        case .inputStream:
            [L("stream_loader_lines_input_stream_0", pc), L("stream_loader_lines_input_stream_1", pc),
             L("stream_loader_lines_input_stream_2", pc)]
        case .unlocking:
            [L("stream_loader_lines_unlocking_0", pc), L("stream_loader_lines_unlocking_1", pc)]
        case .previousStream:
            [L("stream_loader_lines_previous_stream")]
        #if DELOS_XBOX
        case .xboxSession: (0..<3).map { L("stream_loader_lines_xbox_session_\($0)", pc) }
        case .xboxWake: (0..<3).map { L("stream_loader_lines_xbox_wake_\($0)", pc) }
        case .xboxConnection: (0..<3).map { L("stream_loader_lines_xbox_connection_\($0)", pc) }
        #if DELOS_XBOX_CLOUD
        case .xboxCloudSignIn: (0..<3).map { L("stream_loader_lines_xbox_cloud_sign_in_\($0)", pc) }
        case .xboxCloudQueue: (0..<3).map { L("stream_loader_lines_xbox_cloud_queue_\($0)", pc) }
        case .xboxCloudMachine: (0..<3).map { L("stream_loader_lines_xbox_cloud_machine_\($0)", pc) }
        case .xboxCloudConnection: (0..<3).map { L("stream_loader_lines_xbox_cloud_connection_\($0)", pc) }
        #endif
        #endif
        case .playStationWake:
            [L("stream_loader_lines_ps_wake_0", pc), L("stream_loader_lines_ps_wake_1", pc), L("stream_loader_lines_ps_wake_2", pc)]
        case .playStationSession:
            [L("stream_loader_lines_ps_session_0", pc), L("stream_loader_lines_ps_session_1", pc),
             L("stream_loader_lines_ps_session_2", pc)]
        case .internetSignIn:
            [L("stream_loader_lines_ps_internet_sign_in_0", pc), L("stream_loader_lines_ps_internet_sign_in_1", pc), L("stream_loader_lines_ps_internet_sign_in_2", pc)]
        case .internetFind:
            [L("stream_loader_lines_ps_internet_find_0", pc), L("stream_loader_lines_ps_internet_find_1", pc), L("stream_loader_lines_ps_internet_find_2", pc)]
        case .internetSession:
            [L("stream_loader_lines_ps_internet_session_0", pc), L("stream_loader_lines_ps_internet_session_1", pc), L("stream_loader_lines_ps_internet_session_2", pc)]
        case .internetNat:
            [L("stream_loader_lines_ps_internet_nat_0", pc), L("stream_loader_lines_ps_internet_nat_1", pc), L("stream_loader_lines_ps_internet_nat_2", pc)]
        case .internetWake:
            [L("stream_loader_lines_ps_internet_wake_0", pc), L("stream_loader_lines_ps_internet_wake_1", pc), L("stream_loader_lines_ps_internet_wake_2", pc)]
        case .internetHole:
            [L("stream_loader_lines_ps_internet_hole_0", pc), L("stream_loader_lines_ps_internet_hole_1", pc), L("stream_loader_lines_ps_internet_hole_2", pc)]
        case .internetRegister:
            [L("stream_loader_lines_ps_internet_register_0", pc), L("stream_loader_lines_ps_internet_register_1", pc), L("stream_loader_lines_ps_internet_register_2", pc)]
        case .internetCtrl:
            [L("stream_loader_lines_ps_internet_ctrl_0", pc), L("stream_loader_lines_ps_internet_ctrl_1", pc), L("stream_loader_lines_ps_internet_ctrl_2", pc)]
        case .internetSwitch:
            [L("stream_loader_lines_ps_internet_switch_0", pc), L("stream_loader_lines_ps_internet_switch_1", pc), L("stream_loader_lines_ps_internet_switch_2", pc)]
        }
    }

    /// The next line of `group`.
    static func line(_ group: Group, pcName: String) -> String {
        let options = options(group, pcName: pcName)
        let n = told[group] ?? Int.random(in: 0..<options.count)
        told[group] = n + 1
        return options[n % options.count]
    }
}
