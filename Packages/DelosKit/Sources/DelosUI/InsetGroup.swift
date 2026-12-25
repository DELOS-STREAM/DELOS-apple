import SwiftUI

/// The inset group's measures, stage pixels (owner's variant D of the DELOS Pearl popover, 2026-12-14; Android
/// `ui/InsetGroup.kt · InsetGroupLayout`).
enum InsetGroupLayout {
    /// The rows' distance from the group's sides, and from its top and bottom edges.
    static let paddingX = 8.0
    static let paddingY = 6.0
    /// The gap between the group's rows.
    static let gap = 4.0
    static let radius = 34.0
    /// The hairline around the group.
    static let line = 1.0
    /// The group's fill and hairline are whole once it is this share open.
    static let fillFrom = 0.25

    /// The open group's height with [rows] rows [rowHeight] high.
    static func height(rows: Int, rowHeight: Double) -> Double {
        rows <= 0 ? 0 : 2 * paddingY + Double(rows) * rowHeight + Double(rows - 1) * gap
    }
}

extension DelosColors {
    /// The inset group's faint fill: white 4.5 % on a dark palette, the text color's on a light one (Android `ui/Colors.kt · insetFill`).
    var insetFill: RGBA { (dark ? RGBA(red: 1, green: 1, blue: 1) : text).opacity(0.045) }
}

/// An inset group: rows that belong to the row above them, on a faint sub-card inside a card's list (the stream menu's DELOS
/// Pearl rows under Mode; Android `ui/InsetGroup.kt · InsetGroup`). The open group is its rows ``InsetGroupLayout/gap`` apart,
/// ``InsetGroupLayout/paddingX`` / ``InsetGroupLayout/paddingY`` inside a ``InsetGroupLayout/radius`` rounded box with the
/// ``DelosColors/insetFill`` and a ``DelosColors/line`` hairline. It opens with [open] on the geometry spring (``geometrySpring``)
/// and closes ``Motion/insetCloseDelay`` after it, once its rows have started fading; its height is its rows' times the opening,
/// the list's gap before it ([gapBefore], stage pixels) opening with it, so a closed group takes no room and the row after it glides
/// with its edge. While it moves its rows are clipped to it. Reduced motion snaps it (closing, once its rows have faded).
/// Put each row in ``View/insetRow(open:index:)``.
struct InsetGroup<Content: View>: View {
    let open: Bool
    var gapBefore: Double = 0
    @ViewBuilder let content: () -> Content
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        let animation: Animation = reducedMotion
            ? .linear(duration: 0).delay(open ? 0 : Motion.insetRowOut / 1000)
            : geometrySpring.delay(open ? 0 : Motion.insetCloseDelay / 1000)
        InsetReveal(progress: open ? 1 : 0, gap: stage.px(gapBefore)) {
            VStack(spacing: stage.px(InsetGroupLayout.gap)) { content() }
                .padding(.horizontal, stage.px(InsetGroupLayout.paddingX))
                .padding(.vertical, stage.px(InsetGroupLayout.paddingY))
                .frame(maxWidth: .infinity)
        }
        .modifier(InsetBox(progress: open ? 1 : 0, gap: stage.px(gapBefore), unit: stage.px(1),
                           fill: colors.insetFill.color, line: colors.line.color))
        .animation(animation, value: open)
    }
}

/// The group's height: its content's and the gap before it, times its opening ([progress], past 0 or 1 while the spring settles).
private struct InsetReveal: Layout {
    var progress: CGFloat
    let gap: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: max((size.height + gap) * progress, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.minY + gap * max(progress, 0)), anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// The group's fill and hairline under its rows, whole from ``InsetGroupLayout/fillFrom`` open, and the clip while it moves.
private struct InsetBox: ViewModifier, Animatable {
    var progress: Double
    let gap: Double
    let unit: Double
    let fill: Color
    let line: Color

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let open = max(progress, 0)
        let alpha = min(max(open / InsetGroupLayout.fillFrom, 0), 1)
        // Behind the rows, so the group is as high as they are: a GeometryReader of its own took what the list had left and squeezed them
        content.background { GeometryReader { proxy in
            let top = gap * open
            let height = max(proxy.size.height - top, 0)
            let radius = min(InsetGroupLayout.radius * unit, height / 2)
            let stroke = InsetGroupLayout.line * unit
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
                RoundedRectangle(cornerRadius: max(radius - stroke / 2, 0), style: .continuous)
                    .inset(by: stroke / 2).stroke(line, lineWidth: stroke)
            }
            .frame(width: proxy.size.width, height: height)
            .opacity(height > 0 ? alpha : 0)
            .offset(y: top)
        } }
        .clipShape(InsetClip(top: gap * open, clips: open < 1))
    }
}

/// The group's box below the gap before it while it moves; open, nothing is cut.
private struct InsetClip: Shape {
    let top: Double
    let clips: Bool

    func path(in rect: CGRect) -> Path {
        clips ? Path(CGRect(x: rect.minX - 1e4, y: rect.minY + top, width: rect.width + 2e4, height: max(rect.height - top, 0)))
            : Path(rect.insetBy(dx: -1e4, dy: -1e4))
    }
}

extension View {
    /// A row of an ``InsetGroup`` (Android `ui/InsetGroup.kt · insetRow`): it rises ``Motion/insetRise`` and fades in over
    /// ``Motion/insetRowIn`` on the ease-out ``Motion/insetRowDelay`` plus [index] times ``Motion/staggerRow`` ms after the group
    /// starts opening, and fades out over ``Motion/insetRowOut`` on the ease-in as soon as it starts closing. Reduced motion only
    /// fades.
    func insetRow(open: Bool, index: Int) -> some View { modifier(InsetRow(open: open, index: index)) }
}

private struct InsetRow: ViewModifier {
    let open: Bool
    let index: Int
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    func body(content: Content) -> some View {
        content
            .opacity(open ? 1 : 0)
            .offset(y: open || reducedMotion ? 0 : stage.px(Motion.insetRise))
            .animation(open ? Motion.out(Motion.insetRowIn).delay((Motion.insetRowDelay + Double(index) * Motion.staggerRow) / 1000)
                : LayerHost.easeIn(Motion.insetRowOut), value: open)
    }
}
