import SwiftUI

/// The outlined secondary-accent pill shared by beta features, in stage pixels.
struct BetaBadge: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.locale) private var locale

    /// The height of a small badge in a row (CUSTOM, BETA): 26, and 4 px over and under its 14 px capitals where the platform's smallest
    /// text is larger (`Rows.kt · badgeHeight`).
    static func height(_ stage: Stage) -> Double { max(26, stage.textStagePx(14) + 8) }

    var body: some View {
        Text(L("setting_badge_beta").uppercased(with: locale))
            .font(DelosFonts.figtree(stage.tpx(14), .heavy))
            .tracking(stage.tpx(14) * 0.06)
            .foregroundStyle(colors.accent2Text.color)
            .padding(.horizontal, stage.px(11))
            .frame(height: stage.px(Self.height(stage)))
            .overlay(Capsule().strokeBorder(colors.accent2.color, lineWidth: stage.px(1.5)))
            .fixedSize()
    }
}
