import Foundation

/// Vehicle-specific credentials are supplied by the caller, never embedded here.
/// This is a port of the verified custom four-word transform in the supplied app.
/// It is not AES or the standard two-word XTEA algorithm. RX acknowledgments and
/// status frames are plaintext structures and must not be passed to `unpack`.
enum TBoxCodec {
    struct Context {
        let derivedKey: [UInt8]
        let challenge: [UInt8]
        fileprivate(set) var state: UInt32

        fileprivate init(derivedKey: [UInt8], challenge: [UInt8], state: UInt32) {
            self.derivedKey = derivedKey
            self.challenge = challenge
            self.state = state
        }
    }

    enum CodecError: Error, LocalizedError, Equatable {
        case invalidKeyLength
        case invalidChallengeLength
        case invalidBlockLength
        case invalidPayloadLength
        case invalidChecksum
        case invalidEngineDuration

        var errorDescription: String? {
            switch self {
            case .invalidKeyLength: return "蓝牙凭据长度无效"
            case .invalidChallengeLength: return "设备认证数据长度无效"
            case .invalidBlockLength: return "蓝牙数据块长度无效"
            case .invalidPayloadLength: return "蓝牙指令长度无效"
            case .invalidChecksum: return "蓝牙数据校验不匹配"
            case .invalidEngineDuration: return "请选择 5 至 40 分钟的启动时长，间隔为 5 分钟"
            }
        }
    }

    private static let delta: UInt32 = 0x9E3779B9

    /// `previousState == 0` models a freshly initialized connection context.
    /// Authentication decoding depends on the derived key, not the PRNG state.
    static func makeContext(
        key: [UInt8], challenge: [UInt8], previousState: UInt32 = 0
    ) throws -> Context {
        guard key.count == 16 else { throw CodecError.invalidKeyLength }
        guard challenge.count == 16 else { throw CodecError.invalidChallengeLength }
        let derived = try transform(block: challenge, key: key)
        let seed = previousState ^ (signedByteFNV1a(derived) & 0x7FFFFFFF)
        return Context(derivedKey: derived, challenge: challenge, state: seed)
    }

    /// Returns the 16-byte encrypted body and advances the context PRNG state.
    /// Allocate 18 scratch bytes: the native routine overlaps 32-bit operations
    /// at offsets 0,2,...,14 even though only the first 16 bytes are transmitted.
    /// Scratch is explicitly initialized; the original command caller could leave
    /// some padding unspecified. The encoded payload and checksum remain defined.
    static func pack(_ payload: [UInt8], context: inout Context) throws -> [UInt8] {
        guard payload.count <= 14 else { throw CodecError.invalidPayloadLength }
        var scratch = [UInt8](repeating: 0, count: 18)
        var nextState = context.state
        for offset in stride(from: 0, through: 14, by: 2) {
            nextState = (nextState &* 0x41C64E6D &+ 0x3039) & 0x7FFFFFFF
            let mixed = readWord(scratch, at: offset) ^ nextState
            writeWord(mixed, to: &scratch, at: offset)
        }
        let insertionEnd = 8 + payload.count / 2
        for (index, octet) in payload.enumerated() {
            scratch[insertionEnd - index] = octet
        }
        scratch[1] = (scratch[1] & 0xF0) | UInt8(payload.count)
        scratch[0] = scratch[1..<16].reduce(UInt8(0), ^)
        let result = try transform(block: Array(scratch[0..<16]), key: context.derivedKey)
        context.state = nextState
        return result
    }

    static func header(type: UInt8, subtype: UInt8, sequence: UInt16) -> [UInt8] {
        [type, subtype, UInt8(truncatingIfNeeded: sequence >> 8), UInt8(truncatingIfNeeded: sequence)]
    }

    /// Verified dispatch values: lock -> 81 00, unlock -> 81 01.
    static func lockPayload(locked: Bool) -> [UInt8] {
        [0x81, locked ? 0x00 : 0x01]
    }

    /// Values and minute choices are taken from the original command dispatcher
    /// and CarControl_BootTimeView. The 3F window mask is preserved verbatim;
    /// which windows it operates depends on the installed vehicle module.
    static func commandPayload(_ command: VehicleCommand, engineDuration: UInt8? = nil) throws -> [UInt8] {
        switch command {
        case .unlock: return [0x81, 0x01]
        case .lock: return [0x81, 0x00]
        case .startEngine:
            guard let minutes = engineDuration, minutes >= 5, minutes <= 40, minutes % 5 == 0 else {
                throw CodecError.invalidEngineDuration
            }
            return [0x84, minutes]
        case .stopEngine: return [0x85, 0x00]
        case .openTrunk: return [0x83, 0x00]
        case .openWindows: return [0x87, 0x3f]
        case .closeWindows: return [0x86, 0x3f]
        }
    }

