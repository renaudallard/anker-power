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

/// Limits the user saved under a name.
package struct SavedLimits: Equatable, Sendable {
    /// Size of the limits in an entry, which the protocols follow.
    private static let limitsSize = 7

    /// As the charger takes them. One of a wrong size does no harm to the others.
    private var entries: [String: [UInt8]]

    package init(_ data: Data) {
        entries = (try? JSONDecoder().decode([String: [UInt8]].self, from: data)) ?? [:]
    }

    package var data: Data { (try? JSONEncoder().encode(entries)) ?? Data() }

    package var names: [String] {
        entries.keys.filter { self[$0] != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    package subscript(name: String) -> CustomLimits? {
        get {
            guard let entry = entries[name] else { return nil }
            return CustomLimits(limits: Array(entry.prefix(Self.limitsSize)),
                                protocols: Array(entry.dropFirst(Self.limitsSize)))
        }
        set { entries[name] = newValue.map { $0.bytes + $0.protocolBytes } }
    }
}
