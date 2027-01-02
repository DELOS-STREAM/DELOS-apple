import CoreMedia
import DelosMedia
import Foundation

/// The display a stream is shown on, read for the refresh rate plan (``DisplayRefreshPlanner``), and the plan's mode switch
/// where the platform has one: the Mac's display modes (Android's `preferredDisplayModeId`), and Apple TV's display criteria,
/// which let the TV switch to the stream's frame rate and dynamic range when its owner turned on matching (Android TV
/// switches modes itself). iPhone and iPad have no modes: their panel follows the display link's frame rate.
@MainActor
enum StreamDisplay {
    /// Low Power Mode or a hot device: ProMotion runs at most 60 Hz (Android: battery saver and thermal throttling).
    static var limited: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    /// Calls `changed` on the main actor whenever ``limited`` turns on or off, until the tokens are removed.
    static func observeLimit(_ changed: @escaping @MainActor () -> Void) -> [NSObjectProtocol] {
        var was = limited
        let check: @MainActor () -> Void = {
            guard limited != was else { return }
            was = limited
            changed()
        }
        // Both may be posted on any thread, and from inside the change itself
        return [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { _ in Task { @MainActor in check() } }
        }
    }
}

#if canImport(UIKit)
import UIKit
#if os(tvOS)
import AVKit
#endif

extension StreamDisplay {
    /// A screen in landscape: its sizes and the rates its display link can run.
    static func describe(_ screen: UIScreen, external: Bool) -> VideoDisplay {
        let size = screen.nativeBounds.size
        #if os(tvOS)
        let television = true
        #else
        let television = false
        #endif
        return .builtIn(
            width: Int(max(size.width, size.height)), height: Int(min(size.width, size.height)),
            maxFramesPerSecond: screen.maximumFramesPerSecond, television: television, externalDisplay: external, limited: limited)
    }

    #if os(tvOS)
    /// Asks the TV for the stream's frame rate and dynamic range; tvOS switches the TV's mode when "Match Content" is on.
    static func applyCriteria(_ plan: DisplayRefreshPlanner.Plan, width: Int, height: Int, to window: UIWindow) {
        var format: CMVideoFormatDescription?
        let extensions: [CFString: Any]? = plan.hdr ? [
            kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
            kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
            kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
        ] : nil
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: plan.hdr ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, width: Int32(width),
            height: Int32(height), extensions: extensions as CFDictionary?, formatDescriptionOut: &format)
        guard let format else { return }
        window.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: Float(plan.pacedFrameRate), formatDescription: format)
    }

    static func resetCriteria(of window: UIWindow) {
        window.avDisplayManager.preferredDisplayCriteria = nil
    }
    #endif
}
#endif

#if os(macOS)
import AppKit

extension StreamDisplay {
    /// The modes of the screen's own pixel size at each refresh rate it offers (the panel's physical modes, not the scaled
    /// "looks like" sizes), and whether it reports adaptive sync (a refresh interval range).
    static func describe(_ screen: NSScreen) -> VideoDisplay {
        let fastest = Double(screen.maximumFramesPerSecond)
        let backing = screen.convertRectToBacking(screen.frame).size
        let fallback = DisplayMode(id: 0, width: Int(backing.width), height: Int(backing.height), refreshRate: fastest)
        let vrr = screen.maximumRefreshInterval > screen.minimumRefreshInterval + 1e-6
        let ceiling = limited ? fastest : .infinity
        guard let id = displayID(screen), let current = CGDisplayCopyDisplayMode(id) else {
            return VideoDisplay(
                currentMode: fallback, supportedModes: [fallback], currentRefreshRate: fastest, reportsVariableRefreshRate: vrr,
                refreshRateCeiling: ceiling)
        }
        func mode(_ m: CGDisplayMode) -> DisplayMode {
            DisplayMode(id: Int(m.ioDisplayModeID), width: m.pixelWidth, height: m.pixelHeight, refreshRate: m.refreshRate > 0 ? m.refreshRate : fastest)
        }
        let all = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []
        let currentMode = mode(current)
        let modes = all.map(mode).filter { $0.width == currentMode.width && $0.height == currentMode.height }
        var display = VideoDisplay(
            currentMode: currentMode, supportedModes: modes.isEmpty ? [currentMode] : modes,
            currentRefreshRate: min(currentMode.refreshRate, fastest), externalDisplay: CGDisplayIsBuiltin(id) == 0,
            reportsVariableRefreshRate: vrr, refreshRateCeiling: ceiling)
        display.displayID = id
        return display
    }

