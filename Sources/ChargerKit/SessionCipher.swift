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

/// AES-128-GCM the way the charger uses it: the nonce and the authenticated
/// data stay the same for a whole session, so replayed or repeated messages
/// can't be told apart. The firmware accepts nothing else.
struct SessionCipher: Sendable {
    private static let keyLength = 16
    private static let nonceLength = 12
    private static let tagLength = 16

    private static let authenticated: [UInt8] = [
        0x33, 0x22, 0x11, 0x00, 0x77, 0x66, 0x55, 0x44,
        0xbb, 0xaa, 0x99, 0x88, 0xff, 0xee, 0xdd, 0xcc,
    ]

    /// Protects the messages sent before the key exchange. It is the same in
    /// every charger, so it hides nothing.
    static let opening = SessionCipher(secret: [
        0xb8, 0xff, 0x74, 0x22, 0x95, 0x5d, 0x4e, 0xb6,
        0xd5, 0x54, 0xa2, 0xc4, 0x70, 0x28, 0x05, 0x59,
        0x6b, 0xa3, 0xe3, 0xf2, 0xf3, 0xa6, 0x0f, 0x29,
        0x71, 0xce, 0x5d, 0x1f,
    ])!

    private let key: SymmetricKey
    private let nonce: AES.GCM.Nonce

    /// Takes a key followed by its nonce, such as the secret from a key
    /// exchange. Returns nil if there are too few bytes for both.
    init?(secret: [UInt8]) {
        let end = Self.keyLength + Self.nonceLength
        guard secret.count >= end,
              let nonce = try? AES.GCM.Nonce(data: secret[Self.keyLength..<end])
        else { return nil }
        key = SymmetricKey(data: secret[..<Self.keyLength])
        self.nonce = nonce
    }

    func seal(_ plain: [UInt8]) throws -> [UInt8] {
        let box = try AES.GCM.seal(plain, using: key, nonce: nonce,
                                   authenticating: Self.authenticated)
        return Array(box.ciphertext) + Array(box.tag)
    }

    func open(_ sealed: [UInt8]) throws -> [UInt8] {
        let end = max(0, sealed.count - Self.tagLength)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: sealed[..<end],
                                        tag: sealed[end...])
        return Array(try AES.GCM.open(box, using: key, authenticating: Self.authenticated))
    }
}
