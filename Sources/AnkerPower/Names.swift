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

/// What the user calls the chargers and their ports. The chargers do not know.
@MainActor @Observable final class Names {
    private struct Entry: Codable {
        var charger = ""
        var ports: [PortGroup: String] = [:]
    }

    private static let key = "names"
    /// Longer ones leave no room for the rest of a row.
    private static let maximumLength = 30

    private var entries: [UUID: Entry] = [:]

    @ObservationIgnored private let charger: Charger
    @ObservationIgnored private let defaults: UserDefaults

    init(charger: Charger, defaults: UserDefaults = .standard) {
        self.charger = charger
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let entries = try? JSONDecoder().decode([UUID: Entry].self, from: data) {
            self.entries = entries
        }
    }

    func name(of id: UUID) -> String? {
        entries[id].flatMap { Self.shown($0.charger) }
    }

    /// The name of the charger in use, as the user typed it.
    var current: String {
        get { entry.charger }
        set { entry.charger = String(newValue.prefix(Self.maximumLength)) }
    }

    /// The name of a port of the charger in use, as the user typed it.
    subscript(group: PortGroup) -> String {
        get { entry.ports[group] ?? "" }
        set { entry.ports[group] = String(newValue.prefix(Self.maximumLength)) }
    }

    func title(of group: PortGroup) -> String {
        [group.name, Self.shown(self[group])].compactMap(\.self).joined(separator: " \u{b7} ")
    }

    private var entry: Entry {
        get { charger.id.flatMap { entries[$0] } ?? Entry() }
        set {
            guard let id = charger.id else { return }
            entries[id] = newValue
            defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
        }
    }

    private static func shown(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
