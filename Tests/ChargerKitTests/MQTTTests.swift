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

import Testing
@testable import ChargerKit

@Suite struct MQTTTests {
    @Test func writesPackets() {
        #expect(MQTT.connect(clientID: "ab", keepAlive: 60)
            == hex("10 0e 0004 4d515454 04 02 003c 0002 6162"))
        #expect(MQTT.subscribe(to: "a/#") == hex("82 08 0001 0003 612f23 00"))
        #expect(MQTT.publish([1, 2], to: "a/b") == hex("30 07 0003 612f62 0102"))
    }

    @Test(arguments: [(0x7d, "30 7f"), (0x7e, "30 8001"), (0x3ffd, "30 ff7f"),
                      (0x3ffe, "30 808001")])
    func writesLengths(_ count: Int, _ start: String) throws {
        // The topic takes two bytes.
        let packet = MQTT.publish([UInt8](repeating: 7, count: count), to: "")
        #expect(packet.starts(with: hex(start)))
        var reader = MQTT.Reader()
        #expect(try reader.add(packet)
            == [.message(topic: "", payload: [UInt8](repeating: 7, count: count))])
    }

    @Test func readsAnswers() throws {
        var reader = MQTT.Reader()
        #expect(try reader.add(hex("20020000 20020005 9003000100 9003000180 d000"))
            == [.accepted, .refused(code: 5), .subscribed, .notSubscribed, .other])
    }

    @Test func skipsNumberOfMessage() throws {
        var reader = MQTT.Reader()
        #expect(try reader.add(hex("32 06 0001 61 0009 07"))
            == [.message(topic: "a", payload: [7])])
    }

    /// The network may cut anywhere.
    @Test func joinsPieces() throws {
        let whole = MQTT.publish([UInt8](repeating: 1, count: 200), to: "a") + hex("d000")
            + MQTT.publish([2], to: "b")
        let expected: [MQTT.Packet] = [
            .message(topic: "a", payload: [UInt8](repeating: 1, count: 200)), .other,
            .message(topic: "b", payload: [2]),
        ]
        for size in 1...whole.count {
            var reader = MQTT.Reader()
            var packets: [MQTT.Packet] = []
            for start in stride(from: 0, to: whole.count, by: size) {
                packets += try reader.add(Array(whole[start..<min(start + size, whole.count)]))
            }
            #expect(packets == expected)
        }
    }

    @Test(arguments: ["30 ffffffff", "30 81808010", "20 00", "90 0100", "30 0100", "30 020005",
                      "32 03000161"])
    func refusesNonsense(_ bytes: String) {
        #expect(throws: MQTT.BadPacket.self) {
            var reader = MQTT.Reader()
            _ = try reader.add(hex(bytes))
        }
    }

    @Test func survivesRandomBytes() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            var reader = MQTT.Reader()
            let bytes = (0..<Int.random(in: 0...40)).map { _ in UInt8.random(in: 0...255, using: &random) }
            _ = try? reader.add(bytes)
        }
    }
}
