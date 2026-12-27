import SwiftUI

/// The shell's shared sizes for every shape (Android `ui/Compact.kt · Compact`), stage pixels.
enum Compact {
    /// The smallest touch / controller target.
    static let minTarget = 64.0
    /// The side margin of the status bar's and the covers' start: the bar's own 72, the same on every shape.
    static let side = 72.0
    /// The least margin of anything else from the edges of a compact stage; the display cutout comes on top.
    static let margin = 48.0
    /// The status bar's and the hint bar's heights before ``BarZoom`` zooms both.
    static let statusBar = 104.0
    static let hintBar = 92.0
    /// The gap between two pill buttons side by side at rest (24 elsewhere): room for touch on a small screen (Android
    /// `Compact.BUTTON_GAP`, lead 2026-12-15); a breathing ``FocusRow`` opens it beside the focused one.
    static let buttonGap = 44.0
}

/// What is above a screen's content: the status bar, or only the top edge (immersive pages: the intro, the tutorial, the
/// benchmark) (Android `ui/ContentArea.kt · ScreenHeader`).
enum ScreenHeader: Sendable { case statusBar, edge }

/// The tallest thing a screen's status bar can show, which sets how far its visible content reaches (L1; owner, 2026-12-19;
/// Android `ui/ContentArea.kt · BarReach`): ``inset`` is how far that thing stops above the bar's lower edge before ``BarZoom``.
/// Taken per screen from what its bar CAN show, never from what it shows this frame, so a pill or the back button coming and
/// going (a controller taken up or put down) never moves the content.
public enum BarReach: Sendable {
    /// The navigation, the connected PC's pill or a settings badge (and the start screen's mode pill).
    case pills
    /// At most the round back button, 68 centred in the bar (StatusBar.swift `TopBar` back; Android `StatusBarLayout.BACK_SIZE`).
    case back
    /// Only the brand and the status icons: the logo's 40 px ring centred in the bar, its moon 1 px past it (measured on the
    /// Odin, 2026-12-19).
    case brand

    var inset: Double {
        switch self {
        case .pills: ScreenInsets.statusBarInset
        case .back: (Compact.statusBar - 68) / 2
        case .brand: (Compact.statusBar - 40) / 2 - 1
        }
    }
}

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
    /// How far the status bar's visible content stops above the bar's lower edge (measured on the Odin, 2026-12-14: the mode
    /// pill's lowest pixel is 94 from the top in its ``Compact/statusBar``), before ``BarZoom`` zooms it.
    static let statusBarInset = 10.0
    /// How far a hint bar's visible content (the hint glyphs' tops) starts under the bar's upper edge (stage y 1006 on 1080,
    /// measured on the Odin), before ``BarZoom`` zooms it.
    static let hintBarInset = 18.0
    /// How far a page's own hint bar stands above the bottom edge (its padding), before ``BarZoom`` zooms it.
    static let pageHintLift = 24.0
    /// How far a quiet info pill in the bottom corner (the start screen's version) stands above the hint glyphs: with its height it stays
    /// within ``gapBottom``, so it never meets the content (Android `CORNER_PILL_LIFT`).
    static let cornerPillLift = 12.0

    /// The header's lower edge from the top of the stage: the cutout and the status bar zoomed by ``BarZoom``.
    static func header(_ header: ScreenHeader, safeTop: Double) -> Double {
        safeTop + (header == .statusBar ? Compact.statusBar * BarZoom.factor : 0)
    }

    /// The footer's upper edge from the bottom of the stage: the cutout and the hint bar (and a page bar's lift) zoomed by
    /// ``BarZoom``.
    static func footer(_ footer: ScreenFooter, safeBottom: Double) -> Double {
        let bar: Double = switch footer {
        case .hintBar: Compact.hintBar * BarZoom.factor
        case .pageHintBar: (pageHintLift + Compact.hintBar) * BarZoom.factor
        case .edge: 0
        }
        return safeBottom + bar
    }

    /// The lowest visible pixel of the header from the top of the stage: ``header(_:safeTop:)`` less the [bar]'s
    /// ``BarReach/inset``, zoomed.
    static func headerContent(_ header: ScreenHeader, safeTop: Double, bar: BarReach = .pills) -> Double {
        self.header(header, safeTop: safeTop) - (header == .statusBar ? bar.inset * BarZoom.factor : 0)
    }

    /// The highest visible pixel of the footer from the bottom of the stage: ``footer(_:safeBottom:)`` less the bar's
    /// ``hintBarInset``, zoomed.
    static func footerContent(_ footer: ScreenFooter, safeBottom: Double) -> Double {
        self.footer(footer, safeBottom: safeBottom) - (footer == .edge ? 0 : hintBarInset * BarZoom.factor)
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
    init(stageHeight: Double, safeTop: Double, safeBottom: Double,
         header: ScreenHeader, footer: ScreenFooter, reach: Double = 0, bar: BarReach = .pills) {
        top = ScreenInsets.headerContent(header, safeTop: safeTop, bar: bar) + ScreenInsets.gapTop + reach
        bottom = ScreenInsets.footerContent(footer, safeBottom: safeBottom) + ScreenInsets.gapBottom + reach
        self.stageHeight = stageHeight
    }
}

extension ContentArea {
    /// iPhone Duo's (``DuoInsets``).
    fileprivate init(top: Double, bottom: Double, stageHeight: Double) {
        self.top = top
        self.bottom = bottom
        self.stageHeight = stageHeight
    }
}

extension Stage {
    /// This stage's ``ContentArea`` under what this screen's status bar can show (``barReach``; Android `StageMetrics.contentArea`).
    func contentArea(_ header: ScreenHeader = .statusBar, _ footer: ScreenFooter = .hintBar, reach: Double = 0) -> ContentArea {
        if let duo {
            return ContentArea(top: (header == .edge ? ScreenInsets.gapTop : duo.top) + reach, bottom: safe.bottom + duo.bottom + reach, stageHeight: height)
        }
        return ContentArea(stageHeight: height, safeTop: safe.top, safeBottom: safe.bottom,
                    header: header, footer: footerless ? .edge : footer, reach: reach, bar: barReach)
    }
}

/// Gives a screen's stage the reach of its own status bar (Android Shell.kt `screenStage`), the same for as long as it is open.
struct ScreenBarReach: ViewModifier {
    let reach: BarReach
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        var screenStage = stage
        screenStage.barReach = reach
        return content.environment(\.stage, screenStage)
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
