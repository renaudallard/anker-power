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

/// What the cloud of Anker gave this client.
struct CloudAccess: Codable, Equatable, Sendable {
    /// The proof of a login.
    struct Token: Codable, Equatable, Sendable {
        let user: String
        let secret: String
        let server: String
        let country: String
    }

    let token: Token
    var chargers: [CloudCharger] = []
    /// Also works when the token does not any more, for example because of a
    /// new login on the phone.
    var pass: CloudPass?
}

/// A charger in the account of the user.
struct CloudCharger: Codable, Equatable, Sendable {
    let serial: String
    let product: String
    let name: String
    let owner: String?

    var id: UUID { Self.id(of: serial) }

    /// Always the same for a charger.
    static func id(of serial: String) -> UUID {
        let hash = Array(SHA256.hash(data: Data(serial.utf8)))
        return hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// Opens the message server of the cloud, which knows clients by certificate.
package struct CloudPass: Codable, Equatable, Sendable {
    let user: String
    let app: String
    let thing: String
    let certificateID: String
    package let host: String
    /// Both in the PEM format.
    package let certificate: String
    package let privateKey: String

    /// Several clients can use the same certificate if their names differ.
    func clientID(_ number: Int) -> String { "\(thing)_\(number)" }

    func answers(of charger: CloudCharger) -> String {
        "dt/\(app)/\(charger.product)/\(charger.serial)/"
    }

    func requests(to charger: CloudCharger) -> String {
        "cmd/\(app)/\(charger.product)/\(charger.serial)/req"
    }
}
