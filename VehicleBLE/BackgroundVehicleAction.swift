import Foundation

/// The toggle uses only the original app's low four status bits as a *reported*
/// lock state. They are not an independent measurement of the physical locks.
/// A missing, unmeasurable or 15-second-or-older report cannot choose a direction.
enum VehicleLockToggleResolver {
    static let maximumReportAge: TimeInterval = 15

    static func action(statusWord: UInt32?, age: TimeInterval?) -> VehicleWidgetAction? {
        guard let statusWord = statusWord, let age = age,
              age.isFinite, age >= 0, age < maximumReportAge else { return nil }
        // Low nibble zero: the report used by the original start gate says locked,
        // so toggle by unlocking. Any nonzero low nibble says not locked, so lock.
        return statusWord & 0x0f == 0 ? .unlock : .lock
    }
}

/// `selectedAction` is nil for a toggle that stopped before choosing a direction.
struct BackgroundActionOutcome: Equatable {
    let result: BackgroundActionResult
    let selectedAction: VehicleWidgetAction?
}

/// A protocol response is not proof that the physical vehicle action completed.
enum BackgroundActionResult: Equatable {
    case acknowledged
    case notSent(String)
    case outcomeUnknown(String)
    case busy
    case cancelled

    var message: String {
        switch self {
        case .acknowledged:
            return "已收到车辆应答，请核对车辆实际动作。"
        case .notSent(let reason):
            return "未发送：\(reason)"
        case .outcomeUnknown(let reason):
            return "操作结果未确认：\(reason) 请核对车辆实际动作。"
        case .busy:
            return "车辆操作正在处理或刚刚提交，请稍后再试；本次未发送。"
        case .cancelled:
            return "请求已取消，未发送车辆指令。"
        }
    }
}

/// Admission remains throttled after a quick response or an unknown outcome.
/// Call didSubmit only at the real vehicle-command write boundary, never for
/// handshake writes, an unsent rejection, or a UI tap that did not submit.
struct BackgroundActionAdmissionGate {
    static let minimumSubmissionInterval: TimeInterval = 2
    private var lastSubmission: TimeInterval?
    private var invalidSubmissionClock = false

    init() {}

    func canAdmit(now: TimeInterval) -> Bool {
        guard !invalidSubmissionClock, now.isFinite, now >= 0 else { return false }
        guard let lastSubmission = lastSubmission else { return true }
        return now >= lastSubmission && now - lastSubmission >= Self.minimumSubmissionInterval
    }

    mutating func didSubmit(now: TimeInterval) {
        guard now.isFinite, now >= 0 else {
            invalidSubmissionClock = true
            return
        }
        if let lastSubmission = lastSubmission, now < lastSubmission {
            invalidSubmissionClock = true
            return
        }
        lastSubmission = now
    }
}

/// The controller owns one instance per accepted request. All `now` values must
/// use the same monotonic clock (ProcessInfo.processInfo.systemUptime), not Date.
/// This policy authorizes at most one connection preparation and one command
/// submission. It performs no Bluetooth, Keychain or vehicle operation itself.
struct BackgroundVehicleActionPolicy {
    static let maximumDuration: TimeInterval = 25

    let requestID: UUID
    let token: UUID
    let requestedAction: VehicleActionRequest
    let bindingID: UInt64
    let deadline: TimeInterval
    private let startedAt: TimeInterval
    private let hasValidTiming: Bool
    private(set) var connectionAttemptStarted = false
    private(set) var commandSubmitted = false
    private(set) var resolvedAction: VehicleWidgetAction?
    private(set) var result: BackgroundActionResult?

    /// The one action permitted to be sent, or nil while a toggle is unresolved.
    var action: VehicleWidgetAction? {
        switch requestedAction {
        case .direct(let action): return action
        case .toggleLock: return resolvedAction
        case .trunkControl: return .trunk
        }
    }

    var isToggleLockRequest: Bool { requestedAction == .toggleLock }

    init(requestID: UUID, action: VehicleWidgetAction, bindingID: UInt64,
         now: TimeInterval, timeout: TimeInterval = 25) {
        self.init(requestID: requestID, requestedAction: .direct(action), bindingID: bindingID,
                  now: now, timeout: timeout)
    }

    /// A toggle request has no command action until `resolveLockToggle` accepts
    /// one fresh status report. Merely creating or connecting cannot select a direction.
    init(requestID: UUID, bindingID: UInt64, now: TimeInterval, timeout: TimeInterval = 25) {
        self.init(requestID: requestID, requestedAction: .toggleLock, bindingID: bindingID,
                  now: now, timeout: timeout)
    }

    /// Generic initializer used by the controller for all request variants.
    init(requestID: UUID, request: VehicleActionRequest, bindingID: UInt64,
         now: TimeInterval, timeout: TimeInterval = 25) {
        self.init(requestID: requestID, requestedAction: request, bindingID: bindingID,
                  now: now, timeout: timeout)
    }

