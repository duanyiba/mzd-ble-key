import Foundation
import Combine
import UserNotifications

/// App-only feedback. Contains no binding, device identifier or raw Bluetooth payload.
@MainActor
final class BackgroundActionFeedbackStore: ObservableObject {
    static let shared = BackgroundActionFeedbackStore()

    @Published private(set) var lastResultText: String
    @Published private(set) var lastResultDate: Date?
    @Published private(set) var notificationStatus = "可选择接收小组件操作结果通知"
    @Published private(set) var requestingNotifications = false

    private let defaults: UserDefaults
    private let textKey = "widgetBackgroundAction.lastResultText"
    private let dateKey = "widgetBackgroundAction.lastResultDate"
    private let pendingKey = "widgetBackgroundAction.resultPending"
    private let actionKey = "widgetBackgroundAction.lastAction"
    private var activeRequestToken: UUID?
    private var activeRequestStartedAt: TimeInterval?

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastResultText = defaults.string(forKey: textKey) ?? "尚无小组件后台操作记录"
        lastResultDate = defaults.object(forKey: dateKey) as? Date
        if defaults.bool(forKey: pendingKey) {
            let title = defaults.string(forKey: actionKey)
                .flatMap(VehicleWidgetAction.init(rawValue:))?.title ?? "车辆操作"
            lastResultText = "\(title)：上次请求结果未确认，请核对车辆实际状态。"
            defaults.set(lastResultText, forKey: textKey)
            defaults.set(false, forKey: pendingKey)
        }
    }

    /// Display-only crash recovery marker. Never a queue and never replayed on launch.
    func begin(action: VehicleWidgetAction, transportBusy: Bool) -> UUID? {
        guard !transportBusy else { return nil }
        let now = VehicleElapsedClock.now
        if activeRequestToken != nil {
            // The transport already checked its deadline. Its expired continuation
            // may still be waiting for a turn on MainActor to publish the result.
            guard let start = activeRequestStartedAt,
                  now - start >= BackgroundVehicleActionPolicy.maximumDuration else { return nil }
        }
        let token = UUID()
        activeRequestToken = token
        activeRequestStartedAt = now
        let date = Date()
        lastResultText = "\(action.title)：正在处理，结果尚未确认。"
        lastResultDate = date
        defaults.set(lastResultText, forKey: textKey)
        defaults.set(date, forKey: dateKey)
        defaults.set(action.rawValue, forKey: actionKey)
        defaults.set(true, forKey: pendingKey)
        return token
    }

    func record(action: VehicleWidgetAction, result: BackgroundActionResult, token: UUID) async {
        guard activeRequestToken == token else { return }
        activeRequestToken = nil
        activeRequestStartedAt = nil
        let text = "\(action.title)：\(result.message)"
        let date = Date()
        lastResultText = text
        lastResultDate = date
        defaults.set(text, forKey: textKey)
        defaults.set(date, forKey: dateKey)
        defaults.set(false, forKey: pendingKey)

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
        let content = UNMutableNotificationContent()
        content.title = "蓝牙车钥匙 · 操作结果"
        content.body = text
        content.sound = .default
        // No action buttons or URLs: a result notification cannot execute another command.
        let request = UNNotificationRequest(identifier: "vehicle-action-" + UUID().uuidString,
                                            content: content, trigger: nil)
        do {
            try await center.add(request)
        } catch {
            notificationStatus = "通知未能送达，可在这里查看最近结果"
        }
    }

    func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        updateNotificationStatus(settings.authorizationStatus)
    }

    /// Called only by the explicit permission button in the foreground settings screen.
    func requestNotifications() async {
        guard !requestingNotifications else { return }
        requestingNotifications = true
        defer { requestingNotifications = false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else {
            updateNotificationStatus(settings.authorizationStatus)
            return
        }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
            await refreshNotificationStatus()
        } catch {
            notificationStatus = "暂时无法申请通知权限，操作结果仍保存在本机"
        }
    }

    private func updateNotificationStatus(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral:
            notificationStatus = "已允许结果通知；是否显示仍受系统通知设置影响"
        case .denied:
            notificationStatus = "通知已关闭，可在系统设置中开启；不影响控车"
        case .notDetermined:
            notificationStatus = "尚未允许通知；操作结果仍保存在本机"
        @unknown default:
            notificationStatus = "通知状态暂不可用；操作结果仍保存在本机"
        }
    }
}
