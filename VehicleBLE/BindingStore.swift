import Foundation
import Security

/// Only the local BLE binding is retained. Account credentials are never imported.
struct BindingCredentials: Codable, CustomStringConvertible, CustomDebugStringConvertible {
    let keyBytes: [UInt8]
    let deviceNumber: UInt64
    let carRole: String?

    var description: String { "BindingCredentials(redacted)" }
    var debugDescription: String { description }

    private enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version"
        case key = "bt_code"
        case device = "dev_name"
        case role = "car_role"
    }

    private init(key: String, device: String, role: String?) throws {
        let characters = Array(key.utf8)
        guard characters.count == 32,
              characters.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw BindingStoreError.invalidKey
        }
        var parsed: [UInt8] = []
        for index in stride(from: 0, to: characters.count, by: 2) {
            guard let byte = UInt8(String(decoding: characters[index..<(index + 2)], as: UTF8.self), radix: 16) else {
                throw BindingStoreError.invalidKey
            }
            parsed.append(byte)
        }
        guard !device.isEmpty, device.utf8.count <= 20,
              device.utf8.allSatisfy({ (48...57).contains($0) }),
              let identifier = UInt64(device) else {
            throw BindingStoreError.invalidDevice
        }
        if let role {
            guard (1...3).contains(role.utf8.count),
                  role.utf8.allSatisfy({ (48...57).contains($0) }) else {
                throw BindingStoreError.invalidDocument
            }
        }
        keyBytes = parsed
        deviceNumber = identifier
        carRole = role
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(Int.self, forKey: .formatVersion) == 1 else {
            throw BindingStoreError.unsupportedVersion
        }
        let key = try container.decode(String.self, forKey: .key)
        let device: String
        if let text = try? container.decode(String.self, forKey: .device) {
            device = text
        } else {
            device = String(try container.decode(UInt64.self, forKey: .device))
        }
        let role: String?
        if !container.contains(.role) {
            role = nil
        } else if try container.decodeNil(forKey: .role) {
            role = nil
        } else if let text = try? container.decode(String.self, forKey: .role) {
            role = text
        } else {
            role = String(try container.decode(Int.self, forKey: .role))
        }
        try self.init(key: key, device: device, role: role)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .formatVersion)
        try container.encode(keyBytes.map { String(format: "%02x", $0) }.joined(), forKey: .key)
        // A string keeps the identifier exact in JSON tools that use Double for numbers.
        try container.encode(String(deviceNumber), forKey: .device)
        try container.encodeIfPresent(carRole, forKey: .role)
    }

    static func imported(from data: Data) throws -> BindingCredentials {
        guard data.count <= BindingStore.maximumImportBytes else { throw BindingStoreError.tooLarge }
        var format = PropertyListSerialization.PropertyListFormat.xml
        if let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
           format == .xml || format == .binary,
           let plist = object as? [String: Any] {
            if let version = plist["format_version"], decimalString(version) != "1" {
                throw BindingStoreError.unsupportedVersion
            }
            guard let key = plist["bt_code"] as? String else { throw BindingStoreError.invalidKey }
            guard let device = decimalString(plist["dev_name"]) else { throw BindingStoreError.invalidDevice }
            let role = decimalString(plist["car_role"])
            if plist["car_role"] != nil && role == nil { throw BindingStoreError.invalidDocument }
            return try BindingCredentials(key: key, device: device, role: role)
        }
        do {
            return try JSONDecoder().decode(BindingCredentials.self, from: data)
        } catch let error as BindingStoreError {
            throw error
        } catch {
            // Do not propagate parser diagnostics that could quote imported values.
            throw BindingStoreError.invalidDocument
        }
    }

    private static func decimalString(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber {
            guard CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
            let type = String(cString: value.objCType)
            guard type != "f" && type != "d" else { return nil }
            return value.stringValue
        }
        return nil
    }
}

enum BindingStoreError: LocalizedError {
    case tooLarge, invalidDocument, unsupportedVersion, invalidKey, invalidDevice
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .tooLarge: return "绑定文件过大，请使用不超过 2 MB 的 JSON 或原 App 偏好文件。"
        case .invalidDocument: return "无法识别绑定文件，请选择 binding.json 或原 App 的 plist。"
        case .unsupportedVersion: return "不支持此绑定文件版本，需要 format_version 为 1。"
        case .invalidKey: return "绑定文件中的蓝牙密钥格式无效，需要 32 位十六进制字符。"
        case .invalidDevice: return "绑定文件中的设备标识无效，需要 UInt64 范围内的十进制整数。"
        case .keychain(let status) where status == errSecMissingEntitlement:
            return "签名缺少钥匙串权限（系统状态 \(status)）。请使用与 App 标识匹配的描述文件重新签名安装。"
        case .keychain(let status): return "无法访问本机安全存储（系统状态 \(status)），请解锁 iPhone 后重试。"
        }
    }
}

/// Called synchronously by BLEController on its main queue. No values are published to UI.
final class BindingStore {
    static let shared = BindingStore()
    static let maximumImportBytes = 2 * 1_024 * 1_024
    private(set) var credentials: BindingCredentials?

    private let service = "com.local.vehicleble.local-binding"
    private let account = "bound-vehicle-v1"
    private init() {}

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    @discardableResult
    func load() throws -> BindingCredentials? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound {
            credentials = nil
            return nil
        }
        guard status == errSecSuccess else { throw BindingStoreError.keychain(status) }
        guard let data = result as? Data, data.count <= Self.maximumImportBytes else {
            throw BindingStoreError.invalidDocument
        }
        let loaded: BindingCredentials
        do {
            loaded = try JSONDecoder().decode(BindingCredentials.self, from: data)
        } catch {
            throw BindingStoreError.invalidDocument
        }
        credentials = loaded
        return loaded
    }

    @discardableResult
    func save(data: Data) throws -> BindingCredentials {
        guard data.count <= Self.maximumImportBytes else { throw BindingStoreError.tooLarge }
        let parsed = try BindingCredentials.imported(from: data)
        let encoded = try JSONEncoder().encode(parsed)
        let changes: [String: Any] = [
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            changes.forEach { item[$0.key] = $0.value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw BindingStoreError.keychain(status) }
        // The previous binding stays intact on validation or Keychain failure.
        credentials = parsed
        return parsed
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BindingStoreError.keychain(status)
        }
        credentials = nil
    }
}
