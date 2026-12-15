import DelosInput
import SwiftUI

/// A small segmented switch between two or three views of one thing (the device benchmark's SDR | HDR; prototype
/// `build/bench-fit-proto/a.html`; Android `ui/SegmentedSwitch.kt`): a glass track with a line, its segments 54 px pills with 22 px
/// semibold labels in text2, the selected one `text` on `bg`, crossfading in ``Motion/fade``. A tap on a segment selects it
/// ([onSelect], which sounds its cue); the button that switches it ([glyph], the page handles it) stands before the track for a controller. It never
/// takes the focus. [keepGlyphRoom] draws the glyph whatever the input, for a layout that measures the switch at its widest.
struct SegmentedSwitch: View {
    let options: [String]
    let selected: Int
    let onSelect: (Int) -> Void
    var glyph: GlyphRole?
    var keepGlyphRoom = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    static let glyphSize = 34.0, glyphGap = 14.0, trackPadding = 5.0, segmentGap = 4.0, segmentHeight = 54.0, segmentPadding = 26.0

    var body: some View {
        HStack(spacing: 0) {
            if let glyph {
                if keepGlyphRoom {
                    GlyphButton(glyph, size: Self.glyphSize).padding(.trailing, stage.px(Self.glyphGap))
                } else {
                    GlyphButton(glyph, size: Self.glyphSize).inputKindVisibility(.withController, gap: Self.glyphGap)
                }
            }
            HStack(spacing: stage.px(Self.segmentGap)) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                    let on = i == selected
                    Text(label)
                        .font(DelosFonts.figtree(stage.tpx(22), .semibold))
                        .foregroundStyle((on ? colors.bg : colors.text2).color)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, stage.px(Self.segmentPadding))
                        .frame(minHeight: stage.px(Self.segmentHeight))
                        .background(Capsule().fill(colors.text.opacity(on ? 1 : 0).color))
                        .contentShape(Capsule())
                        .onTapGesture { if !on { onSelect(i) } }
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .animation(reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: selected)
            .padding(stage.px(Self.trackPadding))
            .background {
                GlassShape(Capsule(), tint: colors.surface)
                    .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
        }
    }
}
