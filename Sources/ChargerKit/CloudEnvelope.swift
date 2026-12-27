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

import Foundation

/// Packets of the charger travel through the cloud inside of JSON.
enum CloudEnvelope {
    private struct Outer: Encodable {
        let head: Head
        let payload: String
    }

    private struct Head: Encodable {
        let clientId: String
        let cmd = 17
        let cmdStatus = 2
        let devicePn: String
        let deviceSn: String
        let msgSeq = 1
        let seed = 1
        let sessId = "1234-5678"
        let signCode = 1
        let timestamp: Int
        let version = "1.0.0.1"
    }

    private struct Inner: Encodable {
        let accountId: String
        let data: String
        let deviceSn: String
    }

    private struct ReceivedOuter: Decodable {
        let payload: String
    }

    private struct ReceivedInner: Decodable {
        let data: String
    }

    static func wrap(_ packet: [UInt8], for charger: CloudCharger, _ pass: CloudPass,
                     time: Date) throws -> [UInt8] {
        let inner = Inner(accountId: charger.owner ?? pass.user,
                          data: Data(packet).base64EncodedString(), deviceSn: charger.serial)
        let head = Head(clientId: "android-\(pass.app)-\(pass.user)-\(pass.certificateID)",
                        devicePn: charger.product, deviceSn: charger.serial,
                        timestamp: Int(time.timeIntervalSince1970))
        let payload = String(decoding: try encoder.encode(inner), as: UTF8.self)
        return Array(try encoder.encode(Outer(head: head, payload: payload)))
    }

    /// Returns nil for messages without a packet of the charger.
    static func unwrap(_ message: [UInt8]) -> [UInt8]? {
        guard let outer = try? JSONDecoder().decode(ReceivedOuter.self, from: Data(message)),
              let inner = try? JSONDecoder().decode(ReceivedInner.self,
                                                    from: Data(outer.payload.utf8)),
              let packet = Data(base64Encoded: inner.data)
        else { return nil }
        return Array(packet)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
