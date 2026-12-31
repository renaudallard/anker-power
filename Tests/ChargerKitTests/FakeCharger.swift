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

import CryptoKit
@testable import ChargerKit

/// Answers a session the way the charger does.
struct FakeCharger {
    var model = ChargerModel.a2345
    var secretKey = P256.KeyAgreement.PrivateKey()
    var acceptedTokens: Set<String> = []
    var capabilities = "00 a10102 a202fd00 a30144 a40101 a50102"
    var cipher = SessionCipher.opening
    /// Nothing is encrypted here on the way through the cloud.
    var isCloud = false
    /// Seconds to press the dial.
    var window: UInt8 = 30
    var status: [UInt8] = hex("00 a10131")
    /// What it told first on this connection, as the 160 W charger goes on
    /// telling that.
    var told: [UInt8]?
    /// Leaves these requests without an answer.
    var ignored: Set<UInt16> = []
    var clock: [UInt8] = hex("00 a10131 a2020180")
    /// The parts of a picture in the order they came.
    var parts: [(index: Int, bytes: [UInt8])] = []
    var isTakingParts = true
    /// Turns its ports on and off as asked, and tells so in its status.
    var isSwitchingPorts = false
    var expectedParts = 0
    /// Answers these commands with an error.
    var refused: Set<UInt16> = []
    /// What it answers these requests with before it makes sense.
    var oddAnswers: [UInt16: [[UInt8]]] = [:]
    var requests: [(message: UInt16, fields: Fields)] = []

    var serial = "A2345TESTSERIAL0"

    /// Where answers and other messages come from.
    var channel: UInt8 { model == .a2345 ? Frame.session : 0x11 }

    mutating func answer(_ bytes: [UInt8]) throws -> [UInt8]? {
        guard let frame = Frame(bytes), frame.encrypted != isCloud,
              let fields = Fields(isCloud ? frame.payload : try cipher.open(frame.payload))
        else { return nil }
        requests.append((frame.message, fields))
        guard !ignored.contains(frame.message) else { return nil }
        if oddAnswers[frame.message]?.isEmpty == false,
           let odd = oddAnswers[frame.message]?.removeFirst() {
            return try seal(frame.channel, frame.message | Frame.response, odd)
        }
        var writer = FieldWriter()
        switch frame.message {
        case 0x022 where refused.contains(frame.message):
            return try seal(Frame.negotiation, 0x822, [1])
        case 0x001, 0x005, 0x022:
            break
        case 0x003:
            return try seal(Frame.negotiation, 0x803, hex(capabilities))
        case 0x029:
            writer.raw(0xa2, Array("ESP32".utf8))
            writer.raw(0xa3, Array("0.0.0.3".utf8))
            writer.raw(0xa4, Array(serial.utf8))
            writer.raw(0xa5, [0, 1, 2, 3, 4, 5])
        case 0x021:
            guard let raw = fields.raw(0xa1) else { return nil }
            writer.raw(0xa1, Array(secretKey.publicKey.rawRepresentation))
            let reply = try seal(Frame.negotiation, 0x821, [0] + writer.bytes)
            let theirs = try P256.KeyAgreement.PublicKey(rawRepresentation: raw)
            let secret = try secretKey.sharedSecretFromKeyAgreement(with: theirs)
            cipher = SessionCipher(secret: secret.withUnsafeBytes { Array($0) })!
            return reply
        case 0x027:
            let token = String(decoding: fields.raw(0xa2) ?? [], as: UTF8.self)
            if !acceptedTokens.contains(token) {
                return try seal(Frame.negotiation, 0x827, [9, 0xa1, 2, window, 0])
            }
        case let message where refused.contains(message):
            return try seal(channel, message | Frame.response, [1])
        case 0x200:
            if model == .a2687 { told = told ?? status }
            return try seal(channel, 0xa00, told ?? status)
        case 0x202:
            return try seal(channel, 0xa02, clock)
        case 0x220:
            expectedParts = Int(fields.number(0xa8) ?? 0)
            return try seal(channel, 0xa20, hex("00 a10131"))
        case 0x221:
            guard let index = fields.number(0xa2), let bytes = fields.typed(0xa3) else {
                return nil
            }
            parts.append((Int(index), bytes))
            let next = Int(index) + 1
            guard isTakingParts, next % 10 == 0 || next == expectedParts else { return nil }
            return try seal(channel, 0xa21, hex("00 a10131 a20302")
                + UInt16(next).littleEndianBytes)
        case 0x207 where isSwitchingPorts:
            guard let group = fields.byte(0xa2).flatMap(PortGroup.init),
                  let isOn = fields.byte(0xa3) else { return nil }
            setPort(group, isOn: isOn == 1)
            return try seal(channel, 0xa07, hex("00 a10131"))
        default:
            return try seal(channel, frame.message | Frame.response, hex("00 a10131"))
        }
        return try seal(Frame.negotiation, frame.message | Frame.response, [0] + writer.bytes)
    }

    mutating func setPort(_ group: PortGroup, isOn: Bool) {
        let control = status.firstRange(of: [0xaa + group.rawValue, 0x14, 0x04])!
        status[control.upperBound] = isOn ? 1 : 0
    }

    /// What the charger sends by itself after a press on the dial.
    func pressDial() throws -> [UInt8] {
        var packet = try seal(Frame.negotiation, 0x827, [0])
        packet[5] ^= 1
        packet[packet.count - 1] ^= 1
        return packet
    }

    func seal(_ channel: UInt8, _ message: UInt16, _ payload: [UInt8]) throws -> [UInt8] {
        Frame(channel: channel, message: message, encrypted: !isCloud,
              payload: isCloud ? payload : try cipher.seal(payload)).bytes
    }
}
