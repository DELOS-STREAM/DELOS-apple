import Foundation

/// Settings → Appearance → Interface scale (owner, 2026-12-18; Android `settings/InterfaceSize.kt`): Automatic sizes the
/// interface from the panel's real size, as large as on the reference handheld (`Stage` in DelosUI); 80–120 % make the
/// whole interface smaller or larger from there, the screens reflowing. Choosing Automatic again is the reset.
public enum InterfaceSize {
    public static let automatic = 100
    public static let min = 80
    public static let max = 120
    public static let step = 5

    /// The choices in order: 80 % up to 120 %, Automatic in the middle.
    public static let options: [Int] = Array(stride(from: min, through: max, by: step))

    /// The size [by] steps from [percent] (a row's ◀ ▶), held at the ends.
    public static func step(_ percent: Int, by: Int) -> Int { snap(percent + by * step) }

    /// The stage's size factor (`StageSizing.size` in DelosUI) of a stored [percent].
    public static func factor(_ percent: Int) -> Double { Double(percent) / 100 }

    /// The stored size: [stored] on its step inside the range, otherwise Automatic. The text-only scale it replaced
    /// (`uiScale`) is not carried over (owner, 2026-12-18): it meant something else, and 120 % of it as an interface size
    /// would put a 7 in handheld into the compact layouts.
    public static func read(_ stored: Int?) -> Int { snap(stored ?? automatic) }

    private static func snap(_ percent: Int) -> Int {
        Swift.min(Swift.max(Int((Double(percent) / Double(step)).rounded()) * step, min), max)
    }
}
