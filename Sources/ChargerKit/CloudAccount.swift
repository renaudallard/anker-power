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
import Observation

/// Keeps a secret between runs of the program.
@MainActor package protocol Vault: AnyObject {
    func read() -> Data?
    func write(_ secret: Data?)
}

/// The Anker account of the user. The cloud needs it, and a charger that only
/// accepts its owner.
@MainActor @Observable package final class CloudAccount {
    var access: CloudAccess? {
        get { known }
        set {
            guard newValue != known else { return }
            known = newValue
            vault.write(newValue.flatMap { try? JSONEncoder().encode($0) })
        }
    }

    /// The same as in the vault.
    private var known: CloudAccess?
    @ObservationIgnored let api: CloudAPI
    @ObservationIgnored private let vault: any Vault

    package init(api: CloudAPI, vault: any Vault) {
        self.api = api
        self.vault = vault
        known = vault.read().flatMap { try? JSONDecoder().decode(CloudAccess.self, from: $0) }
    }

    /// The number of the account, or nil if the user is not signed in.
    package var user: String? { access?.token.user }

    /// A login that is cancelled meanwhile does not count.
    package func signIn(email: String, password: String, country: String) async throws {
        let token = try await api.signIn(email: email, password: password, country: country)
        try Task.checkCancellation()
        access = CloudAccess(token: token)
    }

    package func signOut() {
        access = nil
    }
}
