import SwiftUI

extension DuoPose {
    /// The poses that are shown to a player, in the order of ``DuoPoseGrid``.
    static let shown: [DuoPose] = [.closed, .open, .book, .clamshell]

    /// The one of ``shown`` that stands for this pose: which way up the display is held makes no other drawing.
    var drawn: DuoPose {
        switch self {
        case .closed, .tent: .closed
        case .open, .tall: .open
        case .book: .book
        case .clamshell: .clamshell
        }
    }

    var name: String {
        switch drawn {
        case .closed: L("duo_pose_closed")
        case .book: L("duo_pose_book")
        case .clamshell: L("duo_pose_half")
        default: L("duo_pose_open")
        }
    }

    /// What DELOS does in it, in a few words.
    var caption: String {
        switch drawn {
        case .closed: L("duo_pose_closed_note")
        case .book: L("duo_pose_book_note")
        case .clamshell: L("duo_pose_half_note")
        default: L("duo_pose_open_note")
        }
    }
}

/// One pose of iPhone Duo with its name and what DELOS does in it: an info card, never focusable. [beside]: the drawing stands before the words
/// instead of over them, for a low area.
struct DuoPoseCard: View {
    let pose: DuoPose
    let lit: Bool
    let beside: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let nameSize = 27.0, captionSize = 23.0, corner = 32.0, pad = 20.0
    static func height(beside: Bool) -> Double { beside ? 116 : 250 }
    /// The part of ``DuoMark/box`` the four poses fill, without the air around it.
    private static let drawing = CGSize(width: 166, height: 138)
    private static func figure(beside: Bool) -> CGSize {
        let height = beside ? 84.0 : 124
        return CGSize(width: height * drawing.width / drawing.height, height: height)
    }
    /// What a line of the words has of a card [width] wide, stage pixels.
    static func textRoom(_ width: Double, beside: Bool) -> Double {
        width - 2 * pad - (beside ? figure(beside: true).width + pad : 0)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(Self.corner)), figure = Self.figure(beside: beside)
        // One card in both arrangements, so it glides from one to the other
        let layout = beside ? AnyLayout(HStackLayout(spacing: stage.px(Self.pad))) : AnyLayout(VStackLayout(spacing: stage.px(8)))
        layout {
            let k = figure.height / Self.drawing.height
            ZStack {
                DuoPoseMark(pose)
                // Over the other one, so its line fades in with the card's
                DuoPoseMark(pose, lit: true).opacity(lit ? 1 : 0)
            }
            .frame(width: stage.px(DuoMark.box.width * k), height: stage.px(DuoMark.box.height * k))
            .frame(width: stage.px(figure.width), height: stage.px(figure.height))
            VStack(alignment: beside ? .leading : .center, spacing: stage.px(2)) {
                Text(pose.name)
                    .font(DelosFonts.figtree(stage.tpx(Self.nameSize), .bold))
                    .foregroundStyle(colors.text.color)
                Text(pose.caption)
                    .font(DelosFonts.figtree(stage.tpx(Self.captionSize)))
                    .foregroundStyle(colors.text2.color)
            }
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.horizontal, stage.px(Self.pad))
        .frame(maxWidth: .infinity, alignment: beside ? .leading : .center)
        .frame(height: stage.px(Self.height(beside: beside)))
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder((lit ? colors.accent : colors.line).color, lineWidth: stage.px(lit ? 2 : 1)))
        }
        .geometryGroup()
        .accessibilityElement(children: .combine)
    }
}

/// The four poses of iPhone Duo, two by two in [width] stage pixels, with [lit] in the main color.
struct DuoPoseGrid: View {
    let lit: DuoPose
    let width: Double
    let beside: Bool
    @Environment(\.stage) private var stage

    static let gap = 20.0
    static func cardWidth(_ width: Double) -> Double { (width - gap) / 2 }
    static func height(beside: Bool) -> Double { 2 * DuoPoseCard.height(beside: beside) + gap }

    var body: some View {
        VStack(spacing: stage.px(Self.gap)) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: stage.px(Self.gap)) {
                    ForEach(0..<2, id: \.self) { column in
                        let pose = DuoPose.shown[2 * row + column]
                        DuoPoseCard(pose: pose, lit: pose == lit.drawn, beside: beside)
                    }
                }
            }
        }
        .frame(width: stage.px(width))
    }
}
