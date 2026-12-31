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
    let entry: VehicleShortcutEntry

    var body: some View {
        content
            .containerBackground(for: .widget) { Color(uiColor: .secondarySystemGroupedBackground) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 12) {
            Label("蓝牙车钥匙", systemImage: "key.fill")
                .font(family == .systemSmall ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(.primary)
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
            Text(family == .systemSmall ? "结果见 App 或通知" : "点按直接后台操作 · 结果见 App 或通知")
                .font(.caption2)
                .foregroundStyle(.secondary)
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

    @ViewBuilder
    private func buttonLabel(_ action: VehicleWidgetAction) -> some View {
        if family == .systemSmall {
            HStack(spacing: 7) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 20)
                Text(action.title).font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 29)
            .foregroundStyle(.teal)
            .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(spacing: 8) {
                Image(systemName: action.systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                Text(action.title).font(.caption.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .foregroundStyle(.teal)
            .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct VehicleLockScreenEntry: TimelineEntry {
    let date: Date
}

private struct VehicleLockScreenProvider: TimelineProvider {
    func placeholder(in context: Context) -> VehicleLockScreenEntry {
        VehicleLockScreenEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (VehicleLockScreenEntry) -> Void) {
        completion(VehicleLockScreenEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VehicleLockScreenEntry>) -> Void) {
        // Static actions do not read Bluetooth state, bindings or command results.
        completion(Timeline(entries: [VehicleLockScreenEntry(date: Date())], policy: .never))
    }
}

private struct VehicleLockScreenToggleView: View {
    let entry: VehicleLockScreenEntry

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: ToggleVehicleLockIntent()) {
                toggleLabel("切换上锁", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lock-screen-widget-toggle-lock")
            .accessibilityLabel("切换上锁")
            .accessibilityHint("按 15 秒内的车辆状态报告请求开锁或上锁；状态未确认时不发送")

            Button(intent: ToggleVehicleTrunkIntent()) {
                toggleLabel("切换后备箱", systemImage: "car.fill")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lock-screen-widget-toggle-trunk")
            .accessibilityLabel("切换后备箱")
            .accessibilityHint("发送一次后备箱切换控制指令；实际开合由车辆当前状态决定")
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private func toggleLabel(_ title: String, systemImage: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(height: 20)
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct VehicleLockScreenDoorLockView: View {
    let entry: VehicleLockScreenEntry

    var body: some View {
        ZStack {
            // AccessoryWidgetBackground must sit in the ZStack behind the glyph.
            // Passing it only to containerBackground leaves the glyph without the
            // standard circular Lock Screen backing on affected iOS versions.
            AccessoryWidgetBackground()
            Circle()
                .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1)
            Button(intent: ToggleVehicleLockIntent()) {
                Image(systemName: "car.side.front.open.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lock-screen-widget-single-lock")
            .accessibilityLabel("门锁")
            .accessibilityHint("按 15 秒内的车辆状态报告请求开锁或上锁；状态未确认时不发送")
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

private struct VehicleLockScreenTailgateView: View {
    let entry: VehicleLockScreenEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1)
            Button(intent: ToggleVehicleTrunkIntent()) {
                Image(systemName: "car.side.rear.open.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lock-screen-widget-single-trunk")
            .accessibilityLabel("尾门")
            .accessibilityHint("发送一次后备箱切换控制指令；实际开合由车辆当前状态决定")
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

@main
struct VehicleBLEWidgets: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        VehicleBLEWidget()
        VehicleLockScreenToggleWidget()
        VehicleLockScreenDoorLockWidget()
        VehicleLockScreenTailgateWidget()
        if #available(iOS 18.0, *) {
            VehicleLockToggleControl()
            VehicleTrunkToggleControl()
        }
    }
}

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

struct VehicleLockScreenToggleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VehicleBLELockScreenToggles", provider: VehicleLockScreenProvider()) { entry in
            VehicleLockScreenToggleView(entry: entry)
        }
        .configurationDisplayName("车辆锁屏操作")
        .description("在锁屏直接点按“切换上锁”或“切换后备箱”，后台连接并执行一次；不显示实时状态。")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct VehicleLockScreenDoorLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VehicleBLELockScreenLock", provider: VehicleLockScreenProvider()) { entry in
            VehicleLockScreenDoorLockView(entry: entry)
        }
        .configurationDisplayName("门锁")
        .description("在锁屏点按单个门锁图标切换上锁；按 15 秒内的车辆状态报告选择方向，不显示实时状态。")
        .supportedFamilies([.accessoryCircular])
    }
}

struct VehicleLockScreenTailgateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VehicleBLELockScreenTrunk", provider: VehicleLockScreenProvider()) { entry in
            VehicleLockScreenTailgateView(entry: entry)
        }
        .configurationDisplayName("尾门")
        .description("在锁屏点按单个尾门图标切换后备箱；发送一次后备箱切换指令，不显示实时状态。")
        .supportedFamilies([.accessoryCircular])
    }
}

// Lock-screen controls are action buttons, not live state indicators. The lock
// control consults a fresh reported status at execution time; the trunk control
// sends the original single control command without guessing a physical state.
@available(iOS 18.0, *)
private struct VehicleLockToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "VehicleBLEToggleLockControl") {
            ControlWidgetButton(action: ToggleVehicleLockIntent()) {
                Label("切换上锁", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("切换上锁")
        .description("按 15 秒内的车辆锁状态报告请求开锁或上锁；状态未确认时不发送。")
    }
}

@available(iOS 18.0, *)
private struct VehicleTrunkToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "VehicleBLEToggleTrunkControl") {
            ControlWidgetButton(action: ToggleVehicleTrunkIntent()) {
                Label("切换后备箱", systemImage: "car.fill")
            }
        }
        .displayName("切换后备箱")
        .description("发送一次后备箱切换控制指令；方向由车辆当前状态决定，电动尾门才可自动关闭。")
    }
}
