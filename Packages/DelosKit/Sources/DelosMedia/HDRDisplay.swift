import AVFoundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Whether the display this device streams to shows HDR (`Display.getHdrCapabilities` of DELOS for Android).
public enum HDRDisplay {
    /// A display whose brightness can go above the standard white shows HDR: its potential extended-range headroom is
    /// above 1. `hdr10Mode`: the system lists HDR10 among the display's HDR modes (the Apple TV's HDMI link, or an iPhone
    /// or iPad whose screen is HDR). HLG or Dolby Vision alone do not count: the stream is HDR10 (PQ), and Android
    /// likewise requires `HDR_TYPE_HDR10` (SettingsDevice.android.kt:96, DelosStreamActivity.java:579).
    public static func supports(potentialHeadroom: Double?, hdr10Mode: Bool) -> Bool {
        hdr10Mode || (potentialHeadroom ?? 1) > 1
    }

    /// The display the app is on (on iPhone Duo the outer or the inner one, ``AppScene``).
    @MainActor public static var isSupported: Bool {
        #if os(iOS)
        return supports(
            potentialHeadroom: AppScene.screen.map { Double($0.potentialEDRHeadroom) }, hdr10Mode: AVPlayer.availableHDRModes.contains(.hdr10))
        #elseif os(macOS)
        return supports(
            potentialHeadroom: NSScreen.main.map { Double($0.maximumPotentialExtendedDynamicRangeColorComponentValue) },
            hdr10Mode: false)
        #else
        return supports(potentialHeadroom: nil, hdr10Mode: AVPlayer.availableHDRModes.contains(.hdr10))
        #endif
    }
}
