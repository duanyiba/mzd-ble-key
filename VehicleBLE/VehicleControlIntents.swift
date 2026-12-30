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
        let message = try await VehicleWidgetIntentExecutor.perform(.direct(.unlock))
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
        let message = try await VehicleWidgetIntentExecutor.perform(.direct(.lock))
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct ToggleVehicleLockIntent: AppIntent {
    static let title: LocalizedStringResource = "切换上锁"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // The background policy chooses from a fresh vehicle report. If the
        // report is missing or stale, it reports not sent instead of guessing.
        let message = try await VehicleWidgetIntentExecutor.perform(.toggleLock)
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
        let message = try await VehicleWidgetIntentExecutor.perform(.direct(.trunk))
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct OpenVehicleTrunkIntent: AppIntent {
    static let title: LocalizedStringResource = "打开后备箱"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // This is a convenience label for the single trunk control command,
        // not a claim that the protocol has an independent physical open opcode.
        let message = try await VehicleWidgetIntentExecutor.perform(.trunkControl(.open))
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct CloseVehicleTrunkIntent: AppIntent {
    static let title: LocalizedStringResource = "关闭后备箱"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Closing depends on the vehicle having an electric tailgate. The byte
        // sequence and ACK are the same as the other two trunk requests.
        let message = try await VehicleWidgetIntentExecutor.perform(.trunkControl(.close))
        return .result(value: message, dialog: "\(message)")
    }
}

@available(iOS 17.0, *)
struct ToggleVehicleTrunkIntent: AppIntent {
    static let title: LocalizedStringResource = "切换后备箱"
    static let isDiscoverable = true
    static let openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // One shortcut can issue the generic control repeatedly. Direction is
        // decided by the vehicle's current tailgate, not by a phone-side state.
        let message = try await VehicleWidgetIntentExecutor.perform(.trunkControl(.toggle))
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
extension ToggleVehicleLockIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension ControlVehicleTrunkIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension OpenVehicleTrunkIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension CloseVehicleTrunkIntent: ForegroundContinuableIntent {}

@available(iOS 17.0, *)
@available(iOSApplicationExtension, unavailable)
extension ToggleVehicleTrunkIntent: ForegroundContinuableIntent {}
#endif

@available(iOS 17.0, *)
private enum VehicleWidgetIntentExecutor {
    @MainActor
    static func perform(_ request: VehicleActionRequest) async throws -> String {
#if VEHICLEBLE_WIDGET_EXTENSION
        // The extension has no BLE controller, bindings or Keychain access.
        // Fail closed if the system cannot route the intent to the app process.
        throw VehicleWidgetExecutionError.wrongProcess
#else
        let feedback = BackgroundActionFeedbackStore.shared
        // An overlapping tap must not overwrite the result of the request in flight.
        guard let token = feedback.begin(request: request) else {
            throw VehicleWidgetExecutionError.busy
        }
        let outcome = await BLEController.shared.performBackgroundAction(
            request, requestID: UUID(), timeout: 25
        )
        await feedback.record(request: request, outcome: outcome, token: token)
        let text = "\(request.resultTitle(selectedAction: outcome.selectedAction))：\(outcome.result.message)"
        switch outcome.result {
        case .acknowledged:
            return text
        default:
            // Stop a Shortcuts chain after failure or an uncertain physical outcome.
            throw VehicleWidgetExecutionError.actionFailed(text)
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
