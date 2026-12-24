import SwiftUI

/// iPhone Duo's rail (docs/ARCHITECTURE.md, "iPhone Duo"): the clock, the network, the battery, Back, the navigation and the screen's own
/// buttons, one above the other at the trailing edge under the camera, and DELOS's name at the top of the column. It takes the place of
/// ``TopBar``, whose values it shows.
struct DuoRail: View {
    let bar: TopBar
    var actions: [DuoRailAction] = []
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        if let rail = duo?.rail {
            ZStack(alignment: .topTrailing) {
                Brand()
                    .padding(.leading, stage.px(Duo.margin))
                    .padding(.top, stage.px(48))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(spacing: stage.px(16)) {
                    TimelineView(.everyMinute) { context in
                        Text(verbatim: StatusClock.text(context.date, format: bar.clock, locale: .autoupdatingCurrent))
                            .font(DelosFonts.figtree(stage.tpx(28), .semibold).monospacedDigit())
                    }
                    SymbolView(symbol: bar.wifi.icon, size: 32, color: colors.text)
                    if let battery = bar.battery { Text(verbatim: battery.percent).font(DelosFonts.figtree(stage.tpx(21), .semibold)) }
                    if let back = bar.onBack { button(Symbols.arrowBack, L("shell_hint_back"), back) }
                    ForEach(bar.navigation?.buttons ?? []) { item in button(item.icon, item.label, item.action) }
                    Spacer(minLength: 0)
                    ForEach(actions) { item in button(item.icon, item.label, item.run) }
                }
                .foregroundStyle(colors.text.color)
                .padding(.top, stage.px(Duo.railTop))
                .padding(.bottom, stage.px(stage.safe.bottom + 16))
                .frame(width: rail.width)
            }
        }
    }

    private func button(_ icon: String, _ label: String, _ run: @escaping @MainActor () -> Void) -> some View {
        Button(action: run) { SymbolView(symbol: icon, size: 36, color: colors.text).frame(width: stage.px(84), height: stage.px(84)) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}
