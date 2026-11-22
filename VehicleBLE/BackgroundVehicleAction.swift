import Foundation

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
    let action: VehicleWidgetAction
    let bindingID: UInt64
    let deadline: TimeInterval
    private let startedAt: TimeInterval
    private let hasValidTiming: Bool
    private(set) var connectionAttemptStarted = false
    private(set) var commandSubmitted = false
    private(set) var result: BackgroundActionResult?

    init(requestID: UUID, action: VehicleWidgetAction, bindingID: UInt64,
         now: TimeInterval, timeout: TimeInterval = 25) {
        self.requestID = requestID
        token = UUID()
        self.action = action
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
        guard checkpoint(token: token, currentBindingID: currentBindingID, now: now) == nil,
              result == nil, connectionAttemptStarted, !commandSubmitted else { return false }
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
