import Foundation

// Synthetic values only. Exercise the production parser and encoder without
// instantiating BindingStore.shared or calling any Keychain operation.
enum BindingTestFailure: Error {
    case failed(String)
}

enum ExpectedImportError {
    case tooLarge, invalidDocument, unsupportedVersion, invalidKey, invalidDevice

    func matches(_ error: BindingStoreError) -> Bool {
        switch (self, error) {
        case (.tooLarge, .tooLarge), (.invalidDocument, .invalidDocument),
             (.unsupportedVersion, .unsupportedVersion), (.invalidKey, .invalidKey),
             (.invalidDevice, .invalidDevice): return true
        default: return false
        }
    }
}

var checks = 0
func expect(_ condition: Bool, _ label: String) throws {
    checks += 1
    guard condition else { throw BindingTestFailure.failed(label) }
}

func expectRejected(_ data: Data, as expected: ExpectedImportError, _ label: String) throws {
    do {
        _ = try BindingCredentials.imported(from: data)
    } catch let error as BindingStoreError {
        try expect(expected.matches(error), label)
        return
    } catch {
        // Never print a decoder diagnostic that might contain input values.
        throw BindingTestFailure.failed("parser leaked an unexpected error type")
    }
    throw BindingTestFailure.failed(label)
}

let syntheticKey = "00112233445566778899AABBCCDDEEFF"
let expectedKey: [UInt8] = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                            0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]

func jsonDocument(device: String = "\"9007199254740993\"", role: String? = "\"0\"",
                  key: String = syntheticKey, version: Int = 1) -> Data {
    let roleField = role.map { ",\n  \"car_role\": \($0)" } ?? ""
    return Data("""
    {
      "format_version": \(version),
      "bt_code": "\(key)",
      "dev_name": \(device)\(roleField),
      "account": "synthetic-account-not-real",
      "password": "synthetic-password-not-real",
      "access_token": "synthetic-token-not-real",
      "unrelated": {"nested": "not-imported"}
    }
    """.utf8)
}

func checkParsed(_ parsed: BindingCredentials, device: UInt64, role: String?, _ label: String) throws {
    try expect(parsed.keyBytes == expectedKey, label + " key parsing")
    try expect(parsed.deviceNumber == device, label + " integer precision")
    try expect(parsed.carRole == role, label + " role")
    try expect(parsed.description == "BindingCredentials(redacted)", "description redaction")
    try expect(parsed.debugDescription == "BindingCredentials(redacted)", "debug description redaction")

    let encoded = try JSONEncoder().encode(parsed)
    guard let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        throw BindingTestFailure.failed("encoder must produce an object")
    }
    var allowedFields: Set<String> = ["format_version", "bt_code", "dev_name"]
    if role != nil { allowedFields.insert("car_role") }
    try expect(Set(object.keys) == allowedFields, "serialization keeps only allowed fields")
    try expect(object["dev_name"] as? String == String(device), "serialization preserves integer as string")
    try expect(object["bt_code"] as? String == syntheticKey.lowercased(), "serialization normalizes hex")
    try expect(object["car_role"] as? String == role, "serialization retains optional role")
    try expect((object["format_version"] as? NSNumber)?.intValue == 1, "serialization uses version one")
}

