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
@testable import ChargerKit

/// The web interface of the cloud.
final class FakeWeb: @unchecked Sendable {
    /// Only used by the main actor in these tests.
    var answers: [String: (Int, String)] = [
        "login": (200, """
            {"code": 0, "msg": "success", "data": {"user_id": "user", "auth_token": "secret",
             "token_expires_at": 2000000000, "domain": "", "ab_code": "BE"}}
            """),
        "get_relate_and_bind_devices": (200, """
            {"code": 0, "data": {"data": [
             {"device_sn": "SERIAL1", "product_code": "A2345", "device_name": "Prime",
              "alias_name": "Desk", "owner_user_id": "owner", "wifi_online": true},
             {"device_sn": "SERIAL2", "product_code": "A1234", "device_name": "Other"}]}}
            """),
        "get_user_mqtt_info": (200, """
            {"code": 0, "data": {"user_id": "user", "app_name": "app", "thing_name": "thing",
             "certificate_id": "7", "certificate_pem": "cert", "private_key": "key",
             "endpoint_addr": "broker.example", "pkcs12": ""}}
            """),
    ]
    var isReachable = true
    private(set) var requests: [CloudRequest] = []

    static let signedOut = (200, #"{"code": 26084, "msg": "kicked"}"#)

    var api: CloudAPI {
        CloudAPI(fetch: { try await self.answer($0) }, now: { Date(timeIntervalSince1970: 1000) })
    }

    @MainActor private func answer(_ request: CloudRequest) throws -> (Int, Data) {
        requests.append(request)
        guard isReachable, let (status, text) = answers[request.url.lastPathComponent] else {
            throw URLError(.notConnectedToInternet)
        }
        return (status, Data(text.utf8))
    }

    func count(of path: String) -> Int {
        requests.count { $0.url.lastPathComponent == path }
    }
}

/// The message server with one charger behind it.
@MainActor final class FakeWire: Wire {
    var listener: ((WireEvent) -> Void)?
    var charger = FakeCharger(isCloud: true, status: StatusTests.answer)
    /// Makes this many connections fail.
    var failures = 0
    var accepts = true
    var refusal: UInt8 = 5
    /// Hangs up instead of telling why it does not accept the pass.
    var hangsUp = false
    /// Takes the connection, then says nothing.
    var isMute = false
    var answers = true
    var isChargerOnline = true
    private(set) var passes: [CloudPass] = []
    private(set) var sent: [[UInt8]] = []
    private(set) var closings = 0
    private var connection = 0

    func open(with pass: CloudPass) {
        connection += 1
        passes.append(pass)
        if failures > 0 {
            failures -= 1
            post(.closed)
        } else if answers {
            post(.opened)
        }
    }

    func post(_ event: WireEvent) {
        let current = connection
        Task {
            if current == connection { listener?(event) }
        }
    }

    func send(_ bytes: [UInt8]) {
        sent.append(bytes)
        guard answers, !isMute else { return }
        switch bytes.first {
        case 0x10 where hangsUp: post(.closed)
        case 0x10: post(.received([0x20, 2, 0, accepts ? 0 : refusal]))
        case 0x82: post(.received(hex("9003000100")))
        case 0x30 where isChargerOnline: try? pass(bytes)
        default: break
        }
    }

    func close() {
        connection += 1
        closings += 1
    }

    /// What the charger says without being asked, or on another topic.
    func push(_ packet: [UInt8], topic: String = "dt/app/A2345/SERIAL1/param") throws {
        let inner = #"{"pn": "A2345", "data": "\#(Data(packet).base64EncodedString())"}"#
        let outer = try JSONEncoder().encode(["payload": inner])
        post(.received(MQTT.publish(Array(outer), to: topic)))
    }

    private func pass(_ bytes: [UInt8]) throws {
        var reader = MQTT.Reader()
        guard case .message("cmd/app/A2345/SERIAL1/req", let message) = try reader.add(bytes).first,
              let packet = CloudEnvelope.unwrap(message), let answer = try charger.answer(packet)
        else { return }
        try push(answer)
    }
}

@MainActor final class FakeVault: Vault {
    var secret: Data?

    func read() -> Data? { secret }
    private(set) var writes = 0
    func write(_ secret: Data?) {
        self.secret = secret
        writes += 1
    }
}
