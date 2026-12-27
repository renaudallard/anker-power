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
import Foundation
import Testing
@testable import ChargerKit

@MainActor @Suite struct CloudAPITests {
    private let web = FakeWeb()

    private func body(_ request: CloudRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])
    }

    /// The expected values come from another program.
    @Test(arguments: [("secret \u{e9}", "u0mji14vKFQzfTkMCrHcWw=="),
                      ("sixteen letters!", "66+6/U5oxZ7ZML5D7scBc/eAykD0H0fvsblZPmW+CBc="),
                      ("", "EOxx+YaddEcjff3a+Tl1zg==")])
    func hidesPassword(_ password: String, _ expected: String) throws {
        let key = try P256.KeyAgreement.PrivateKey(
            rawRepresentation: [UInt8](repeating: 0x11, count: 32))
        let cipher = try PasswordCipher(privateKey: key)
        #expect(try cipher.seal(password) == expected)
        #expect(cipher.publicKey == """
            040217e617f0b6443928278f96999e69a23a4f2c152bdf6d6cdf66e5b80282d4ed\
            194a7debcb97712d2dda3ca85aa8765a56f45fc758599652f2897c65306e5794
            """)
    }

    @Test func signsIn() async throws {
        let token = try await web.api.signIn(email: "a@b.c", password: "hidden", country: "BE")
        #expect(token == .init(user: "user", secret: "secret",
                               server: "https://ankerpower-api-eu.anker.com", country: "BE"))
        let request = try #require(web.requests.first)
        #expect(web.requests.count == 1)
        #expect(request.url.absoluteString == "https://ankerpower-api-eu.anker.com/passport/login")
        #expect(request.headers["app-name"] == "anker_power")
        #expect(request.headers["country"] == "BE")
        #expect(!String(decoding: request.body, as: UTF8.self).contains("hidden"))
        let body = try body(request)
        #expect(body["ab"] as? String == "BE")
        #expect(body["email"] as? String == "a@b.c")
        #expect(body["enc"] as? Int == 0)
        #expect(body["transaction"] as? String == "1000000")
        let secret = try #require(body["client_secret_info"] as? [String: String])
        #expect(secret["public_key"]?.count == 130)
    }

    @Test(arguments: [
        (#""domain": "ankerpower-api-eu.anker.com""#, "ankerpower-api-eu.anker.com"),
        (#""domain": "https://ankerpower-api-eu.anker.com", "ab_code": "US""#,
         "ankerpower-api-eu.anker.com"),
        (#""domain": "", "ab_code": "BE""#, "ankerpower-api-eu.anker.com"),
        (#""ab_code": "US""#, "ankerpower-api.anker.com"),
        (#""domain": " https://AnkerPower-API-EU.anker.com/""#, "ankerpower-api-eu.anker.com"),
        (#""domain": "unknown.example", "ab_code": "BE""#, "ankerpower-api-eu.anker.com"),
        // The password must not go anywhere else.
        (#""domain": "evil.example""#, "ankerpower-api.anker.com"),
        (#""domain": "anker.com""#, "ankerpower-api.anker.com"),
        (#""domain": "ankerpower-api-eu.anker.com.evil.example""#, "ankerpower-api.anker.com"),
    ])
    func findsHomeServer(_ named: String, _ expected: String) async throws {
        web.answers["login"] = (200, """
            {"code": 0, "data": {"user_id": "u", "auth_token": "t", \(named)}}
            """)
        let token = try await web.api.signIn(email: "a@b.c", password: "p", country: "US")
        #expect(token.server == "https://" + expected)
        let hosts = web.requests.compactMap { $0.url.host() }
        #expect(hosts == ["ankerpower-api.anker.com", expected].reduce(into: []) {
            if $0.last != $1 { $0.append($1) }
        })
    }

    @Test(arguments: [
        ((200, #"{"code": 26108, "msg": "wrong password"}"#), CloudError.refused("wrong password")),
        ((200, #"{"code": 26108, "msg": null, "data": ""}"#), .refused("")),
        ((401, #"{"code": 401, "msg": "no"}"#), .refused("no")),
        ((200, #"{"code": 0, "data": {"user_id": "u", "auth_token": ""}}"#), .badAnswer),
        ((500, "<html>"), .badAnswer), ((200, #"{"code": 0}"#), .badAnswer),
    ])
    func explainsFailedLogin(_ answer: (Int, String), _ expected: CloudError) async {
        web.answers["login"] = answer
        await #expect(throws: expected) {
            try await web.api.signIn(email: "a@b.c", password: "p", country: "BE")
        }
    }

    private let token = CloudAccess.Token(user: "user", secret: "secret",
                                          server: "https://server.example", country: "BE")

    @Test func listsChargers() async throws {
        #expect(try await web.api.chargers(token) == [
            CloudCharger(serial: "SERIAL1", product: "A2345", name: "Desk", owner: "owner"),
        ])
        let request = try #require(web.requests.first)
        #expect(request.url.host() == "server.example")
        #expect(request.headers["x-auth-token"] == "secret")
        #expect(request.headers["gtoken"] == "ee11cbb19052e40b07aac0ca060c23ee")
    }

    @Test func skipsBadChargers() async throws {
        web.answers["get_relate_and_bind_devices"] = (200, """
            {"code": 0, "data": {"data": [{}, {"device_sn": "A/#", "product_code": "A2345"},
             {"device_sn": "", "product_code": "A2345"},
             {"device_sn": "S", "product_code": "A2345", "alias_name": "",
              "owner_user_id": ""}]}}
            """)
        #expect(try await web.api.chargers(token)
            == [CloudCharger(serial: "S", product: "A2345", name: "A2345", owner: nil)])
    }

    @Test(arguments: [FakeWeb.signedOut, (401, ""), (403, "{}")])
    func noticesLostLogin(_ answer: (Int, String)) async {
        web.answers["get_user_mqtt_info"] = answer
        await #expect(throws: CloudError.signedOut) { try await web.api.pass(token) }
    }
}

@Suite struct CloudEnvelopeTests {
    private let charger = CloudCharger(serial: "S1", product: "A2345", name: "", owner: "owner")
    private let pass = CloudPass(user: "user", app: "app", thing: "thing", certificateID: "7",
                                 host: "", certificate: "", privateKey: "")

    @Test func wrapsPacket() throws {
        let message = try CloudEnvelope.wrap([1, 2, 0xff], for: charger, pass,
                                             time: Date(timeIntervalSince1970: 1000.9))
        #expect(String(decoding: message, as: UTF8.self) == #"""
            {"head":{"client_id":"android-app-user-7","cmd":17,"cmd_status":2,\#
            "device_pn":"A2345","device_sn":"S1","msg_seq":1,"seed":1,"sess_id":"1234-5678",\#
            "sign_code":1,"timestamp":1000,"version":"1.0.0.1"},\#
            "payload":"{\"account_id\":\"owner\",\"data\":\"AQL/\",\"device_sn\":\"S1\"}"}
            """#)
        #expect(CloudEnvelope.unwrap(message) == [1, 2, 0xff])
    }

    @Test func namesUserWithoutOwner() throws {
        let charger = CloudCharger(serial: "S1", product: "A2345", name: "", owner: nil)
        let message = try CloudEnvelope.wrap([1], for: charger, pass, time: .now)
        #expect(String(decoding: message, as: UTF8.self).contains(#"\"account_id\":\"user\""#))
    }

    @Test(arguments: ["", "x", "{}", #"{"payload": "x"}"#, #"{"payload": {"data": "AQ=="}}"#,
                      #"{"payload": "{\"data\": \"?\"}"}"#, #"{"payload": "{\"trans\": \"AQ==\"}"}"#])
    func ignoresOtherMessages(_ message: String) {
        #expect(CloudEnvelope.unwrap(Array(message.utf8)) == nil)
    }

    @Test func numbersChargers() {
        #expect(charger.id == charger.id)
        #expect(CloudCharger.id(of: "S1") == charger.id)
        #expect(CloudCharger.id(of: "S2") != charger.id)
    }
}