do {
    // String and numeric UInt64 values, including values above Double's exact range.
    try checkParsed(BindingCredentials.imported(from: jsonDocument(device: "\"18446744073709551615\"")),
                    device: UInt64.max, role: "0", "JSON string UInt64 maximum")
    try checkParsed(BindingCredentials.imported(from: jsonDocument(device: "9007199254740993", role: "1")),
                    device: 9_007_199_254_740_993, role: "1", "JSON numeric identifier")
    try checkParsed(BindingCredentials.imported(from: jsonDocument(device: "18446744073709551615")),
                    device: UInt64.max, role: "0", "JSON numeric UInt64 maximum")
    try checkParsed(BindingCredentials.imported(from: jsonDocument(role: nil)),
                    device: 9_007_199_254_740_993, role: nil, "JSON absent role")
    try checkParsed(BindingCredentials.imported(from: jsonDocument(role: "null")),
                    device: 9_007_199_254_740_993, role: nil, "JSON null role")

    // Leading/trailing whitespace and multiline pasted text use the same parser.
    var pastedJSON = Data(" \t\n\r\n".utf8)
    pastedJSON.append(jsonDocument())
    pastedJSON.append(Data("\n\t  \r\n".utf8))
    try checkParsed(BindingCredentials.imported(from: pastedJSON),
                    device: 9_007_199_254_740_993, role: "0", "pasted JSON")

    let preferences: [String: Any] = [
        "bt_code": syntheticKey,
        "dev_name": "9007199254740993",
        "car_role": "2",
        "account": "synthetic-account-not-real",
        "password": "synthetic-password-not-real",
        "access_token": "synthetic-token-not-real"
    ]
    for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
        let data = try PropertyListSerialization.data(fromPropertyList: preferences, format: format, options: 0)
        try checkParsed(BindingCredentials.imported(from: data),
                        device: 9_007_199_254_740_993, role: "2", "plist string identifier")
    }
    var numericPreferences = preferences
    numericPreferences["format_version"] = 1
    numericPreferences["dev_name"] = NSNumber(value: UInt64(9_007_199_254_740_993))
    numericPreferences["car_role"] = 3
    for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
        let data = try PropertyListSerialization.data(fromPropertyList: numericPreferences, format: format, options: 0)
        try checkParsed(BindingCredentials.imported(from: data),
                        device: 9_007_199_254_740_993, role: "3", "plist numeric identifier")
    }

    let pastedXML = Data("""

      <plist version="1.0">
        <dict>
          <key>bt_code</key><string>\(syntheticKey)</string>
          <key>dev_name</key><string>9007199254740993</string>
        </dict>
      </plist>

    """.utf8)
    try checkParsed(BindingCredentials.imported(from: pastedXML),
                    device: 9_007_199_254_740_993, role: nil, "pasted multiline XML")

    for (index, invalid) in ["", " \t\n", "{", "[]", "{\"format_version\":1}",
                            "{\"format_version\":1,\"bt_code\":\"\(syntheticKey)\"}",
                            "{\"bt_code\":\"\(syntheticKey)\",\"dev_name\":\"123\"}"].enumerated() {
        try expectRejected(Data(invalid.utf8), as: .invalidDocument,
                           "invalid JSON or missing field case \(index + 1)")
    }
    let openStep = Data("{ bt_code = \"\(syntheticKey)\"; dev_name = \"123\"; }".utf8)
    try expectRejected(openStep, as: .invalidDocument, "unsupported OpenStep plist")
    try expectRejected(jsonDocument(version: 2), as: .unsupportedVersion, "unsupported JSON version")
    try expectRejected(jsonDocument(key: String(repeating: "0", count: 31)), as: .invalidKey, "short key")
    try expectRejected(jsonDocument(key: String(repeating: "G", count: 32)), as: .invalidKey, "nonhex key")
    try expectRejected(jsonDocument(key: String(repeating: "é", count: 32)), as: .invalidKey, "nonASCII key")
    try expectRejected(jsonDocument(device: "\"18446744073709551616\""), as: .invalidDevice, "string identifier overflow")
    try expectRejected(jsonDocument(device: "18446744073709551616"), as: .invalidDocument, "numeric identifier overflow")
    for device in ["-1", "1.5", "true", "null"] {
        try expectRejected(jsonDocument(device: device), as: .invalidDocument, "invalid JSON identifier type")
    }
    for device in ["\"\"", "\"12.0\"", "\" 123\""] {
        try expectRejected(jsonDocument(device: device), as: .invalidDevice, "invalid decimal identifier string")
    }
    for role in ["\"owner\"", "\"\"", "\"1234\"", "true", "-1"] {
        try expectRejected(jsonDocument(role: role), as: .invalidDocument, "invalid role")
    }

    var invalidPreferences = preferences
    invalidPreferences.removeValue(forKey: "bt_code")
    try expectRejected(PropertyListSerialization.data(fromPropertyList: invalidPreferences, format: .binary, options: 0),
                       as: .invalidKey, "plist missing key")
    invalidPreferences = preferences
    invalidPreferences.removeValue(forKey: "dev_name")
    try expectRejected(PropertyListSerialization.data(fromPropertyList: invalidPreferences, format: .xml, options: 0),
                       as: .invalidDevice, "plist missing identifier")
    for invalidDevice in [true, 1.5] as [Any] {
        invalidPreferences = preferences
        invalidPreferences["dev_name"] = invalidDevice
        try expectRejected(PropertyListSerialization.data(fromPropertyList: invalidPreferences, format: .binary, options: 0),
                           as: .invalidDevice, "plist boolean or floating identifier")
    }
    invalidPreferences = preferences
    invalidPreferences["format_version"] = 2
    try expectRejected(PropertyListSerialization.data(fromPropertyList: invalidPreferences, format: .xml, options: 0),
                       as: .unsupportedVersion, "unsupported plist version")

    // A valid document exactly at the limit remains valid; one extra byte is rejected
    // at the pure parsing entry point, before format sniffing or JSON decoding.
    let limit = BindingStore.maximumImportBytes
    var atLimit = jsonDocument()
    atLimit.append(Data(repeating: 0x20, count: limit - atLimit.count))
    try checkParsed(BindingCredentials.imported(from: atLimit),
                    device: 9_007_199_254_740_993, role: "0", "exact byte limit")
    atLimit.append(0x20)
    try expectRejected(atLimit, as: .tooLarge, "document above byte limit")
    try expectRejected(Data(repeating: 0, count: limit + 1), as: .tooLarge, "size checked before format")

    print("PASS: \(checks) binding import checks; synthetic data only; no Keychain operations.")
} catch let error as BindingTestFailure {
    if case .failed(let label) = error {
        FileHandle.standardError.write(Data("FAIL: \(label)\n".utf8))
    }
    exit(1)
} catch {
    FileHandle.standardError.write(Data("FAIL: unexpected parser or fixture setup error; input values omitted.\n".utf8))
    exit(1)
}
