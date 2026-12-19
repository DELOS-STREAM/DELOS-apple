import SwiftUI

struct NetworkWarningPill: View {
    let problem: NetworkRouteWarning.Problem
    let cellularName: String?
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    private static let warning = RGBA(red: 1, green: 0xD0 / 255, blue: 0x8A / 255).color
    private static let bad = RGBA(red: 1, green: 0xCD / 255, blue: 0xD4 / 255).color

    private var name: String { problem == .unstableWifi ? "Wi-Fi" : cellularName ?? L("signal_mobile") }
    private var message: String {
        switch problem {
        case .noRoute: L("signal_pill_none")
        case .cellular: L("conn_metered")
        case .unstableWifi: L("signal_pill_unstable")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(verbatim: name).fontWeight(.semibold)
                .foregroundStyle(problem == .noRoute ? Self.bad : Self.warning)
            Text(verbatim: " · " + message).foregroundStyle(colors.text2.color)
        }
        .font(DelosFonts.figtree(stage.tpx(22), .medium))
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, stage.px(24))
        .frame(height: stage.px(56))
        .background { GlassShape(Capsule(), tint: colors.surface, role: .badge, share: 0.45) }
        .overlay {
            Capsule().stroke(
                colors.line.color.mix(with: problem == .noRoute ? Self.bad : Self.warning, by: 0.36),
                lineWidth: stage.px(1))
        }
        .accessibilityElement(children: .combine)
    }
}
