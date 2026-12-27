import DelosCore

/// The video side of a stream that takes input only (`HostApp.isInputOnly`; `NoPictureRenderer` of DELOS for Android). The host sends one
/// black picture and no other, whatever is asked: it is taken and dropped, so no decoder runs, none can fail and no key frame is requested.
public struct NoPictureSink: VideoDecodeUnitSink {
    public init() {}

    /// Taken on the receive thread: the core needs no decoder thread for it.
    public var capabilities: VideoDecoderCapabilities { .directSubmit }

    public func setup(format: VideoFormats, width: Int, height: Int, frameRate: Int) -> Bool { true }
    public func start() {}
    public func stop() {}
    public func cleanup() {}
    public func submit(_ unit: borrowing DecodeUnit) -> DecodeResult { .ok }
}
