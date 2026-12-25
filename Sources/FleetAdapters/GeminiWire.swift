import Foundation

/// Bounded protobuf wire reader for the desktop App's credential and quota messages.
enum GeminiWire {
    struct Field {
        let number: Int
        let wire: Int
        let value: UInt64
        let bytes: Data
    }

    static func fields(_ data: Data) throws -> [Field] {
        guard data.count <= 1_048_576 else { throw GeminiDesktopError.format }
        let bytes = Array(data)
        var index = 0
        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard index < bytes.count else { throw GeminiDesktopError.format }
                let byte = bytes[index]; index += 1
                guard shift != 63 || byte <= 1 else { throw GeminiDesktopError.format }
                value |= UInt64(byte & 127) << shift
                if byte < 128 { return value }
            }
            throw GeminiDesktopError.format
        }
        var result: [Field] = []
        while index < bytes.count {
            let tag = try varint(), number = Int(tag >> 3), wire = Int(tag & 7)
            guard number > 0, number <= 536_870_911 else { throw GeminiDesktopError.format }
            if wire == 0 {
                result.append(Field(number: number, wire: wire, value: try varint(), bytes: Data()))
                continue
            }
            let length: Int
            switch wire {
            case 2:
                let value = try varint()
                guard value <= UInt64(bytes.count) else { throw GeminiDesktopError.format }
                length = Int(value)
            case 1: length = 8
            case 5: length = 4
            default: throw GeminiDesktopError.format
            }
            guard length <= bytes.count - index else { throw GeminiDesktopError.format }
            result.append(Field(number: number, wire: wire, value: 0,
                                bytes: Data(bytes[index..<index + length])))
            index += length
        }
        return result
    }

    static func integer(_ fields: [Field], _ number: Int) -> UInt64? {
        fields.first { $0.number == number && $0.wire == 0 }?.value
    }
    static func bytes(_ fields: [Field], _ number: Int) -> Data? {
        fields.first { $0.number == number && $0.wire == 2 }?.bytes
    }
    static func string(_ fields: [Field], _ number: Int) -> String? {
        bytes(fields, number).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func encodeInteger(_ number: Int, _ value: UInt64) -> Data {
        encodeVarint(UInt64(number << 3)) + encodeVarint(value)
    }
    static func encodeBytes(_ number: Int, _ value: Data) -> Data {
        encodeVarint(UInt64(number << 3 | 2)) + encodeVarint(UInt64(value.count)) + value
    }
    private static func encodeVarint(_ input: UInt64) -> Data {
        var value = input, result = Data()
        while value >= 128 { result.append(UInt8(value & 127) | 128); value >>= 7 }
        result.append(UInt8(value))
        return result
    }
}
