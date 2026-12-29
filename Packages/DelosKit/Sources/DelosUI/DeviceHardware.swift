import DelosInput
import Foundation
import GameController
#if os(iOS)
import AVKit
import UIKit
import CoreHaptics
import CoreMotion
#endif

/// What this device's hardware has, for the settings rows that need it (`SettingsCapabilities.read` of DELOS for
/// Android: touchscreen, motion sensors, a vibration motor, Picture in Picture).
@MainActor
enum DeviceHardware {
    /// A tablet, TV or computer screen (owner 2026-12-13): an iPad, Apple TV or Mac, not an iPhone. Its default resolution is its
    /// shape at 1080 lines (Android `AspectRatios.largeScreen`: TV or 600 dp and more).
    static var largeScreen: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom != .phone
        #else
        true
        #endif
    }

    /// A touchscreen (iPhone and iPad).
    static var touchscreen: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// A USB DualSense's speaker output the stream can leave for the device's own (iPhone and iPad: the audio session's
    /// speaker override). Apple TV and the Mac have no such override; their sound follows the system's output.
    static var dualSenseAudio: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// A trackpad whose scrolling the stream takes through the trackpad settings (the Mac's, AppKit's precise scrolling).
    static var trackpad: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The device's own gyroscope (iPhone and iPad).
    static var motion: Bool {
        #if os(iOS)
        CMMotionManager().isGyroAvailable
        #else
        false
        #endif
    }

    /// A vibration motor the app can play (iPhone; iPad has none).
    nonisolated static var haptics: Bool {
        #if os(iOS) && targetEnvironment(simulator)
        // It has no motor, but a simulated iPhone shows the rows of an iPhone
        ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]?.hasPrefix("iPhone") == true
        #elseif os(iOS)
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #else
        false
        #endif
    }

    /// Something can play the interface haptics (``AppearanceForm/canVibrate``): this device's motor, or a connected
    /// controller with rumble motors or a Razer Kishi DELOS can vibrate, which get the cues as on Android
    /// (``ControllerCueRumblers/vibrates(_:)``, `Feedback.android.kt`). Reads the connected controllers through
    /// ``ControllerGlyphs/controllers``, so a view that asks redraws when one comes or goes.
    @MainActor static var interfaceHaptics: Bool {
        _ = ControllerGlyphs.shared.controllers
        return haptics || GCController.controllers().contains(where: ControllerCueRumblers.vibrates)
    }

    /// Picture in Picture for the stream (``PictureInPictureVideo``): iPhone and iPad, where AVKit starts it on its own when
    /// the app leaves during a stream (`canStartPictureInPictureAutomaticallyFromInline`, Android's auto-enter). The Mac
    /// keeps streaming in a window behind the others and has no automatic start, nor has Apple TV, so neither shows the row.
    static var pictureInPicture: Bool {
        #if os(iOS)
        AVPictureInPictureController.isPictureInPictureSupported()
        #else
        false
        #endif
    }
}
