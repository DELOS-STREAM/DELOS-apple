import DelosInput
import SwiftUI

/// What the page of a result says: a stream that failed or ended by itself, or a start that did not happen (`StreamResultLayer.kt · ResultPage`).
struct ResultPage: Equatable {
    let title: String
    let sentence: String
    var details: String?
    let retry: String
    var retryIcon = Symbols.refresh
    let back: String
    var backIcon = Symbols.library
    var face = Symbols.sentimentDissatisfied
    var faceSize = 220.0
}

enum ResultFocus {
    static let retry = "result-retry", back = "result-back"
}

/// The column of a result page, over the stream's result layer or on a screen of its own (`StreamResultLayer.kt · ResultColumn`).
struct ResultColumn: View {
    let page: ResultPage
    let focus: FocusModel
    let onRetry: @MainActor () -> Void
    let onBack: @MainActor () -> Void
    @State private var expanded = false
    @Environment(\.streamDuo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack {
            if let duo, let halves = duo.halves {
                // iPhone Duo bent: what happened on one side of the fold, what to do about it on the other (design system, D14)
                part(halves.first, header: .statusBar, footer: duo.clamshell ? .edge : .hintBar) { words }
                part(halves.second, header: duo.clamshell ? .edge : .statusBar, footer: .hintBar) { actions(apart: true) }
            } else {
                part(duo?.single, header: .statusBar, footer: .hintBar) {
                    words
                    actions(apart: false)
                }
            }
        }
    }

    /// A column in the middle of the content area of [rect], or of the screen: the shell's hint bar stays visible under the scrim
    /// (StreamResultLayer.kt, L1–L3, the buttons' rings counted). The actions and Details breathe apart around the focused one (Android
    /// StreamResultLayer.kt, "Breathing row").
    private func part(_ rect: CGRect?, header: ScreenHeader, footer: ScreenFooter, @ViewBuilder content: () -> some View) -> some View {
        FocusColumn(gap: StreamResultLayout.stackGap) { content() }
            .padding(.horizontal, stage.px(Compact.margin))
            .animation(.easeOut(duration: 0.25), value: expanded)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentAreaPadding(header, footer, reach: FocusSpacing.pillReach())
            .streamPart(rect, of: duo)
    }

    @ViewBuilder private var words: some View {
        ZStack {
            Circle().fill(colors.faceFill.color)
                .overlay(Circle().strokeBorder(colors.faceLine.color, lineWidth: stage.px(2)))
            SymbolView(symbol: page.face, size: page.faceSize * 128 / 220, color: colors.accentText, filled: true)
        }
        .frame(width: stage.px(page.faceSize), height: stage.px(page.faceSize))
        Text(page.title)
            .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 42 : 52)))
            .foregroundStyle(colors.text.color)
            .multilineTextAlignment(.center)
            .backdropInk()
            .padding(.top, stage.px(8))
        if !page.sentence.isEmpty {
            Text(page.sentence)
                .font(DelosFonts.figtree(stage.tpx(28)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .lineSpacing(stage.px(28) * 0.4)
                .frame(maxWidth: stage.px(1000))
        }
    }

    @ViewBuilder private var buttons: some View {
        FocusItem(id: ResultFocus.retry, model: focus, action: onRetry) { focused in
            PillButton(label: page.retry, icon: page.retryIcon, primary: true, focused: focused)
        }
        FocusItem(id: ResultFocus.back, model: focus, clickCue: .back, action: onBack) { focused in
            PillButton(label: page.back, icon: page.backIcon, focused: focused)
        }
    }

    /// [apart]: on a half of their own.
    @ViewBuilder private func actions(apart: Bool) -> some View {
        Group {
            if apart {
                // One under the other where a language's labels have no room side by side: nothing reaches into the fold
                ViewThatFits(in: .horizontal) {
                    FocusRow(gap: Compact.buttonGap) { buttons }
                    FocusColumn(gap: StreamResultLayout.stackGap) { buttons }
                }
            } else {
                FocusRow(gap: stage.compact ? Compact.buttonGap : 24) { buttons }
            }
        }
        .gapBefore(StreamResultLayout.stackGap + (apart ? 0 : 12))
        if let details = page.details, !details.isEmpty {
            FocusItem(id: "result-details", model: focus, action: { expanded.toggle() }) { focused in
                HStack(spacing: stage.px(8)) {
                    Text(L("stream_result_details"))
                        .font(DelosFonts.figtree(stage.tpx(22), .semibold))
                        .foregroundStyle(colors.text2.color)
                    SymbolView(symbol: expanded ? Symbols.expandLess : Symbols.expandMore, size: 26, color: colors.text2)
                }
                .padding(.horizontal, stage.px(26))
                .padding(.vertical, stage.px(12))
                .focusLook(focused, scale: 1.06, ring: 3, glowBlur: 0, glowY: 0)
            }
            .gapBefore(StreamResultLayout.details.gap)
            if expanded {
                ScrollView {
                    Text(details)
                        .font(DelosFonts.figtree(stage.tpx(22)))
                        .foregroundStyle(colors.text2.color)
                        .lineSpacing(stage.px(22) * 0.4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, stage.px(32))
                        .padding(.vertical, stage.px(22))
                }
                .frame(maxWidth: stage.px(1100), maxHeight: stage.px(stage.compact ? 200 : 280))
                .fixedSize(horizontal: false, vertical: true)
                .background(GlassShape(RoundedRectangle(cornerRadius: stage.px(28)), tint: colors.surface, role: .panel))
                .overlay(RoundedRectangle(cornerRadius: stage.px(28)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                .transition(.opacity)
            }
        }
    }
}

