import Foundation

// Real production policy, synthetic identifiers, deterministic monotonic times.
// This executable has no CoreBluetooth, UIKit, Keychain or vehicle transport.
enum BackgroundActionTestFailure: Error { case failed(String) }

var checks = 0
var scenarios = 0
let syntheticBinding: UInt64 = 900_001
let start: TimeInterval = 1_000

func expect(_ condition: Bool, _ label: String) throws {
    checks += 1
    guard condition else { throw BackgroundActionTestFailure.failed(label) }
}

func run(_ label: String, _ body: () throws -> Void) throws {
    do {
        try body()
        scenarios += 1
    } catch let BackgroundActionTestFailure.failed(message) {
        throw BackgroundActionTestFailure.failed("\(label): \(message)")
    }
}

func policy(action: VehicleWidgetAction = .unlock, timeout: TimeInterval = 25,
            now: TimeInterval = start, requestID: UUID = UUID()) -> BackgroundVehicleActionPolicy {
    BackgroundVehicleActionPolicy(requestID: requestID, action: action,
                                  bindingID: syntheticBinding, now: now, timeout: timeout)
}

func isNotSent(_ result: BackgroundActionResult?) -> Bool {
    if case .some(.notSent(_)) = result { return true }
    return false
}

func isUnknown(_ result: BackgroundActionResult?) -> Bool {
    if case .some(.outcomeUnknown(_)) = result { return true }
    return false
}

func prepare(_ request: inout BackgroundVehicleActionPolicy) throws {
    let token = request.token
    try expect(request.markConnectionAttemptStarted(token: token, currentBindingID: syntheticBinding, now: start),
               "connection preparation must be claimable once")
}

func submit(_ request: inout BackgroundVehicleActionPolicy, now: TimeInterval = start + 1) throws {
    let token = request.token
    try expect(request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: now),
               "command submission must be claimable once")
}

