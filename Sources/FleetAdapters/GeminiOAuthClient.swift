import Foundation

/// Reads the native App's bundled OAuth client configuration without copying it into source/cache.
/// The recognizable decoder is checked before reading its obfuscated client secret.
enum GeminiOAuthClient {
    private struct Segment {
        let address: UInt64
        let offset: UInt64
        let size: UInt64
    }

    static func secret(for clientID: String) throws -> String {
        let url = URL(fileURLWithPath: "/Applications/Gemini.app/Contents/MacOS/Gemini")
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try secret(for: clientID, in: data)
    }

    static func secret(for clientID: String, in data: Data) throws -> String {
        guard try uint32(data, 0) == 0xfeedfacf, try uint32(data, 4) == 0x0100000c,
              let client = data.range(of: Data(clientID.utf8)),
              data.range(of: Data(clientID.utf8), in: client.upperBound..<data.count) == nil,
              data.range(of: Data("https://www.googleapis.com/auth/gemini".utf8),
                         // 1.159.4 moves the scope string 1,776 bytes after the unique client ID.
                         // Keep the search bounded; the native decoder below must still match exactly.
                         in: client.upperBound..<min(data.count, client.upperBound + 2048)) != nil
        else { throw GeminiDesktopError.format }
        let count = Int(try uint32(data, 16))
        guard count <= 256 else { throw GeminiDesktopError.format }
        var commands = 32, segments: [Segment] = []
        for _ in 0..<count {
            let command = try uint32(data, commands), length = Int(try uint32(data, commands + 4))
            guard length >= 8, length <= data.count - commands else { throw GeminiDesktopError.format }
            if command == 0x19 {
                guard length >= 72 else { throw GeminiDesktopError.format }
                let address = try uint64(data, commands + 24), offset = try uint64(data, commands + 40)
                let size = try uint64(data, commands + 48)
                guard offset <= UInt64(data.count), size <= UInt64(data.count) - offset,
                      address <= UInt64.max - size else { throw GeminiDesktopError.format }
                if size > 0 { segments.append(.init(address: address, offset: offset, size: size)) }
            }
            commands += length
        }
        var cursor = 32, candidates = Set<String>()
        // MOV w24,#0x5a in the native client's small XOR decoder.
        let marker = Data([0x58, 0x0b, 0x80, 0x52])
        while let match = data.range(of: marker, in: cursor..<data.count) {
            let position = match.lowerBound
            cursor = match.upperBound
            guard position >= 32, position % 4 == 0, position + 36 <= data.count else { continue }
            let adrp = try uint32(data, position - 8), add = try uint32(data, position - 4)
            let lengthInstruction = try uint32(data, position - 32)
            guard adrp & 0x9f00001f == 0x90000017,
                  add & 0xffc003ff == 0x910002f7,
                  lengthInstruction & 0xffe0001f == 0x52800001,
                  try uint32(data, position + 8) == 0x3940811a,
                  try uint32(data, position + 32) == 0x4a180348,
                  let code = segments.first(where: { UInt64(position - 8) >= $0.offset &&
                      UInt64(position - 8) < $0.offset + $0.size }) else { continue }
            let length = Int((lengthInstruction >> 5) & 0xffff)
            guard (20...64).contains(length) else { continue }
            var immediate = Int64(((adrp >> 5) & 0x7ffff) << 2 | ((adrp >> 29) & 3))
            if immediate & (1 << 20) != 0 { immediate -= 1 << 21 }
            let pc = code.address + UInt64(position - 8) - code.offset
            guard pc <= UInt64(Int64.max) else { continue }
            let (page, pageOverflow) = Int64(pc & ~4095).addingReportingOverflow(immediate << 12)
            let (address, addressOverflow) = page.addingReportingOverflow(Int64((add >> 10) & 0xfff) + 32)
            guard !pageOverflow, !addressOverflow, address >= 0,
                  let payload = segments.first(where: { UInt64(address) >= $0.address &&
                      UInt64(address) < $0.address + $0.size }) else { continue }
            let offset = payload.offset + UInt64(address) - payload.address
            guard UInt64(length) <= payload.size - (UInt64(address) - payload.address),
                  offset <= UInt64(data.count), UInt64(length) <= UInt64(data.count) - offset else { continue }
            let decoded = Data(data[Int(offset)..<Int(offset) + length].map { $0 ^ 0x5a })
            guard let value = String(data: decoded, encoding: .utf8), value.hasPrefix("GOCSPX-"),
                  value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { continue }
            candidates.insert(value)
        }
        guard candidates.count == 1, let secret = candidates.first else { throw GeminiDesktopError.format }
        return secret
    }

    private static func uint32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= data.count - 4 else { throw GeminiDesktopError.format }
        return (0..<4).reduce(0) { $0 | UInt32(data[offset + $1]) << ($1 * 8) }
    }
    private static func uint64(_ data: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= data.count - 8 else { throw GeminiDesktopError.format }
        return (0..<8).reduce(0) { $0 | UInt64(data[offset + $1]) << ($1 * 8) }
    }
}
