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

/// One packet on the charger's Bluetooth link.
///
///     ff 09 | length | 03 | sender | channel | flags and message | payload | xor
///
/// The length counts the whole packet and is little endian. Flags and message
/// share two big endian bytes. The last byte is the XOR of all the others.
struct Frame: Equatable, Sendable {
    static let negotiation: UInt8 = 0x01
    static let session: UInt8 = 0x0f
    /// Some chargers answer on the channel they are asked on, others on their own.
    static let answers: Set<UInt8> = [session, 0x11]

    /// Set in the message number of every answer.
    static let response: UInt16 = 0x0800

    /// The place of this packet in a message too long for a single one.
    struct Fragment: Equatable, Sendable {
        var index: Int
        var total: Int
    }

    private static let start: [UInt8] = [0xff, 0x09]
    private static let version: UInt8 = 0x03
    /// The client has 0 here. The charger mostly has 1, which does not matter.
    private static let sender: UInt8 = 0x00
    private static let fragmentedFlag: UInt16 = 0x8000
    private static let encryptedFlag: UInt16 = 0x4000
    private static let messageMask: UInt16 = 0x0fff
    private static let headerLength = 9
    private static let checksumLength = 1

    var channel: UInt8
    var message: UInt16
    var encrypted: Bool
    var fragment: Fragment?
    var payload: [UInt8]

    init(channel: UInt8, message: UInt16, encrypted: Bool, payload: [UInt8]) {
        self.channel = channel
        self.message = message & Self.messageMask
        self.encrypted = encrypted
        self.payload = payload
    }

    /// Reads a packet, or returns nil if it is not exactly one valid packet.
    init?(_ bytes: [UInt8]) {
        let end = bytes.count - Self.checksumLength
        guard end >= Self.headerLength,
              Array(bytes[0..<2]) == Self.start,
              Int(bytes[2]) | Int(bytes[3]) << 8 == bytes.count,
              bytes[4] == Self.version,
              bytes.reduce(0, ^) == 0
        else { return nil }

        let word = UInt16(bytes[7]) << 8 | UInt16(bytes[8])
        channel = bytes[6]
        message = word & Self.messageMask
        encrypted = word & Self.encryptedFlag != 0

        var body = Self.headerLength
        if word & Self.fragmentedFlag != 0 {
            guard body < end else { return nil }
            let part = Fragment(index: Int(bytes[body] >> 4), total: Int(bytes[body] & 0x0f))
            guard part.index >= 1, part.index <= part.total else { return nil }
            fragment = part
            body += 1
        }
        payload = Array(bytes[body..<end])
    }

    var bytes: [UInt8] {
        var word = message
        if encrypted { word |= Self.encryptedFlag }
        if fragment != nil { word |= Self.fragmentedFlag }

        var body = payload
        if let fragment {
            body.insert(UInt8(fragment.index << 4 | fragment.total), at: 0)
        }
        let length = Self.headerLength + body.count + Self.checksumLength
        var out = Self.start
        out += [UInt8(length & 0xff), UInt8(length >> 8), Self.version, Self.sender, channel]
        out += [UInt8(word >> 8), UInt8(word & 0xff)]
        out += body
        out.append(out.reduce(0, ^))
        return out
    }
}

/// Joins the packets of long messages, which arrive in order but may have
/// other messages in between.
struct FrameAssembler {
    private struct Key: Hashable {
        var channel: UInt8
        var message: UInt16
    }

    /// The charger only sends one long message at a time. The limit keeps
    /// lost packets from piling up.
    private static let maximumPending = 4

    private var pending: [Key: Frame] = [:]

    init() {}

    /// Returns the complete message once its last packet is in.
    mutating func add(_ frame: Frame) -> Frame? {
        guard let part = frame.fragment else { return frame }
        let key = Key(channel: frame.channel, message: frame.message)

        var whole = frame
        if part.index > 1 {
            guard let earlier = pending[key]?.fragment,
                  earlier.index == part.index - 1, earlier.total == part.total,
                  let start = pending[key]?.payload
            else {
                pending[key] = nil
                return nil
            }
            whole.payload = start + frame.payload
        } else if pending.count >= Self.maximumPending {
            pending.removeAll()
        }

        if part.index < part.total {
            pending[key] = whole
            return nil
        }
        pending[key] = nil
        whole.fragment = nil
        return whole
    }
}
