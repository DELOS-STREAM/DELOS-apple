import Foundation

/// The stream's aspect ratio (DELOS for Android `shell/settings/AspectRatios.kt`, owner 2026-12-01): the first row of the Stream
/// settings. It only filters the Video resolution list and picks a fitting resolution when it changes; the stream still uses the
/// chosen resolution. ``native``, the default, is the shape of this device's screen.
public enum AspectRatios {
    public static let native = "native"

    /// Every resolution of every ratio: what device rules check a saved resolution against, so the filter alone never drops it.
    public static let all = "all"

    /// The four classes every ratio offers (HD, Full HD, 2K, 4K in its shape; any other size is the Custom resolution row).
    /// Ratios as wide as 16:9 or wider keep the class's height (Full HD 21:9 is 2560 × 1080); taller ones keep its width
    /// (Full HD 16:10 is 1920 × 1200). Android `AspectRatios.kt · PRESETS`.
    static let presets: [(name: String, sizes: [StreamResolution])] = [
        ("16:9", [r(1280, 720), r(1920, 1080), r(2560, 1440), r(3840, 2160)]),
        ("16:10", [r(1280, 800), r(1920, 1200), r(2560, 1600), r(3840, 2400)]),
        ("21:9", [r(1720, 720), r(2560, 1080), r(3440, 1440), r(5120, 2160)]),
        ("32:9", [r(2560, 720), r(3840, 1080), r(5120, 1440), r(7680, 2160)]),
        ("4:3", [r(1280, 960), r(1920, 1440), r(2560, 1920), r(3840, 2880)]),
        ("3:2", [r(1280, 854), r(1920, 1280), r(2560, 1706), r(3840, 2560)]),
    ]

    /// The stored values of the setting, Device native first.
    public static let choices = [native] + presets.map(\.name)

    /// The classes' heights (wide shapes) and widths (tall shapes): HD, Full HD, 2K, 4K.
    static let classHeights = [720, 1080, 1440, 2160]
    static let classWidths = [1280, 1920, 2560, 3840]

    /// The sizes of the classic list (360p to 4K), so a saved one of them is never dropped by device rules.
    static let classic = StreamResolution.presets

    /// What VideoToolbox decodes on every device of the minimum systems: 4K, with a quarter more pixels allowed (16:10 at the
    /// same width), as Android allows above a decoder's 16:9 class (`SettingsCapabilities.resolutionValues`).
    public static let pixelLimit = 3840 * 2160 * 5 / 4

    /// The resolutions for [aspect], smallest first: a preset's four classes, the four classes in the screen's shape plus the
    /// screen itself (``native``, [width] × [height] in landscape), or all of them with the classic list (``all``); an unknown
    /// value is ``native``.
    public static func resolutions(aspect: String, width: Int, height: Int) -> [StreamResolution] {
        switch aspect {
        case all: unique(presets.flatMap(\.sizes) + nativeSizes(width, height) + classic).sorted { pixels($0) < pixels($1) }
        default: presets.first { $0.name == aspect }?.sizes ?? nativeSizes(width, height)
        }
    }

    /// The resolutions the Video resolution row offers for [aspect]: ``resolutions(aspect:width:height:)`` within
    /// ``pixelLimit`` (Android `SettingsCapabilities.resolutionValues`).
    public static func values(aspect: String, width: Int, height: Int) -> [StreamResolution] {
        resolutions(aspect: aspect, width: width, height: height).filter { pixels($0) <= pixelLimit }
    }

    private static func nativeSizes(_ width: Int, _ height: Int) -> [StreamResolution] {
        guard width > 0, height > 0 else { return presets[0].sizes }
        // The screen itself is offered with even sides (iPhone Duo's inner display has 2853 × 2007 pixels)
        let own = r(max(width, height), min(width, height)).even
        let w = own.width, h = own.height
        let wide = w * 9 >= h * 16
        let classes = wide
            ? classHeights.map { line in r(even(Double(line) * Double(w) / Double(h)), line) }
            : classWidths.map { column in r(column, even(Double(column) * Double(h) / Double(w))) }
        // A tall screen above 1080 lines also offers its shape at 1080 lines: the default of a large screen (``defaultResolution``)
        let tall1080 = !wide && h > largeLines ? [large(w, h)] : []
        return unique(classes + tall1080 + [own]).sorted { pixels($0) < pixels($1) }
    }

