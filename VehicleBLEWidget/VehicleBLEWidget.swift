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
        if #available(iOS 17.0, *) {
            content
                .containerBackground(for: .widget) { Color(uiColor: .secondarySystemGroupedBackground) }
        } else {
            content
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("蓝牙车钥匙", systemImage: "key.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            if family == .systemMedium {
                HStack(spacing: 8) {
                    ForEach(VehicleWidgetAction.allCases, id: \.self) { action in
                        Link(destination: VehicleWidgetRoute.action(action).url) {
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
            } else {
                Spacer(minLength: 0)
                Image(systemName: "car.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("打开快捷操作").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            Text("打开 App，连接后确认")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .widgetURL(VehicleWidgetRoute.panel.url)
    }
}

@main
struct VehicleBLEWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VehicleBLEShortcuts", provider: VehicleShortcutProvider()) { entry in
            VehicleShortcutView(entry: entry)
        }
        .configurationDisplayName("车辆快捷操作")
        .description("打开 App 后，连接车辆并确认开锁、上锁或后备箱操作。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
