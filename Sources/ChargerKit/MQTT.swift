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

/// The little of MQTT 3.1.1 that the cloud of Anker needs. Nothing is sent
/// again when it gets lost.
enum MQTT {
    enum Packet: Equatable, Sendable {
        case accepted
        case refused(code: UInt8)
        case subscribed
        case notSubscribed
        case message(topic: String, payload: [UInt8])
        /// Of no interest here.
        case other
    }

    struct BadPacket: Error {}

    /// The reason of a server that has no time for anybody.
    static let unavailable: UInt8 = 3

    private enum Kind {
        static let connect: UInt8 = 0x10
        static let connected: UInt8 = 0x20
        static let publish: UInt8 = 0x30
        static let subscribe: UInt8 = 0x82
        static let subscribed: UInt8 = 0x90
    }

    static let ping: [UInt8] = [0xc0, 0]
    static let disconnect: [UInt8] = [0xe0, 0]

    private static let version: UInt8 = 4
    private static let cleanSession: UInt8 = 0x02
    private static let failure: UInt8 = 0x80

    /// The server ends the connection when it hears nothing for longer than
    /// one and a half times this many seconds.
    static func connect(clientID: String, keepAlive: UInt16) -> [UInt8] {
        packet(Kind.connect, text("MQTT") + [version, cleanSession] + number(keepAlive)
               + text(clientID))
    }

    static func subscribe(to topic: String) -> [UInt8] {
        packet(Kind.subscribe, number(1) + text(topic) + [0])
    }

    static func publish(_ payload: [UInt8], to topic: String) -> [UInt8] {
        packet(Kind.publish, text(topic) + payload)
    }

    private static func packet(_ kind: UInt8, _ body: [UInt8]) -> [UInt8] {
        var length: [UInt8] = []
        var rest = body.count
        repeat {
            let digit = UInt8(rest % 0x80)
            rest /= 0x80
            length.append(rest > 0 ? digit | 0x80 : digit)
        } while rest > 0
        return [kind] + length + body
    }

    private static func number(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xff)]
    }

    private static func text(_ value: String) -> [UInt8] {
        let bytes = Array(value.utf8.prefix(Int(UInt16.max)))
        return number(UInt16(bytes.count)) + bytes
    }

    /// Finds the packets in what arrives, which comes in pieces of any size.
    struct Reader {
        /// Far more than the charger ever says at once.
        static let maximumLength = 0x40000
        private static let maximumDigits = 4

        private var waiting: [UInt8] = []

        mutating func add(_ bytes: [UInt8]) throws -> [Packet] {
            waiting += bytes
            var packets: [Packet] = []
            var start = 0
            while let body = try body(from: start) {
                packets.append(try Self.packet(waiting[start], waiting[body]))
                start = body.upperBound
            }
            waiting.removeFirst(start)
            return packets
        }

        /// Where the body of the packet that starts here is, or nil if some
        /// of it is still to come.
        private func body(from start: Int) throws -> Range<Int>? {
            var length = 0
            for digit in 0..<Self.maximumDigits {
                let index = start + 1 + digit
                guard index < waiting.count else { return nil }
                length |= Int(waiting[index] & 0x7f) << (7 * digit)
                guard waiting[index] & 0x80 == 0 else { continue }
                guard length <= Self.maximumLength else { throw BadPacket() }
                let end = index + 1 + length
                return end <= waiting.count ? index + 1..<end : nil
            }
            throw BadPacket()
        }

        private static func packet(_ start: UInt8, _ body: ArraySlice<UInt8>) throws -> Packet {
            switch start & 0xf0 {
            case Kind.connected:
                guard body.count == 2, let code = body.last else { throw BadPacket() }
                return code == 0 ? .accepted : .refused(code: code)
            case Kind.subscribed:
                guard body.count == 3, let code = body.last else { throw BadPacket() }
                return code == failure ? .notSubscribed : .subscribed
            case Kind.publish:
                // Only messages with a guarantee have a number after the topic.
                let hasNumber = start & 0x06 != 0
                guard body.count >= 2 else { throw BadPacket() }
                let length = Int(body[body.startIndex]) << 8 | Int(body[body.startIndex + 1])
                let rest = body.dropFirst(2)
                let skipped = length + (hasNumber ? 2 : 0)
                guard rest.count >= skipped else { throw BadPacket() }
                return .message(topic: String(decoding: rest.prefix(length), as: UTF8.self),
                                payload: Array(rest.dropFirst(skipped)))
            default:
                return .other
            }
        }
    }
}
