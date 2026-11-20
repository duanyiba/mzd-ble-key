import Foundation

struct DiscoveredDevice: Identifiable {
    let id: UUID
    var name: String
    var rssi: Int
}

struct DiscoveredCharacteristic: Identifiable {
    let id: String
    let uuid: String
    let properties: String
}

struct DiscoveredService: Identifiable {
    let id: String
    let uuid: String
    let characteristics: [DiscoveredCharacteristic]
}

enum BLEConnectionPhase: String {
    case idle, scanning, connecting, discovering, subscribing, authenticating, ready
    case reconnecting, disconnected, unavailable
}

enum VehicleCommand: String, CaseIterable, Identifiable {
    case unlock, lock, startEngine, stopEngine, openTrunk, openWindows, closeWindows

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unlock: return "开锁"
        case .lock: return "上锁"
        case .startEngine: return "启动发动机"
        case .stopEngine: return "熄火"
        case .openTrunk: return "后备箱控制"
        case .openWindows: return "降窗"
        case .closeWindows: return "升窗"
        }
    }

    var systemImage: String {
        switch self {
        case .unlock: return "lock.open.fill"
        case .lock: return "lock.fill"
        case .startEngine: return "power"
        case .stopEngine: return "stop.fill"
        case .openTrunk: return "car.fill"
        case .openWindows: return "arrow.down.to.line"
        case .closeWindows: return "arrow.up.to.line"
        }
    }

    var requiresConfirmation: Bool {
        self == .startEngine || self == .stopEngine
    }
}
