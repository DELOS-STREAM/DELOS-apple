import SwiftUI

/// The outlined secondary-accent pill shared by beta features, in stage pixels.
struct BetaBadge: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.locale) private var locale

    var body: some View {
        Text(L("setting_badge_beta").uppercased(with: locale))
            .font(DelosFonts.figtree(stage.tpx(14), .heavy))
            .tracking(stage.tpx(14 * 0.06))
            .foregroundStyle(colors.accent2.color)
            .padding(.horizontal, stage.px(11))
            .frame(height: stage.px(26))
            .overlay(Capsule().strokeBorder(colors.accent2.color, lineWidth: stage.px(1.5)))
            .fixedSize()
    }
}
