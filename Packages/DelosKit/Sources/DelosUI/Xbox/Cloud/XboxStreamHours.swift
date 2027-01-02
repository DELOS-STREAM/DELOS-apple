#if DELOS_XBOX_CLOUD
import DelosXbox
import SwiftUI

/// The library's ring in the stream menu, its smaller size, and what stands beside it (`XboxStreamHours.kt`). Stage px.
enum StreamHoursLayout {
    static let ring = 60.0
    static let beside = 14.0
    static let title = 25.0
    static let note = 22.0
    static let between = 2.0
    /// As the name's own gap to the hints.
    static let overName = StreamMenuLayout.headGap
    /// The shade behind it: how far past it at the sides and above and below.
    static let shadeX = 320.0
    static let shadeY = 220.0
    static let answerMs: Int64 = 1_000
}

/// What the plan's hours are left for: this month, or how soon they are full again; nil when the service does not say.
func streamHoursNote(_ time: CloudTime) -> String? { time.resets == .monthly ? "xbox_cloud_hours_month" : cloudRenewal(time, narrow: false) }

/// The plan's hours over the game's name in the menu of a cloud stream (owner, 2026-12-29, variant 3): the ring of the library's head with the time
/// beside it, down to the minute while the menu is open. Opening the menu asks Microsoft (``DelosXbox/XboxHours/look()``). Hours that are not known and
/// a plan without a limit show nothing. The menu stays while it is closed (``StreamMenuKeeper``): nothing is asked or counted then.
struct StreamHours: View {
    let hours: XboxHours
    @State private var time: CloudTime?
    /// The last one, for the way out.
    @State private var shown: CloudTime?
    @Environment(\.stage) private var stage
    @Unseen private var closed

    init(hours: XboxHours) {
        self.hours = hours
        let now = hours.time?.inMinutes
        _time = State(initialValue: now)
        _shown = State(initialValue: now)
    }

    var body: some View {
        // The place opens and closes at once, only the row fades: the name under it never moves
        VStack(spacing: 0) {
            if let shown {
                row(shown).padding(.bottom, stage.px(StreamHoursLayout.overName))
                    .opacity(time == nil ? 0 : 1)
                    .animation(.easeOut(duration: Motion.fade / 1000), value: time == nil)
            }
        }
        // What was played since it closed is off in its first frame
        .onChange(of: closed) { _, now in if !now { read() } }
        .task(id: closed) {
            guard !closed else { return }
            hours.look()
            while !Task.isCancelled {
                // An answer comes when it comes
                guard (try? await Task.sleep(for: .milliseconds(min(hours.untilNextMinute ?? StreamHoursLayout.answerMs, StreamHoursLayout.answerMs)))) != nil
                else { return }
                read()
            }
        }
    }

    private func read() {
        let now = hours.time?.inMinutes
        if now != time { time = now }
        if let now, now != shown { shown = now }
    }

    private func row(_ time: CloudTime) -> some View { StreamHoursRow(time: time) }
}

private struct StreamHoursRow: View {
    let time: CloudTime
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    private typealias L0 = StreamHoursLayout

    var body: some View {
        let low = time.leftMinutes < cloudLowMinutes
        HStack(spacing: stage.px(L0.beside)) {
            CloudTimeRing(time: time, low: low, track: 0.22).frame(width: stage.px(L0.ring), height: stage.px(L0.ring))
            VStack(alignment: .leading, spacing: stage.px(L0.between)) {
                text(time.leftMinutes <= 0 ? L("xbox_cloud_hours_none") : L("xbox_cloud_hours_left", xboxTime(time.leftMinutes)), L0.title, .semibold,
                     low ? StatusColors.warnText(colors.dark) : colors.text)
                if let note = streamHoursNote(time) { text(L(note), L0.note, .regular, colors.text2) }
            }
        }
        .fixedSize()
        // The head's own shade once more: up here the menu's gradient has not begun
        .background { HeadShade(beside: L0.shadeX, above: L0.shadeY) }
        .accessibilityElement(children: .combine)
    }

    private func text(_ text: String, _ size: Double, _ weight: Font.Weight, _ color: RGBA) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(size), weight)).monospacedDigit().foregroundStyle(color.color).lineLimit(1)
            .stillShadow(color: .black.opacity(0.55), radius: stage.px(8), y: stage.px(2))
    }
}
#endif
