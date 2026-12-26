#if os(macOS)
import AVFAudio
import CoreAudio
import Foundation

/// The Mac's default output device, read through Core Audio: the Mac has no audio session, so what iOS reads from
/// `AVAudioSession` (the route's channels and its output latency) comes from the device itself. Technical limit (Apple): no
/// public macOS API tells whether the device spatializes multichannel content (iOS has
/// `AVAudioSessionPortDescription.isSpatialAudioEnabled`), so the Mac never claims spatial audio; the system still
/// spatializes a surround stream handed to `AVSampleBufferAudioRenderer` where the user allows it (AirPods), by default for
/// multichannel content (`allowedAudioSpatializationFormats`, macOS 12).
enum MacAudioDevice {
    /// The default output device, nil when there is none.
    static var defaultOutput: AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    /// The output channels of [device] (two on headphones and the built-in speakers, more on HDMI, USB and receivers).
    static func outputChannels(_ device: AudioObjectID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// How long [device] takes from its input to the ear, milliseconds: its latency, safety offset and buffer, and its
    /// output stream's latency (what `AVAudioSession.outputLatency` plus `ioBufferDuration` give on iOS).
    static func outputLatencyMilliseconds(_ device: AudioObjectID) -> Double {
        func value<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, _ initial: T) -> T {
            var result = initial
            var size = UInt32(MemoryLayout<T>.size)
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            let status = withUnsafeMutableBytes(of: &result) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0.baseAddress!) }
            return status == noErr ? result : initial
        }
        let rate = value(kAudioDevicePropertyNominalSampleRate, of: device, Float64(0))
        guard rate > 0 else { return 0 }
        var frames = value(kAudioDevicePropertyLatency, of: device, UInt32(0))
            + value(kAudioDevicePropertySafetyOffset, of: device, UInt32(0))
            + value(kAudioDevicePropertyBufferFrameSize, of: device, UInt32(0))
        let streams = value(kAudioDevicePropertyStreams, of: device, AudioStreamID(0))
        if streams != 0 { frames += value(kAudioStreamPropertyLatency, of: streams, UInt32(0)) }
        return Double(frames) * 1000 / rate
    }

    /// Asks for [engine]'s blocks of [seconds] on its output device, for this app only (what `setPreferredIOBufferDuration` does on
    /// iOS); a device that offers no such size keeps its own (512 frames, 10.7 ms, unless something set it).
    static func setBlock(of engine: AVAudioEngine, seconds: Double) {
        guard let unit = engine.outputNode.audioUnit else { return }
        var frames = UInt32((engine.outputNode.outputFormat(forBus: 0).sampleRate * seconds).rounded())
        guard frames > 0 else { return }
        AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout<UInt32>.size))
    }

    /// [device]'s transport as its four letters ("bltn" built-in, "blue" Bluetooth, "hdmi", "usb "), for the log; never
    /// its name, which can hold the user's.
    static func transport(_ device: AudioObjectID) -> String {
        var code: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &code) == noErr else { return "?" }
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Calls [changed] on the main queue whenever the default output device changes; the returned token stops it.
    static func observeDefaultOutput(_ changed: @escaping @Sendable () -> Void) -> AudioObjectPropertyListenerBlock {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        return block
    }
}
#endif
