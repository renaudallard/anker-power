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

/// The fast charging protocols a USB-C port may use.
package struct ChargingProtocols: OptionSet, Hashable, Sendable {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }

    package static let scp = ChargingProtocols(rawValue: 1 << 0)
    package static let ufcs = ChargingProtocols(rawValue: 1 << 1)
    package static let pd12V = ChargingProtocols(rawValue: 1 << 2)
    package static let pps11V = ChargingProtocols(rawValue: 1 << 3)
    package static let pps16V = ChargingProtocols(rawValue: 1 << 4)
    package static let pps21V = ChargingProtocols(rawValue: 1 << 5)

    package static let all: [ChargingProtocols] = [.scp, .ufcs, .pd12V, .pps11V, .pps16V, .pps21V]

    /// A port only has room for so many of these.
    package static let sharingRoom: ChargingProtocols = [.pd12V, .pps11V, .pps16V, .pps21V]
    package static let maximumSharingRoom = 3

    package var fits: Bool {
        intersection(.sharingRoom).rawValue.nonzeroBitCount <= Self.maximumSharingRoom
    }

    /// What the original app lets the user choose from at a limit.
    package static func available(at watts: Int) -> ChargingProtocols {
        switch watts {
        case ..<15: []
        case ..<21: .ufcs
        case ..<45: [.scp, .ufcs, .pd12V, .pps11V]
        default: ChargingProtocols(all)
        }
    }

    /// What the original app starts with, which leaves out PD 12 V.
    static func standard(at watts: Int) -> ChargingProtocols {
        available(at: watts).subtracting(.pd12V)
    }
}

/// The limits of the custom charging mode. The charger takes all of them at
/// once and keeps a single set.
package struct CustomLimits: Hashable, Sendable {
    package static let maximumTotal = 250
    /// Each port has one byte of protocols and two unused ones.
    private static let protocolsSize = 3

    /// Which of the profiles in the original app this is.
    private(set) var profile: UInt8
    /// Whether the charger returns to the mode it had before when a port that
    /// is set to zero is used.
    package fileprivate(set) var endsByItself: Bool
    package fileprivate(set) var watts: [PortGroup: Int]
    /// Empty if the charger does not support choosing them.
    package fileprivate(set) var protocols: [PortGroup: ChargingProtocols] = [:]

    init?(limits: [UInt8]?, protocols: [UInt8]?) {
        guard let limits, limits.count >= 7 else { return nil }
        profile = limits[0]
        endsByItself = limits[1] == 1
        watts = Dictionary(uniqueKeysWithValues: PortGroup.allCases.map {
            ($0, Int(limits[2 + Int($0.rawValue)]))
        })
        let groups = PortGroup.allCases.filter(\.isUSBC)
        if let protocols, protocols.count == Self.protocolsSize * groups.count {
            for group in groups {
                self.protocols[group] = ChargingProtocols(
                    rawValue: protocols[Self.protocolsSize * Int(group.rawValue)])
            }
        }
    }

    /// The same limits for the charger that has the other ones, which may be
    /// one that does or does not support choosing the protocols.
    package func adapted(to other: CustomLimits) -> CustomLimits {
        var new = self
        new.profile = other.profile
        new.protocols = [:]
        for group in other.protocols.keys {
            new.protocols[group] = protocols[group] ?? .standard(at: watts[group] ?? 0)
        }
        return new
    }

    package var total: Int { watts.values.reduce(0, +) }

    package var isValid: Bool {
        total <= Self.maximumTotal
            && PortGroup.allCases.allSatisfy { $0.allowedWatts.contains(watts[$0] ?? 0) }
    }

    /// Whether the port can use this protocol next to the ones it has.
    package func allows(_ choice: ChargingProtocols, for group: PortGroup) -> Bool {
        guard let current = protocols[group] else { return false }
        return ChargingProtocols.available(at: watts[group] ?? 0).contains(choice)
            && current.union(choice).fits
    }

    var bytes: [UInt8] {
        [profile, endsByItself ? 1 : 0]
            + PortGroup.allCases.map { UInt8(clamping: watts[$0] ?? 0) }
    }

    var protocolBytes: [UInt8] {
        PortGroup.allCases.compactMap { protocols[$0] }.flatMap { [$0.rawValue, 0, 0] }
    }
}

/// Limits while the user changes them.
package struct LimitsDraft: Equatable, Sendable {
    package private(set) var limits: CustomLimits
    /// What each port last used of the protocols available at a limit, as a
    /// slider passes other limits on its way.
    private var used: [PortGroup: [ChargingProtocols: ChargingProtocols]]

    package init(_ limits: CustomLimits) {
        self.limits = limits
        used = limits.protocols.reduce(into: [:]) {
            $0[$1.key] = [.available(at: limits.watts[$1.key] ?? 0): $1.value]
        }
    }

    package var endsByItself: Bool {
        get { limits.endsByItself }
        set { limits.endsByItself = newValue }
    }

    package subscript(watts group: PortGroup) -> Int {
        get { limits.watts[group] ?? 0 }
        set {
            limits.watts[group] = newValue
            guard limits.protocols[group] != nil else { return }
            limits.protocols[group] = used[group]?[.available(at: newValue)]
                ?? .standard(at: newValue)
        }
    }

    package subscript(choice: ChargingProtocols, group: PortGroup) -> Bool {
        get { limits.protocols[group]?.contains(choice) ?? false }
        set {
            if !newValue {
                limits.protocols[group]?.remove(choice)
            } else if limits.allows(choice, for: group) {
                limits.protocols[group]?.insert(choice)
            }
            let available = ChargingProtocols.available(at: self[watts: group])
            used[group]?[available] = limits.protocols[group]
        }
    }
}