    private init(requestID: UUID, requestedAction: VehicleActionRequest, bindingID: UInt64,
                 now: TimeInterval, timeout: TimeInterval) {
        self.requestID = requestID
        token = UUID()
        self.requestedAction = requestedAction
        self.bindingID = bindingID
        hasValidTiming = now.isFinite && now >= 0 && timeout.isFinite && timeout > 0
        startedAt = now.isFinite && now >= 0 ? now : 0
        let duration = timeout.isFinite && timeout > 0 ? min(timeout, Self.maximumDuration) : 0
        deadline = startedAt + duration
    }

    /// Returns a result only on the first transition to a terminal state. A
    /// stale token or an already finished request is ignored, including late ACKs.
    mutating func checkpoint(token: UUID, currentBindingID: UInt64?,
                             now: TimeInterval) -> BackgroundActionResult? {
        guard isCurrent(token) else { return nil }
        guard hasValidTiming, now.isFinite, now >= startedAt else {
            return finishFailure(token: token, message: "请求时限无效，已停止本次请求。")
        }
        guard currentBindingID == bindingID else {
            return finishFailure(token: token, message: "本机车辆绑定已移除或变更。")
        }
        guard now < deadline else {
            return finishFailure(token: token, message: "本次后台请求已超时。")
        }
        return nil
    }

    /// Decides a toggle once and freezes the direction for this request. A fresh
    /// report is required, even if the report arrived on an already-active session.
    /// A duplicate report after a decision is ignored and cannot change the action.
    /// An absent or stale report completes the request as not sent; it never guesses.
    mutating func resolveLockToggle(token: UUID, currentBindingID: UInt64?,
                                    now: TimeInterval, statusWord: UInt32?,
                                    statusAge: TimeInterval?) -> BackgroundActionResult? {
        guard isCurrent(token) else { return nil }
        if let terminal = checkpoint(token: token, currentBindingID: currentBindingID, now: now) {
            return terminal
        }
        guard isToggleLockRequest else {
            return finishFailure(token: token, message: "本次请求不是切换上锁请求。")
        }
        guard !commandSubmitted, resolvedAction == nil else { return nil }
        guard connectionAttemptStarted else {
            return finishFailure(token: token, message: "车辆连接尚未准备，未判断上锁方向。")
        }
        guard let action = VehicleLockToggleResolver.action(statusWord: statusWord, age: statusAge) else {
            return finishFailure(token: token,
                message: "当前车辆锁状态未确认或已过期，未判断开锁或上锁方向。请打开 App 刷新车辆状态后再试。")
        }
        resolvedAction = action
        return nil
    }

    mutating func markConnectionAttemptStarted(token: UUID, currentBindingID: UInt64?,
                                               now: TimeInterval) -> Bool {
        guard isCurrent(token) else { return false }
        guard checkpoint(token: token, currentBindingID: currentBindingID, now: now) == nil,
              result == nil, !connectionAttemptStarted else { return false }
        connectionAttemptStarted = true
        return true
    }

    /// Call immediately before the one actual command write. Connection and
    /// authentication must already be validated by the production controller.
    /// Mark before calling Core Bluetooth: a later failure cannot prove that the
    /// radio never delivered the command, so it must report an unknown outcome.
    mutating func markCommandSubmitted(token: UUID, currentBindingID: UInt64?,
                                      now: TimeInterval) -> Bool {
        guard isCurrent(token) else { return false }
        let hasSelectedAction = !isToggleLockRequest || resolvedAction != nil
        guard checkpoint(token: token, currentBindingID: currentBindingID, now: now) == nil,
              result == nil, connectionAttemptStarted, hasSelectedAction, action != nil,
              !commandSubmitted else { return false }
        commandSubmitted = true
        return true
    }

    /// Called only after the controller matched both the write acknowledgement
    /// and the response to this command's type, sequence and opcode.
    mutating func finishAcknowledged(token: UUID, currentBindingID: UInt64?,
                                    now: TimeInterval) -> BackgroundActionResult? {
        guard isCurrent(token) else { return nil }
        if let terminal = checkpoint(token: token, currentBindingID: currentBindingID, now: now) {
            return terminal
        }
        guard commandSubmitted else { return nil }
        return finish(.acknowledged, token: token)
    }

    mutating func finishFailure(token: UUID, message: String) -> BackgroundActionResult? {
        let outcome: BackgroundActionResult = commandSubmitted ? .outcomeUnknown(message) : .notSent(message)
        return finish(outcome, token: token)
    }

    mutating func cancel(token: UUID) -> BackgroundActionResult? {
        let outcome: BackgroundActionResult = commandSubmitted
            ? .outcomeUnknown("请求已取消，指令可能已经送达。") : .cancelled
        return finish(outcome, token: token)
    }

    private func isCurrent(_ token: UUID) -> Bool {
        token == self.token && result == nil
    }

    private mutating func finish(_ outcome: BackgroundActionResult, token: UUID) -> BackgroundActionResult? {
        guard isCurrent(token) else { return nil }
        result = outcome
        return outcome
    }
}
