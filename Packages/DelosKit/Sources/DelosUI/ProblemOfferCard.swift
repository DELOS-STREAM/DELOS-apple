import DelosData
import SwiftUI

/// The offer after a problem (`ProblemOfferCard` of DELOS for Android; docs/DIAGNOSTICS.md): a Liquid Glass card in the middle
/// of the start and home screens, with what happened in one sentence, the one-line summary, a note on what Report does, and
/// Report this problem (A, with the GitHub mark: the report is a GitHub issue) beside Dismiss (B). With the report service a
/// second row offers saving the log instead. A light scrim dims the screen behind it (`OfferScrim`, 38 % black); nothing is asked
/// before it leaves; it is offered once per problem.
///
/// While it shows it has the controller's commands (``ShellRouter``): left and right move between its buttons, down reaches the
/// second row, A runs the focused one, B dismisses it. Touch reaches the screen under it as well. Apple TV, which can neither
/// save a file nor open the draft, offers Report only with the report service.
struct ProblemOfferCard: View {
    let offers: ProblemOffers
    let shown: Bool
    let onReport: @MainActor (ReportMode) -> Void
    let onDismiss: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.reducedMotion) private var reducedMotion

    /// The card's width in stage pixels; on a compact stage it keeps 48 px from both edges.
    static let width = 936.0

    /// How much the scrim dims the screen behind the card (Android `OFFER_SCRIM`).
    static let scrim = 0.38

    var body: some View {
        let compact = stage.compact
        let visible = shown && offers.problem != nil
        ZStack {
            // The screen behind the card is dimmed, so its focused element and texts do not read through the glass; a touch still
            // reaches it (Android `OfferScrim`, a plain background)
            Color.black.opacity(visible ? Self.scrim : 0)
                .ignoresSafeArea()
                .duoBleed()
                .allowsHitTesting(false)
                .animation(.linear(duration: 0.22), value: visible)
            ZStack {
                if shown, let problem = offers.problem {
                    card(problem)
                        .frame(width: stage.px(compact ? min(Self.width, (duo.map { $0.stage(in: $0.layer) } ?? stage).width - 2 * (stage.duo == nil ? Compact.margin : Duo.margin)) : Self.width))
                        .transition(reducedMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Centred in the content area, clear of the status bar and the hint bar (ProblemOfferCard.kt)
            .contentAreaPadding()
            .duoLayer()
        }
        .animation(.easeOut(duration: 0.3), value: visible)
    }

    private func card(_ problem: Problem) -> some View {
        let uploads = ReportUploader.shared.enabled
        let texts = VStack(alignment: .leading, spacing: stage.px(ProblemOfferLayout.gap)) {
            HStack(spacing: stage.px(26)) {
                ZStack {
                    Circle().fill(colors.accent.color)
                    SymbolView(symbol: Symbols.debug, size: 46, color: colors.onAccent, filled: true)
                }
                .frame(width: stage.px(84), height: stage.px(84))
                VStack(alignment: .leading, spacing: stage.px(6)) {
                    Text(Self.title(problem.kind))
                        .font(DelosFonts.unbounded(stage.tpx(28)))
                        .foregroundStyle(colors.text.color)
                    Text(Self.sentence(problem.kind))
                        .font(DelosFonts.figtree(stage.tpx(22)))
                        .lineSpacing(stage.tpx(22) * 0.35)
                        .foregroundStyle(colors.text2.color)
                }
            }
            Text(Self.summary(problem))
                .font(DelosFonts.figtree(stage.tpx(18)))
                .lineSpacing(stage.tpx(18) * 0.35)
                .foregroundStyle(colors.text3.color)
                .lineLimit(2)
                .truncationMode(.tail)
            Text(ReportOutcomeText.cardNote)
                .font(DelosFonts.figtree(stage.tpx(20)))
                .lineSpacing(stage.tpx(20) * 0.4)
                .foregroundStyle(colors.text2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Taller than the content area (a small screen, a large interface), the texts scroll with faded edges while the buttons
        // stay whole under them, their focus ring inside the card (Android `OfferCardLayout`, ProblemOfferCard.kt:155-187;
        // docs/DESIGN_SYSTEM.md L13; inventory G-22): the buttons are measured first, the texts get the rest
        return DialogStack {
            ScrollView(.vertical, showsIndicators: false) {
                texts.edgeDissolveItem()
            }
            .focusable(false)
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeFade(.vertical, FadeEdges(ProblemOfferLayout.fade))
            // The buttons keep FocusSpacing's gaps; where Report and Dismiss do not fit side by side in the card (long labels
            // in some languages, a larger interface scale) they stand one above the other
            // They breathe apart around the focused one (Android ProblemOfferCard.kt, docs/DESIGN_SYSTEM.md "Breathing row")
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    FocusRow(gap: stage.compact ? Compact.buttonGap : 18, anchor: .start) { answerButtons }
                    FocusColumn(gap: ProblemOfferLayout.rows.gap, alignment: .leading) { answerButtons }
                }
                if uploads, DiagnosticsExport.saveFolder != nil {
                    let focused = offers.focus.focused
                    FocusItem(id: ProblemOffers.saveID, model: offers.focus, action: { onReport(.save) }) { focused in
                        PillButton(label: ReportOutcomeText.saveLabel, icon: Symbols.download, focused: focused)
                    }
                    .padding(.top, stage.px(ProblemOfferLayout.rows.rest))
                    .breathingSpace(ProblemOfferLayout.rows, beforeLit: focused == AnyHashable(ProblemOffers.reportID) || focused == AnyHashable(ProblemOffers.dismissID),
                                    afterLit: focused == AnyHashable(ProblemOffers.saveID), edge: .top)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, stage.px(ProblemOfferLayout.gap + (duo?.unfolded == true ? 14 : 6)))
        }
        // 48 also on a compact stage (Android `OFFER_PADDING`): a focused pill's edge keeps FocusSpacing.air from the card's edge
        .padding(stage.px(duo?.unfolded == true ? 50 : stage.duo != nil ? 38 : stage.compact ? ProblemOfferLayout.padding : 52))
        .background {
            GlassShape(RoundedRectangle(cornerRadius: stage.px(34)), tint: colors.surface, role: .panel)
                .overlay(RoundedRectangle(cornerRadius: stage.px(34)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
        .onAppear { if !ProblemOffers.canReport { offers.focus.focus(ProblemOffers.dismissID) } }
    }

    /// Report this problem (A) and Dismiss (B).
    @ViewBuilder private var answerButtons: some View {
        if ProblemOffers.canReport {
            FocusItem(id: ProblemOffers.reportID, model: offers.focus, action: { onReport(.upload) }) { focused in
                PillButton(label: L("shell_problem_report"), icon: Symbols.reportIssue, primary: true, focused: focused, glyph: .south)
            }
        }
        FocusItem(id: ProblemOffers.dismissID, model: offers.focus, clickCue: .back, action: onDismiss) { focused in
            PillButton(label: L("shell_problem_dismiss"), icon: Symbols.close, focused: focused, glyph: .east)
        }
    }

    static func title(_ kind: ProblemKind) -> String {
        kind == .streamFailed ? L("shell_problem_title_stream") : L("shell_problem_title_generic")
    }

    /// The sentence under the title: what happened the last time (`problemSentence`).
    static func sentence(_ kind: ProblemKind) -> String {
        switch kind {
        case .crash: L("diag_problem_java_crash")
        case .nativeCrash: L("diag_problem_native_crash")
        case .hang: L("diag_problem_anr")
        case .uncleanExit: L("diag_problem_unclean_exit")
        case .streamFailed: L("diag_problem_stream_failed")
        }
    }

    /// The line with the facts (`problemSummary`): the kind and the technical subject (the exception, the signal, the system's
    /// description, the failed stream's title), the subject shown as it was reported.
    static func summary(_ problem: Problem) -> String {
        let subject = String(problem.subject.prefix(Problem.summaryMax))
        let blank = subject.trimmingCharacters(in: .whitespaces).isEmpty
        switch problem.kind {
        case .crash:
            if !problem.viaExitRecord { return subject }
            return blank ? L("diag_problem_summary_crash") : L("diag_problem_summary_crash_with", subject)
        case .nativeCrash:
            return blank ? L("diag_problem_summary_native_crash") : L("diag_problem_summary_native_crash_with", subject)
        case .hang:
            return blank ? L("diag_problem_summary_hang") : L("diag_problem_summary_hang_with", subject)
        case .uncleanExit:
            return L("diag_problem_summary_unclean_exit")
        case .streamFailed:
            return subject
        }
    }
}

/// The problem card's breathing gap (Android `PROBLEM_ROWS`, ui/ProblemOfferCard.kt): between the row of Report and Dismiss
/// and the Save to Downloads pill under it at rest (stage px); it opens beside the focused pill.
enum ProblemOfferLayout {
    static let rows = BreathingPair(before: FocusSpacing.pill, beforeSize: FocusSpacing.pillHeight, after: FocusSpacing.pill,
                                    afterSize: FocusSpacing.pillHeight, gap: 32)

    /// Between the parts of the card.
    static let gap = 22.0

    /// The card's padding on a compact stage (Android `OFFER_PADDING`, ProblemOfferCard.kt:155-159): a focused pill grows by up to
    /// 23 stage px (a wide one: 1.08 and its ring), and its edge keeps ``FocusSpacing/air`` from the card's (docs/DESIGN_SYSTEM.md
    /// L13). A regular stage keeps the card's 52.
    static let padding = 48.0

    /// The fade at the texts' cut edges while they scroll (Android `OFFER_FADE`).
    static let fade = 24.0
}