    /// Whether this app switched a display's mode (to give it back).
    private static var switched = false

    /// Switches the screen to the plan's mode when the plan asks for a mode switch; for this app only, so the system gives
    /// the mode back when the app quits, and ``restoreMode()`` gives it back when the stream ends.
    static func applyMode(_ plan: DisplayRefreshPlanner.Plan, on screen: NSScreen) {
        guard plan.modeSwitch == .preferredMode, let id = displayID(screen),
              let target = ((CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []).first(where: {
                  Int($0.ioDisplayModeID) == plan.bestMode.id
              })
        else { return }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        CGConfigureDisplayWithDisplayMode(config, id, target, nil)
        switched = CGCompleteDisplayConfiguration(config, .forAppOnly) == .success
    }

    static func restoreMode() {
        guard switched else { return }
        switched = false
        CGRestorePermanentDisplayConfiguration()
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
#endif

/// The pixels a stream is drawn at on the Mac (owner, 2026-12-14): the panel's own pixel density, never a HiDPI backing store
/// denser than the panel. A 4K TV in "looks like 3200 × 1800" has a 6400 × 3600 backing store that the system then scales
/// down to 3840 × 2160; drawing the stream, DELOS Pearl, DELOS Tide and the presentation at the backing size costs 2.8 times
/// the pixels the panel shows. The stream's drawable, the stream plan's display size and the device benchmark all use it.
enum PanelScale {
    /// The scale (pixels per point) of a screen whose window has `backing` pixels per point, `pointWidth` points wide, on a
    /// panel `nativePixelWidth` pixels wide (nil: unknown): the backing scale, capped at the panel's own density, never below
    /// 1 point = 1 pixel. A panel at least as dense as the backing store (a Retina display's native 2x mode) changes nothing.
    static func capped(backing: Double, nativePixelWidth: Int?, pointWidth: Double) -> Double {
        guard let nativePixelWidth, nativePixelWidth > 0, pointWidth > 0 else { return backing }
        return max(1, min(backing, Double(nativePixelWidth) / pointWidth))
    }
}

#if os(macOS)
@MainActor
extension PanelScale {
    /// IOKit's `kDisplayModeNativeFlag` (IOGraphicsTypes.h): the mode of the panel's own pixels.
    private static let nativeFlag: UInt32 = 0x0200_0000

    /// The panels' native pixel widths by display (their modes do not change while the app runs).
    private static var nativeWidths: [CGDirectDisplayID: Int] = [:]

    /// The stream's scale on `screen` (``capped(backing:nativePixelWidth:pointWidth:)``).
    static func of(_ screen: NSScreen) -> Double {
        capped(backing: screen.backingScaleFactor, nativePixelWidth: nativePixelWidth(screen), pointWidth: screen.frame.width)
    }

    /// `screen` in the stream's pixels: its size in points at ``of(_:)``.
    static func pixels(_ screen: NSScreen) -> CGSize {
        WindowPixels.of(screen.frame.size, scale: of(screen))
    }

    /// The panel's own width in pixels: its native mode (`kDisplayModeNativeFlag`, the low-resolution duplicates included),
    /// else its widest mode; nil when the display has no modes to read.
    private static func nativePixelWidth(_ screen: NSScreen) -> Int? {
        guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map({ CGDirectDisplayID($0.uint32Value) })
        else { return nil }
        if let width = nativeWidths[id] { return width }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        let native = modes.first { $0.ioFlags & nativeFlag != 0 } ?? modes.max { $0.pixelWidth < $1.pixelWidth }
        guard let width = native?.pixelWidth, width > 0 else { return nil }
        nativeWidths[id] = width
        return width
    }
}
#endif