    /// The lines of a large screen's default and the classic default every other screen starts from.
    static let largeLines = 1080
    static let smallDefault = StreamResolution(width: 1280, height: 720)

    /// A large screen's default: its shape at 1080 lines (1440 × 1080 on 4:3), or the screen itself when it has no more lines.
    private static func large(_ w: Int, _ h: Int) -> StreamResolution {
        h <= largeLines ? r(w, h) : r(even(Double(largeLines) * Double(w) / Double(h)), largeLines)
    }

    /// The resolution of a profile that never chose one (owner 2026-12-13; the same rule on Android, Apple and Linux, Android
    /// `AspectRatios.defaultResolution`): on a [large] screen (iPad, Apple TV, Mac) its shape at 1080 lines, else the Device
    /// native size closest to 1280 × 720 (the HD class in the screen's shape: 1600 × 720 on 20:9, 1280 × 800 on 16:10).
    /// [width] × [height] is the screen in either orientation.
    public static func defaultResolution(width: Int, height: Int, large: Bool) -> StreamResolution {
        let w = max(width, height), h = min(width, height)
        let target = large && w > 0 && h > 0 ? Self.large(w, h) : smallDefault
        return closest(target, in: values(aspect: native, width: w, height: h)) ?? target
    }

    /// The ratio of a screen for the native choice's label: a preset's name within 3 % (a 3440 × 1440 "21:9" monitor is
    /// 2.39:1), else "N:9" ("20:9", "19.5:9").
    public static func label(width: Int, height: Int) -> String {
        let w = max(width, height), h = min(width, height)
        guard w > 0, h > 0 else { return "16:9" }
        let ratio = Double(w) / Double(h)
        if let preset = presets.first(where: { abs(value($0.name) - ratio) / value($0.name) < 0.03 }) { return preset.name }
        let nine = (ratio * 9 * 2).rounded() / 2
        let text = nine.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(nine)) : String(nine)
        return "\(text):9"
    }

    /// The resolution to switch to when the ratio changes: [current] when it is in [choices]; else the one of the same width
    /// (1920 × 1080 to 16:10 is 1920 × 1200); else the one with the nearest height, the larger on a tie.
    public static func closest(_ current: StreamResolution, in choices: [StreamResolution]) -> StreamResolution? {
        guard !choices.isEmpty else { return nil }
        if choices.contains(current) { return current }
        if let sameWidth = choices.first(where: { $0.width == current.width }) { return sameWidth }
        return choices.min { a, b in
            let da = abs(a.height - current.height), db = abs(b.height - current.height)
            return da != db ? da < db : a.height > b.height
        }
    }

    /// A resolution's label: only its exact size, "1920 × 1200", never a class name such as Full HD or 1080p.
    public static func name(_ resolution: StreamResolution) -> String { "\(resolution.width) × \(resolution.height)" }

    private static func r(_ width: Int, _ height: Int) -> StreamResolution { StreamResolution(width: width, height: height) }
    private static func even(_ value: Double) -> Int { Int((value / 2).rounded()) * 2 }
    private static func pixels(_ resolution: StreamResolution) -> Int { resolution.width * resolution.height }
    private static func value(_ name: String) -> Double {
        let parts = name.split(separator: ":").compactMap { Double($0) }
        return parts.count == 2 ? parts[0] / parts[1] : 16.0 / 9.0
    }
    private static func unique(_ list: [StreamResolution]) -> [StreamResolution] {
        var seen = Set<StreamResolution>()
        return list.filter { seen.insert($0).inserted }
    }
}
