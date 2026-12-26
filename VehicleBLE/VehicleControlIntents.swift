import Foundation
import AppIntents

@available(iOS 17.0, *)
struct UnlockVehicleIntent: AppIntent {
    static let title: LocalizedStringResource = "车辆开锁"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let message = try await VehicleWidgetIntentExecutor.perform(.unlock)
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct LockVehicleIntent: AppIntent {
    static let title: LocalizedStringResource = "车辆上锁"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let message = try await VehicleWidgetIntentExecutor.perform(.lock)
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct ControlVehicleTrunkIntent: AppIntent {
    static let title: LocalizedStringResource = "后备箱控制"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let message = try await VehicleWidgetIntentExecutor.perform(.trunk)
        return .result(value: message, dialog: "\(message)")
    }
}

#if !VEHICLEBLE_WIDGET_EXTENSION
// WidgetKit routes foreground-continuable intents into the containing app process.
// The conformance supports iOS 17–25; iOS 26 uses supportedModes above. No code
// calls continueInForeground/requestToContinueInForeground, so it never requests UI.
@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension UnlockVehicleIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension LockVehicleIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension ControlVehicleTrunkIntent: ForegroundContinuableIntent {}
#endif

@available(iOS 17.0, *)
private enum VehicleWidgetIntentExecutor {
    @MainActor
    static func perform(_ action: VehicleWidgetAction) async throws -> String {
#if VEHICLEBLE_WIDGET_EXTENSION
        // The extension has no BLE controller, bindings or Keychain access.
        // Fail closed if the system cannot route the intent to the app process.
        throw VehicleWidgetExecutionError.wrongProcess
#else
        let controller = BLEController.shared
        controller.prepareForBackgroundIntent()
        let feedback = BackgroundActionFeedbackStore.shared
        // An overlapping tap must not overwrite the result of the request in flight.
        guard let token = feedback.begin(action: action, transportBusy: controller.backgroundActionInProgress) else {
            throw VehicleWidgetExecutionError.busy
        }
        let result = await controller.performBackgroundAction(action: action, requestID: UUID(), timeout: 25)
        await feedback.record(action: action, result: result, token: token)
        switch result {
        case .acknowledged:
            return "\(action.title)：\(result.message)"
        default:
            // Stop a Shortcuts chain after failure or an uncertain physical outcome.
            throw VehicleWidgetExecutionError.actionFailed(result.message)
        }
#endif
    }
}

private enum VehicleWidgetExecutionError: LocalizedError {
    case wrongProcess
    case busy
    case actionFailed(String)

    var errorDescription: String? {
        switch self {
        case .wrongProcess:
            return "本次请求未进入车辆控制进程，未发送操作。请打开 App 检查安装与连接。"
        case .busy:
            return "本次未发送：已有后台请求正在处理。"
        case .actionFailed(let message):
            return message
        }
    }
}
