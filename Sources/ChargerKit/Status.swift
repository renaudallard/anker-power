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

package enum ChargerPort: Int, CaseIterable, Sendable {
    case c1, c2, c3, c4, a1, a2

    /// The USB-A ports share one switch, one timer and one limit.
    package var group: PortGroup {
        PortGroup(rawValue: UInt8(rawValue)) ?? .a
    }
}

package enum PortGroup: UInt8, CaseIterable, Codable, Sendable {
    case c1, c2, c3, c4, a

    /// The most watts a limit can allow, as printed in the manual.
    package var maximumWatts: Int {
        switch self {
        case .c1: 140
        case .c2, .c3, .c4: 100
        case .a: 24
        }
    }

    package var isUSBC: Bool { self != .a }

    package var ports: [ChargerPort] { ChargerPort.allCases.filter { $0.group == self } }

    /// The limits the custom mode accepts, where zero turns the port off.
    package var allowedWatts: [Int] {
        [0] + (isUSBC ? Array(15...maximumWatts) : [15, maximumWatts])
    }
}

package struct PortReading: Equatable, Sendable {
    package let isActive: Bool
    package let volts: Double
    package let amperes: Double
    package let watts: Double

    init?(_ bytes: [UInt8]?) {
        guard let bytes, bytes.count >= 7 else { return nil }
        isActive = bytes[0] != 0
        volts = Double(UInt16(littleEndian: bytes[1...])) / 1000
        amperes = Double(UInt16(littleEndian: bytes[3...])) / 1000
        watts = Double(UInt16(littleEndian: bytes[5...])) / 100
    }
}

/// The days are bits, Monday first. No days means once.
package struct Schedule: Equatable, Sendable {
    package var isOn: Bool
    package var hour: UInt8
    package var minute: UInt8
    package var days: UInt8

    package init(isOn: Bool, hour: UInt8, minute: UInt8, days: UInt8) {
        self.isOn = isOn
        self.hour = hour
        self.minute = minute
        self.days = days
    }

    /// Returns nil if the schedule was never set.
    init?(_ bytes: ArraySlice<UInt8>) {
        let bytes = Array(bytes)
        guard bytes.count == 4, bytes[0] <= 1 else { return nil }
        self.init(isOn: bytes[0] == 1, hour: bytes[1], minute: bytes[2], days: bytes[3])
    }

    var bytes: [UInt8] { [isOn ? 1 : 0, hour, minute, days] }
}

package struct PortControl: Equatable, Sendable {
    package var isOn: Bool
    package var turnOn: Schedule?
    package var turnOff: Schedule?
    package var timerIsOn: Bool
    package var timerSeconds: UInt32
    package var timerRemaining: UInt32
    package var hasPriority: Bool

    init?(_ bytes: [UInt8]?) {
        guard let bytes, bytes.count >= 19 else { return nil }
        isOn = bytes[0] == 1
        turnOn = Schedule(bytes[1..<5])
        turnOff = Schedule(bytes[5..<9])
        timerIsOn = bytes[9] == 1
        timerSeconds = UInt32(littleEndian: bytes[10...])
        timerRemaining = UInt32(littleEndian: bytes[14...])
        hasPriority = bytes[18] == 2
    }
}

package enum ChargingMode: UInt8, CaseIterable, Sendable {
    case automatic = 1, priority, dualLaptop, lowCurrent, custom
}

