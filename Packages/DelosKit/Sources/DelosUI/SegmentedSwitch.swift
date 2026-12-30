import DelosMercury
import DelosInput
import SwiftUI

/// A small segmented switch between two or three views of one thing (the device benchmark's SDR | HDR; prototype
/// `build/bench-fit-proto/a.html`; Android `ui/SegmentedSwitch.kt`): a glass track with a line, its segments 54 px pills with 22 px
/// semibold labels in text2, the selected one `text` on `bg`, crossfading in ``Motion/fade``. A tap on a segment selects it
/// ([onSelect], which sounds its cue); the button that switches it ([glyph], the page handles it) stands before the track for a controller, or the
/// shoulder badges on both sides ([badges]). It never takes the focus, except on Apple TV where [focus] gives its segments one: the segment that gains
/// it is selected. [keepGlyphRoom] draws the glyph whatever the input, for a layout that measures the switch at its widest. [segment]: a lower
/// segment's height; its touch area stays as high as a touch target's.
struct SegmentedSwitch: View {
    let options: [String]
    let selected: Int
    let onSelect: (Int) -> Void
    var glyph: GlyphRole?
    var keepGlyphRoom = false
    var segment = Self.segmentHeight
    var badges: (GlyphRole, GlyphRole)?
    var focus: (model: FocusModel, ids: [String])?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    static let glyphSize = 34.0, glyphGap = 14.0, trackPadding = 5.0, segmentGap = 4.0, segmentHeight = 54.0, segmentPadding = 26.0

    var body: some View {
        HStack(spacing: 0) {
            if let badges { ShoulderLabel(role: badges.0) }
            if let glyph {
                if keepGlyphRoom {
                    GlyphButton(glyph, size: Self.glyphSize).padding(.trailing, stage.px(Self.glyphGap))
                } else {
                    GlyphButton(glyph, size: Self.glyphSize).inputKindVisibility(.withController, gap: Self.glyphGap)
                }
            }
            HStack(spacing: stage.px(Self.segmentGap)) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                    if let focus, focus.ids.indices.contains(i) {
                        FocusItem(id: focus.ids[i], model: focus.model, action: { if i != selected { onSelect(i) } }) { focused in
                            pill(i, label)
                                .focusLook(focused, scale: 1, ring: 4, glowBlur: 0, glowY: 0, gap: 3, drops: Mercury.segment)
                                .onChange(of: focused) { _, now in if now, i != selected { onSelect(i) } }
                        }
                    } else {
                        pill(i, label)
                            .padding(.vertical, max(stage.px(Compact.minTarget - segment) / 2, 0))
                            .contentShape(Capsule())
                            .onTapGesture { if i != selected { onSelect(i) } }
                            .padding(.vertical, -max(stage.px(Compact.minTarget - segment) / 2, 0))
                    }
                }
            }
            .animation(reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: selected)
            .padding(stage.px(Self.trackPadding))
            .background {
                GlassShape(Capsule(), tint: colors.surface)
                    .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
            if let badges { ShoulderLabel(role: badges.1) }
        }
    }

    private func pill(_ i: Int, _ label: String) -> some View {
        let on = i == selected
        return Text(label)
            .font(DelosFonts.figtree(stage.tpx(22), .semibold))
            .foregroundStyle((on ? colors.bg : colors.text2).color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, stage.px(Self.segmentPadding))
            .frame(minHeight: stage.px(segment))
            .background(Capsule().fill(colors.text.opacity(on ? 1 : 0).color))
            .contentShape(Capsule())
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
