import DelosData
import SwiftUI

/// The rows of ``DeviceDetails`` in the benchmark result's glass table: icon and label in text2, the value beside them
/// (DeviceDetailsScreen.kt `DeviceDetailsTable`; prototype `f.html`, variant F2).
struct DeviceDetailsTable: View {
    let details: DeviceDetails
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The label column and the value column, as in the prototype; the values narrower on a compact stage.
    private static let labelColumn = 320.0, valueColumn = 620.0

    var body: some View {
        let rows = details.rows(.localized)
        let value = min(Self.valueColumn, stage.width - 2 * HomeCompact.side - 80 - Self.labelColumn)
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, entry in
                if index > 0 {
                    Rectangle().fill(colors.line.color).frame(width: stage.px(Self.labelColumn + value), height: stage.px(1))
                }
                HStack(spacing: 0) {
                    HStack(spacing: stage.px(14)) {
                        SymbolView(symbol: Self.icon(entry.row), size: 28, color: colors.accent2)
                        Text(L(Self.label(entry.row)))
                            .font(DelosFonts.figtree(stage.tpx(22), .semibold))
                            .foregroundStyle(colors.text2.color)
                            .lineLimit(1)
                    }
                    .frame(width: stage.px(Self.labelColumn), alignment: .leading)
                    Text(verbatim: entry.value)
                        .font(DelosFonts.figtree(stage.tpx(25), .medium))
                        .foregroundStyle(colors.text.color)
                        .lineLimit(2)
                        .frame(width: stage.px(value), alignment: .leading)
                }
                .padding(.vertical, stage.px(8))
                .frame(minHeight: stage.px(74))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, stage.px(40))
        .padding(.vertical, stage.px(8))
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }

    private static func label(_ row: DeviceDetails.Row) -> String {
        switch row {
        case .device: "device_details_device"
        case .platform: "device_details_platform"
        case .processor: "device_details_processor"
        case .graphicsChip: "device_details_graphics_chip"
        case .graphicsDriver: "device_details_graphics_driver"
        case .display: "device_details_display"
        case .memory: "device_details_memory"
        }
    }

    /// The prototype's icons: a device, a stack, a chip, an image, a terminal, a monitor and a database (DeviceDetailsScreen.kt `icon`).
    private static func icon(_ row: DeviceDetails.Row) -> String {
        switch row {
        case .device: Symbols.deviceModel
        case .platform: Symbols.upscalerMode
        case .processor: Symbols.memory
        case .graphicsChip: Symbols.image
        case .graphicsDriver: Symbols.terminal
        case .display: Symbols.monitor
        case .memory: Symbols.providerIgdb
        }
    }
}

/// The device page (owner, 2026-12-14, prototype F2; DeviceDetailsScreen.kt `DeviceDetailsPage`): `title`, `note`, the table of
/// `details` and OK, centred. The device benchmark's second slide and Settings → About → Device details show it alike; `first` is the
/// entrance index of the title.
struct DeviceDetailsPage: View {
    let title: String
    let note: String
    let details: DeviceDetails
    let focus: FocusModel
    let onOk: () -> Void
    var first = 0
    /// The heading, the table and OK spread over the whole height (the benchmark's device slide, as tall as its result slide).
    var fill = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    static let okID = "details-ok"
    /// The parts rise in one after another, 80 ms apart, like the benchmark result.
    private static let entranceStep = 80.0

    var body: some View {
        let step = Self.entranceStep
        VStack(spacing: 0) {
          VStack(spacing: 0) {
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(56)))
                .tracking(-stage.tpx(56) * 0.01)
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .staggerEntrance(index: first, base: 0, step: step)
            Text(note)
                .font(DelosFonts.figtree(stage.tpx(24)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(10))
                .staggerEntrance(index: first + 1, base: 0, step: step)
          }
            if fill { Spacer(minLength: 0) }
            DeviceDetailsTable(details: details)
                .padding(.top, stage.px(30))
                .staggerEntrance(index: first + 2, base: 0, step: step)
            if fill { Spacer(minLength: 0) }
            FocusItem(id: Self.okID, model: focus, action: onOk) { focused in
                PillButton(label: L("device_details_ok"), icon: Symbols.check, primary: true, focused: focused)
            }
            .padding(.top, stage.px(36))
            .popEntrance(index: first + 3, base: 0, step: step)
        }
        .frame(maxHeight: fill ? .infinity : nil)
    }
}

/// Settings → About → Device details (DeviceDetailsScreen.kt `DeviceDetailsScreen`): the device page alone; OK and B go back to its
/// row in Settings.
struct DeviceDetailsScreen: View {
    let focus: FocusModel
    let onOk: () -> Void
    @State private var details = DeviceDetails.read()
    @Environment(\.stage) private var stage

    var body: some View {
        DeviceDetailsPage(title: L("device_details_title"), note: L("device_details_note"), details: details, focus: focus, onOk: onOk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Centred in the content area (L1–L3), the OK button's focus ring counted (DeviceDetailsScreen.kt)
            .contentAreaPadding(reach: FocusSpacing.pillReach())
            .entranceScope()
            .onAppear { focus.focus(AnyHashable(DeviceDetailsPage.okID)) }
    }
}
