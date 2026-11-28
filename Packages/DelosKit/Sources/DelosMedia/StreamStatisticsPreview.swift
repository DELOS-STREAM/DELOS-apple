#if DEBUG
extension StreamStatistics {
    /// Offline fixture for the statistics health preview; never used by a streaming session.
    public static var healthPreview: StreamStatistics {
        StreamStatistics(
            width: 1920, height: 1080, codec: "HEVC", hdr: false, incomingFPS: 60, renderingFPS: 48,
            bandwidthKiBPerSecond: 2400, lostFramesPercent: 5, networkMilliseconds: 60, networkVarianceMilliseconds: 2,
            hostMinimumMilliseconds: nil, hostMaximumMilliseconds: nil, hostAverageMilliseconds: nil,
            presentationDelayMilliseconds: nil, videoPackets: 0, fecPackets: 0, renderer: "VideoToolbox",
            decodeMilliseconds: 2.1, onePercentLowFPS: 32)
    }
}
#endif
