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