do {
    try expect(VehicleWidgetAction.allCases == [.unlock, .lock, .trunk], "background action type excludes engine/window commands")
    for action in VehicleWidgetAction.allCases {
        try run("one bounded request for \(action.rawValue)") {
            var request = policy(action: action)
            let token = request.token
            try expect(request.action == action, "requested action is preserved")
            try expect(request.deadline == start + 25, "default deadline is 25 monotonic seconds")
            try expect(request.checkpoint(token: token, currentBindingID: syntheticBinding, now: start) == nil,
                       "valid request remains active")
            try prepare(&request)
            try expect(!request.markConnectionAttemptStarted(token: token, currentBindingID: syntheticBinding, now: start + 0.5),
                       "duplicate connection callback cannot claim another preparation")
            try submit(&request)
            try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 2),
                       "duplicate ready callback cannot claim a second command write")
            try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 3) == .acknowledged,
                       "matching response completes a submitted request")
            try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 4) == nil,
                       "duplicate response cannot complete twice")
            try expect(request.cancel(token: token) == nil, "late cancellation cannot replace the result")
            try expect(request.finishFailure(token: token, message: "synthetic late failure") == nil,
                       "late failure cannot replace the result")
            try expect(request.checkpoint(token: token, currentBindingID: syntheticBinding, now: start + 30) == nil,
                       "late timeout cannot complete twice")
            try expect(request.result == .acknowledged, "original terminal result is retained")
        }
    }

    try run("no submission before connection preparation") {
        var request = policy()
        let token = request.token
        try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start),
                   "ready/write callback cannot skip connection preparation")
        try expect(!request.commandSubmitted && request.result == nil, "premature submission is not marked or completed")
        try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start) == nil,
                   "unsolicited acknowledgement cannot produce success")
        try prepare(&request)
        try submit(&request)
        try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 2) == .acknowledged,
                   "later valid preparation/submission still works")
    }

    try run("hard deadline prevents an unsent command") {
        var request = policy()
        let token = request.token
        try prepare(&request)
        try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 25),
                   "exact deadline is already expired")
        try expect(isNotSent(request.result), "expired unsent request reports not sent")
        try expect(!request.commandSubmitted, "expired request never claims a write")
        try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 26) == nil,
                   "late response cannot revive expired request")
    }

    try run("response after deadline is unknown, never a retry") {
        var request = policy()
        let token = request.token
        try prepare(&request)
        try submit(&request, now: start + 24.5)
        try expect(isUnknown(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 25)),
                   "submitted command with late response has unknown outcome")
        try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 26),
                   "timeout never grants a second write")
        try expect(request.checkpoint(token: token, currentBindingID: syntheticBinding, now: start + 30) == nil,
                   "timer callback does not finish a second time")
    }

    try run("response just before deadline can complete") {
        var request = policy()
        let token = request.token
        try prepare(&request)
        try submit(&request, now: start + 24)
        try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 24.999) == .acknowledged,
                   "valid response inside budget is accepted")
    }

    try run("custom duration cannot extend the system work budget") {
        var request = policy(timeout: 300)
        let token = request.token
        try expect(request.deadline == start + 25, "long timeout is clamped to 25 seconds")
        try expect(isNotSent(request.checkpoint(token: token, currentBindingID: syntheticBinding, now: start + 25)),
                   "unstarted request expires at the cap")
        var short = policy(timeout: 2)
        let shortToken = short.token
        try expect(short.deadline == start + 2, "shorter budgets remain short")
        try expect(isNotSent(short.checkpoint(token: shortToken, currentBindingID: syntheticBinding, now: start + 2)),
                   "short budget expires exactly once")
    }

    for (index, invalid) in [TimeInterval(0), -1, .nan, .infinity, -.infinity].enumerated() {
        try run("invalid timeout case \(index + 1)") {
            var request = policy(timeout: invalid)
            let token = request.token
            try expect(!request.markConnectionAttemptStarted(token: token, currentBindingID: syntheticBinding, now: start),
                       "invalid timeout cannot authorize connection work")
            try expect(isNotSent(request.result), "invalid timeout terminates as not sent")
            try expect(request.deadline.isFinite, "invalid input cannot create an infinite or NaN deadline")
        }
    }

    for (index, invalid) in [TimeInterval(-1), .nan, .infinity, -.infinity].enumerated() {
        try run("invalid initial monotonic time case \(index + 1)") {
            var request = policy(now: invalid)
            let token = request.token
            try expect(isNotSent(request.checkpoint(token: token, currentBindingID: syntheticBinding, now: start)),
                       "invalid start time cannot authorize work")
        }
    }

    for submitted in [false, true] {
        for (index, invalidNow) in [start - 1, .nan, .infinity].enumerated() {
            try run("invalid checkpoint time case \(index + 1), submitted \(submitted)") {
                var request = policy()
                let token = request.token
                if submitted { try prepare(&request); try submit(&request) }
                let terminal = request.checkpoint(token: token, currentBindingID: syntheticBinding, now: invalidNow)
                try expect(submitted ? isUnknown(terminal) : isNotSent(terminal),
                           "clock error classification depends on whether the command was submitted")
            }
        }
    }

    for submitted in [false, true] {
        for replacement in [Optional<UInt64>.none, Optional(syntheticBinding + 1)] {
            try run("binding removed or replaced, submitted \(submitted)") {
                var request = policy()
                let token = request.token
                try prepare(&request)
                if submitted { try submit(&request) }
                let terminal = request.checkpoint(token: token, currentBindingID: replacement, now: start + 2)
                try expect(submitted ? isUnknown(terminal) : isNotSent(terminal),
                           "binding change stops work with an honest delivery outcome")
                try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 3),
                           "restoring an old binding cannot revive the terminated request")
                try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 4) == nil,
                           "old response cannot confirm a terminated request")
            }
        }
    }

    for submitted in [false, true] {
        try run("cancel before or after submission: \(submitted)") {
            var request = policy()
            let token = request.token
            try prepare(&request)
            if submitted { try submit(&request) }
            let terminal = request.cancel(token: token)
            try expect(submitted ? isUnknown(terminal) : terminal == .cancelled,
                       "cancel distinguishes unsent request from possibly delivered command")
            try expect(request.cancel(token: token) == nil, "cancel completion is emitted once")
            try expect(!request.markConnectionAttemptStarted(token: token, currentBindingID: syntheticBinding, now: start + 2),
                       "late connection callback is inert after cancellation")
            try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 2),
                       "late ready callback cannot send after cancellation")
            try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 3) == nil,
                       "late acknowledgement cannot change cancellation outcome")
        }

        try run("transport failure before or after submission: \(submitted)") {
            var request = policy()
            let token = request.token
            try prepare(&request)
            if submitted { try submit(&request) }
            let terminal = request.finishFailure(token: token, message: "synthetic transport failure")
            try expect(submitted ? isUnknown(terminal) : isNotSent(terminal), "transport failure must not claim a submitted command was unsent")
            try expect(!request.markCommandSubmitted(token: token, currentBindingID: syntheticBinding, now: start + 2),
                       "failure never automatically retries a command")
        }
    }

    try run("stale callback token cannot mutate a current request") {
        var request = policy()
        let wrongToken = UUID()
        try expect(!request.markConnectionAttemptStarted(token: wrongToken, currentBindingID: syntheticBinding, now: start), "wrong token cannot prepare")
        try expect(!request.markCommandSubmitted(token: wrongToken, currentBindingID: syntheticBinding, now: start), "wrong token cannot submit")
        try expect(request.checkpoint(token: wrongToken, currentBindingID: nil, now: start + 99) == nil, "wrong token cannot expire or invalidate this binding")
        try expect(request.cancel(token: wrongToken) == nil, "wrong token cannot cancel")
        try expect(request.finishFailure(token: wrongToken, message: "synthetic stale error") == nil, "wrong token cannot fail")
        try expect(request.result == nil && !request.connectionAttemptStarted && !request.commandSubmitted, "stale callbacks leave the request unchanged")
        try prepare(&request)
        try submit(&request)
    }

    try run("independent request token protects a reused external request ID") {
        let externalID = UUID()
        var old = policy(requestID: externalID)
        let oldToken = old.token
        try expect(old.cancel(token: oldToken) == .cancelled, "old request is cancelled")
        var current = policy(requestID: externalID)
        let token = current.token
        try expect(current.requestID == externalID && token != oldToken, "new accepted request has its own callback identity")
        try expect(current.cancel(token: oldToken) == nil, "old cancellation cannot affect new request")
        try expect(current.finishAcknowledged(token: oldToken, currentBindingID: syntheticBinding, now: start + 1) == nil,
                   "old response cannot complete new request")
        try prepare(&current)
        try submit(&current)
        try expect(current.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 2) == .acknowledged,
                   "new request accepts only its own completion")
    }

    try run("submission cooldown survives an immediately acknowledged command") {
        var gate = BackgroundActionAdmissionGate()
        try expect(gate.canAdmit(now: start), "first legitimate request can be admitted")
        var request = policy(action: .trunk)
        let token = request.token
        try prepare(&request)
        try submit(&request, now: start + 1)
        gate.didSubmit(now: start + 1)
        try expect(request.finishAcknowledged(token: token, currentBindingID: syntheticBinding, now: start + 1.01) == .acknowledged,
                   "first command can finish quickly")
        try expect(!gate.canAdmit(now: start + 1.02), "queued repeat tap remains blocked after quick acknowledgement")
        try expect(!gate.canAdmit(now: start + 2.999), "less than two seconds since submission remains blocked")
        try expect(gate.canAdmit(now: start + 3), "exactly two seconds since submission can admit a new explicit request")
    }

    try run("submitted cancellation does not erase admission cooldown") {
        var gate = BackgroundActionAdmissionGate()
        var request = policy()
        let token = request.token
        try prepare(&request)
        try submit(&request)
        gate.didSubmit(now: start + 1)
        try expect(isUnknown(request.cancel(token: token)), "submitted cancellation remains unknown")
        try expect(!gate.canAdmit(now: start + 1.5), "unknown outcome does not remove cooldown")
        try expect(gate.canAdmit(now: start + 3), "cooldown ends by time rather than result type")
        gate.didSubmit(now: start + 3)
        try expect(!gate.canAdmit(now: start + 4.999), "a later real submission begins a fresh interval")
        try expect(gate.canAdmit(now: start + 5), "second interval has the same inclusive boundary")
    }

    try run("no cooldown is created by a rejected unsent request") {
        let gate = BackgroundActionAdmissionGate()
        var request = policy()
        let token = request.token
        try expect(request.cancel(token: token) == .cancelled, "request cancelled before transmission")
        try expect(gate.canAdmit(now: start), "an unsent request has no submission timestamp")
    }

    for (index, invalid) in [TimeInterval(-1), .nan, .infinity, -.infinity].enumerated() {
        try run("cooldown invalid clock case \(index + 1)") {
            var gate = BackgroundActionAdmissionGate()
            try expect(!gate.canAdmit(now: invalid), "invalid clock cannot admit a request")
            gate.didSubmit(now: invalid)
            try expect(!gate.canAdmit(now: start + 100), "unmeasurable submission fails closed")
        }
    }

    try run("cooldown rejects clock rollback") {
        var gate = BackgroundActionAdmissionGate()
        gate.didSubmit(now: start)
        try expect(!gate.canAdmit(now: start - 1), "earlier clock reading cannot bypass interval")
        gate.didSubmit(now: start - 1)
        try expect(!gate.canAdmit(now: start + 100), "backwards submission timestamp cannot shorten the interval")
    }

    print("PASS: \(scenarios) background-action production-policy scenarios, \(checks) assertions.")
    print("No Bluetooth transmission is simulated. AppIntent execution, OS background lifetime and real vehicle behavior require device validation.")
} catch let BackgroundActionTestFailure.failed(label) {
    fputs("FAIL: \(label)\n", stderr)
    exit(1)
} catch {
    fputs("FAIL: unexpected background action test error\n", stderr)
    exit(1)
}
