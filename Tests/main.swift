import Foundation

struct TransformFixture: Decodable {
    let key: String
    let block: String
    let expected: String
}

struct PackFixture: Decodable {
    let payload: String
    let expected: String
    let stateAfter: UInt32
}

struct ContextFixture: Decodable {
    let key: String
    let challenge: String
    let previousState: UInt32
    let derivedKey: String
    let initialState: UInt32
    let packs: [PackFixture]
}

struct Fixtures: Decodable {
    let syntheticOnly: Bool
    let seed: UInt64
    let transforms: [TransformFixture]
    let contexts: [ContextFixture]
}

enum TestFailure: Error {
    case failed(String)
}

func hex(_ text: String) throws -> [UInt8] {
    let chars = Array(text.utf8)
    guard chars.count % 2 == 0 else { throw TestFailure.failed("odd hex string") }
    return try stride(from: 0, to: chars.count, by: 2).map { offset in
        let pair = String(decoding: chars[offset..<(offset + 2)], as: UTF8.self)
        guard let value = UInt8(pair, radix: 16) else { throw TestFailure.failed("invalid hex") }
        return value
    }
}

func expect(_ condition: Bool, _ label: String) throws {
    guard condition else { throw TestFailure.failed(label) }
}

func expectError(_ expected: TBoxCodec.CodecError, _ action: () throws -> Void) throws {
    do {
        try action()
    } catch let error as TBoxCodec.CodecError {
        try expect(error == expected, "wrong validation error")
        return
    }
    throw TestFailure.failed("missing validation error")
}

do {
    guard CommandLine.arguments.count == 2 else {
        throw TestFailure.failed("Usage: codec-tests path/to/codec-fixtures.json")
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
    let fixtures = try JSONDecoder().decode(Fixtures.self, from: data)
    try expect(fixtures.syntheticOnly, "fixtures must not contain vehicle credentials")
    var checks = 0
    for vector in fixtures.transforms {
        let key = try hex(vector.key)
        let block = try hex(vector.block)
        let expected = try hex(vector.expected)
        try expect(try TBoxCodec.transform(block: block, key: key) == expected, "transform vector mismatch")
        try expect(try TBoxCodec.inverseTransform(block: expected, key: key) == block, "inverse vector mismatch")
        checks += 2
    }
    for vector in fixtures.contexts {
        var context = try TBoxCodec.makeContext(
            key: hex(vector.key), challenge: hex(vector.challenge), previousState: vector.previousState
        )
        try expect(context.derivedKey == hex(vector.derivedKey), "derived key mismatch")
        try expect(context.state == vector.initialState, "signed-byte FNV or initial state mismatch")
        checks += 2
        for pack in vector.packs {
            let payload = try hex(pack.payload)
            let expected = try hex(pack.expected)
            let result = try TBoxCodec.pack(payload, context: &context)
            try expect(result == expected, "zero-scratch packing mismatch")
            try expect(context.state == pack.stateAfter, "state progression mismatch")
            try expect(try TBoxCodec.unpack(result, context: context) == payload, "unpack mismatch")
            checks += 3
        }
    }
    let key = Array(UInt8(0)...UInt8(15))
    var context = try TBoxCodec.makeContext(key: key, challenge: key)
    let stateBeforeFailure = context.state
    try expectError(.invalidPayloadLength) {
        _ = try TBoxCodec.pack([UInt8](repeating: 0, count: 15), context: &context)
    }
    try expect(context.state == stateBeforeFailure, "rejected payload changed state")
    try expectError(.invalidKeyLength) { _ = try TBoxCodec.makeContext(key: [], challenge: key) }
    try expectError(.invalidChallengeLength) { _ = try TBoxCodec.makeContext(key: key, challenge: []) }
    try expectError(.invalidBlockLength) { _ = try TBoxCodec.transform(block: [], key: key) }
    try expectError(.invalidKeyLength) { _ = try TBoxCodec.transform(block: key, key: []) }
    var invalidPlaintext = [UInt8](repeating: 0, count: 16)
    invalidPlaintext[0] = 1
    let invalidBody = try TBoxCodec.transform(block: invalidPlaintext, key: context.derivedKey)
    try expectError(.invalidChecksum) { _ = try TBoxCodec.unpack(invalidBody, context: context) }
    try expect(TBoxCodec.header(type: 2, subtype: 0, sequence: 0x1234) == [2, 0, 0x12, 0x34], "header endianness")
    try expect(TBoxCodec.header(type: 2, subtype: 0, sequence: .max) == [2, 0, 0xFF, 0xFF], "sequence maximum")
    try expect(TBoxCodec.lockPayload(locked: true) == [0x81, 0], "lock payload")
    try expect(TBoxCodec.lockPayload(locked: false) == [0x81, 1], "unlock payload")
    let controls: [(VehicleCommand, [UInt8])] = [
        (.unlock, [0x81, 0x01]), (.lock, [0x81, 0x00]),
        (.stopEngine, [0x85, 0x00]), (.openTrunk, [0x83, 0x00]),
        (.openWindows, [0x87, 0x3f]), (.closeWindows, [0x86, 0x3f])
    ]
    for (command, expected) in controls {
        try expect(try TBoxCodec.commandPayload(command) == expected, "control payload mapping")
        try expect(TBoxCodec.acknowledgementOpcode(for: command) == expected[0], "control reply opcode")
    }
    for minutes in stride(from: 5, through: 40, by: 5) {
        try expect(try TBoxCodec.commandPayload(.startEngine, engineDuration: UInt8(minutes)) == [0x84, UInt8(minutes)], "start duration minutes")
    }
    try expect(TBoxCodec.acknowledgementOpcode(for: .startEngine) == 0x84, "start reply opcode")
    try expectError(.invalidEngineDuration) { _ = try TBoxCodec.commandPayload(.startEngine) }
    for invalid in [UInt8(0), 1, 14, 41, 255] {
        try expectError(.invalidEngineDuration) {
            _ = try TBoxCodec.commandPayload(.startEngine, engineDuration: invalid)
        }
    }
    try expect(TBoxCodec.originalAllowsEngineStart(statusWord: 0x28000000), "original start gate zero nibble")
    for lockBits in UInt32(1)...UInt32(15) {
        try expect(!TBoxCodec.originalAllowsEngineStart(statusWord: 0x28000000 | lockBits), "original start gate rejects nonzero nibble")
    }
    try expect(TBoxCodec.isWashRepairEnabled(statusWord: 1 << 19), "wash repair enabled")
    try expect(!TBoxCodec.isWashRepairEnabled(statusWord: 0x28000000), "captured wash repair clear")
    try expect(!TBoxCodec.isWashRepairEnabled(statusWord: (1 << 18) | (1 << 20)), "wash repair adjacent bits")
    print("PASS: \(checks) fixture checks plus validation/header/all-control/duration checks; synthetic data only.")
} catch {
    FileHandle.standardError.write(Data("FAIL: \(error)\n".utf8))
    exit(1)
}