    static func acknowledgementOpcode(for command: VehicleCommand) -> UInt8 {
        switch command {
        case .unlock, .lock: return 0x81
        case .startEngine: return 0x84
        case .stopEngine: return 0x85
        case .openTrunk: return 0x83
        case .openWindows: return 0x87
        case .closeWindows: return 0x86
        }
    }

    /// Original active-home model rejects start if any of four low lock bits is 1.
    /// This is compatibility with that app, not proof of physical lock/Park state.
    static func originalAllowsEngineStart(statusWord: UInt32) -> Bool {
        statusWord & 0x0f == 0
    }

    static func isWashRepairEnabled(statusWord: UInt32) -> Bool {
        statusWord & (1 << 19) != 0
    }

    /// Exact uint32 arithmetic transcription of original function 0x1001f1128.
    static func transform(block: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard block.count == 16 else { throw CodecError.invalidBlockLength }
        guard key.count == 16 else { throw CodecError.invalidKeyLength }
        let words = stride(from: 0, to: 16, by: 4).map { readWord(key, at: $0) }
        var a = readWord(block, at: 0)
        var b = readWord(block, at: 4)
        var c = readWord(block, at: 8)
        var d = readWord(block, at: 12)
        var total: UInt32 = 0
        for _ in 0..<32 {
            a &+= mix(d, total, words[Int(total & 3)])
            b &+= mix(c, total, words[Int((total >> 11) & 3)])
            total &+= delta
            c &+= mix(b, total, words[Int(total & 3)])
            d &+= mix(a, total, words[Int((total >> 11) & 3)])
        }
        return bytes(of: [a, b, c, d])
    }

    /// Algebraic inverse for offline verification; not the app's RX status parser.
    static func inverseTransform(block: [UInt8], key: [UInt8]) throws -> [UInt8] {
        guard block.count == 16 else { throw CodecError.invalidBlockLength }
        guard key.count == 16 else { throw CodecError.invalidKeyLength }
        let words = stride(from: 0, to: 16, by: 4).map { readWord(key, at: $0) }
        var a = readWord(block, at: 0)
        var b = readWord(block, at: 4)
        var c = readWord(block, at: 8)
        var d = readWord(block, at: 12)
        var total = delta &* 32
        for _ in 0..<32 {
            d &-= mix(a, total, words[Int((total >> 11) & 3)])
            c &-= mix(b, total, words[Int(total & 3)])
            total &-= delta
            b &-= mix(c, total, words[Int((total >> 11) & 3)])
            a &-= mix(d, total, words[Int(total & 3)])
        }
        return bytes(of: [a, b, c, d])
    }

    /// Decode a captured TX body using an authenticated connection context.
    /// This validates the internal length and XOR checksum, not vehicle execution.
    static func unpack(_ body: [UInt8], context: Context) throws -> [UInt8] {
        let plaintext = try inverseTransform(block: body, key: context.derivedKey)
        guard plaintext.reduce(UInt8(0), ^) == 0 else { throw CodecError.invalidChecksum }
        let length = Int(plaintext[1] & 0x0F)
        guard length <= 14 else { throw CodecError.invalidPayloadLength }
        let insertionEnd = 8 + length / 2
        return (0..<length).map { plaintext[insertionEnd - $0] }
    }

    private static func mix(_ value: UInt32, _ total: UInt32, _ keyWord: UInt32) -> UInt32 {
        (((value << 4) ^ (value >> 5)) &+ value) ^ (total &+ keyWord)
    }

    private static func signedByteFNV1a(_ data: [UInt8]) -> UInt32 {
        var value: UInt32 = 0x811C9DC5
        for octet in data {
            // ARM64 ldrsb sign-extends each input; unsigned FNV would differ.
            let signed = UInt32(bitPattern: Int32(Int8(bitPattern: octet)))
            value = (value ^ signed) &* 0x01000193
        }
        return value
    }

    private static func readWord(_ data: [UInt8], at offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func writeWord(_ value: UInt32, to data: inout [UInt8], at offset: Int) {
        for index in 0..<4 {
            data[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8))
        }
    }

    private static func bytes(of words: [UInt32]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: words.count * 4)
        for (index, word) in words.enumerated() {
            writeWord(word, to: &result, at: index * 4)
        }
        return result
    }
}
