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


/// The chargers this program works with. They share the way to talk to them,
/// but not what a message or a value in it means.
package enum ChargerModel: String, CaseIterable, Sendable {
    /// Anker Prime Charger, 250 W, 6 ports.
    case a2345 = "A2345"
    /// Anker Prime Charger, 160 W, 3 ports.
    case a2687 = "A2687"

    /// Where the values of a status and of live readings are.
    struct Layout {
        let readings: UInt8
        let controls: UInt8
        let vendors: UInt8
        let brightness: UInt8
        let screenTimeout: UInt8
        /// The message with live readings.
        let live: UInt16
        let liveReadings: UInt8
        let liveVendors: UInt8
    }

    /// The marks of an advertisement by Anker, and of the 160 W charger after
    /// a version, the address and whether it has an owner.
    private static let company: [UInt8] = [0xff, 0xff]
    private static let product: [UInt8] = [0xb4, 0x05]
    private static let productStart = 10

    /// Returns nil for other products, which advertise the same service. The
    /// name of the 160 W charger does not tell what it is.
    package init?(name: String, manufacturerData: [UInt8]) {
        if name.hasPrefix(Self.a2345.rawValue) {
            self = .a2345
        } else if manufacturerData.starts(with: Self.company),
                  manufacturerData.dropFirst(Self.productStart).starts(with: Self.product) {
            self = .a2687
        } else {
            return nil
        }
    }

    package var groups: [PortGroup] {
        switch self {
        case .a2345: PortGroup.allCases
        case .a2687: [.c1, .c2, .c3]
        }
    }

    var ports: [ChargerPort] { groups.flatMap(\.ports) }

    /// What all ports can deliver together.
    package var maximumWatts: Int {
        switch self {
        case .a2345: CustomLimits.maximumTotal
        case .a2687: 160
        }
    }

    package var brightnessRange: ClosedRange<Int> {
        switch self {
        case .a2345: 20...100
        case .a2687: 25...100
        }
    }

    /// In the order of the numbers the charger gives them.
    package var screenTimeouts: [ScreenTimeout] {
        switch self {
        case .a2345: [.never, .thirtySeconds, .oneMinute, .fiveMinutes, .thirtyMinutes]
        case .a2687: [.thirtySeconds, .oneMinute, .fiveMinutes, .thirtyMinutes, .twelveHours]
        }
    }

    package var hasSchedules: Bool { self == .a2345 }
    package var hasChargingModes: Bool { self == .a2345 }

    /// Whether the charger may only accept the account that owns it, which is
    /// told like the token of a client.
    package var knowsAccounts: Bool { self == .a2687 }

    /// Whether the charger goes on telling the settings it had when the
    /// connection began.
    var tellsOldSettings: Bool { self == .a2687 }

    /// Whether the charger loses requests that come at once.
    var needsPauses: Bool { self == .a2687 }

    /// Whether some firmware does not answer the last requests of the opening.
    var leavesOutAnswers: Bool { self == .a2687 }

    var layout: Layout {
        switch self {
        case .a2345:
            Layout(readings: 0xa4, controls: 0xaa, vendors: 0xbd, brightness: 0xb3,
                   screenTimeout: 0xb0, live: 0x303, liveReadings: 0xa2, liveVendors: 0xa8)
        case .a2687:
            Layout(readings: 0xa5, controls: 0xac, vendors: 0xb4, brightness: 0xa9,
                   screenTimeout: 0xa8, live: 0x300, liveReadings: 0xa5, liveVendors: 0xb4)
        }
    }

    /// Nothing else may be sent, as the same message can do something else on
    /// another model.
    func supports(_ command: Command) -> Bool {
        guard self == .a2687 else { return true }
        return switch command {
        case .readStatus, .readLive, .setScreenTimeout, .setBrightness: true
        case .switchPort(let group, _), .setTimer(let group, _, _): groups.contains(group)
        default: false
        }
    }
}
