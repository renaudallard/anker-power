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

import Testing
@testable import ChargerKit

/// The expected bytes come from another AES-GCM implementation.
@Suite struct SessionCipherTests {
    private let connect = hex("a10400f15365")
    private let sealedConnect = hex("0a823f23b55f79135d1b2d3c46c64bf78438c2a63407")
    private let secret = [UInt8](1...32)

    @Test func usesOpeningKey() throws {
        #expect(try SessionCipher.opening.seal(connect) == sealedConnect)
        #expect(try SessionCipher.opening.open(sealedConnect) == connect)
    }

    @Test func usesExchangedSecret() throws {
        let cipher = try #require(SessionCipher(secret: secret))
        let plain = hex("a10121a2020100a3020101fe050300f15365")
        let sealed = hex("""
            961df7b53adfc393f97d6afdbc380294bbbfc477c0b17fd0123f240dd4ac2ee62e0b
            """)
        #expect(try cipher.seal(plain) == sealed)
        #expect(try cipher.open(sealed) == plain)
    }

    @Test func rejectsShortSecret() {
        #expect(SessionCipher(secret: Array(secret[..<27])) == nil)
        #expect(SessionCipher(secret: []) == nil)
    }

    @Test func rejectsDamagedMessage() {
        for index in sealedConnect.indices {
            var damaged = sealedConnect
            damaged[index] ^= 1
            #expect(throws: (any Error).self) { try SessionCipher.opening.open(damaged) }
        }
        for count in 0..<sealedConnect.count {
            #expect(throws: (any Error).self) {
                try SessionCipher.opening.open(Array(sealedConnect[..<count]))
            }
        }
    }

    @Test func rejectsOtherKey() throws {
        let cipher = try #require(SessionCipher(secret: secret))
        #expect(throws: (any Error).self) { try cipher.open(sealedConnect) }
    }
}
