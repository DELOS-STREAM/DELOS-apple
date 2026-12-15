import SwiftUI

/// The shell's shared sizes for every shape (Android `ui/Compact.kt · Compact`), stage pixels.
enum Compact {
    /// The smallest touch / controller target.
    static let minTarget = 64.0
    /// The side margin of the status bar's and the covers' start: the bar's own 72, the same on every shape.
    static let side = 72.0
    /// The least margin of anything else from the edges of a compact stage; the display cutout comes on top.
    static let margin = 48.0
    /// The status bar's and the hint bar's heights at interface scale 1 (the scale zooms both).
    static let statusBar = 104.0
    static let hintBar = 92.0
    /// The gap between two pill buttons side by side at rest (24 elsewhere): room for touch on a small screen (Android
    /// `Compact.BUTTON_GAP`, lead 2026-12-15); a breathing ``FocusRow`` opens it beside the focused one.
    static let buttonGap = 44.0
}

/// What is above a screen's content: the status bar, or only the top edge (immersive pages: the intro, the tutorial, the
/// benchmark) (Android `ui/ContentArea.kt · ScreenHeader`).
enum ScreenHeader: Sendable { case statusBar, edge }

/// What is below a screen's content: the shell's hint bar, a page's own hint bar lifted ``ScreenInsets/pageHintLift`` (the
/// tutorial, the benchmark), or only the bottom edge (Android `ui/ContentArea.kt · ScreenFooter`).
enum ScreenFooter: Sendable { case hintBar, pageHintBar, edge }

/// The content area's insets (docs/DESIGN_SYSTEM.md of DELOS for Android, "Content area and responsive layout", rules L1–L3;
/// Android `ui/ContentArea.kt · ScreenInsets`), stage pixels.
enum ScreenInsets {
    /// The clear space between the header's visible content (the status bar's pills and icons, or the top edge) and the content
    /// (L1; owner, 2026-12-14: the original start screen's heading stands 64 under the mode pill).
    static let gapTop = 64.0
    /// The clear space between the content and the footer's visible content (the hint glyphs, or the bottom edge).
    static let gapBottom = 56.0
    /// How far the status bar's visible content stops above the bar's lower edge at interface scale 1 (measured on the Odin,
    /// 2026-12-14: the mode pill's lowest pixel is 94 from the top in its ``Compact/statusBar``).
    static let statusBarInset = 10.0
    /// How far a hint bar's visible content (the hint glyphs' tops) starts under the bar's upper edge at interface scale 1 (stage y
    /// 1006 on 1080, measured on the Odin).
    static let hintBarInset = 18.0
    /// How far a page's own hint bar stands above the bottom edge (its padding), before the interface scale zooms it.
    static let pageHintLift = 24.0

    /// The header's lower edge from the top of the stage: the cutout, and the status bar zoomed by [textScale].
    static func header(_ header: ScreenHeader, textScale: Double, safeTop: Double) -> Double {
        safeTop + (header == .statusBar ? Compact.statusBar * textScale : 0)
    }

    /// The footer's upper edge from the bottom of the stage: the cutout, and the hint bar (and a page bar's lift) zoomed by [textScale].
    static func footer(_ footer: ScreenFooter, textScale: Double, safeBottom: Double) -> Double {
        let bar: Double = switch footer {
        case .hintBar: Compact.hintBar * textScale
        case .pageHintBar: (pageHintLift + Compact.hintBar) * textScale
        case .edge: 0
        }
        return safeBottom + bar
    }

    /// The lowest visible pixel of the header from the top of the stage: ``header(_:textScale:safeTop:)`` less the bar's
    /// ``statusBarInset``, zoomed by [textScale].
    static func headerContent(_ header: ScreenHeader, textScale: Double, safeTop: Double) -> Double {
        self.header(header, textScale: textScale, safeTop: safeTop) - (header == .statusBar ? statusBarInset * textScale : 0)
    }

    /// The highest visible pixel of the footer from the bottom of the stage: ``footer(_:textScale:safeBottom:)`` less the bar's
    /// ``hintBarInset``, zoomed by [textScale].
    static func footerContent(_ footer: ScreenFooter, textScale: Double, safeBottom: Double) -> Double {
        self.footer(footer, textScale: textScale, safeBottom: safeBottom) - (footer == .edge ? 0 : hintBarInset * textScale)
    }
}

/// Where content may go, as distances from the stage's top and bottom edges (stage px), for a block whose focused element reaches
/// `reach` past its edge: ``top`` and ``bottom`` already hold the header's or footer's visible content, the cutout, the rule's gap
/// and that reach (Android `ui/ContentArea.kt · ContentArea`).
struct ContentArea: Equatable, Sendable {
    var top: Double
    var bottom: Double
    var stageHeight: Double

    /// The height left for content.
    var height: Double { max(stageHeight - top - bottom, 0) }

    /// Whether a block [blockHeight] high fits with full gaps (L4): otherwise the screen switches to another layout variant (L6).
    func fits(_ blockHeight: Double) -> Bool { blockHeight <= height }

    /// The ``ContentArea`` of a stage [stageHeight] high with [header] and [footer], for content whose focused element reaches
    /// [reach] (Android `contentArea`).
    init(stageHeight: Double, textScale: Double, safeTop: Double, safeBottom: Double,
         header: ScreenHeader, footer: ScreenFooter, reach: Double = 0) {
        top = ScreenInsets.headerContent(header, textScale: textScale, safeTop: safeTop) + ScreenInsets.gapTop + reach
        bottom = ScreenInsets.footerContent(footer, textScale: textScale, safeBottom: safeBottom) + ScreenInsets.gapBottom + reach
        self.stageHeight = stageHeight
    }
}

extension Stage {
    /// This stage's ``ContentArea`` (Android `StageMetrics.contentArea`).
    func contentArea(_ header: ScreenHeader = .statusBar, _ footer: ScreenFooter = .hintBar, reach: Double = 0) -> ContentArea {
        ContentArea(stageHeight: height, textScale: textScale, safeTop: safe.top, safeBottom: safe.bottom,
                    header: header, footer: footer, reach: reach)
    }
}

extension View {
    /// Pads a full-size host to this stage's content area: its top and bottom limits for content whose focused element reaches
    /// [reach] (a centred column, card or dialog between the status bar and the hint bar; Android `Modifier.contentAreaPadding`).
    func contentAreaPadding(_ header: ScreenHeader = .statusBar, _ footer: ScreenFooter = .hintBar, reach: Double = 0) -> some View {
        modifier(ContentAreaPadding(header: header, footer: footer, reach: reach))
    }
}

private struct ContentAreaPadding: ViewModifier {
    let header: ScreenHeader
    let footer: ScreenFooter
    let reach: Double
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let area = stage.contentArea(header, footer, reach: reach)
        content.padding(.top, stage.px(area.top)).padding(.bottom, stage.px(area.bottom))
    }
}
