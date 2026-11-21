import Foundation

/// One bounded discovery request per real foreground visit. This value type has
/// no Bluetooth, UIKit, timers or vehicle-command side effects.
struct ForegroundAutoConnectPolicy {
    enum Decision: Equatable {
        case none
        case startScan
    }

    private(set) var isPending: Bool
    private var isInBackground: Bool

    init(initiallyInBackground: Bool = false) {
        isInBackground = initiallyInBackground
        isPending = !initiallyInBackground
    }

    mutating func enteredBackground() {
        isInBackground = true
        isPending = false
    }

    mutating func enteredForeground() {
        // An interruption such as a permission prompt or Control Center does not
        // enter the background and must not undo a deliberate cancellation.
        guard isInBackground else { return }
        isInBackground = false
        isPending = true
    }

    mutating func cancelCurrentVisit() {
        isPending = false
    }

    /// Used only when the user explicitly enables the setting again.
    mutating func requestCurrentVisit() {
        guard !isInBackground else { return }
        isPending = true
    }

    mutating func evaluate(
        enabled: Bool, hasBinding: Bool, isActive: Bool, bluetoothReady: Bool,
        hasConnectionOrScan: Bool, isRetiring: Bool
    ) -> Decision {
        guard isPending else { return .none }
        guard enabled else {
            isPending = false
            return .none
        }
        guard !isInBackground, isActive else { return .none }
        guard hasBinding, !hasConnectionOrScan else {
            isPending = false
            return .none
        }
        // Wait for initial Bluetooth permission/state and previous cancellation
        // callbacks without spending this visit's single discovery request.
        guard bluetoothReady, !isRetiring else { return .none }
        isPending = false
        return .startScan
    }
}
