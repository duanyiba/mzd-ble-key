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
