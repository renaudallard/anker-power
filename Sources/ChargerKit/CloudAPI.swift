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

package enum CloudError: Error, Equatable {
    /// The login is not valid any more.
    case signedOut
    /// The server says no, mostly with a reason for the user.
    case refused(String)
    case badAnswer
}

/// A request to the cloud of Anker. All are of the POST kind.
package struct CloudRequest: Sendable {
    package let url: URL
    package let headers: [String: String]
    package let body: Data
}

/// The web interface of the cloud, as the original app uses it.
package struct CloudAPI: Sendable {
    /// Returns the status and the content of the answer.
    package typealias Fetch = @Sendable (CloudRequest) async throws -> (Int, Data)

    private enum Path {
        static let login = "/passport/login"
        static let chargers = "/power_service/v1/app/get_relate_and_bind_devices"
        static let pass = "/app/devicemanage/get_user_mqtt_info"
    }

    private struct Verdict: Decodable {
        let code: Int
        let msg: String?
    }

    private struct Answer<Content: Decodable>: Decodable {
        let data: Content
    }

    private struct Login: Encodable {
        struct Secret: Encodable {
            let publicKey: String
        }

        let ab: String
        let clientSecretInfo: Secret
        let enc = 0
        let email: String
        let password: String
        let timeZone: Int
        let transaction: String
    }

    private struct LoginAnswer: Decodable {
        let userId: String
        let authToken: String
        let domain: String?
        let abCode: String?
    }

    private struct ChargersAnswer: Decodable {
        let data: [Device]
    }

    private struct Device: Decodable {
        let deviceSn: String?
        let productCode: String?
        let deviceName: String?
        let aliasName: String?
        let ownerUserId: String?
    }

    private struct PassAnswer: Decodable {
        let userId: String
        let appName: String
        let thingName: String
        let certificateId: String
        let endpointAddr: String
        let certificatePem: String
        let privateKey: String
    }

    private static let product = "A2345"
    private static let europe = "https://ankerpower-api-eu.anker.com"
    private static let elsewhere = "https://ankerpower-api.anker.com"
    /// All other countries belong to the European server.
    private static let countriesElsewhere: Set = ["AR", "AU", "BR", "CA", "MX", "NZ", "US"]
    private static let signedOutCodes: Set = [401, 403, 26084]

    private let fetch: Fetch
    private let now: @Sendable () -> Date

    package init(fetch: @escaping Fetch, now: @escaping @Sendable () -> Date = { .now }) {
        self.fetch = fetch
        self.now = now
    }

    func signIn(email: String, password: String, country: String) async throws
        -> CloudAccess.Token {
        let cipher = try PasswordCipher()
        let login = Login(
            ab: country, clientSecretInfo: .init(publicKey: cipher.publicKey), email: email,
            password: try cipher.seal(password),
            timeZone: TimeZone.current.secondsFromGMT(for: now()) * 1000,
            transaction: String(Int(now().timeIntervalSince1970 * 1000)))
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body = try encoder.encode(login)

        // Every server knows the account but only one of them its chargers.
        var server = Self.server(of: country)
        var answer = try await logIn(body, at: server, country)
        if let home = Self.home(answer), home != server {
            server = home
            answer = try await logIn(body, at: server, country)
        }
        guard !answer.userId.isEmpty, !answer.authToken.isEmpty else {
            throw CloudError.badAnswer
        }
        return .init(user: answer.userId, secret: answer.authToken, server: server,
                     country: country)
    }

    /// The chargers this program can work with.
    func chargers(_ token: CloudAccess.Token) async throws -> [CloudCharger] {
        let answer: ChargersAnswer = try await ask(Path.chargers, token)
        return answer.data.compactMap { device in
            guard device.productCode == Self.product, let serial = device.deviceSn,
                  !serial.isEmpty, serial.utf8.allSatisfy(Self.isPlain)
            else { return nil }
            return CloudCharger(
                serial: serial, product: Self.product,
                name: Self.told(device.aliasName) ?? Self.told(device.deviceName) ?? Self.product,
                owner: Self.told(device.ownerUserId))
        }
    }

    /// Anker leaves values out or empty.
    private static func told(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }

    func pass(_ token: CloudAccess.Token) async throws -> CloudPass {
        let answer: PassAnswer = try await ask(Path.pass, token)
        return CloudPass(user: answer.userId, app: answer.appName, thing: answer.thingName,
                         certificateID: answer.certificateId, host: answer.endpointAddr,
                         certificate: answer.certificatePem, privateKey: answer.privateKey)
    }

    /// Letters and digits, which have no special meaning in a topic.
    private static func isPlain(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "a")...UInt8(ascii: "z"): true
        default: false
        }
    }

    private static func server(of country: String) -> String {
        countriesElsewhere.contains(country) ? elsewhere : europe
    }

    /// The server that knows the chargers, if the answer names one of Anker.
    private static func home(_ answer: LoginAnswer) -> String? {
        let domain = (answer.domain ?? "").lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return [europe, elsewhere].first { $0 == domain || $0.hasSuffix("//" + domain) }
            ?? told(answer.abCode).map(server)
    }

    private func logIn(_ body: Data, at server: String, _ country: String) async throws
        -> LoginAnswer {
        try await post(server + Path.login, headers(country), body, isLogin: true)
    }

    private func ask<Content: Decodable>(_ path: String, _ token: CloudAccess.Token)
        async throws -> Content {
        var headers = headers(token.country)
        headers["x-auth-token"] = token.secret
        headers["gtoken"] = Insecure.MD5.hash(data: Data(token.user.utf8)).hexDigits
        return try await post(token.server + path, headers, Data("{}".utf8), isLogin: false)
    }

    private func headers(_ country: String) -> [String: String] {
        let minutes = TimeZone.current.secondsFromGMT(for: now()) / 60
        let zone = String(format: "GMT%@%02d:%02d", minutes < 0 ? "-" : "+",
                          abs(minutes) / 60, abs(minutes) % 60)
        return ["content-type": "application/json", "model-type": "DESKTOP",
                "app-name": "anker_power", "os-type": "android", "country": country,
                "timezone": zone]
    }

    private func post<Content: Decodable>(_ address: String, _ headers: [String: String],
                                          _ body: Data, isLogin: Bool) async throws -> Content {
        guard let url = URL(string: address) else { throw CloudError.badAnswer }
        let (status, data) = try await fetch(CloudRequest(url: url, headers: headers, body: body))
        if !isLogin, Self.signedOutCodes.contains(status) { throw CloudError.signedOut }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let verdict = try? decoder.decode(Verdict.self, from: data) else {
            throw CloudError.badAnswer
        }
        if !isLogin, Self.signedOutCodes.contains(verdict.code) { throw CloudError.signedOut }
        guard verdict.code == 0 else { throw CloudError.refused(verdict.msg ?? "") }
        guard let answer = try? decoder.decode(Answer<Content>.self, from: data) else {
            throw CloudError.badAnswer
        }
        return answer.data
    }
}
