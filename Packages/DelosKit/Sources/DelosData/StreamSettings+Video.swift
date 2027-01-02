import DelosCore
import DelosMedia
import Foundation

extension UpscalerMode {
    /// Where this mode's Sharpness waits while the other mode is chosen (Android `UpscalerMode.parkedSharpnessKey`; owner,
    /// 2026-12-14: each mode keeps its own). ``SettingKey/upscalerSharpness`` always holds the current mode's value.
    public var parkedSharpnessKey: SettingKey {
        switch self {
        case .pearl: .pearlSharpness
        case .sharpen: .sharpenSharpness
        }
    }

    /// The Sharpness writes of a switch of the upscaler mode from [from] to [to] in [stored] settings (Android
    /// `sharpnessSwapValues`, settings/UpscalerSave.kt): the current Sharpness is parked as [from]'s and [to]'s parked one
    /// becomes current. A mode never left before keeps the current value. Empty when nothing changes.
    public static func sharpnessSwap(from: UpscalerMode, to: UpscalerMode, stored: (SettingKey) -> Int?) -> [SettingKey: Int] {
        guard from != to else { return [:] }
        let current = stored(.upscalerSharpness) ?? 0
        let next = stored(to.parkedSharpnessKey).map { min(max($0, 0), 100) } ?? current
        return [from.parkedSharpnessKey: current, .upscalerSharpness: next]
    }
}

extension StreamSettings {
    /// The upscaler rows of Settings → Display (`checkbox_sgsr`, `list_sgsr_quality`, `list_pearl_net`, `seekbar_sgsr_sharpness`,
    /// `list_sgsr_supersampling_level`).
    public var upscalerSettings: UpscalerSettings {
        var settings = UpscalerSettings(
            enabled: bool(.upscaler), mode: UpscalerMode(value: text(.upscalerMode)), net: PearlNet(value: text(.pearlNet)), sharpness: int(.upscalerSharpness),
            supersamplingLevel: Int(text(.upscalerSupersampling)) ?? 1)
        for mode in UpscalerMode.allCases where isSet(mode.parkedSharpnessKey) { settings.parkedSharpness[mode] = int(mode.parkedSharpnessKey) }
        return settings
    }

    /// A change of the upscaler mode from [before] to the one now chosen, as Settings writes it (Android
    /// `StreamSettingsStore.write`): each mode keeps its own Sharpness (``UpscalerMode/sharpnessSwap(from:to:stored:)``).
    public mutating func keepSharpness(leaving before: UpscalerMode) {
        let swap = UpscalerMode.sharpnessSwap(from: before, to: UpscalerMode(value: text(.upscalerMode))) { key in
            isSet(key) ? int(key) : nil
        }
        for (key, value) in swap { set(key, .int(value)) }
    }

    /// Ambient mode (Settings → Appearance, the stream menu's More → Visuals).
    public var ambientSettings: AmbientSettings {
        AmbientSettings(
            enabled: bool(.ambientMode), style: AmbientSettings.Style(value: text(.ambientStyle)), opacity: int(.ambientOpacity),
            blur: int(.ambientBlur), removeLetterbox: bool(.ambientRemoveLetterbox))
    }

    /// What the renderer needs from the settings besides the pacing and the frame rate, on a display of `displayWidth` ×
    /// `displayHeight` pixels (where the stream's resolution follows the display). HDR is asked for as ``StreamPlan`` asks
    /// the host: with an HDR display, a 10-bit format to carry it and a PC that encodes one, so an Apple TV does not switch
    /// the TV to HDR for an SDR stream.
    public func videoRenderOptions(
        displayWidth: Int, displayHeight: Int, decodable: VideoFormats, displaySupportsHDR: Bool, hostSupportsHDR: Bool = true,
        largeScreen: Bool = false
    ) -> VideoRenderOptions {
        let size = resolution(displayWidth: displayWidth, displayHeight: displayHeight, large: largeScreen)
        let formats = codec.formats(decodable: decodable, hdr: hdr && displaySupportsHDR, chroma444: pyroWaveChroma444)
        var upscaler = upscalerSettings, tide = text(.frameGeneration)
        StreamAb.choose(upscaler: &upscaler, tide: &tide)
        return VideoRenderOptions(
            scaleMode: VideoScaleMode(value: text(.videoScaleMode)), upscaler: upscaler,
            vrr: VariableRefreshRate(value: text(.vrr)), reduceRefreshRate: bool(.reduceRefreshRate),
            enforceDisplayMode: bool(.enforceDisplayMode), streamWidth: size.width, streamHeight: size.height, frameRate: fps,
            hdr: hostSupportsHDR && !formats.isDisjoint(with: .tenBit), topAligned: bool(.enableViewTopCenter), asyncDecode: bool(.asyncDecode),
            frameGeneration: FrameGenerationSettings(value: tide), ambient: ambientSettings)
    }
}