/// The limits of the custom charging mode. The charger takes all of them at
/// once and keeps a single set.
package struct CustomLimits: Hashable, Sendable {
    package static let maximumTotal = 250

    /// Bits for the fast charging protocols a USB-C port may use.
    private enum Protocols {
        static let scp: UInt8 = 1 << 0
        static let ufcs: UInt8 = 1 << 1
        static let pps11V: UInt8 = 1 << 3
        static let pps16V: UInt8 = 1 << 4
        static let pps21V: UInt8 = 1 << 5
        /// Each port has one byte of them and two unused ones.
        static let size = 3

        /// What the original app chooses for a limit.
        static func standard(for watts: Int) -> UInt8 {
            switch watts {
            case ..<15: 0
            case ..<21: ufcs
            case ..<45: ufcs | scp | pps11V
            default: ufcs | scp | pps11V | pps16V | pps21V
            }
        }
    }

    /// Which of the profiles in the original app this is.
    let profile: UInt8
    /// Whether the charger leaves the mode by itself.
    let endsByItself: Bool
    package private(set) var watts: [PortGroup: Int]
    /// Empty if the charger does not support choosing them.
    private(set) var protocols: [UInt8]

    init?(limits: [UInt8]?, protocols: [UInt8]?) {
        guard let limits, limits.count >= 7 else { return nil }
        profile = limits[0]
        endsByItself = limits[1] == 1
        watts = Dictionary(uniqueKeysWithValues: PortGroup.allCases.map {
            ($0, Int(limits[2 + Int($0.rawValue)]))
        })
        let size = Protocols.size * PortGroup.allCases.count(where: \.isUSBC)
        self.protocols = protocols.flatMap { $0.count == size ? $0 : nil } ?? []
    }

    package var total: Int { watts.values.reduce(0, +) }

    package var isValid: Bool {
        total <= Self.maximumTotal
            && PortGroup.allCases.allSatisfy { $0.allowedWatts.contains(watts[$0] ?? 0) }
    }

    /// Keeps the protocols the charger has for the port, unless the new limit
    /// calls for others.
    package mutating func set(_ limit: Int, for group: PortGroup, replacing stored: CustomLimits) {
        watts[group] = limit
        guard group.isUSBC, !protocols.isEmpty else { return }
        let index = Protocols.size * Int(group.rawValue)
        let standard = Protocols.standard(for: limit)
        let isAlike = standard == Protocols.standard(for: stored.watts[group] ?? 0)
        let isKnown = !stored.protocols.isEmpty
        protocols[index] = isAlike && isKnown ? stored.protocols[index] : standard
    }

    var bytes: [UInt8] {
        [profile, endsByItself ? 1 : 0]
            + PortGroup.allCases.map { UInt8(clamping: watts[$0] ?? 0) }
    }
}

package enum ScreenTimeout: UInt8, CaseIterable, Sendable {
    case never, thirtySeconds, oneMinute, fiveMinutes, thirtyMinutes
}

