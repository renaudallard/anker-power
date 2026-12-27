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

import ChargerKit
import Foundation
import Observation
import SwiftUI

/// The way to the charger: Bluetooth, or the cloud of Anker if the user wants.
@MainActor @Observable final class Route {
    private static let key = "usesCloud"

    /// Nil for Bluetooth.
    private(set) var cloud: CloudRadio?

    /// Whether the user is asked for the account over Bluetooth.
    var isSigningIn = false

    /// macOS may ask the user about the keychain, so this waits for a need.
    @ObservationIgnored private(set) lazy var account = cloud?.account ?? makeAccount()
    @ObservationIgnored let charger: Charger
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var login: Task<Void, any Error>?
    @ObservationIgnored private let makeAccount: @MainActor () -> CloudAccount
    @ObservationIgnored private let makeBluetooth: @MainActor () -> any Radio

    init(charger: Charger, cloud: CloudRadio? = nil, defaults: UserDefaults = .standard,
         makeAccount: @escaping @MainActor () -> CloudAccount = Route.makeAccount,
         makeBluetooth: @escaping @MainActor () -> any Radio = { BluetoothRadio() }) {
        self.charger = charger
        self.cloud = cloud
        self.defaults = defaults
        self.makeAccount = makeAccount
        self.makeBluetooth = makeBluetooth
        charger.account = { [weak self] in self?.account.user }
    }

    /// Takes the way the user chose last.
    convenience init() {
        let cloud = UserDefaults.standard.bool(forKey: Self.key)
            ? CloudRadio(account: Self.makeAccount(), wire: NetworkWire()) : nil
        self.init(charger: Charger(radio: cloud ?? BluetoothRadio()), cloud: cloud)
    }

    func change() {
        cancelSignIn()
        cloud = cloud == nil ? CloudRadio(account: account, wire: NetworkWire()) : nil
        defaults.set(cloud != nil, forKey: Self.key)
        charger.use(cloud ?? makeBluetooth())
    }

    /// Returns early once the login is cancelled.
    func signIn(email: String, password: String, country: String) async throws {
        login?.cancel()
        let login = Task {
            try await account.signIn(email: email, password: password, country: country)
            isSigningIn = false
            // Bluetooth starts by itself once it is on.
            if case .off(let problem) = charger.state, problem != .signedOut { return }
            charger.start()
        }
        self.login = login
        do {
            try await login.value
        } catch where login.isCancelled {}
    }

    func cancelSignIn() {
        login?.cancel()
        isSigningIn = false
    }

    func signOut() {
        if let cloud { cloud.signOut() } else { account.signOut() }
    }

    private static func makeAccount() -> CloudAccount {
        CloudAccount(api: CloudAPI(), vault: KeychainVault())
    }
}

/// Only there for a charger that may want to know its owner.
struct SignInButton: View {
    @Environment(Charger.self) private var charger
    @Environment(Route.self) private var route

    var body: some View {
        if charger.model.knowsAccounts {
            Button("Sign In to Anker\u{2026}") { route.isSigningIn = true }
        }
    }
}

/// Only there while an account is of use.
struct AccountButton: View {
    @Environment(Charger.self) private var charger
    @Environment(Route.self) private var route

    var body: some View {
        if charger.isCloud || charger.model.knowsAccounts && route.account.user != nil {
            Button("Sign Out of Anker") { route.signOut() }
        } else {
            SignInButton()
        }
    }
}

/// Changes between Bluetooth and the cloud.
struct RouteButton: View {
    @Environment(Charger.self) private var charger
    @Environment(Route.self) private var route

    var body: some View {
        Button(charger.isCloud ? "Use Bluetooth" : "Use the Anker Cloud") { route.change() }
    }
}
