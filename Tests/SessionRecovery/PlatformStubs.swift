import Foundation

// Shadow only the SDK clock name at test compile time. The production
// VehicleElapsedClock implementation is compiled unchanged and observes elapsed
// time through this minimal Instant/Duration interface, including simulated sleep.
enum ContinuousClock {
    struct Instant {
        fileprivate let seconds: TimeInterval
        func duration(to other: Instant) -> Duration { .seconds(other.seconds - seconds) }
    }
    private static var simulatedSleep: TimeInterval = 0
    static var now: Instant {
        Instant(seconds: ProcessInfo.processInfo.systemUptime + simulatedSleep)
    }
    static func advance(by seconds: TimeInterval) {
        precondition(Thread.isMainThread && seconds.isFinite && seconds >= 0)
        simulatedSleep += seconds
    }
}

// These in-memory substitutes deliberately import neither CoreBluetooth/UIKit
// nor Security. No fixture can discover, connect to, or write to a real vehicle.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}

// Shadow Foundation.UserDefaults so the real controller cannot touch any user's
// persisted defaults. Only the synthetic dictionary below is ever consulted.
final class UserDefaults {
    static let standard = UserDefaults()
    private var storage: [String: Any] = [:]
    func object(forKey key: String) -> Any? { storage[key] }
    func string(forKey key: String) -> String? { storage[key] as? String }
    func bool(forKey key: String) -> Bool { storage[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { storage[key] = value }
    func removeObject(forKey key: String) { storage.removeValue(forKey: key) }
    func reset() { storage.removeAll() }
}

struct UIBackgroundTaskIdentifier: Equatable {
    let value: Int
    static let invalid = Self(value: -1)
}
final class UIApplication {
    enum State { case active, inactive, background }
    static let shared = UIApplication()
    static let didEnterBackgroundNotification = Notification.Name("synthetic.background")
    static let willEnterForegroundNotification = Notification.Name("synthetic.foreground")
    static let didBecomeActiveNotification = Notification.Name("synthetic.active")
    var applicationState: State = .active
    private var nextTask = 0
    func beginBackgroundTask(withName: String?, expirationHandler: (() -> Void)?) -> UIBackgroundTaskIdentifier {
        nextTask += 1
        return .init(value: nextTask)
    }
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {}
}

enum CBManagerState { case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn }
enum CBPeripheralState { case disconnected, connecting, connected, disconnecting }
enum CBCharacteristicWriteType { case withResponse, withoutResponse }
struct CBCharacteristicProperties: OptionSet {
    let rawValue: UInt
    static let read = Self(rawValue: 1 << 0)
    static let write = Self(rawValue: 1 << 1)
    static let writeWithoutResponse = Self(rawValue: 1 << 2)
    static let notify = Self(rawValue: 1 << 3)
    static let indicate = Self(rawValue: 1 << 4)
    static let broadcast = Self(rawValue: 1 << 5)
    static let authenticatedSignedWrites = Self(rawValue: 1 << 6)
    static let extendedProperties = Self(rawValue: 1 << 7)
    static let notifyEncryptionRequired = Self(rawValue: 1 << 8)
    static let indicateEncryptionRequired = Self(rawValue: 1 << 9)
}
struct CBUUID: Equatable, Hashable {
    let uuidString: String
    init(string: String) { uuidString = string.uppercased() }
}
protocol CBCentralManagerDelegate: AnyObject {}
protocol CBPeripheralDelegate: AnyObject {}
let CBCentralManagerOptionRestoreIdentifierKey = "synthetic.restore"
let CBCentralManagerOptionShowPowerAlertKey = "synthetic.alert"
let CBCentralManagerScanOptionAllowDuplicatesKey = "synthetic.duplicates"
let CBCentralManagerRestoredStatePeripheralsKey = "synthetic.peripherals"
let CBAdvertisementDataManufacturerDataKey = "synthetic.manufacturer"
let CBAdvertisementDataLocalNameKey = "synthetic.name"

final class CBService {
    let uuid: CBUUID
    var characteristics: [CBCharacteristic]?
    init(_ uuid: String, characteristics: [CBCharacteristic] = []) {
        self.uuid = CBUUID(string: uuid)
        self.characteristics = characteristics
    }
}
final class CBCharacteristic {
    let uuid: CBUUID
    var properties: CBCharacteristicProperties = [.write, .notify]
    var isNotifying = false
    var value: Data?
    init(_ uuid: String = "03F0") { self.uuid = CBUUID(string: uuid) }
}
final class CBPeripheral {
    let identifier: UUID
    var name: String? = "Synthetic fixture"
    var state: CBPeripheralState = .disconnected
    weak var delegate: CBPeripheralDelegate?
    var services: [CBService]?
    var writes: [[UInt8]] = []
    var serviceDiscoveries = 0
    init(identifier: UUID) { self.identifier = identifier }
    func discoverServices(_ services: [CBUUID]?) { serviceDiscoveries += 1 }
    func discoverCharacteristics(_ characteristics: [CBUUID]?, for service: CBService) {}
    func maximumWriteValueLength(for type: CBCharacteristicWriteType) -> Int { 64 }
    func setNotifyValue(_ enabled: Bool, for characteristic: CBCharacteristic) { characteristic.isNotifying = enabled }
    func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: CBCharacteristicWriteType) {
        writes.append(Array(data))
    }
    var commandWrites: Int { writes.filter { $0.first == 0x02 }.count }
}
final class CBCentralManager {
    static var instances: [CBCentralManager] = []
    weak var delegate: CBCentralManagerDelegate?
    var state: CBManagerState = .unknown
    var isScanning = false
    var peripherals: [UUID: CBPeripheral] = [:]
    var connectionRequests = 0
    var cancellationRequests = 0
    var scanRequests = 0
    init(delegate: CBCentralManagerDelegate?, queue: DispatchQueue?, options: [String: Any]?) {
        self.delegate = delegate
        Self.instances.append(self)
    }
    func retrievePeripherals(withIdentifiers identifiers: [UUID]) -> [CBPeripheral] {
        identifiers.map {
            if let existing = peripherals[$0] { return existing }
            let fresh = CBPeripheral(identifier: $0)
            peripherals[$0] = fresh
            return fresh
        }
    }
    func connect(_ peripheral: CBPeripheral, options: [String: Any]?) {
        connectionRequests += 1
        peripheral.state = .connecting
    }
    func cancelPeripheralConnection(_ peripheral: CBPeripheral) {
        cancellationRequests += 1
        peripheral.state = .disconnecting
        // Intentionally no completion callback: this is the reported failure.
    }
    func scanForPeripherals(withServices: [CBUUID]?, options: [String: Any]?) {
        isScanning = true
        scanRequests += 1
    }
    func stopScan() { isScanning = false }
}

struct BindingCredentials {
    let keyBytes: [UInt8] = Array(repeating: 0xA5, count: 16)
    let deviceNumber: UInt64 = 42
}
final class BindingStore {
    static let shared = BindingStore()
    var credentials: BindingCredentials? = BindingCredentials()
    var availableCredentials: BindingCredentials? = BindingCredentials()
    var failNextLoad = false
    var loadCount = 0
    enum SyntheticReadError: Error { case temporarilyUnavailable }
    func load() throws -> BindingCredentials? {
        loadCount += 1
        if failNextLoad {
            failNextLoad = false
            throw SyntheticReadError.temporarilyUnavailable
        }
        credentials = availableCredentials
        return credentials
    }
    func save(data: Data) throws -> BindingCredentials { credentials = BindingCredentials(); return credentials! }
    func clear() throws { credentials = nil; availableCredentials = nil }
}

// A protocol-shape stub, not an encryption implementation. Its output exists
// solely so tests can count the real controller's handshake/control write calls.
enum TBoxCodec {
    struct Context {}
    static func makeContext(key: [UInt8], challenge: [UInt8]) throws -> Context { Context() }
    static func pack(_ payload: [UInt8], context: inout Context) throws -> [UInt8] {
        Array(repeating: 0, count: 16)
    }
    static func header(type: UInt8, subtype: UInt8, sequence: UInt16) -> [UInt8] {
        [type, subtype, UInt8(sequence >> 8), UInt8(sequence & 255)]
    }
    static func commandPayload(_ command: VehicleCommand, engineDuration: UInt8? = nil) throws -> [UInt8] { [0, 0] }
    static func acknowledgementOpcode(for command: VehicleCommand) -> UInt8 { 0x81 }
    static func isWashRepairEnabled(statusWord: UInt32) -> Bool { false }
    static func originalAllowsEngineStart(statusWord: UInt32) -> Bool { true }
}
