import Foundation

// Exercise real production policy with lifecycle event sequences. These tests
// never create a Bluetooth manager, inspect a vehicle or send a control command.
enum AutoConnectTestFailure: Error {
    case failed(String)
}

var checks = 0
var scenarios = 0
func expect(_ condition: Bool, _ label: String) throws {
    checks += 1
    guard condition else { throw AutoConnectTestFailure.failed(label) }
}

struct Environment {
    var enabled = true
    var hasBinding = true
    var isActive = true
    var bluetoothReady = true
    var hasConnectionOrScan = false
    var isRetiring = false
}

struct Visit {
    var policy: ForegroundAutoConnectPolicy
    var environment = Environment()

    init(initiallyInBackground: Bool = false) {
        policy = ForegroundAutoConnectPolicy(initiallyInBackground: initiallyInBackground)
        environment.isActive = !initiallyInBackground
    }

    mutating func check(_ expected: ForegroundAutoConnectPolicy.Decision, _ label: String) throws {
        let actual = policy.evaluate(
            enabled: environment.enabled,
            hasBinding: environment.hasBinding,
            isActive: environment.isActive,
            bluetoothReady: environment.bluetoothReady,
            hasConnectionOrScan: environment.hasConnectionOrScan,
            isRetiring: environment.isRetiring
        )
        try expect(actual == expected, label)
    }

    mutating func enterBackground() {
        environment.isActive = false
        policy.enteredBackground()
    }

    mutating func beginForegroundTransition() {
        environment.isActive = false
        policy.enteredForeground()
    }
}

func run(_ label: String, _ body: () throws -> Void) throws {
    do {
        try body()
        scenarios += 1
    } catch let AutoConnectTestFailure.failed(message) {
        throw AutoConnectTestFailure.failed("\(label): \(message)")
    }
}

