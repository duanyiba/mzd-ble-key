import Foundation
import Combine
import UserNotifications

/// Permission is owned by iOS. The UI mirrors this state and opens system
/// settings when the permission can no longer be requested in the app.
enum BackgroundNotificationState: Equatable {
    case checking
    case notDetermined
    case denied
    case allowed
    case unavailable

    var actionTitle: String {
        switch self {
        case .checking: return "正在检查通知权限…"
        case .notDetermined: return "允许操作结果通知"
        case .denied: return "前往系统设置开启通知"
        case .allowed: return "管理系统通知设置"
        case .unavailable: return "重新检查通知状态"
        }
    }

    var opensSystemSettings: Bool {
        self == .denied || self == .allowed
    }
}

/// App-only feedback. Contains no binding, device identifier or raw Bluetooth payload.
@MainActor
final class BackgroundActionFeedbackStore: ObservableObject {
    static let shared = BackgroundActionFeedbackStore()

    @Published private(set) var lastResultText: String
    @Published private(set) var lastResultDate: Date?
    @Published private(set) var notificationState: BackgroundNotificationState = .checking
    @Published private(set) var notificationStatus = "正在检查通知权限…"
    @Published private(set) var requestingNotifications = false

    private let defaults: UserDefaults
    private let textKey = "widgetBackgroundAction.lastResultText"
    private let dateKey = "widgetBackgroundAction.lastResultDate"
    private let pendingKey = "widgetBackgroundAction.resultPending"
    private let actionKey = "widgetBackgroundAction.lastAction"
    private var activeRequestToken: UUID?

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastResultText = defaults.string(forKey: textKey) ?? "尚无小组件后台操作记录"
        lastResultDate = defaults.object(forKey: dateKey) as? Date
        if defaults.bool(forKey: pendingKey) {
            // Old versions saved direct action raw values. New aliases use
            // separate keys and are readable here without enabling any replay.
            let title = defaults.string(forKey: actionKey)
                .flatMap { VehicleActionRequest(persistenceKey: $0) }?.resultTitle(selectedAction: nil)
                ?? "车辆操作"
            lastResultText = "\(title)：上次请求结果未确认，请核对车辆实际状态。"
            defaults.set(lastResultText, forKey: textKey)
            defaults.set(false, forKey: pendingKey)
        }
    }

    /// Display-only crash recovery marker. Never a queue and never replayed on launch.
    func begin(request: VehicleActionRequest) -> UUID? {
        guard activeRequestToken == nil else { return nil }
        let token = UUID()
        activeRequestToken = token
        let date = Date()
        lastResultText = "\(request.resultTitle(selectedAction: nil))：正在处理，结果尚未确认。"
        lastResultDate = date
        defaults.set(lastResultText, forKey: textKey)
        defaults.set(date, forKey: dateKey)
        defaults.set(request.persistenceKey, forKey: actionKey)
        defaults.set(true, forKey: pendingKey)
        return token
    }

    func begin(action: VehicleWidgetAction) -> UUID? {
        begin(request: .direct(action))
    }

    func record(request: VehicleActionRequest, outcome: BackgroundActionOutcome, token: UUID) async {
        guard activeRequestToken == token else { return }
        activeRequestToken = nil
        let title = request.resultTitle(selectedAction: outcome.selectedAction)
        let text = "\(title)：\(outcome.result.message)"
        let date = Date()
        lastResultText = text
        lastResultDate = date
        defaults.set(text, forKey: textKey)
        defaults.set(date, forKey: dateKey)
        defaults.set(false, forKey: pendingKey)

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        updateNotificationStatus(settings.authorizationStatus)
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
        let content = UNMutableNotificationContent()
        content.title = "蓝牙车钥匙 · 操作结果"
        content.body = text
        content.sound = .default
        // No action buttons or URLs: a result notification cannot execute another command.
        let notification = UNNotificationRequest(identifier: "vehicle-action-" + UUID().uuidString,
                                                 content: content, trigger: nil)
        do {
            try await center.add(notification)
        } catch {
            notificationStatus = "通知暂未送达，可在这里查看最近结果"
        }
    }

    func record(action: VehicleWidgetAction, result: BackgroundActionResult, token: UUID) async {
        await record(request: .direct(action),
                     outcome: BackgroundActionOutcome(result: result, selectedAction: action),
                     token: token)
    }

    func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        updateNotificationStatus(settings.authorizationStatus)
    }

    /// If permission is still undetermined, asks iOS once. Once denied or
    /// granted, only the system can change it; the UI opens system settings.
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
            notificationState = .allowed
            notificationStatus = "已允许结果通知；是否显示还受系统通知设置、专注模式等影响"
        case .denied:
            notificationState = .denied
            notificationStatus = "系统通知已关闭；控车仍可用，可前往系统设置开启"
        case .notDetermined:
            notificationState = .notDetermined
            notificationStatus = "尚未允许通知；点按按钮后选择“允许”，结果也始终保存在本机"
        @unknown default:
            notificationState = .unavailable
            notificationStatus = "通知状态暂不可用；操作结果始终保存在本机"
        }
    }
}
