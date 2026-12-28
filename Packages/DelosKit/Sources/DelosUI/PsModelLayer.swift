import SwiftUI

/// "Which console?" before the PlayStation settings (`PsModelLayer` of DELOS for Android, PsModelCard.kt, #180): a card in the
/// middle of the screen, as a dialog (it grows out of the middle over the scrim), with a tile per model, PlayStation 4 left and
/// PlayStation 5 right, the focus on the left one. Choosing one, the card closes first and then that model's settings open.
struct PsModelLayer: View {
    let layers: Layers
    let onPick: @MainActor (Bool) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    /// Beside the rail of the unfolded iPhone Duo.
    private var open: Bool { stage.duo != nil && duo?.unfolded == true }

    private static func gap(duo: Bool, open: Bool) -> Double { open ? 46 : duo ? 32 : 56 }

    static func tileID(ps5: Bool) -> AnyHashable { AnyHashable(ps5 ? "ps-model-ps5" : "ps-model-ps4") }

    /// The card's width and side padding and each tile's width (PsModelCard.kt): a compact stage keeps the dialog's margins, the
    /// card at most the stage less ``Compact/margin`` on each side, its padding 64 everywhere (owner, 2026-12-18: more room from
    /// the edges), the two tiles sharing what is left, at most 458 each.
    /// iPhone Duo's upright half: padding 40 and 32 between the tiles, or their names had no room; unfolded ([open]) the focused tile's ring keeps the
    /// focus air from the card's edge and from the other tile.
    static func sizes(stageWidth: Double, compact: Bool, duo: Bool = false, open: Bool = false) -> (card: Double, padX: Double, tile: Double) {
        let card = compact ? min(1100, stageWidth - 2 * Compact.margin) : 1100
        let padX = open ? 46.0 : duo ? 40.0 : 64.0
        return (card, padX, min(458, (card - 2 * padX - gap(duo: duo, open: open)) / 2))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(40), style: .continuous)
        let sizes = Self.sizes(stageWidth: stage.width, compact: stage.compact, duo: stage.duo != nil, open: open)
        VStack(alignment: .leading, spacing: 0) {
            // The prototype's card (owner, 2026-12-06): title and question at the left, the two tiles filling the width under them
            Text(L("ps_settings_title"))
                .font(DelosFonts.unbounded(stage.tpx(34)))
                .foregroundStyle(colors.text.color)
                .staggerEntrance(index: 0, base: Motion.menuDelay)
            Text(L("ps_model_note"))
                .font(DelosFonts.figtree(stage.tpx(22)))
                .foregroundStyle(colors.text2.color)
                .padding(.top, stage.px(10))
                .padding(.bottom, stage.px(40))
                .staggerEntrance(index: 1, base: Motion.menuDelay)
            HStack(spacing: stage.px(Self.gap(duo: stage.duo != nil, open: open))) {
                tile(ps5: false, width: sizes.tile)
                tile(ps5: true, width: sizes.tile)
            }
            .staggerEntrance(index: 2, base: Motion.menuDelay)
        }
        .padding(.horizontal, stage.px(sizes.padX))
        .padding(.vertical, stage.px(stage.compact ? 48 : 56))
        .frame(width: stage.px(sizes.card))
        .onGlassPanel()
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                .contentShape(shape)
                .onTapGesture {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Centred in the content area, clear of the status bar and the hint bar (PsModelCard.kt, L1–L2)
        .contentAreaPadding()
    }

    /// A model's tile; a compact stage sets a smaller glyph and texts with more room around them (PsModelCard.kt `ModelTile(small)`,
    /// docs/DESIGN_SYSTEM.md L13, owner 2026-12-18).
    private func tile(ps5: Bool, width: Double) -> some View {
        FocusItem(id: Self.tileID(ps5: ps5), model: layers.focus, action: { pick(ps5) }) { focused in
            let shape = RoundedRectangle(cornerRadius: stage.px(28), style: .continuous)
            let small = stage.compact
            VStack(spacing: stage.px(small ? 10 : 14)) {
                SymbolView(symbol: PlayStationConsoleIcon.glyph(ps5: ps5), size: small ? 60 : 80, color: colors.accent2Text, filled: focused)
                Text(verbatim: ps5 ? "PlayStation 5" : "PlayStation 4")
                    .font(DelosFonts.figtree(stage.tpx(small ? 24 : 28), .semibold))
                    .foregroundStyle(colors.text.color)
                Text(L(ps5 ? "ps_model_ps5_meta" : "ps_model_ps4_meta"))
                    .font(DelosFonts.figtree(stage.tpx(small ? 18 : 20)))
                    .foregroundStyle(colors.text3.color)
            }
            .padding(.horizontal, stage.px(small ? 24 : 0))
            .frame(width: stage.px(width), height: stage.px(260))
            .background { GlassShape(shape, tint: colors.surface, role: .panel).overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
            .focusLook(focused, scale: 1.055, ring: 5, glowBlur: 50, glowY: 18, corner: 28)
        }
    }

    /// The card goes first, then the chosen model's settings open (owner, 2026-12-06).
    private func pick(_ ps5: Bool) {
        layers.close()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(Motion.exit)))
            onPick(ps5)
        }
    }
}
