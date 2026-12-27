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
import Testing
@testable import AnkerPower
@testable import ChargerKit

/// Signs in for a charger that wants to know its owner.
@MainActor @Suite final class RouteTests {
    /// The web interface, which takes its time for a login if it hangs.
    private final class Web: @unchecked Sendable {
        /// Only used by the main actor in these tests.
        var hangs = false
        var refusal: String?
        var logins = 0

        @MainActor func answer(_ request: CloudRequest) async throws -> (Int, Data) {
            logins += 1
            if hangs { try await Task.sleep(for: .seconds(3)) }
            if let refusal {
                return (200, Data(#"{"code": 10000, "msg": "\#(refusal)"}"#.utf8))
            }
            return (200, Data("""
                {"code": 0, "data": {"user_id": "user", "auth_token": "secret", "domain": ""}}
                """.utf8))
        }
    }

    private let web = Web()
    private let vault = NoVault()
    private let radio = NoRadio()
    private let defaults: UserDefaults
    private let suite = "RouteTests-\(UUID())"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(UUID().uuidString, forKey: "charger")
        defaults.set(ChargerModel.a2687.rawValue, forKey: "model")
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func account() -> CloudAccount {
        let web = web
        return CloudAccount(api: CloudAPI(fetch: { try await web.answer($0) }), vault: vault)
    }

    private func route(cloud: CloudRadio? = nil) -> Route {
        let charger = Charger(radio: cloud ?? radio, defaults: defaults, timing: Charger.Timing())
        return Route(charger: charger, cloud: cloud, defaults: defaults,
                     makeAccount: { self.account() }, makeBluetooth: { self.radio })
    }

    private func signIn(_ route: Route) async throws {
        try await route.signIn(email: "a@b.c", password: "p", country: "BE")
    }

    /// Starts a login that takes a while.
    private func hang(_ route: Route) async throws -> Task<Void, any Error> {
        web.hangs = true
        let login = Task { try await signIn(route) }
        for _ in 0..<5000 where web.logins == 0 {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(web.logins == 1)
        return login
    }

    @Test func connectsAgainWithAccount() async throws {
        let route = route()
        #expect(vault.reads == 0)
        radio.listener?(.on)
        #expect(route.charger.state == .waiting)
        #expect(route.charger.account?() == nil)
        route.isSigningIn = true
        try await signIn(route)
        #expect(!route.isSigningIn)
        #expect(route.charger.account?() == "user")
        #expect(radio.connections == 2)
        #expect(vault.reads == 1)
        route.signOut()
        #expect(route.charger.account?() == nil)
    }

    @Test(arguments: [RadioProblem.off, .notReady, .notAllowed])
    func waitsForBluetooth(_ problem: RadioProblem) async throws {
        let route = route()
        radio.listener?(.off(problem))
        try await signIn(route)
        #expect(route.charger.state == .off(problem))
        #expect(radio.connections == 0)
        radio.listener?(.on)
        #expect(radio.connections == 1)
        #expect(route.charger.account?() == "user")
    }

    @Test func dropsCancelledLogin() async throws {
        let route = route()
        radio.listener?(.on)
        route.isSigningIn = true
        let login = try await hang(route)
        route.cancelSignIn()
        try await login.value
        #expect(!route.isSigningIn)
        #expect(route.account.user == nil)
        #expect(radio.connections == 1)
    }

    @Test func dropsLoginForOtherWay() async throws {
        let route = route(cloud: CloudRadio(account: account(), wire: NetworkWire()))
        let login = try await hang(route)
        route.change()
        try await login.value
        #expect(route.cloud == nil)
        #expect(!route.charger.isCloud)
        #expect(route.account.user == nil)
        #expect(radio.connections == 0)
    }

    @Test func tellsFailedLogin() async throws {
        let route = route()
        radio.listener?(.on)
        route.isSigningIn = true
        web.refusal = "Wrong password"
        await #expect(throws: CloudError.refused("Wrong password")) { try await signIn(route) }
        #expect(route.isSigningIn)
        #expect(route.account.user == nil)
        #expect(radio.connections == 1)
    }
}