/// Everything the charger tells about itself. Settings it does not support are
/// nil.
package struct ChargerStatus: Equatable, Sendable {
    package struct Faults: OptionSet, Sendable {
        package let rawValue: UInt32
        package init(rawValue: UInt32) { self.rawValue = rawValue }
        package static let overheating = Faults(rawValue: 1)
        package static func port(_ group: PortGroup) -> Faults {
            Faults(rawValue: 2 << UInt32(group.rawValue))
        }
    }

    private struct Capabilities: OptionSet {
        let rawValue: UInt32
        static let customLimits = Capabilities(rawValue: 1 << 0)
        static let clock = Capabilities(rawValue: 1 << 1)
        static let protocols = Capabilities(rawValue: 1 << 4)
        static let maximumCompatibility = Capabilities(rawValue: 1 << 5)
        static let identification = Capabilities(rawValue: 1 << 9)
    }

    private static let noVendor: UInt16 = 0xfffa

    package private(set) var firmware: String
    package private(set) var faults: Faults
    package private(set) var readings: [ChargerPort: PortReading] = [:]
    package private(set) var controls: [PortGroup: PortControl] = [:]
    /// USB vendor numbers of the devices on the USB-C ports.
    package private(set) var vendors: [ChargerPort: UInt16] = [:]
    package private(set) var mode: ChargingMode?
    package private(set) var limits: CustomLimits?
    package private(set) var isUpdating: Bool
    package private(set) var screenTimeout: ScreenTimeout?
    package private(set) var brightness: Int?
    package private(set) var knobIsReversed: Bool?
    package private(set) var uses24Hours: Bool?
    package private(set) var maximumCompatibility: Bool?
    package private(set) var identifiesDevices: Bool?

    package var watts: Double { readings.values.reduce(0) { $0 + $1.watts } }

    package func watts(of group: PortGroup) -> Double {
        group.ports.reduce(0) { $0 + (readings[$1]?.watts ?? 0) }
    }

    /// Reads the answer to a status request.
    init?(_ fields: Fields) {
        guard let version = fields.number(0xa2) else { return nil }
        let digits = String(version)
        firmware = (String(repeating: "0", count: max(0, 4 - digits.count)) + digits)
            .map(String.init).joined(separator: ".")
        faults = Faults(rawValue: fields.number(0xa3) ?? 0)
        isUpdating = fields.typed(0xb2)?.first == 1

        for port in ChargerPort.allCases {
            guard let reading = PortReading(fields.typed(0xa4 + UInt8(port.rawValue))) else {
                return nil
            }
            readings[port] = reading
        }
        for group in PortGroup.allCases {
            controls[group] = PortControl(fields.typed(0xaa + group.rawValue))
        }

        screenTimeout = fields.byte(0xb0).flatMap { ScreenTimeout(rawValue: $0 & 0x0f) }
        mode = fields.byte(0xb1).flatMap(ChargingMode.init)
        let capabilities = Capabilities(rawValue: fields.number(0xb7) ?? 0)
        if capabilities.contains(.customLimits) {
            limits = CustomLimits(
                limits: fields.typed(0xb8),
                protocols: capabilities.contains(.protocols) ? fields.typed(0xba) : nil)
        }
        brightness = fields.byte(0xb3).map(Int.init)
        knobIsReversed = fields.byte(0xb4).map { $0 == 1 }
        if capabilities.contains(.clock) {
            uses24Hours = fields.byte(0xb5).map { $0 == 1 }
        }
        if capabilities.contains(.maximumCompatibility) {
            maximumCompatibility = fields.byte(0xbb).map { $0 == 0 }
        }
        if capabilities.contains(.identification) {
            identifiesDevices = fields.byte(0xbf).map { $0 == 1 }
        }
        readVendors(fields.typed(0xbd))
    }

    /// Takes over the values the charger sends about once a second.
    mutating func update(live fields: Fields) {
        for port in ChargerPort.allCases {
            if let reading = PortReading(fields.typed(0xa2 + UInt8(port.rawValue))) {
                readings[port] = reading
            }
        }
        readVendors(fields.typed(0xa8))
    }

    /// Assumes that the charger follows a command, until it tells.
    mutating func apply(_ command: Command) {
        switch command {
        case .readStatus, .readLive:
            break
        case .switchPort(let group, let on):
            controls[group]?.isOn = on
        case .setTimer(let group, let on, let seconds):
            controls[group]?.timerIsOn = on
            controls[group]?.timerSeconds = seconds
            controls[group]?.timerRemaining = on ? seconds : 0
        case .setSchedule(let group, turnsOn: true, let schedule):
            controls[group]?.turnOn = schedule
        case .setSchedule(let group, turnsOn: false, let schedule):
            controls[group]?.turnOff = schedule
        case .setMode(let mode):
            self.mode = mode
        case .setLimits:
            // The user can go on editing them if the charger refuses.
            mode = .custom
        case .setPriority(let groups):
            for group in PortGroup.allCases {
                controls[group]?.hasPriority = groups.contains(group)
            }
        case .setScreenTimeout(let timeout):
            screenTimeout = timeout
        case .setBrightness(let percent):
            brightness = percent
        case .setKnobReversed(let on):
            knobIsReversed = on
        case .set24Hours(let on):
            uses24Hours = on
        case .setMaximumCompatibility(let on):
            maximumCompatibility = on
        case .setIdentification(let on):
            identifiesDevices = on
        }
    }

    private mutating func readVendors(_ bytes: [UInt8]?) {
        guard let bytes, bytes.count >= 16 else { return }
        for (index, port) in [ChargerPort.c1, .c2, .c3, .c4].enumerated() {
            let vendor = UInt16(littleEndian: bytes[(4 * index)...])
            vendors[port] = vendor == 0 || vendor == Self.noVendor ? nil : vendor
        }
    }
}

extension Fields {
    fileprivate func byte(_ tag: UInt8) -> UInt8? {
        typed(tag)?.first
    }
}
