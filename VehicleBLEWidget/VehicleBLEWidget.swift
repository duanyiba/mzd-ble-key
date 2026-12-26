import SwiftUI
import WidgetKit

private struct VehicleShortcutEntry: TimelineEntry {
    let date: Date
}

private struct VehicleShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> VehicleShortcutEntry {
        VehicleShortcutEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (VehicleShortcutEntry) -> Void) {
        completion(VehicleShortcutEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VehicleShortcutEntry>) -> Void) {
        // Static shortcuts do not read Bluetooth state, bindings or command results.
        completion(Timeline(entries: [VehicleShortcutEntry(date: Date())], policy: .never))
    }
}

private struct VehicleShortcutView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let entry: VehicleShortcutEntry

    private var isSmall: Bool { family == .systemSmall }
    private var isFullColor: Bool { renderingMode == .fullColor }
    private var buttonShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isSmall ? 10 : 18, style: .continuous)
    }
    private var symbolColor: Color {
        guard isFullColor else { return .primary }
        return colorScheme == .dark
            ? Color(red: 0.48, green: 0.88, blue: 0.94)
            : Color(red: 0.04, green: 0.39, blue: 0.47)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(for: .widget) {
                // WidgetKit replaces this removable background with its own glass
                // in Clear/Tinted mode. Keep custom color and translucency out of it.
                ZStack {
                    Color(uiColor: .secondarySystemGroupedBackground)
                    if isFullColor && !reduceTransparency {
                        LinearGradient(
                            colors: [Color.cyan.opacity(0.12), Color.teal.opacity(0.05), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: isSmall ? 5 : 10) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill")
                    .font(.system(size: isSmall ? 12 : 14, weight: .semibold))
                    .foregroundStyle(symbolColor)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Text("蓝牙车钥匙")
                    .font(isSmall ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            if family == .systemMedium {
                HStack(spacing: 8) {
                    ForEach(VehicleWidgetAction.allCases, id: \.self) { action in
                        shortcutButton(action)
                    }
                }
            } else {
                VStack(spacing: 5) {
                    ForEach(VehicleWidgetAction.allCases, id: \.self) { action in
                        shortcutButton(action)
                    }
                }
            }
            Text(isSmall ? "结果见 App 或通知" : "点按直接后台操作 · 结果见 App 或通知")
                .font(.caption2)
                .foregroundStyle(isFullColor && contrast != .increased ? .secondary : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func shortcutButton(_ action: VehicleWidgetAction) -> some View {
        Group {
            switch action {
            case .unlock:
                Button(intent: UnlockVehicleIntent()) { buttonLabel(action) }
            case .lock:
                Button(intent: LockVehicleIntent()) { buttonLabel(action) }
            case .trunk:
                Button(intent: ControlVehicleTrunkIntent()) { buttonLabel(action) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier("background-widget-" + action.rawValue)
        .accessibilityHint("请求一次后台车辆操作，不打开 App，也不会自动重发")
    }

    private func buttonLabel(_ action: VehicleWidgetAction) -> some View {
        buttonContent(action)
            .foregroundStyle(.primary)
            .background { buttonSurface }
            .contentShape(buttonShape)
    }

    @ViewBuilder
    private func buttonContent(_ action: VehicleWidgetAction) -> some View {
        if isSmall {
            HStack(spacing: 7) {
                actionSymbol(action, size: 14, slot: 18)
                Text(action.title).font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 29)
        } else {
            VStack(spacing: 7) {
                actionSymbol(action, size: 21, slot: 28)
                    .frame(height: 25)
                Text(action.title).font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 68)
        }
    }

    private func actionSymbol(_ action: VehicleWidgetAction, size: CGFloat, slot: CGFloat) -> some View {
        Image(systemName: action.systemImage)
            .font(.system(size: size, weight: .semibold))
            .frame(width: slot)
            .foregroundStyle(symbolColor)
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var buttonSurface: some View {
        if !isFullColor {
            // Clear/Tinted already has system glass. An unfilled outline avoids
            // stacking white translucent plates over the system's treatment.
            buttonShape.strokeBorder(.primary, lineWidth: contrast == .increased ? 1.5 : 0.75)
        } else if reduceTransparency || contrast == .increased {
            buttonShape
                .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                .overlay { buttonShape.strokeBorder(symbolColor, lineWidth: 1) }
        } else {
            // A light full-color surface remains predictable in WidgetKit's
            // archived rendering; the system owns the actual Liquid Glass layer.
            buttonShape
                .fill(Color(uiColor: .tertiarySystemGroupedBackground)
                    .opacity(colorScheme == .dark ? 0.64 : 0.72))
                .overlay {
                    buttonShape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(colorScheme == .dark ? 0.25 : 0.8),
                                     symbolColor.opacity(0.15)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                }
        }
    }
}

@main
struct VehicleBLEWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VehicleBLEShortcuts", provider: VehicleShortcutProvider()) { entry in
            VehicleShortcutView(entry: entry)
        }
        .configurationDisplayName("车辆后台操作")
        .description("点按开锁、上锁或后备箱，后台连接并执行一次；不打开 App，不再次确认。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
