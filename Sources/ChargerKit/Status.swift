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

package struct TimeOfDay: Equatable, Sendable {
    package var hour: UInt8
    package var minute: UInt8

    package init(hour: UInt8, minute: UInt8) {
        self.hour = hour
        self.minute = minute
    }
}

/// The lowest bit is Monday.
package struct Weekdays: OptionSet, ExpressibleByIntegerLiteral, Sendable {
    package let rawValue: UInt8

    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package init(integerLiteral rawValue: UInt8) { self.init(rawValue: rawValue) }

    package subscript(day: Int) -> Bool {
        get { contains(Weekdays(rawValue: 1 << day)) }
        set {
            let day = Weekdays(rawValue: 1 << day)
            if newValue { formUnion(day) } else { subtract(day) }
        }
    }
}

package struct Schedule: Equatable, Sendable {
    package var isOn: Bool
    package var time: TimeOfDay
    /// None means once.
    package var days: Weekdays

    package init(isOn: Bool, hour: UInt8, minute: UInt8, days: Weekdays) {
        self.isOn = isOn
        time = TimeOfDay(hour: hour, minute: minute)
        self.days = days
    }

    /// Returns nil if the schedule was never set.
    init?(_ bytes: ArraySlice<UInt8>) {
        let bytes = Array(bytes)
        guard bytes.count == 4, bytes[0] <= 1 else { return nil }
        self.init(isOn: bytes[0] == 1, hour: bytes[1], minute: bytes[2],
                  days: Weekdays(rawValue: bytes[3]))
    }

    var bytes: [UInt8] { [isOn ? 1 : 0, time.hour, time.minute, days.rawValue] }
}

package struct PortControl: Equatable, Sendable {
    package var isOn: Bool
    package var turnOn: Schedule?
    package var turnOff: Schedule?
    package var timerIsOn: Bool
    package var timerSeconds: UInt32
    package var timerRemaining: UInt32
    package var hasPriority: Bool

    init?(_ bytes: [UInt8]?, from model: ChargerModel) {
        // Without schedules the timer follows the switch.
        let timer = model.hasSchedules ? 9 : 1
        guard let bytes, bytes.count >= timer + 10 else { return nil }
        isOn = bytes[0] == 1
        if model.hasSchedules {
            turnOn = Schedule(bytes[1..<5])
            turnOff = Schedule(bytes[5..<9])
        }
        timerIsOn = bytes[timer] == 1
        timerSeconds = UInt32(littleEndian: bytes[(timer + 1)...])
        timerRemaining = UInt32(littleEndian: bytes[(timer + 5)...])
        hasPriority = model.hasChargingModes && bytes[timer + 9] == 2
    }
}

package enum ChargingMode: UInt8, CaseIterable, Sendable {
    case automatic = 1, priority, dualLaptop, lowCurrent, custom
}

package enum ScreenTimeout: Sendable {
    case never, thirtySeconds, oneMinute, fiveMinutes, thirtyMinutes, twelveHours
}

