import DelosData
import SwiftUI

// A stream that takes input only (the hosts' Remote Input, ``HostApp/isInputOnly``; docs/ARCHITECTURE.md, "Remote Input"; `InputOnly.kt` of
// DELOS for Android): what of a stream it leaves out, and what it shows in place of the picture that never comes.

extension StreamSettings {
    /// These settings without everything that works on a picture or measures it, so none of it warns, runs or switches the display. For the
    /// stream alone: they are never kept.
    var withoutPicture: StreamSettings {
        var settings = self
        settings.hdr = false
        settings.codec = .automatic
        settings.statisticsOverlay = .off
        settings.set(.upscaler, .bool(false))
        settings.set(.frameGeneration, .text("0"))
        settings.set(.ambientMode, .bool(false))
        settings.set(.useVirtualDisplay, .bool(false))
        settings.set(.enforceDisplayMode, .bool(false))
        settings.set(.enablePip, .bool(false))
        return settings
    }
}

/// Where the message of an input-only stream may stand (stage px, pure).
enum InputOnlyFit {
    private static let widths = [1000.0, 860, 720, 600, 500, 420]

    /// The free boxes for the message, the widest first: centred across [area] and holding its middle, ``FocusSpacing/air`` clear of the
    /// on-screen [controls], which never give way (design system, L19).
    static func boxes(_ area: HintBox, controls: [HintBox]) -> [HintBox] {
        let air = FocusSpacing.air
        var boxes: [HintBox] = []
        for width in widths.map({ min($0, area.width) }) where boxes.last?.width != width {
            let left = area.midX - width / 2, right = area.midX + width / 2
            var top = area.top, bottom = area.bottom
            for control in controls where control.right + air > left && control.left - air < right {
                if control.midY < area.midY { top = max(top, control.bottom + air) } else { bottom = min(bottom, control.top - air) }
            }
            if bottom > top { boxes.append(HintBox(left: left, top: top, right: right, bottom: bottom)) }
        }
        return boxes
    }
}

/// What an input-only stream shows in place of the picture: what this is and how the stream menu opens ([menuHint], the first stream's hint
/// for the input in hand). In iPhone Duo's book its [part]s stand on both sides of the fold. It stands between the on-screen [controls] and goes while they leave no room for it, or while it is not [shown]
/// (the stream menu is open, but for the book's left half). It takes no touch and no focus.
struct InputOnlyMessage: View {
    enum Part {
        /// What this is, and how the menu opens.
        case whole
        /// What this is; the other half has the ``guide``: what a touch does, and how the menu opens.
        case title, guide
    }

    let shown: Bool
    var part = Part.whole
    /// The controls that show, stage px of this view's stage.
    var controls: [HintBox] = []
    let menuHint: HintContent?
    /// The stream menu is open beside the message: how it opens fades, its room stays, so nothing moves.
    var menuOpen = false
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let content = stage.contentArea(.edge, .edge)
        let area = HintBox(left: HintSize.side + stage.safe.leading, top: content.top,
                           right: stage.width - HintSize.side - stage.safe.trailing, bottom: stage.height - content.bottom)
        ZStack {
            if shown {
                InputOnlyLayout(boxes: InputOnlyFit.boxes(area, controls: controls), scale: stage.px(1)) {
                    InputOnlyText(part: part, menuHint: menuHint, menuOpen: menuOpen).entranceScope()
                }
                // Touch controls switched in the open menu: the message glides to the room they leave
                .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : DuoMotion.turn.animation, value: controls)
                // The elements enter one after the other; the light look has no staggered entrance, there the message fades in whole
                .transition(.asymmetric(
                    insertion: LightLook.on ? .opacity.animation(Motion.out(Motion.fade)) : .identity,
                    // The menu's heading comes where the guide was
                    removal: .opacity.animation(part == .guide ? DuoMotion.sideOut : .easeIn(duration: Motion.exit / 1000))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

/// Puts the message into the middle of the widest of [boxes] (stage px, [scale] points each) whose height holds it; without one it is out of
/// sight.
private struct InputOnlyLayout: Layout {
    let boxes: [HintBox]
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let message = subviews.first else { return }
        for box in boxes {
            let width = ProposedViewSize(width: box.width * scale, height: nil), size = message.sizeThatFits(width)
            guard size.height <= box.height * scale, size.width <= box.width * scale + 0.5 else { continue }
            message.place(at: CGPoint(x: bounds.minX + box.midX * scale, y: bounds.minY + box.midY * scale), anchor: .center, proposal: width)
            return
        }
        message.place(at: CGPoint(x: bounds.minX, y: bounds.minY - 10_000), anchor: .bottomLeading, proposal: .unspecified)
    }
}

private struct InputOnlyText: View {
    let part: InputOnlyMessage.Part
    let menuHint: HintContent?
    let menuOpen: Bool
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    /// The place of an element in the entrance; none in the light look.
    private func place(_ index: Int) -> Int? { LightLook.on ? nil : index }

    var body: some View {
        // The guide enters after the title on the other half
        let first = part == .guide ? 2 : 0
        VStack(spacing: stage.px(24)) {
            ZStack {
                Circle().fill(colors.accent2.opacity(0.16).color)
                SymbolView(symbol: part == .guide ? Symbols.touchApp : Symbols.remoteInput, size: 30, color: colors.accent2Text, filled: true)
            }
            .frame(width: stage.px(HintSize.disc), height: stage.px(HintSize.disc))
            .staggerEntrance(index: place(first))
            Group {
                if part == .guide {
                    VStack(spacing: stage.px(12)) {
                        // The fingers are this trackpad whatever the profile says (``StreamController/inputOnly``)
                        Text(L("mouse_mode_track_pad_natural"))
                            .font(DelosFonts.figtree(stage.tpx(28), .semibold))
                            .foregroundStyle(colors.text.color)
                        Text(L("help_mouse_mode_list_2"))
                            .font(DelosFonts.figtree(stage.tpx(26)))
                            .foregroundStyle(colors.text2.color)
                    }
                    .multilineTextAlignment(.center)
                } else {
                    Heading(title: L("input_only_title"), sub: L("input_only_body"), small: true)
                }
            }
            .staggerEntrance(index: place(first + 1))
            if let menuHint, part != .title {
                let side = menuHint.sideGlyphs
                HStack(spacing: stage.px(14)) {
                    if !side.isEmpty { GlyphAlternatives(alternatives: side, size: HintSize.endGlyphs) }
                    GlyphTextView(text: menuHint.text, size: 21, color: colors.text2, alignment: .center)
                }
                .staggerEntrance(index: place(first + 2))
                .opacity(menuOpen ? 0 : 1)
                .animation(.easeOut(duration: Motion.fade / 1000), value: menuOpen)
            }
        }
    }
}
