#if DELOS_XBOX
import Foundation

/// The data channels as ``XboxChannels`` uses them; the sending functions return false when they could not.
protocol XboxChannelPort {
    func sendText(_ label: String, _ text: String) -> Bool

    /// Starts the binary `input` channel: the client metadata, then the states of the controllers that are there (9).
    func startInput() -> Bool

    /// A controller came (`present`) or went; its reports start or stop.
    func setController(_ index: Int, present: Bool)
}

/// The JSON channels `message` and `control` and the start of `input` (7, 8; XboxChannels.kt): the start order, the controllers, the
/// configuration, and the answers the server needs. Called from one thread.
final class XboxChannels {
    private let port: any XboxChannelPort
    private let installID: String
    private let uuid: () -> String
    private let log: XboxLog
    private var picture: XboxWantedPicture?
    private let cloud: Bool
    private var open: Set<String> = []
    private var handshakeSent = false
    private var acknowledged = false
    private var authorized = false
    private var inputStarted = false
    private var controllers: Set<Int> = []

    /// Whether the whole start order went through.
    private(set) var ready = false

    /// Why the server ended the stream; nil while it did not.
    private(set) var endReason: String?

    init(_ port: any XboxChannelPort, _ installID: String, _ uuid: @escaping () -> String, _ log: XboxLog, _ picture: XboxWantedPicture? = nil, cloud: Bool = false) {
        (self.port, self.installID, self.uuid, self.log, self.picture, self.cloud) = (port, installID, uuid, log, picture, cloud)
    }

    func opened(_ label: String) {
        open.insert(label)
        advance()
    }

    /// Tries again what could not be sent.
    func again() { if !ready { advance() } }

    private func advance() {
        if !handshakeSent, open.contains(Self.message) {
            handshakeSent = send(Self.message, ["type": "Handshake", "version": "messageV1", "id": .text(uuid()), "cv": ""])
            if handshakeSent { log.line("channels: handshake sent") }
        }
        if !acknowledged || ready { return }
        // 7.1: control, then input, then the configuration
        if !authorized {
            guard open.contains(Self.control) else { return }
            authorized = send(Self.control, ["message": "authorizationRequest", "accessKey": .text(XboxConstants.controlAccessKey)])
            guard authorized else { return }
            controllers.sorted().forEach { announce($0, true) }
            if let picture { ask(picture) }
        }
        if !inputStarted {
            guard open.contains(Self.input) else { return }
            inputStarted = port.startInput()
            guard inputStarted else { return }
        }
        for (target, content) in Self.configuration(installID, picture) { configure(target, content) }
        ready = true
        log.line("channels: handshake acknowledged, authorization, \(controllers.count) controllers, input and configuration sent")
    }

    @discardableResult
    private func send(_ label: String, _ text: JsonObject) -> Bool { port.sendText(label, text.description) }

    /// Controller `index` (0..3) came or went: the console and the reports learn it, now or as soon as the channels run (8.2).
    func controller(_ index: Int, present: Bool) {
        guard (0..<Self.maxControllers).contains(index) else { return }
        guard present ? controllers.insert(index).inserted : controllers.remove(index) != nil else { return }
        port.setController(index, present: present)
        if authorized { announce(index, present) }
    }

    private func configure(_ target: String, _ content: JsonObject) {
        send(Self.message, ["type": "Message", "id": .text(uuid()), "target": .text(target), "content": .text(content.description), "cv": ""])
    }

    /// Another `picture` than the one asked for at the start: the console learns it now, or in the start order that still runs.
    func want(_ picture: XboxWantedPicture) {
        self.picture = picture
        if authorized { ask(picture) }
        if ready { for (target, content) in Self.configuration(installID, picture) where target == Self.dimensions { configure(target, content) } }
    }

    /// The size and the rate wanted (8.2).
    private func ask(_ picture: XboxWantedPicture) {
        let size: Json = ["width": .number(picture.width), "height": .number(picture.height)]
        send(Self.control, ["message": "VideoPreference", "type": "VideoPreference", "resolution": size, "dimensions": size,
                            "maxFPS": .number(picture.framesPerSecond)])
        let tiers = XboxQuality.requests(picture, cloud: cloud)
        tiers.forEach(askTier)
        log.line("channels: asked for \(tiers.joined(separator: ", then ")), \(picture.width) × \(picture.height) at \(picture.framesPerSecond)")
    }

    /// Asks for the quality `tier` alone; the size and the rate stay as they were asked for.
    func askTier(_ tier: String) { send(Self.control, ["message": "userRequestedResolutionUpdate", "resolutionAlias": .text(tier)]) }

    private func announce(_ index: Int, _ added: Bool) {
        send(Self.control, ["message": "gamepadChanged", "gamepadIndex": .number(index), "wasAdded": .flag(added)])
    }

    /// The input was dead and started again: the console gets every controller anew (9.7).
    func inputRevived() {
        log.line("channels: input started again")
        for index in controllers.sorted() { announce(index, false); announce(index, true) }
    }

    /// A text of the server on `label`; nothing received on `control` means anything (8.2). True for the warning that it ends the stream if
    /// nobody plays.
    func received(_ label: String, _ text: String) -> Bool {
        guard label == Self.message, let o = parseObject(text) else { return false }
        switch o.text("type") {
        case "HandshakeAck":
            if !acknowledged { acknowledged = true; advance() }
            return false
        case "TransactionStart":
            send(Self.message, ["type": "TransactionComplete", "id": .text(o.text("id") ?? ""), "content": "", "cv": ""])
        default: break
        }
        if o.text("target")?.hasSuffix("/serverInitiatedDisconnect") == true {
            let reason = XboxLog.code(o.text("content").flatMap(parseObject)?.text("reason")) ?? "unknown"
            log.line("channels: the server says \(reason)")
            if reason == "WarningForBeingIdle" { return true }
            endReason = reason
        }
        return false
    }

    /// Asks for a new keyframe as well as RTCP does (6.2).
    func requestKeyframe() {
        if authorized { send(Self.control, ["message": "videoKeyframeRequested", "ifrRequested": false]) }
    }

    static let message = "message"
    static let control = "control"
    static let input = "input"
    static let maxControllers = 4
    private static let dimensions = "/streaming/characteristics/dimensionschanged"

    /// The configuration messages in their order: target and content (8.1).
    static func configuration(_ installID: String, _ picture: XboxWantedPicture? = nil) -> [(target: String, content: JsonObject)] {
        let width = Json.number(picture?.width ?? 1920), height = Json.number(picture?.height ?? 1080)
        return [
            ("/streaming/systemUi/configuration", ["version": [0, 2, 0], "systemUis": []]),
            ("/streaming/properties/clientappinstallidchanged", ["clientAppInstallId": .text(installID)]),
            ("/streaming/characteristics/orientationchanged", ["orientation": 0]),
            ("/streaming/characteristics/touchinputenabledchanged", ["touchInputEnabled": false]),
            ("/streaming/characteristics/clientdevicecapabilities", [:]),
            (dimensions, ["horizontal": width, "vertical": height, "preferredWidth": width, "preferredHeight": height, "safeAreaLeft": 0, "safeAreaTop": 0,
                          "safeAreaRight": width, "safeAreaBottom": height, "supportsCustomResolution": true]),
        ]
    }
}
#endif