/// A device the charger recognized, by the numbers it gives brands and models.
package struct DeviceModel: Equatable, Sendable {
    private static let unknown: UInt16 = 0xffff

    package let brand: UInt16
    package let number: UInt16

    package init(brand: UInt16, number: UInt16) {
        self.brand = brand
        self.number = number
    }

    init?(_ bytes: ArraySlice<UInt8>) {
        self.init(brand: UInt16(littleEndian: bytes),
                  number: UInt16(littleEndian: bytes.dropFirst(2)))
        guard brand != Self.unknown else { return nil }
    }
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
        static let pictures = Capabilities(rawValue: 1 << 7)
        static let identification = Capabilities(rawValue: 1 << 9)
    }

    private static let noVendor: UInt16 = 0xfffa

    package let model: ChargerModel
    package private(set) var firmware: String
    package private(set) var faults: Faults = []
    /// A problem that only has a number, or zero.
    package private(set) var errorCode: UInt8 = 0
    package private(set) var readings: [ChargerPort: PortReading] = [:]
    package private(set) var controls: [PortGroup: PortControl] = [:]
    /// USB vendor numbers of the devices on the USB-C ports.
    package private(set) var vendors: [ChargerPort: UInt16] = [:]
    package private(set) var models: [ChargerPort: DeviceModel] = [:]
    package private(set) var mode: ChargingMode?
    package private(set) var limits: CustomLimits?
    package private(set) var isUpdating = false
    package private(set) var screenTimeout: ScreenTimeout?
    package private(set) var brightness: Int?
    package private(set) var knobIsReversed: Bool?
    package private(set) var uses24Hours: Bool?
    /// Not part of the answer to a status request.
    package var clock: ClockDisplay?
    package private(set) var clockHours: ClockHours?
    /// Whether the clock can show a picture of the user.
    package private(set) var takesPictures = false
    package private(set) var maximumCompatibility: Bool?
    package private(set) var identifiesDevices: Bool?

    package var watts: Double { readings.values.reduce(0) { $0 + $1.watts } }

    package func watts(of group: PortGroup) -> Double {
        group.ports.reduce(0) { $0 + (readings[$1]?.watts ?? 0) }
    }

    /// Reads the answer to a status request.
    init?(_ fields: Fields, from model: ChargerModel) {
        guard let version = fields.number(0xa2) else { return nil }
        self.model = model
        let digits = String(version)
        firmware = (String(repeating: "0", count: max(0, 4 - digits.count)) + digits)
            .map(String.init).joined(separator: ".")

        let layout = model.layout
        for port in model.ports {
            guard let reading = PortReading(
                fields.typed(layout.readings + UInt8(port.rawValue))) else { return nil }
            readings[port] = reading
        }
        for group in model.groups {
            controls[group] = PortControl(fields.typed(layout.controls + group.rawValue),
                                          from: model)
        }
        brightness = fields.byte(layout.brightness).map(Int.init)
        if let number = fields.byte(layout.screenTimeout).map({ Int($0 & 0x0f) }),
           model.screenTimeouts.indices.contains(number) {
            screenTimeout = model.screenTimeouts[number]
        }
        readVendors(fields.raw(layout.vendors))

        switch model {
        case .a2345: readFeatures(fields)
        case .a2687: errorCode = fields.byte(0xa4) ?? 0
        }
    }

    /// What only the 250 W charger has.
    private mutating func readFeatures(_ fields: Fields) {
        faults = Faults(rawValue: fields.number(0xa3) ?? 0)
        isUpdating = fields.typed(0xb2)?.first == 1
        mode = fields.byte(0xb1).flatMap(ChargingMode.init)
        let capabilities = Capabilities(rawValue: fields.number(0xb7) ?? 0)
        takesPictures = capabilities.contains(.pictures)
        if capabilities.contains(.customLimits) {
            limits = CustomLimits(
                limits: fields.typed(0xb8),
                protocols: capabilities.contains(.protocols) ? fields.typed(0xba) : nil)
        }
        knobIsReversed = fields.byte(0xb4).map { $0 == 1 }
        if capabilities.contains(.clock) {
            uses24Hours = fields.byte(0xb5).map { $0 == 1 }
            clockHours = ClockHours(fields.typed(0xb9))
        }
        if capabilities.contains(.maximumCompatibility) {
            maximumCompatibility = fields.byte(0xbb).map { $0 == 0 }
        }
        if capabilities.contains(.identification) {
            identifiesDevices = fields.byte(0xbf).map { $0 == 1 }
        }
        readModels(fields.raw(0xbe))
    }

    /// Takes over the values the charger sends about once a second.
    mutating func update(live fields: Fields) {
        let layout = model.layout
        for port in model.ports {
            if let reading = PortReading(fields.typed(layout.liveReadings + UInt8(port.rawValue))) {
                readings[port] = reading
            }
        }
        readVendors(fields.raw(layout.liveVendors))
        if model == .a2345 { readModels(fields.raw(0xa9)) }
    }

    /// All but what changes with the live readings.
    var settings: ChargerStatus {
        var settings = self
        settings.readings = [:]
        settings.vendors = [:]
        settings.models = [:]
        return settings
    }

    /// Counts the timers down, as the charger may not tell.
    mutating func letPass(seconds: Int64) {
        for (group, control) in controls where control.timerIsOn {
            let isOver = control.timerRemaining <= seconds
            controls[group]?.timerRemaining = isOver ? 0 : control.timerRemaining - UInt32(seconds)
            controls[group]?.timerIsOn = !isOver
            if isOver { controls[group]?.isOn = false }
        }
    }

    /// Takes what the charger told before for old, unless it changes.
    mutating func keep(_ known: ChargerStatus, unlessChangedSince told: ChargerStatus) {
        if screenTimeout == told.screenTimeout { screenTimeout = known.screenTimeout }
        if brightness == told.brightness { brightness = known.brightness }
        if vendors == told.vendors { vendors = known.vendors }
        for (port, reading) in readings where reading == told.readings[port] {
            readings[port] = known.readings[port]
        }
        for (group, control) in controls where control == told.controls[group] {
            controls[group] = known.controls[group]
        }
    }

    /// Assumes that the charger follows a command, until it tells.
    mutating func apply(_ command: Command) {
        switch command {
        case .readStatus, .readLive, .readClock, .announcePicture, .sendPart:
            break
        case .switchPort(let group, let on):
            controls[group]?.isOn = on
            if !on {
                // The timer ends with the power.
                controls[group]?.timerIsOn = false
                controls[group]?.timerRemaining = 0
            }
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
        case .setClock(let isOn, let face):
            clock?.isOn = isOn
            clock?.face = face
        case .setClockHours(let hours):
            clockHours = hours
        case .setHolidayPictures(let on):
            clock?.showsHolidays = on
        case .setTimeOnPicture(let on):
            clock?.showsTime = on
        case .setMaximumCompatibility(let on):
            maximumCompatibility = on
        case .setIdentification(let on):
            identifiesDevices = on
        }
    }

    private mutating func readVendors(_ value: [UInt8]?) {
        for (port, bytes) in devices(value) {
            let vendor = UInt16(littleEndian: bytes)
            vendors[port] = vendor == 0 || vendor == Self.noVendor ? nil : vendor
        }
    }

    private mutating func readModels(_ value: [UInt8]?) {
        for (port, bytes) in devices(value) {
            models[port] = DeviceModel(bytes)
        }
    }

    /// Vendors and models both take four bytes for each USB-C port. Some 160 W
    /// chargers leave out the type byte before them.
    private func devices(_ value: [UInt8]?) -> [(ChargerPort, ArraySlice<UInt8>)] {
        let ports = model.ports.filter(\.group.isUSBC)
        let length = 4 * ports.count
        guard let value, value.count >= length else { return [] }
        let bytes = value.count == length ? value : Array(value.dropFirst())
        return ports.enumerated().map { index, port in
            (port, bytes[(4 * index)..<(4 * index + 4)])
        }
    }
}
