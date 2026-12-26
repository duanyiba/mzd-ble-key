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
    var hasRememberedPeripheral = false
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
            isRetiring: environment.isRetiring,
            hasRememberedPeripheral: environment.hasRememberedPeripheral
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

    mutating func adoptRestored(isAuthenticated: Bool = false,
                               isCurrentRestoredPeripheral: Bool = true) -> Bool {
        policy.adoptRestoredConnection(
            enabled: environment.enabled,
            hasBinding: environment.hasBinding,
            isActive: environment.isActive,
            isAuthenticated: isAuthenticated,
            isCurrentRestoredPeripheral: isCurrentRestoredPeripheral
        )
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

func withIsolatedDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suiteName = "VehicleBLE.AutoConnectTests." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        throw AutoConnectTestFailure.failed("could not create isolated preferences suite")
    }
    // Never touch UserDefaults.standard or another application's preference domain.
    defer { defaults.removePersistentDomain(forName: suiteName) }
    try body(defaults)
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

    try run("remembered connection succeeds without scanning") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "prefer the available cached peripheral")
        let token = visit.policy.attemptToken
        visit.environment.hasConnectionOrScan = true
        try visit.check(.none, "pending direct connection cannot start a scan")
        visit.policy.connectionSucceeded(for: token)
        visit.environment.hasConnectionOrScan = false
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "late failure after success cannot grant fallback")
        try visit.check(.none, "successful remembered connection never consumes a fallback scan")
    }

    try run("cached UUID not retrievable from Bluetooth") {
        var visit = Visit()
        // The controller first selects the remembered UUID, then reports a failed
        // lookup if Core Bluetooth cannot retrieve a corresponding peripheral.
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "choose the stored UUID before retrieving its peripheral")
        let token = visit.policy.attemptToken
        try expect(visit.policy.rememberedConnectionFailed(for: token), "empty retrieval result grants one fallback")
        try visit.check(.startScan, "unavailable cached object immediately falls back to one scan")
        try visit.check(.none, "duplicate callback cannot restart that scan")
    }

    try run("remembered timeout waits for cancellation then scans once") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "initial direct connection")
        let token = visit.policy.attemptToken
        try expect(visit.policy.rememberedConnectionFailed(for: token), "first direct failure permits fallback")
        visit.environment.isRetiring = true
        try visit.check(.none, "old peripheral must finish cancelling before fallback")
        try expect(visit.policy.isPending, "fallback remains pending during cancellation")
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "duplicate failure cannot create another fallback")
        visit.environment.isRetiring = false
        try visit.check(.startScan, "fallback scans instead of retrying the same remembered UUID")
        for index in 1...4 {
            try expect(!visit.policy.rememberedConnectionFailed(for: token), "late direct failure \(index) stays consumed")
            try visit.check(.none, "fallback scan timeout callback \(index) cannot loop")
        }
    }

    for cancellation in ["manual cancel", "setting off", "background", "binding replacement"] {
        try run("late direct failure after \(cancellation)") {
            var visit = Visit()
            visit.environment.hasRememberedPeripheral = true
            try visit.check(.connectRemembered, "begin the old direct attempt")
            let oldToken = visit.policy.attemptToken
            if cancellation == "background" {
                visit.enterBackground()
            } else {
                visit.policy.cancelCurrentVisit()
                if cancellation == "setting off" { visit.environment.enabled = false }
                if cancellation == "binding replacement" { visit.environment.hasBinding = false }
            }
            try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "late failure cannot revive fallback")
            visit.policy.connectionSucceeded(for: oldToken)
            try visit.check(.none, "late completion cannot revive the cancelled visit")
        }
    }

    for cancellation in ["manual cancel", "setting off", "background", "binding replacement"] {
        try run("cancel pending fallback during \(cancellation)") {
            var visit = Visit()
            visit.environment.hasRememberedPeripheral = true
            try visit.check(.connectRemembered, "begin direct attempt")
            let oldToken = visit.policy.attemptToken
            try expect(visit.policy.rememberedConnectionFailed(for: oldToken), "queue the single fallback")
            visit.environment.isRetiring = true
            try visit.check(.none, "wait for old peripheral cancellation")
            if cancellation == "background" {
                visit.enterBackground()
            } else {
                visit.policy.cancelCurrentVisit()
                if cancellation == "setting off" { visit.environment.enabled = false }
                if cancellation == "binding replacement" { visit.environment.hasBinding = false }
            }
            visit.environment.isRetiring = false
            try visit.check(.none, "late retirement callback must not restart scanning")
            try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "duplicate failure remains obsolete")
        }
    }

    try run("old callbacks cannot consume a newer explicit request") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "old direct attempt")
        let oldToken = visit.policy.attemptToken
        visit.policy.cancelCurrentVisit()
        visit.policy.requestCurrentVisit()
        try visit.check(.connectRemembered, "new explicit request owns a new attempt")
        let newToken = visit.policy.attemptToken
        try expect(oldToken != newToken, "new request replaces attempt identity")
        visit.policy.connectionSucceeded(for: oldToken)
        try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "old failure cannot affect the new attempt")
        try expect(visit.policy.rememberedConnectionFailed(for: newToken), "current attempt retains its own fallback")
        try visit.check(.startScan, "only the current failure grants fallback")
    }

    try run("new foreground ignores previous visit callbacks") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "previous visit direct attempt")
        let oldToken = visit.policy.attemptToken
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.isActive = true
        try visit.check(.connectRemembered, "new real visit can try the remembered vehicle again")
        let newToken = visit.policy.attemptToken
        try expect(oldToken != newToken, "real foreground visit replaces attempt identity")
        try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "previous visit failure is ignored")
        visit.policy.connectionSucceeded(for: newToken)
        try visit.check(.none, "new visit success does not scan")
    }

    try run("existing connection wins over remembered vehicle") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        visit.environment.hasConnectionOrScan = true
        try visit.check(.none, "do not duplicate a live connection")
        let token = visit.policy.attemptToken
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "no direct attempt means no fallback privilege")
        visit.environment.hasConnectionOrScan = false
        try visit.check(.none, "completion of existing work cannot silently create a new attempt")
    }

    try run("other connection work consumes a pending fallback") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "initial direct attempt")
        let token = visit.policy.attemptToken
        try expect(visit.policy.rememberedConnectionFailed(for: token), "direct failure queues fallback")
        visit.environment.hasConnectionOrScan = true
        try visit.check(.none, "a new active connection or scan takes precedence over fallback")
        visit.environment.hasConnectionOrScan = false
        try visit.check(.none, "later didBecomeActive cannot revive consumed fallback")
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "old failure cannot recreate consumed fallback")
    }

    try run("connection surviving background prevents a fresh scan") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        try visit.check(.connectRemembered, "initial direct attempt")
        let oldToken = visit.policy.attemptToken
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.hasConnectionOrScan = true
        // The old connection may finish authentication after the visit token has
        // changed. A live connection must still suppress new automatic discovery.
        visit.policy.connectionSucceeded(for: oldToken)
        visit.environment.isActive = true
        try visit.check(.none, "active existing connection consumes the new visit opportunity")
        try visit.check(.none, "duplicate active callback does not scan")
        visit.environment.hasConnectionOrScan = false
        try visit.check(.none, "later disconnection does not revive this visit's opportunity")
    }

    try run("restored pending connection gets one foreground timeout fallback") {
        var visit = Visit()
        visit.environment.hasConnectionOrScan = true
        let token = visit.policy.attemptToken
        try expect(visit.adoptRestored(), "foreground takes ownership of the current unverified restored connection")
        try expect(visit.policy.attemptToken == token, "adoption keeps the visit token")
        try visit.check(.none, "adopt before ordinary busy evaluation, without reconnecting or scanning")
        try expect(!visit.adoptRestored(), "duplicate powered-on/active callback cannot adopt twice")
        try expect(visit.policy.rememberedConnectionFailed(for: token), "restored timeout now permits the one fallback")
        visit.environment.hasConnectionOrScan = false
        visit.environment.isRetiring = true
        try visit.check(.none, "wait for cancellation of the restored peripheral")
        try expect(!visit.adoptRestored(), "late restore callback cannot replace pending fallback")
        visit.environment.isRetiring = false
        try visit.check(.startScan, "retirement completion releases exactly one scan")
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "duplicate timeout cannot authorize another scan")
        try visit.check(.none, "scan timeout cannot restart the restored flow")
    }

    try run("restored powered-on callback before active does not consume the visit") {
        var visit = Visit()
        visit.environment.isActive = false
        visit.environment.hasConnectionOrScan = true
        let token = visit.policy.attemptToken
        try expect(!visit.adoptRestored(), "do not adopt while launch is still inactive")
        try visit.check(.none, "inactive busy evaluation waits instead of finishing the visit")
        try expect(visit.policy.isPending && visit.policy.attemptToken == token, "pending restored opportunity survives callback ordering")
        visit.environment.isActive = true
        try expect(visit.adoptRestored(), "didBecomeActive adopts before the existing connection consumes pending")
        try visit.check(.none, "existing restored connection continues without a second connect request")
        visit.policy.connectionSucceeded(for: token)
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "authentication success revokes timeout fallback")
    }

    try run("already authenticated restored connection is never adopted") {
        var visit = Visit()
        visit.environment.hasConnectionOrScan = true
        let token = visit.policy.attemptToken
        try expect(!visit.adoptRestored(isAuthenticated: true), "live authenticated session keeps its own connection policy")
        try expect(visit.policy.attemptToken == token, "rejected adoption does not replace the visit")
        try visit.check(.none, "existing authenticated connection consumes automatic discovery")
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "a later ordinary disconnect is not an initial restore failure")
    }

    try run("manual or unrelated peripheral cannot become a restored automatic attempt") {
        var visit = Visit()
        visit.environment.hasConnectionOrScan = true
        let token = visit.policy.attemptToken
        try expect(!visit.adoptRestored(isCurrentRestoredPeripheral: false), "only the controller's current restored peripheral qualifies")
        try expect(visit.policy.attemptToken == token && visit.policy.isPending, "rejected adoption leaves policy state alone")
        try visit.check(.none, "ordinary manual connection remains undisturbed")
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "manual attempt cannot claim automatic fallback")
    }

    try run("background restoration waits for a real active foreground visit") {
        var visit = Visit(initiallyInBackground: true)
        visit.environment.hasConnectionOrScan = true
        try expect(!visit.adoptRestored(), "background restoration must not be adopted for scanning")
        try visit.check(.none, "background restore never scans")
        visit.beginForegroundTransition()
        try expect(!visit.adoptRestored(), "willEnterForeground still waits for active")
        try visit.check(.none, "inactive foreground transition never scans")
        visit.environment.isActive = true
        try expect(visit.adoptRestored(), "active foreground can adopt the preserved restored connection")
        let token = visit.policy.attemptToken
        try expect(visit.policy.rememberedConnectionFailed(for: token), "foreground timeout is eligible for fallback")
    }

    for prohibition in ["setting off", "no binding"] {
        try run("restored adoption denied with \(prohibition)") {
            var visit = Visit()
            visit.environment.hasConnectionOrScan = true
            if prohibition == "setting off" { visit.environment.enabled = false }
            else { visit.environment.hasBinding = false }
            let token = visit.policy.attemptToken
            try expect(!visit.adoptRestored(), "adoption requires both authorization gates")
            try expect(visit.policy.attemptToken == token, "adoption rejection is side-effect free")
            try visit.check(.none, "ordinary evaluation cannot start discovery")
            try expect(!visit.policy.rememberedConnectionFailed(for: token), "no adopted attempt means no timeout fallback")
        }
    }

    for cancellation in ["manual cancel", "setting off", "background", "binding replacement"] {
        try run("cancel restored attempt before timeout: \(cancellation)") {
            var visit = Visit()
            visit.environment.hasConnectionOrScan = true
            try expect(visit.adoptRestored(), "adopt the restored pending connection")
            let oldToken = visit.policy.attemptToken
            if cancellation == "background" { visit.enterBackground() }
            else {
                visit.policy.cancelCurrentVisit()
                if cancellation == "setting off" { visit.environment.enabled = false }
                if cancellation == "binding replacement" { visit.environment.hasBinding = false }
            }
            try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "late restored timeout cannot revive fallback")
            visit.environment.hasConnectionOrScan = false
            try expect(!visit.adoptRestored(), "late restore callback cannot reclaim the cancelled visit")
            try visit.check(.none, "old cancellation completion cannot start scanning")
        }

        try run("cancel restored fallback during retirement: \(cancellation)") {
            var visit = Visit()
            visit.environment.hasConnectionOrScan = true
            try expect(visit.adoptRestored(), "adopt the restored connection")
            let oldToken = visit.policy.attemptToken
            try expect(visit.policy.rememberedConnectionFailed(for: oldToken), "timeout grants fallback")
            visit.environment.hasConnectionOrScan = false
            visit.environment.isRetiring = true
            try visit.check(.none, "old peripheral is still cancelling")
            if cancellation == "background" { visit.enterBackground() }
            else {
                visit.policy.cancelCurrentVisit()
                if cancellation == "setting off" { visit.environment.enabled = false }
                if cancellation == "binding replacement" { visit.environment.hasBinding = false }
            }
            visit.environment.isRetiring = false
            try visit.check(.none, "late retirement completion cannot start cancelled fallback")
            try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "duplicate old timeout stays obsolete")
        }
    }

    let vehicle: UInt64 = 9_007_199_254_740_993
    let otherVehicle = vehicle + 1
    let authenticatedID = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    let legacyID = UUID(uuidString: "10213243-5465-7687-98A9-BACBDCEDFE0F")!

    try run("session recovery keeps only recent coherent connection phases") {
        typealias Recovery = BLESessionRecoveryPolicy
        let samples: [(Recovery.Link, Recovery.Phase, Recovery.Decision)] = [
            (.connecting, .connecting, .keep),
            (.connecting, .discovering, .renew),
            (.connecting, .subscribing, .renew),
            (.connecting, .authenticating, .renew),
            (.connecting, .ready, .renew),
            (.connecting, .other, .renew),
            (.connected, .connecting, .renew),
            (.connected, .discovering, .keep),
            (.connected, .subscribing, .keep),
            (.connected, .authenticating, .keep),
            (.connected, .ready, .keep),
            (.connected, .other, .renew)
        ]
        for (index, sample) in samples.enumerated() {
            try expect(Recovery.evaluate(link: sample.0, phase: sample.1,
                lastProgress: 100, exchangeDeadline: nil, now: 101) == sample.2,
                "recent phase/link combination \(index + 1) has the expected disposition")
        }
        let phases: [Recovery.Phase] = [.connecting, .discovering, .subscribing, .authenticating, .ready, .other]
        for link in [Recovery.Link.disconnected, .disconnecting] {
            for phase in phases {
                try expect(Recovery.evaluate(link: link, phase: phase,
                    lastProgress: 100, exchangeDeadline: 110, now: 101) == .renew,
                    "a released or releasing link cannot be kept by a fresh protocol timestamp")
            }
        }
    }

    try run("connection progress and authenticated idle age have exact limits") {
        typealias Recovery = BLESessionRecoveryPolicy
        let progressing: [(Recovery.Link, Recovery.Phase)] = [
            (.connecting, .connecting), (.connected, .discovering),
            (.connected, .subscribing), (.connected, .authenticating)
        ]
        for (link, phase) in progressing {
            try expect(Recovery.evaluate(link: link, phase: phase,
                lastProgress: 100, exchangeDeadline: nil, now: 114.999) == .keep,
                "progress just inside fifteen seconds can finish without a duplicate connection")
            try expect(Recovery.evaluate(link: link, phase: phase,
                lastProgress: 100, exchangeDeadline: nil, now: 115) == .renew,
                "exactly fifteen seconds without progress requires recovery")
            try expect(Recovery.evaluate(link: link, phase: phase,
                lastProgress: 100, exchangeDeadline: nil, now: 100 + 8 * 60 * 60) == .renew,
                "an overnight pending connection cannot inherit another fresh timeout")
        }
        try expect(Recovery.evaluate(link: .connected, phase: .ready,
            lastProgress: 100, exchangeDeadline: nil, now: 399.999) == .keep,
            "ready session just inside five minutes is reusable")
        try expect(Recovery.evaluate(link: .connected, phase: .ready,
            lastProgress: 100, exchangeDeadline: nil, now: 400) == .renew,
            "five-minute ready limit is exclusive")
        try expect(Recovery.evaluate(link: .connected, phase: .ready,
            lastProgress: 100, exchangeDeadline: nil, now: 100 + 8 * 60 * 60) == .renew,
            "reported connected and authenticated do not make an overnight session fresh")
    }

    try run("exchange expiry overrides otherwise healthy session progress") {
        typealias Recovery = BLESessionRecoveryPolicy
        for phase in [Recovery.Phase.authenticating, .ready] {
            try expect(Recovery.evaluate(link: .connected, phase: phase,
                lastProgress: 100, exchangeDeadline: 108, now: 107.999) == .keep,
                "in-budget exchange can finish")
            try expect(Recovery.evaluate(link: .connected, phase: phase,
                lastProgress: 100, exchangeDeadline: 108, now: 108) == .renew,
                "exact exchange deadline wins over the longer phase budget")
            try expect(Recovery.evaluate(link: .connected, phase: phase,
                lastProgress: 100, exchangeDeadline: 108, now: 109) == .renew,
                "late callbacks cannot extend an expired exchange")
        }
        try expect(Recovery.evaluate(link: .connected, phase: .ready,
            lastProgress: 100, exchangeDeadline: 1_000, now: 400) == .renew,
            "a future exchange deadline cannot revive an old ready session")
    }

    try run("missing or invalid session timing fails closed") {
        typealias Recovery = BLESessionRecoveryPolicy
        let badProgress: [TimeInterval?] = [nil, -1, .nan, .infinity, -.infinity, 102]
        for (index, progress) in badProgress.enumerated() {
            try expect(Recovery.evaluate(link: .connected, phase: .ready,
                lastProgress: progress, exchangeDeadline: nil, now: 101) == .renew,
                "missing/invalid/backwards progress case \(index + 1) cannot keep a session")
        }
        for (index, now) in [TimeInterval(-1), .nan, .infinity, -.infinity, 99].enumerated() {
            try expect(Recovery.evaluate(link: .connected, phase: .ready,
                lastProgress: 100, exchangeDeadline: nil, now: now) == .renew,
                "invalid or rolled-back current clock case \(index + 1) requires recovery")
        }
        for (index, deadline) in [TimeInterval(-1), .nan, .infinity, -.infinity].enumerated() {
            try expect(Recovery.evaluate(link: .connected, phase: .ready,
                lastProgress: 100, exchangeDeadline: deadline, now: 101) == .renew,
                "invalid exchange deadline case \(index + 1) cannot keep a session")
        }
    }

    try run("lost cancellation callback has a bounded recovery budget") {
        typealias Recovery = BLESessionRecoveryPolicy
        try expect(!Recovery.retirementExpired(startedAt: 100, now: 100), "new retirement is still in budget")
        try expect(!Recovery.retirementExpired(startedAt: 100, now: 103.999), "wait while cancellation is inside four seconds")
        try expect(Recovery.retirementExpired(startedAt: 100, now: 104), "missing callback expires at exactly four seconds")
        try expect(Recovery.retirementExpired(startedAt: 100, now: 100 + 8 * 60 * 60), "overnight retirement cannot block indefinitely")
        for (index, invalid) in [TimeInterval(-1), .nan, .infinity, -.infinity].enumerated() {
            try expect(Recovery.retirementExpired(startedAt: invalid, now: 100), "invalid retirement start case \(index + 1) expires")
            try expect(Recovery.retirementExpired(startedAt: 100, now: invalid), "invalid retirement current time case \(index + 1) expires")
        }
        try expect(Recovery.retirementExpired(startedAt: 100, now: 99), "rolled-back retirement clock cannot preserve a lock")
    }

    try run("foreground takes over an overnight request and recovers once after release") {
        var visit = Visit(initiallyInBackground: true)
        visit.environment.hasRememberedPeripheral = true
        visit.beginForegroundTransition()
        let oldToken = visit.policy.attemptToken
        // Production cleanup first ends request ownership, then grants only a
        // connection opportunity. This policy never retains or replays an action.
        visit.policy.cancelCurrentVisit()
        visit.policy.backgroundRequestEnded(recoverConnection: true)
        let recoveryToken = visit.policy.attemptToken
        try expect(recoveryToken != oldToken && visit.policy.isPending, "request cleanup preserves a new foreground opportunity")
        visit.environment.isRetiring = true
        try visit.check(.none, "willEnterForeground alone cannot start Bluetooth work")
        visit.environment.isActive = true
        try visit.check(.none, "active still waits for the old peripheral release")
        try expect(!BLESessionRecoveryPolicy.retirementExpired(startedAt: 100, now: 103.999), "old transport owns its cancellation budget")
        try expect(BLESessionRecoveryPolicy.retirementExpired(startedAt: 100, now: 100 + 8 * 60 * 60), "delayed retirement must be reconciled on wake")
        visit.environment.isRetiring = false
        try visit.check(.connectRemembered, "after controller retirement reconciliation, make one direct recovery attempt")
        try expect(!visit.policy.rememberedConnectionFailed(for: oldToken), "stale request/visit failure cannot own the new fallback")
        try expect(visit.policy.rememberedConnectionFailed(for: recoveryToken), "new direct attempt can earn one fallback")
        visit.environment.isRetiring = true
        try visit.check(.none, "failed recovery also waits for cancellation before scanning")
        visit.environment.isRetiring = false
        try visit.check(.startScan, "recovery failure receives exactly one scan")
        try visit.check(.none, "scan completion does not loop")
        try expect(!visit.policy.rememberedConnectionFailed(for: recoveryToken), "late duplicate timeout cannot scan again")
    }

    try run("background request ending cannot start discovery while app stays backgrounded") {
        var visit = Visit(initiallyInBackground: true)
        let token = visit.policy.attemptToken
        visit.policy.backgroundRequestEnded(recoverConnection: true)
        try expect(!visit.policy.isPending && visit.policy.attemptToken == token, "background completion grants no foreground opportunity")
        try visit.check(.none, "late background timer cannot start scanning")
        visit.beginForegroundTransition()
        try visit.check(.none, "true foreground transition still waits for active")
        visit.environment.isActive = true
        try visit.check(.startScan, "next active foreground visit can recover normally")
    }

    try run("returning to background cancels a request recovery waiting for retirement") {
        var visit = Visit()
        visit.policy.cancelCurrentVisit()
        visit.policy.backgroundRequestEnded(recoverConnection: true)
        let token = visit.policy.attemptToken
        visit.environment.isRetiring = true
        try visit.check(.none, "foreground recovery waits for old cancellation")
        visit.enterBackground()
        visit.policy.backgroundRequestEnded(recoverConnection: true)
        visit.environment.isRetiring = false
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "old timeout cannot revive recovery after backgrounding")
        try visit.check(.none, "late release completion cannot scan in background")
    }

    for blocker in ["automatic setting disabled", "binding removed", "manual cancel"] {
        try run("foreground request recovery respects \(blocker)") {
            var visit = Visit()
            visit.environment.hasRememberedPeripheral = true
            visit.policy.cancelCurrentVisit()
            visit.policy.backgroundRequestEnded(recoverConnection: true)
            let token = visit.policy.attemptToken
            switch blocker {
            case "automatic setting disabled": visit.environment.enabled = false
            case "binding removed": visit.environment.hasBinding = false
            default: visit.policy.cancelCurrentVisit()
            }
            try visit.check(.none, "request completion cannot bypass the user's connection conditions")
            visit.environment.enabled = true
            visit.environment.hasBinding = true
            try expect(!visit.policy.rememberedConnectionFailed(for: token), "late failure cannot undo the blocked opportunity")
            try visit.check(.none, "condition change alone cannot recreate consumed recovery")
        }
    }

    try run("short foreground switch preserves a healthy connection without another attempt") {
        try expect(BLESessionRecoveryPolicy.evaluate(link: .connected, phase: .ready,
            lastProgress: 100, exchangeDeadline: nil, now: 102) == .keep,
            "brief background stay does not require a new handshake")
        var visit = Visit()
        visit.enterBackground()
        visit.beginForegroundTransition()
        visit.environment.isActive = true
        visit.environment.hasConnectionOrScan = true
        visit.policy.backgroundRequestEnded(recoverConnection: false)
        try visit.check(.none, "existing healthy connection consumes foreground opportunity")
        visit.environment.hasConnectionOrScan = false
        try visit.check(.none, "later callbacks cannot start an extra automatic attempt")
    }

    try run("successful or explicitly cancelled background request grants no recovery") {
        var visit = Visit()
        visit.policy.cancelCurrentVisit()
        let token = visit.policy.attemptToken
        visit.policy.backgroundRequestEnded(recoverConnection: false)
        try expect(visit.policy.attemptToken == token && !visit.policy.isPending, "non-recovery completion leaves a cancelled visit unchanged")
        try visit.check(.none, "acknowledged or explicitly cancelled operation does not reconnect")
        visit.policy.requestCurrentVisit()
        let pendingToken = visit.policy.attemptToken
        visit.policy.backgroundRequestEnded(recoverConnection: false)
        try expect(visit.policy.attemptToken == pendingToken && visit.policy.isPending, "non-recovery completion also preserves an independently pending opportunity")
    }

    try run("recovered request waits for Bluetooth then successful connection ends fallback") {
        var visit = Visit()
        visit.environment.hasRememberedPeripheral = true
        visit.environment.bluetoothReady = false
        visit.policy.cancelCurrentVisit()
        visit.policy.backgroundRequestEnded(recoverConnection: true)
        try visit.check(.none, "foreground completion cannot bypass powered-off Bluetooth")
        try expect(visit.policy.isPending, "Bluetooth readiness can arrive later in the same visit")
        visit.environment.bluetoothReady = true
        try visit.check(.connectRemembered, "one powered-on callback advances recovery")
        let token = visit.policy.attemptToken
        visit.policy.connectionSucceeded(for: token)
        try expect(!visit.policy.rememberedConnectionFailed(for: token), "success makes a later failure ineligible for initial fallback")
        try visit.check(.none, "duplicate active and completion callbacks do not scan")
    }

    try run("authenticated UUID persists across store instances and wins over legacy") {
        try withIsolatedDefaults { defaults in
            defaults.set(legacyID.uuidString, forKey: "VehicleBLE.selectedPeripheral")
            defaults.set(String(vehicle), forKey: "VehicleBLE.selectedVehicle")
            RememberedVehicleStore(defaults: defaults).rememberAuthenticated(peripheralID: authenticatedID, vehicleNumber: vehicle)
            let reloaded = RememberedVehicleStore(defaults: defaults)
            try expect(reloaded.candidate(for: vehicle) == authenticatedID, "new store reads authenticated cache before legacy candidate")
            try expect(reloaded.candidate(for: otherVehicle) == nil, "cache cannot cross vehicle bindings")
            var visit = Visit()
            visit.environment.hasRememberedPeripheral = reloaded.candidate(for: vehicle) != nil
            try visit.check(.connectRemembered, "persisted matching candidate enables direct connection")
        }
    }

    try run("0.2.4 selected UUID is a compatible candidate, not proof of authentication") {
        try withIsolatedDefaults { defaults in
            defaults.set(legacyID.uuidString, forKey: "VehicleBLE.selectedPeripheral")
            defaults.set(String(vehicle), forKey: "VehicleBLE.selectedVehicle")
            let candidate = RememberedVehicleStore(defaults: defaults).candidate(for: vehicle)
            try expect(candidate == legacyID, "same-binding legacy selected UUID remains usable")
            try expect(defaults.object(forKey: "VehicleBLE.authenticatedPeripheral") == nil, "candidate lookup does not invent successful authentication")
            try expect(defaults.object(forKey: "VehicleBLE.authenticatedVehicle") == nil, "candidate lookup does not promote legacy association")
            RememberedVehicleStore(defaults: defaults).rememberAuthenticated(peripheralID: authenticatedID, vehicleNumber: vehicle)
            try expect(RememberedVehicleStore(defaults: defaults).candidate(for: vehicle) == authenticatedID, "successful new authentication replaces legacy preference")
        }
    }

    for cache in ["authenticated", "selected"] {
        for invalid in ["wrong vehicle", "invalid UUID", "missing vehicle", "invalid vehicle"] {
            try run("reject \(cache) cache: \(invalid)") {
                try withIsolatedDefaults { defaults in
                    let peripheralKey = cache == "authenticated" ? "VehicleBLE.authenticatedPeripheral" : "VehicleBLE.selectedPeripheral"
                    let vehicleKey = cache == "authenticated" ? "VehicleBLE.authenticatedVehicle" : "VehicleBLE.selectedVehicle"
                    defaults.set(invalid == "invalid UUID" ? "not-a-uuid" : authenticatedID.uuidString, forKey: peripheralKey)
                    if invalid != "missing vehicle" {
                        defaults.set(invalid == "invalid vehicle" ? "invalid-number" : String(invalid == "wrong vehicle" ? otherVehicle : vehicle), forKey: vehicleKey)
                    }
                    let candidate = RememberedVehicleStore(defaults: defaults).candidate(for: vehicle)
                    try expect(candidate == nil, "unsafe cache entry is ignored")
                    var visit = Visit()
                    visit.environment.hasRememberedPeripheral = candidate != nil
                    try visit.check(.startScan, "invalid or differently bound cache must not direct-connect")
                }
            }
        }
    }

    try run("invalid authenticated cache can still use valid same-binding legacy candidate") {
        try withIsolatedDefaults { defaults in
            defaults.set("invalid", forKey: "VehicleBLE.authenticatedPeripheral")
            defaults.set(String(vehicle), forKey: "VehicleBLE.authenticatedVehicle")
            defaults.set(legacyID.uuidString, forKey: "VehicleBLE.selectedPeripheral")
            defaults.set(String(vehicle), forKey: "VehicleBLE.selectedVehicle")
            try expect(RememberedVehicleStore(defaults: defaults).candidate(for: vehicle) == legacyID, "valid associated legacy candidate survives malformed new cache")
        }
    }

    try run("clearing a changed binding removes authenticated and legacy candidates") {
        try withIsolatedDefaults { defaults in
            defaults.set(legacyID.uuidString, forKey: "VehicleBLE.selectedPeripheral")
            defaults.set(String(vehicle), forKey: "VehicleBLE.selectedVehicle")
            defaults.set("preserve", forKey: "SyntheticUnrelatedPreference")
            let first = RememberedVehicleStore(defaults: defaults)
            first.rememberAuthenticated(peripheralID: authenticatedID, vehicleNumber: vehicle)
            first.clear()
            let second = RememberedVehicleStore(defaults: defaults)
            try expect(second.candidate(for: vehicle) == nil, "old binding cannot resurrect either cache")
            try expect(second.candidate(for: otherVehicle) == nil, "new binding cannot inherit either cache")
            for key in ["VehicleBLE.authenticatedPeripheral", "VehicleBLE.authenticatedVehicle", "VehicleBLE.selectedPeripheral", "VehicleBLE.selectedVehicle"] {
                try expect(defaults.object(forKey: key) == nil, "clear removes \(key)")
            }
            try expect(defaults.string(forKey: "SyntheticUnrelatedPreference") == "preserve", "clear only touches its four owned preference keys")
        }
    }

    print("PASS: \(scenarios) automatic-connect lifecycle/cache scenarios, \(checks) assertions.")
    print("Pure policy only; Bluetooth communication and physical vehicle behavior are not tested.")
} catch let AutoConnectTestFailure.failed(label) {
    fputs("FAIL: \(label)\n", stderr)
    exit(1)
} catch {
    fputs("FAIL: unexpected auto-connect test error\n", stderr)
    exit(1)
}
