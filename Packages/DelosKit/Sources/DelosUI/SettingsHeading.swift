import SwiftUI

/// A heading of a settings list: its name and its section's icon.
struct RowHeading: Equatable {
    let label: String
    let icon: String

    /// The heading over [row]; nil: it stands under none.
    static func of(_ row: SettingRow) -> RowHeading? {
        row.section.isEmpty ? nil : RowHeading(label: row.section, icon: SettingsSections.icon(row.section))
    }
}

/// The heading's measures, stage px (`HeadingLayout` of SettingsHeading.kt; owner, 2026-12-30, prototype `build/nadpisy-2`, 9).
enum HeadingLayout {
    static let line = 46.0
    /// Over a heading that is not the list's first, and under every one, besides the list's gap.
    static let above = 34.0, below = 6.0
    static let side = 10.0, text = 28.0, icon = 34.0, iconGap = 16.0
    /// Between the name and the rules; the rules' thickness; what a long name leaves each of them.
    static let ruleGap = 28.0, rule = 2.0, ruleLeast = 24.0
    /// The name's strength while its section is not live.
    static let quiet = 0.78
    static let light = 0.35
}

/// The heading of a section in a settings list, every list of the family (`SettingsHeading.kt`): the section's icon and name in the middle of the row,
/// between two rules that fade out towards the sides. The section with the focus ([live] for the focused element) lights up in the platform's colour, its
/// rules from the name outwards; at once where focus borders stand still (``EnvironmentValues/focusWaves``: Apple TV, reduced motion, Low Power Mode).
/// [first]: the list's first heading has no room over it.
struct SettingsHeading: View {
    let heading: RowHeading
    let first: Bool
    let focus: FocusModel
    let live: (AnyHashable?) -> Bool
    @State private var lit = false
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.focusWaves) private var waves
    @Environment(\.displayScale) private var pixels

    /// Unfolded, iPhone Duo's label keeps the focus air from the rings of the rows over and under it.
    private var air: Double { duo?.unfolded == true ? DuoSettings.labelAir(stage) : 0 }

    var body: some View {
        HStack(spacing: stage.px(HeadingLayout.ruleGap)) {
            rule(atStart: true)
            HStack(spacing: stage.px(HeadingLayout.iconGap)) {
                ZStack {
                    SymbolView(symbol: heading.icon, size: HeadingLayout.icon, color: colors.text2).opacity(lit ? 0 : 1)
                    SymbolView(symbol: heading.icon, size: HeadingLayout.icon, color: colors.accentText, filled: true).opacity(lit ? 1 : 0)
                }
                .duoTravel("section-icon-\(heading.label)")
                Text(heading.label)
                    .font(DelosFonts.unbounded(stage.tpx(HeadingLayout.text)))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .opacity(lit ? 1 : HeadingLayout.quiet)
                    .duoTravel("section-\(heading.label)")
            }
            .layoutPriority(1)
            rule(atStart: false)
        }
        .frame(height: stage.px(HeadingLayout.line))
        .animation(waves == nil ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: HeadingLayout.light), value: lit)
        .padding(.horizontal, stage.px(HeadingLayout.side))
        .padding(.top, stage.px(first ? 0 : HeadingLayout.above + air))
        .padding(.bottom, stage.px(HeadingLayout.below + air))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heading.label)
        .accessibilityAddTraits(.isHeader)
        // A heading in a list's faded edge dissolves with the rows (``EdgeDissolve``)
        .edgeDissolveItem()
        // The heading alone hears the focus: a step inside its section draws nothing here again
        .onAppear { lit = live(focus.focused) }
        .onFocusChange(focus) { now in if live(now) != lit { lit.toggle() } }
    }

    /// A rule beside the name, strongest at the name; each stretch is drawn once, the quiet one where the light has not come yet.
    private func rule(atStart: Bool) -> some View {
        func fading(_ color: RGBA) -> LinearGradient {
            LinearGradient(colors: [color.opacity(0).color, color.color], startPoint: atStart ? .leading : .trailing, endPoint: atStart ? .trailing : .leading)
        }
        return DuoSurface {
            ZStack {
                HeadingRule(light: lit ? 1 : 0, alight: false, atStart: atStart, thick: stage.px(HeadingLayout.rule), pixels: max(pixels, 1)).fill(fading(colors.text3.opacity(0.6)))
                HeadingRule(light: lit ? 1 : 0, alight: true, atStart: atStart, thick: stage.px(HeadingLayout.rule), pixels: max(pixels, 1)).fill(fading(colors.accent))
            }
        }
        .duoTravel("section-rule-\(atStart)-\(heading.label)")
        .frame(minWidth: stage.px(HeadingLayout.ruleLeast), maxWidth: .infinity)
    }
}

/// The part of a rule the light has come to ([alight]) or not, [light] from the name outwards; on whole pixels, so that both rules look the same on every
/// screen.
struct HeadingRule: Shape {
    var light: Double
    let alight: Bool
    /// The rule stands before the name: its light comes from the trailing end.
    let atStart: Bool
    let thick: CGFloat
    /// The screen's pixels in a point.
    let pixels: CGFloat

    var animatableData: Double {
        get { light }
        set { light = newValue }
    }

    func path(in rect: CGRect) -> Path { Self.path(in: rect, light: light, alight: alight, atStart: atStart, thick: thick, pixels: pixels) }

    nonisolated static func path(in rect: CGRect, light: Double, alight: Bool, atStart: Bool, thick: CGFloat, pixels: CGFloat) -> Path {
        let high = max((thick * pixels).rounded(), 1) / pixels, top = ((rect.height - high) / 2 * pixels).rounded() / pixels
        let on = rect.width * min(max(light, 0), 1), width = alight ? on : rect.width - on
        guard width > 0 else { return Path() }
        // Lit: at the name's end; quiet: at the far one
        let x = alight == atStart ? rect.width - width : 0
        return Path(CGRect(x: rect.minX + x, y: rect.minY + top, width: width, height: high))
    }
}
