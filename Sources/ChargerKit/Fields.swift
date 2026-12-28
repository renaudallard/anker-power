/*
 * Copyright (c) 2026 Renaud Allard <renaud@allard.it>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

/// The payload of a message: an optional status byte, then tagged values.
///
///     [status] | tag | length | value | tag | length | value ...
///
/// On the session channel each value starts with a byte naming its type. The
/// negotiation channel has no such byte.
struct Fields: Equatable, Sendable {
    private static let firstTag: UInt8 = 0xa0

    /// Only answers have one. Zero means success.
    private(set) var status: UInt8?
    private var values: [UInt8: [UInt8]] = [:]

    /// Returns nil if a value runs past the end of the payload.
    init?(_ payload: [UInt8]) {
        var next = 0
        if let first = payload.first, first < Self.firstTag {
            status = first
            next = 1
        }
        while next < payload.count {
            guard next + 1 < payload.count else { return nil }
            let start = next + 2
            let end = start + Int(payload[next + 1])
            guard end <= payload.count else { return nil }
            values[payload[next]] = Array(payload[start..<end])
            next = end
        }
    }

    /// A value as sent, for the negotiation channel.
    func raw(_ tag: UInt8) -> [UInt8]? {
        values[tag]
    }

    /// A value without its type byte, for the session channel.
    func typed(_ tag: UInt8) -> [UInt8]? {
        guard let value = values[tag], !value.isEmpty else { return nil }
        return Array(value.dropFirst())
    }

    /// The first byte of a value on the session channel.
    func byte(_ tag: UInt8) -> UInt8? {
        typed(tag)?.first
    }

    /// A number of one to four bytes on the session channel.
    func number(_ tag: UInt8) -> UInt32? {
        guard let value = typed(tag), (1...4).contains(value.count) else { return nil }
        return UInt32(littleEndian: value)
    }
}

/// Builds the payload of a message.
struct FieldWriter {
    /// The type of a value that is neither text nor a number.
    static let block: UInt8 = 0x04

    private(set) var bytes: [UInt8] = []

    init() {}

    /// Adds a value for the negotiation channel.
    mutating func raw(_ tag: UInt8, _ value: [UInt8]) {
        precondition(value.count <= 0xff, "value too long for its length byte")
        bytes += [tag, UInt8(value.count)] + value
    }

    /// Adds a value for the session channel. Its type depends on nothing but
    /// its size, so four separate bytes count as a number too.
    mutating func typed(_ tag: UInt8, _ value: [UInt8]) {
        let type: UInt8 = switch value.count {
        case 1: 0x01
        case 2: 0x02
        case 4: 0x03
        default: Self.block
        }
        raw(tag, [type] + value)
    }
}

extension FixedWidthInteger where Self: UnsignedInteger {
    /// Reads as many bytes as fit, least significant first.
    init(littleEndian bytes: some Collection<UInt8>) {
        self = bytes.prefix(Self.bitWidth / 8).reversed().reduce(0) { $0 << 8 | Self($1) }
    }

    var littleEndianBytes: [UInt8] {
        withUnsafeBytes(of: littleEndian) { Array($0) }
    }
}

extension Sequence where Element == UInt8 {
    package var hexDigits: String { map { String(format: "%02x", $0) }.joined() }
}
