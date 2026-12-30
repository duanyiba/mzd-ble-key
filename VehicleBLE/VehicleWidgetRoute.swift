import Foundation

/// A widget link carries only a requested screen/action, never vehicle credentials.
enum VehicleWidgetAction: String, CaseIterable {
    case unlock, lock, trunk

    var title: String {
        switch self {
        case .unlock: return "开锁"
        case .lock: return "上锁"
        case .trunk: return "后备箱控制"
        }
    }

    var systemImage: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .lock: return "lock.fill"
        case .trunk: return "car.fill"
        }
    }
}

/// Three user-facing trunk choices all send the original single trunk control
/// command. They are request labels, not separately verified open/close opcodes.
enum VehicleTrunkRequestMode: String, CaseIterable, Equatable {
    case open, close, toggle

    var title: String {
        switch self {
        case .open: return "打开后备箱"
        case .close: return "关闭后备箱"
        case .toggle: return "切换后备箱"
        }
    }

    /// The open/close shortcuts must not imply a direction command that does
    /// not exist in the captured protocol. Repeated taps only flip the tailgate
    /// if the vehicle implements the generic 0x83 control as a state toggle.
    var resultTitle: String {
        switch self {
        case .open, .close: return "\(title)（发送切换指令）"
        case .toggle: return title
        }
    }
}

/// An explicit user request. Fixed actions never consult the reported lock state.
/// This type is shared by the app and widget extension; keep it free of app-only types.
enum VehicleActionRequest: Equatable {
    case direct(VehicleWidgetAction)
    case toggleLock
    case trunkControl(VehicleTrunkRequestMode)

    var title: String {
        switch self {
        case .direct(let action): return action.title
        case .toggleLock: return "切换上锁"
        case .trunkControl(let mode): return mode.title
        }
    }

    /// Fixed actions are already known before sending. Toggle lock has no
    /// selected action until a fresh status report resolves it.
    var fixedAction: VehicleWidgetAction? {
        switch self {
        case .direct(let action): return action
        case .toggleLock: return nil
        case .trunkControl: return .trunk
        }
    }

    /// Used only for the local display-only crash marker. Nothing is replayed.
    /// The legacy unlock / lock / trunk keys stay readable after an update.
    var persistenceKey: String {
        switch self {
        case .direct(let action): return action.rawValue
        case .toggleLock: return "toggleLock"
        case .trunkControl(.open): return "trunkOpen"
        case .trunkControl(.close): return "trunkClose"
        case .trunkControl(.toggle): return "trunkToggle"
        }
    }

    init?(persistenceKey: String) {
        switch persistenceKey {
        case "toggleLock": self = .toggleLock
        case "trunkOpen": self = .trunkControl(.open)
        case "trunkClose": self = .trunkControl(.close)
        case "trunkToggle": self = .trunkControl(.toggle)
        default:
            guard let action = VehicleWidgetAction(rawValue: persistenceKey) else { return nil }
            self = .direct(action)
        }
    }

    /// A resolved lock toggle reports the selected direction. Unresolved toggle
    /// and trunk requests keep their explicit request label instead of guessing.
    func resultTitle(selectedAction: VehicleWidgetAction?) -> String {
        switch self {
        case .direct(let action):
            return action.title
        case .toggleLock:
            return selectedAction?.title ?? title
        case .trunkControl(let mode):
            return mode.resultTitle
        }
    }
}

enum VehicleWidgetRoute: Equatable {
    case panel
    case action(VehicleWidgetAction)

    /// Exact canonical URLs reject extra parameters, credentials, ports and encoded aliases.
    static func parse(_ url: URL) -> VehicleWidgetRoute? {
        switch url.absoluteString {
        case "vehicleble://widget/panel": return .panel
        case "vehicleble://widget/unlock": return .action(.unlock)
        case "vehicleble://widget/lock": return .action(.lock)
        case "vehicleble://widget/trunk": return .action(.trunk)
        default: return nil
        }
    }

    var url: URL {
        let path: String
        switch self {
        case .panel: path = "panel"
        case .action(let action): path = action.rawValue
        }
        // All paths above are fixed source constants, not external input.
        return URL(string: "vehicleble://widget/" + path)!
    }
}
