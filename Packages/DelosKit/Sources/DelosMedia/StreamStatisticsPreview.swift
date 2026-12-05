#if DEBUG
extension StreamStatistics {
    /// Offline fixture for the statistics overlay preview; never used by a streaming session.
    public static var healthPreview: StreamStatistics {
        var s = StreamStatistics(
            width: 1920, height: 1080, codec: "HEVC", hdr: false, incomingFPS: 60, renderingFPS: 48,
            bandwidthKiBPerSecond: 2400, lostFramesPercent: 5, networkMilliseconds: 60, networkVarianceMilliseconds: 2,
            hostMinimumMilliseconds: nil, hostMaximumMilliseconds: nil, hostAverageMilliseconds: nil,
            presentationDelayMilliseconds: nil, videoPackets: 0, fecPackets: 0, renderer: "VideoToolbox + Metal",
            decodeMilliseconds: 2.1, onePercentLowFPS: 32)
        s.receiveMbps = 19.7
        s.jitterMilliseconds = 0.53
        s.targetKbps = 20_000
        var m = StreamMeasurements()
        m.decodedFPS = 60
        m.decodeMilliseconds = 1.41
        m.frameWaitMilliseconds = 0.79
        m.handOffMilliseconds = 0.29
        m.completeToPresentMilliseconds = 10.44
        m.presentedOnePercentLowFPS = 32
        m.refreshHz = 120
        let intervals: [Double] = (0..<42).map { (i: Int) -> Double in
            let skipped: Double = i % 7 == 0 ? 16.7 : 0
            return 16.7 + skipped + Double(i % 3) * 0.4
        }
        m.presentIntervalsMilliseconds = intervals
        m.judderPerSecond = StreamMeasurements.judder(intervals, fps: 60)
        m.queueMilliseconds = 0.79
        m.renderSyncMilliseconds = 9.2
        s.measurements = m
        return s
    }
}
#endif
