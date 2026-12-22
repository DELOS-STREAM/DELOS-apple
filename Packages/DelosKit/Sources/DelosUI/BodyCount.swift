/// Counts how often the settings' views are drawn anew: what the tests of a focus step check (`SettingsFocusCostTests`) and the demo
/// harness's `bodies` command logs. Debug builds only, and only while ``start(of:)`` is in effect; a Release build has none of it.
@MainActor
enum BodyCount {
    #if DEBUG
    private static var counts: [String: Int]?
    private static weak var watched: FocusModel?

    /// Counts from now on: the views of the screen whose focus is [focus] (the tests have several screens at once), or all of them.
    static func start(of focus: FocusModel? = nil) {
        counts = [:]
        watched = focus
    }

    /// What was drawn since ``start(of:)`` or the last call, by name.
    static func take() -> [String: Int] {
        defer { if counts != nil { counts = [:] } }
        return counts ?? [:]
    }

    static func stop() { counts = nil }
    #endif

    /// The view [name] of the screen whose focus is [focus] is drawn.
    @inline(__always)
    static func note(_ name: @autoclosure () -> String, of focus: FocusModel? = nil) {
        #if DEBUG
        if counts != nil, watched == nil || watched === focus { counts?[name(), default: 0] += 1 }
        #endif
    }
}
