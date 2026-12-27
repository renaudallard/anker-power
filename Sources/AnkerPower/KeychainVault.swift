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
import Security

/// The keychain of the user.
@MainActor final class KeychainVault: Vault {
    /// Stands for no secret, as the keychain ignores a change to no data.
    private static let nothing = Data([0])

    private let item: [CFString: Any]

    init(service: String = "com.renaudallard.anker-power") {
        item = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                kSecAttrAccount: "Anker account"]
    }

    func read() -> Data? {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else {
            return nil
        }
        return (found as? Data).flatMap { $0 == Self.nothing ? nil : $0 }
    }

    func write(_ secret: Data?) {
        // An entry of an older version of the app can be changed but not deleted.
        if secret == nil, SecItemDelete(item as CFDictionary) == errSecSuccess { return }
        let change = [kSecValueData: secret ?? Self.nothing]
        let status = SecItemUpdate(item as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound, secret != nil {
            SecItemAdd(item.merging(change) { $1 } as CFDictionary, nil)
        }
    }
}
