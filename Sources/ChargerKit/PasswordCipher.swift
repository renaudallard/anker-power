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

import CommonCrypto
import CryptoKit
import Foundation

/// Hides the password in a login from all but the servers of Anker, on top of
/// the encryption of the connection.
struct PasswordCipher {
    private static let serverKey: [UInt8] = [
        0x04, 0xc5, 0xc0, 0x0c, 0x4f, 0x8d, 0x11, 0x97, 0xcc, 0x7c, 0x31, 0x67, 0xc5, 0x2b,
        0xf7, 0xac, 0xb0, 0x54, 0xd7, 0x22, 0xf0, 0xef, 0x08, 0xdc, 0xd7, 0xe0, 0x88, 0x32,
        0x36, 0xe0, 0xd7, 0x2a, 0x38, 0x68, 0xd9, 0x75, 0x0c, 0xb4, 0x7f, 0xa4, 0x61, 0x92,
        0x48, 0xf3, 0xd8, 0x3f, 0x0f, 0x66, 0x26, 0x71, 0xda, 0xdc, 0x6e, 0x2d, 0x31, 0xc2,
        0xf4, 0x1d, 0xb0, 0x16, 0x16, 0x51, 0xc7, 0xc0, 0x76,
    ]

    struct Failure: Error {}

    /// Lets the server find the same key.
    let publicKey: String
    private let key: [UInt8]

    init(privateKey: P256.KeyAgreement.PrivateKey = .init()) throws {
        let theirs = try P256.KeyAgreement.PublicKey(x963Representation: Self.serverKey)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: theirs)
        key = secret.withUnsafeBytes { Array($0) }
        publicKey = privateKey.publicKey.x963Representation.hexDigits
    }

    /// AES in CBC mode, with the first half of the key to start from.
    func seal(_ password: String) throws -> String {
        let text = Array(password.utf8)
        var sealed = [UInt8](repeating: 0, count: text.count + kCCBlockSizeAES128)
        let capacity = sealed.count
        var count = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                             CCOptions(kCCOptionPKCS7Padding), key, key.count, key,
                             text, text.count, &sealed, capacity, &count)
        guard status == kCCSuccess else { throw Failure() }
        return Data(sealed.prefix(count)).base64EncodedString()
    }
}
