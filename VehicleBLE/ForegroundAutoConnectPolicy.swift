import Foundation

/// Process-local elapsed time including device sleep. Never persist these readings.
enum VehicleElapsedClock {
    private static let origin = ContinuousClock.now

    static var now: TimeInterval {
        let start = origin
        let parts = start.duration(to: ContinuousClock.now).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

/// Decide whether an existing link can be adopted before a fresh user request.
/// A renewal is connection work only. No vehicle command is stored here.
enum BLESessionRecoveryPolicy {
    enum Link { case disconnected, disconnecting, connecting, connected }
    enum Phase { case connecting, discovering, subscribing, authenticating, ready, other }
    enum Decision: Equatable { case keep, renew }
    static let releaseTimeout: TimeInterval = 4
    static let progressTimeout: TimeInterval = 15
    static let readyIdleLimit: TimeInterval = 300

    static func evaluate(link: Link, phase: Phase, lastProgress: TimeInterval?,
                         exchangeDeadline: TimeInterval?, now: TimeInterval) -> Decision {
        guard let progress = lastProgress, progress.isFinite, progress >= 0,
              now.isFinite, now >= progress else { return .renew }
        if let deadline = exchangeDeadline, !deadline.isFinite || now >= deadline { return .renew }
        switch (link, phase) {
        case (.connecting, .connecting), (.connected, .discovering),
             (.connected, .subscribing), (.connected, .authenticating):
            return now - progress < progressTimeout ? .keep : .renew
        case (.connected, .ready):
            return now - progress < readyIdleLimit ? .keep : .renew
        default:
            return .renew
        }
    }

    static func retirementExpired(startedAt: TimeInterval, now: TimeInterval) -> Bool {
        guard startedAt.isFinite, startedAt >= 0, now.isFinite, now >= startedAt else { return true }
        return now - startedAt >= releaseTimeout
    }
}

/// Stores only peripheral/vehicle identifiers. Credentials remain in Keychain.
/// A legacy selected peripheral is a previously matched candidate, not proof of
/// authentication; every returned candidate must complete a fresh handshake.
struct RememberedVehicleStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func candidate(for vehicleNumber: UInt64) -> UUID? {
        let vehicle = String(vehicleNumber)
        for (peripheralKey, vehicleKey) in [
            ("VehicleBLE.authenticatedPeripheral", "VehicleBLE.authenticatedVehicle"),
            ("VehicleBLE.selectedPeripheral", "VehicleBLE.selectedVehicle")
        ] {
            guard defaults.string(forKey: vehicleKey) == vehicle,
                  let text = defaults.string(forKey: peripheralKey),
                  let id = UUID(uuidString: text) else { continue }
            return id
        }
        return nil
    }

    func rememberAuthenticated(peripheralID: UUID, vehicleNumber: UInt64) {
        defaults.set(peripheralID.uuidString, forKey: "VehicleBLE.authenticatedPeripheral")
        defaults.set(String(vehicleNumber), forKey: "VehicleBLE.authenticatedVehicle")
    }

    func clear() {
        for key in ["VehicleBLE.authenticatedPeripheral", "VehicleBLE.authenticatedVehicle",
                    "VehicleBLE.selectedPeripheral", "VehicleBLE.selectedVehicle"] {
            defaults.removeObject(forKey: key)
        }
    }
}

/// At most one remembered connection and one fallback scan per foreground visit.
/// Tokens prevent a late failure from reviving a canceled or completed attempt.
/// This type has no Bluetooth, UIKit, timers or vehicle-command side effects.
struct ForegroundAutoConnectPolicy {
    enum Decision: Equatable {
        case none
        case connectRemembered
        case startScan
    }

    private enum Stage: Equatable {
        case waiting, connectingRemembered, waitingForFallback, scanning, finished
    }

    private var stage: Stage
    private var isInBackground: Bool
    private(set) var attemptToken = UUID()
    var isPending: Bool { stage == .waiting || stage == .waitingForFallback }

    init(initiallyInBackground: Bool = false) {
        isInBackground = initiallyInBackground
        stage = initiallyInBackground ? .finished : .waiting
    }

    mutating func enteredBackground() {
        isInBackground = true
        cancelCurrentVisit()
    }

    mutating func enteredForeground() {
        // Permission prompts and Control Center do not create a new visit.
        guard isInBackground else { return }
        isInBackground = false
        requestCurrentVisit()
    }

    mutating func cancelCurrentVisit() {
        attemptToken = UUID()
        stage = .finished
    }

    /// Only a true foreground transition or an explicit user request starts over.
    mutating func requestCurrentVisit() {
        guard !isInBackground else { return }
        attemptToken = UUID()
        stage = .waiting
    }

    mutating func backgroundRequestEnded(recoverConnection: Bool) {
        if recoverConnection { requestCurrentVisit() }
    }

    /// Take ownership of the system's unfinished restored connection, without
    /// issuing another connect or handshake. Only this visit gains one fallback.
    mutating func adoptRestoredConnection(
        enabled: Bool, hasBinding: Bool, isActive: Bool, isAuthenticated: Bool,
        isCurrentRestoredPeripheral: Bool
    ) -> Bool {
        guard stage == .waiting, !isInBackground, enabled, hasBinding, isActive,
              !isAuthenticated, isCurrentRestoredPeripheral else { return false }
        stage = .connectingRemembered
        return true
    }

    @discardableResult
    mutating func rememberedConnectionFailed(for token: UUID) -> Bool {
        guard token == attemptToken, !isInBackground, stage == .connectingRemembered else { return false }
        stage = .waitingForFallback
        return true
    }

    mutating func connectionSucceeded(for token: UUID) {
        guard token == attemptToken else { return }
        stage = .finished
    }

    mutating func evaluate(
        enabled: Bool, hasBinding: Bool, isActive: Bool, bluetoothReady: Bool,
        hasConnectionOrScan: Bool, isRetiring: Bool,
        hasRememberedPeripheral: Bool = false
    ) -> Decision {
        guard enabled else {
            if stage != .finished { cancelCurrentVisit() }
            return .none
        }
        guard isPending, !isInBackground, isActive else { return .none }
        guard hasBinding, !hasConnectionOrScan else {
            stage = .finished
            return .none
        }
        // Cancellation of the old connection must finish before fallback scans.
        guard bluetoothReady, !isRetiring else { return .none }
        if stage == .waiting, hasRememberedPeripheral {
            stage = .connectingRemembered
            return .connectRemembered
        }
        stage = .scanning
        return .startScan
    }
}
