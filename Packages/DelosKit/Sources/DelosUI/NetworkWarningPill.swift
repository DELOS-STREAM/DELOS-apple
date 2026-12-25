import SwiftUI

/// A problem of the network, for a screen that shows its warning itself (the start screen beside iPhone Duo's rail).
struct NetworkWarning: Equatable, Sendable {
    let problem: NetworkRouteWarning.Problem
    let cellularName: String?
}

extension EnvironmentValues {
    @Entry var networkWarning: NetworkWarning?
}

struct NetworkWarningPill: View {
    let problem: NetworkRouteWarning.Problem
    let cellularName: String?
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    private static let warning = RGBA(red: 1, green: 0xD0 / 255, blue: 0x8A / 255).color
    private static let bad = RGBA(red: 1, green: 0xCD / 255, blue: 0xD4 / 255).color

    /// iPhone Duo's column and the end of a line over its fold.
    private var wraps: Bool { stage.duo != nil || stage.duoSide != nil }

    private var name: String { problem == .unstableWifi ? "Wi-Fi" : cellularName ?? L("signal_mobile") }
    private var message: String {
        switch problem {
        case .noRoute: L("signal_pill_none")
        case .cellular: L("conn_metered")
        case .unstableWifi: L("signal_pill_unstable")
        }
    }

    @ViewBuilder private var text: some View {
        let name = Text(verbatim: name).fontWeight(.semibold).foregroundStyle(problem == .noRoute ? Self.bad : Self.warning)
        let message = Text(verbatim: " · " + message).foregroundStyle(colors.text2.color)
        if wraps {
            // The narrow column shows all of it on two lines
            Text("\(name)\(message)").multilineTextAlignment(.center).padding(.vertical, stage.px(12))
        } else {
            HStack(spacing: 0) { name; message }.lineLimit(1)
        }
    }

    var body: some View {
        text
        .font(DelosFonts.figtree(stage.tpx(22), .medium))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, stage.px(24))
        .frame(minHeight: stage.px(56), maxHeight: wraps ? nil : stage.px(56))
        .background { GlassShape(Capsule(), tint: colors.surface, role: .badge) }
        .overlay {
            Capsule().stroke(
                colors.line.color.mix(with: problem == .noRoute ? Self.bad : Self.warning, by: 0.36),
                lineWidth: stage.px(1))
        }
        .accessibilityElement(children: .combine)
    }
}