do {
    try run("cold launch: Bluetooth before active") {
        var visit = Visit()
        visit.environment.isActive = false
        try visit.check(.none, "powered-on callback must wait while inactive")
        visit.policy.enteredForeground()
        try visit.check(.none, "willEnterForeground is not yet active")
        visit.environment.isActive = true
        try visit.check(.startScan, "didBecomeActive starts exactly one scan")
        try visit.check(.none, "duplicate active callback must not start another scan")
    }

    try run("cold launch: active before Bluetooth") {
        var visit = Visit()
        visit.environment.bluetoothReady = false
        try visit.check(.none, "active must wait for powered on")
        try expect(visit.policy.isPending, "Bluetooth initialization preserves this visit")
        visit.environment.bluetoothReady = true
        try visit.check(.startScan, "later powered-on callback starts this visit")
        try visit.check(.none, "duplicate powered-on callback is harmless")
    }

    try run("unbound launch then local binding import") {
        var visit = Visit()
        visit.environment.hasBinding = false
        try visit.check(.none, "never scan without a binding")
        visit.environment.hasBinding = true
        try visit.check(.none, "import alone must not surprise-connect in the same visit")
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.isActive = true
        try visit.check(.startScan, "next real foreground visit can use the new binding")
    }

    try run("Bluetooth switched on later during the same visit") {
        var visit = Visit()
        visit.environment.bluetoothReady = false
        for index in 1...4 {
            try visit.check(.none, "powered-off callback \(index) must not scan")
        }
        visit.environment.isActive = false
        try visit.check(.none, "Control Center temporarily makes the app inactive")
        visit.environment.bluetoothReady = true
        try visit.check(.none, "powered on in Control Center still waits for active")
        visit.environment.isActive = true
        try visit.check(.startScan, "returning active completes the pending visit")
    }

    for activity in ["existing scan", "connecting", "connected"] {
        try run("do not duplicate \(activity)") {
            var visit = Visit()
            visit.environment.hasConnectionOrScan = true
            try visit.check(.none, "existing work consumes the automatic opportunity")
            visit.environment.hasConnectionOrScan = false
            try visit.check(.none, "completion/disconnection must not create a second automatic attempt")
        }
    }

    try run("cancel survives permission-sheet callbacks") {
        var visit = Visit()
        try visit.check(.startScan, "initial automatic scan")
        visit.policy.cancelCurrentVisit()
        visit.environment.isActive = false
        try visit.check(.none, "permission sheet is inactive, not a new visit")
        visit.policy.enteredForeground()
        visit.environment.bluetoothReady = false
        try visit.check(.none, "duplicate foreground callback cannot undo cancellation")
        visit.environment.bluetoothReady = true
        visit.environment.isActive = true
        try visit.check(.none, "dismissing permission sheet cannot reconnect after cancel")
        try visit.check(.none, "repeated didBecomeActive cannot reconnect after cancel")
        visit.enterBackground()
        visit.beginForegroundTransition()
        try visit.check(.none, "real return still waits for active")
        visit.environment.isActive = true
        try visit.check(.startScan, "real background-to-foreground begins the next visit")
    }

    try run("cancel while waiting for Bluetooth") {
        var visit = Visit()
        visit.environment.bluetoothReady = false
        try visit.check(.none, "wait for Bluetooth")
        visit.policy.cancelCurrentVisit()
        visit.environment.bluetoothReady = true
        try visit.check(.none, "late powered-on callback cannot revive cancelled work")
    }

    try run("automatic setting disabled") {
        var visit = Visit()
        visit.environment.enabled = false
        try visit.check(.none, "disabled setting prohibits cold-launch discovery")
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.isActive = true
        try visit.check(.none, "disabled setting also prohibits return discovery")
        visit.environment.enabled = true
        visit.policy.requestCurrentVisit()
        try visit.check(.startScan, "explicitly enabling the setting may request this visit")
        try visit.check(.none, "enable produces only one scan")
    }

    try run("turn setting off while Bluetooth is pending") {
        var visit = Visit()
        visit.environment.bluetoothReady = false
        try visit.check(.none, "initial pending Bluetooth")
        visit.environment.enabled = false
        try visit.check(.none, "turning off consumes pending automatic work")
        visit.environment.bluetoothReady = true
        try visit.check(.none, "late powered on respects disabled setting")
        visit.environment.enabled = true
        try visit.check(.none, "changing a snapshot alone does not revive consumed work")
        visit.policy.requestCurrentVisit()
        try visit.check(.startScan, "explicit enable request may start once")
    }

    try run("background launch does not discover") {
        var visit = Visit(initiallyInBackground: true)
        try visit.check(.none, "background restoration must not initiate discovery")
        visit.beginForegroundTransition()
        try visit.check(.none, "willEnterForeground still waits for active")
        visit.environment.isActive = true
        try visit.check(.startScan, "first actual active foreground visit may discover")
    }

    try run("going to background cancels pending discovery") {
        var visit = Visit()
        visit.environment.bluetoothReady = false
        try visit.check(.none, "wait for Bluetooth before leaving")
        visit.enterBackground()
        try expect(!visit.policy.isPending, "background clears pending foreground opportunity")
        visit.environment.bluetoothReady = true
        try visit.check(.none, "late powered-on callback in background cannot scan")
        visit.beginForegroundTransition()
        try visit.check(.none, "return transition cannot scan yet")
        visit.environment.isActive = true
        try visit.check(.startScan, "new active visit can scan once")
    }

    try run("scan timeout cannot loop within a visit") {
        var visit = Visit()
        try visit.check(.startScan, "first scan")
        visit.environment.hasConnectionOrScan = true
        try visit.check(.none, "scan in flight")
        visit.environment.hasConnectionOrScan = false
        for index in 1...12 {
            visit.policy.enteredForeground()
            visit.environment.isActive = false
            try visit.check(.none, "post-timeout inactive callback \(index)")
            visit.environment.isActive = true
            try visit.check(.none, "post-timeout active callback \(index)")
        }
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.isActive = true
        try visit.check(.startScan, "a later real visit can try again after timeout")
    }

    try run("old peripheral cancellation must finish first") {
        var visit = Visit()
        visit.environment.isRetiring = true
        try visit.check(.none, "do not overlap an old cancellation")
        try expect(visit.policy.isPending, "retirement preserves the current opportunity")
        visit.environment.isRetiring = false
        try visit.check(.startScan, "completed retirement releases one attempt")
        try visit.check(.none, "duplicate cancellation callback cannot start again")
    }

    try run("explicit binding change cancels pending work") {
        var visit = Visit()
        visit.environment.isRetiring = true
        try visit.check(.none, "initially waiting for retirement")
        visit.policy.cancelCurrentVisit()
        visit.environment.hasBinding = false
        visit.environment.isRetiring = false
        try visit.check(.none, "removal cannot reconnect")
        visit.environment.hasBinding = true
        try visit.check(.none, "replacement binding waits for manual request or next visit")
    }

    print("PASS: \(scenarios) automatic-connect lifecycle scenarios, \(checks) assertions.")
    print("Pure policy only; Bluetooth communication and physical vehicle behavior are not tested.")
} catch let AutoConnectTestFailure.failed(label) {
    fputs("FAIL: \(label)\n", stderr)
    exit(1)
} catch {
    fputs("FAIL: unexpected auto-connect test error\n", stderr)
    exit(1)
}
