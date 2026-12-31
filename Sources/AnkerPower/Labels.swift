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

extension ChargerPort {
    var name: String {
        switch self {
        case .c1: "C1"
        case .c2: "C2"
        case .c3: "C3"
        case .c4: "C4"
        case .a1: "A1"
        case .a2: "A2"
        }
    }
}

extension PortGroup {
    var name: String {
        switch self {
        case .c1: "USB-C 1"
        case .c2: "USB-C 2"
        case .c3: "USB-C 3"
        case .c4: "USB-C 4"
        case .a: "USB-A"
        }
    }
}

extension ChargingMode {
    var name: String {
        switch self {
        case .automatic: "Automatic"
        case .priority: "Port priority"
        case .dualLaptop: "Dual laptop"
        case .lowCurrent: "Low power"
        case .custom: "Custom limits"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "Shares the power according to what each device needs."
        case .priority: "Serves up to two USB-C ports first."
        case .dualLaptop: "Reserves most of the power for two laptops on USB-C 1 and 2."
        case .lowCurrent: "Gives USB-C 1 up to 65 W, the other USB-C ports 20 W and USB-A 15 W."
        case .custom: "Uses your own limit for each port."
        }
    }
}

extension ChargerModel {
    var name: String {
        switch self {
        case .a2345: "Anker Prime 250 W"
        case .a2687: "Anker Prime 160 W"
        }
    }

    var manual: URL {
        let page = switch self {
        case .a2345: "Anker-Prime-Charger-250W-6-Ports-GaNPrime-User-Guide-A2345"
        case .a2687: "Anker-Prime-charger-160W-3-Ports-Smart-Display-User-Guide-A2687"
        }
        return URL(string: "https://service.anker.com/article-description/\(page)")!
    }
}

extension FoundCharger {
    /// The 160 W charger calls itself by a part of its serial number.
    var title: String {
        model == .a2687 ? "\(model.name) (\(name))" : name
    }
}

extension ScreenTimeout {
    var name: String {
        switch self {
        case .never: "Never"
        case .thirtySeconds: "After 30 seconds"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .thirtyMinutes: "After 30 minutes"
        case .twelveHours: "After 12 hours"
        }
    }
}

extension ClockFace {
    var name: String {
        switch self {
        case .style(0): "Flip clock"
        case .style(1): "Plain"
        case .style: "Blue ring"
        case .other: "Current picture"
        case .picture: "Your picture"
        }
    }
}

extension PortControl {
    var timeLeft: String {
        let units: Set<Duration.UnitsFormatStyle.Unit> =
            timerRemaining < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(timerRemaining)
            .formatted(.units(allowed: units, width: .abbreviated))
    }
}

extension CustomLimits {
    static func name(of limit: Int) -> String {
        limit == 0 ? "off" : Double(limit).formatted(.watts(digits: 0))
    }

    var summary: String {
        PortGroup.allCases.map { "\($0.name) \(Self.name(of: watts[$0] ?? 0))" }
            .joined(separator: ", ")
    }

    /// The limits, and what else is different.
    func changes(from old: CustomLimits) -> [String] {
        // A port that is off has none.
        let ports = PortGroup.allCases.filter {
            watts[$0] != 0 && old.watts[$0] != 0 && protocols[$0] != old.protocols[$0]
        }
        return ["New limits: \(summary)."]
            + (ports.isEmpty ? [] : ["""
                Other fast charging protocols on \
                \(ports.map(\.name).joined(separator: ", ")).
                """])
            + (endsByItself == old.endsByItself ? [] : [
                endsByItself ? "The charger leaves them when a port set to off is used."
                             : "The charger no longer leaves them by itself.",
            ])
    }
}

extension ChargingProtocols {
    var name: String {
        switch self {
        case .scp: "SCP"
        case .ufcs: "UFCS"
        case .pd12V: "PD 12 V"
        case .pps11V: "PPS up to 11 V"
        case .pps16V: "PPS up to 16 V"
        case .pps21V: "PPS up to 21 V"
        default: ""
        }
    }

    /// From the explanations in the original app.
    var advice: String {
        switch self {
        case .scp: "Huawei devices. Turn it off if an Honor device charges slowly."
        case .ufcs: "Phones of Chinese brands. Turn it off if an Oppo or Vivo one charges slowly."
        case .pd12V: "Laptops, portable monitors and car accessories."
        case .pps11V: "Samsung phones, up to 45 W with a 5 A cable."
        case .pps16V: "Samsung Galaxy S25 Ultra, up to 3 A."
        case .pps21V: "Some Oppo, Vivo and Honor devices, up to 100 W with a 5 A cable."
        default: ""
        }
    }
}

extension Int {
    var degrees: String { "\(self) \u{b0}C" }
}

extension USBDevice {
    func title(among devices: [USBDevice]) -> String {
        devices.count { $0.name == name } > 1 ? "\(name) \(mark)" : name
    }
}

extension TemperatureRule {
    var summary: String {
        let device = device.map { " with \($0.name)" } ?? ""
        return switch (turnOnAt, turnOffAt) {
        case (nil, nil): "Choose at least one temperature."
        case (let on?, nil):
            "On at \(on.degrees) or more\(device)" + (needsDevice ? ", off without it" : "")
        case (nil, let off?): "Off at \(off.degrees) or more"
        case (let on?, let off?) where on > off:
            "On from \(on.degrees)\(device), off again at \(off.degrees)"
                + (needsDevice ? " or without it" : "")
        case (let on?, let off?) where on < off:
            "Off from \(off.degrees), on again at \(on.degrees)\(device)"
        default: "Choose two different temperatures."
        }
    }

    /// What it means for the port if macOS does not tell the USB devices.
    var unreadableDevices: String {
        "The USB devices of this Mac cannot be read"
            + (device == nil ? "." : ", so the port does not turn on.")
    }
}

extension Thermostat {
    func summary(for group: PortGroup) -> String {
        let rule = rule(for: group)
        if isWaiting(group), let device = rule.device { return "Waits for \(device.name)" }
        return rule.summary
    }
}

extension ChargerStatus {
    /// The device on a port, or else who made it.
    func device(on port: ChargerPort) -> String? {
        models[port]?.name ?? maker(on: port)
    }

    /// From the USB vendor number.
    private func maker(on port: ChargerPort) -> String? {
        switch vendors[port] {
        case 0x03f0: "HP"
        case 0x045e: "Microsoft"
        case 0x04e8: "Samsung"
        case 0x057e: "Nintendo"
        case 0x05ac: "Apple"
        case 0x0b05: "ASUS"
        case 0x12d1: "Huawei"
        case 0x1462: "MSI"
        case 0x1532: "Razer"
        case 0x17ef: "Lenovo"
        case 0x18d1: "Google"
        case 0x2717: "Xiaomi"
        case 0x413c: "Dell"
        default: nil
        }
    }

    var problems: [String] {
        (faults.contains(.overheating) ? ["The charger is too hot."] : [])
            + PortGroup.allCases.filter { faults.contains(.port($0)) }.map {
                "The charger reports a fault on \($0.name)."
            }
            + (errorCode == 0 ? [] : ["The charger reports error \(errorCode)."])
    }
}

extension HistoryPeriod {
    var name: String {
        switch self {
        case .day: "24 Hours"
        case .week: "7 Days"
        case .month: "30 Days"
        case .year: "12 Months"
        }
    }

    /// The last 24 hours show how the power changed, the others what it came to.
    var quantity: String { self == .day ? "Power" : "Energy" }
    var unit: String { self == .day ? "W" : "Wh" }

    func values(of amount: PowerLog.Amount) -> [PortGroup: Double] {
        self == .day ? amount.watts : amount.energy
    }

    /// The name of one bar.
    func title(of dates: Range<Date>) -> String {
        switch self {
        case .day: dates.lowerBound.formatted(date: .omitted, time: .shortened)
        case .week, .month: dates.lowerBound.formatted(.dateTime.weekday().day().month())
        case .year: dates.lowerBound.formatted(.dateTime.month(.wide).year())
        }
    }
}

/// Three digits, with a prefix for large amounts.
struct AmountStyle: FormatStyle {
    let unit: String

    func format(_ value: Double) -> String {
        let isLarge = value >= 999.5
        return (isLarge ? value / 1000 : value)
            .formatted(.number.precision(.significantDigits(1...3)))
            + "\u{a0}" + (isLarge ? "k" : "") + unit
    }
}

extension FormatStyle where Self == AmountStyle {
    static func amount(of unit: String) -> AmountStyle { AmountStyle(unit: unit) }
}

struct UnitStyle: FormatStyle {
    let unit: String
    let digits: Int

    func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(digits))) + "\u{a0}" + unit
    }
}

extension FormatStyle where Self == UnitStyle {
    static func watts(digits: Int = 1) -> UnitStyle { UnitStyle(unit: "W", digits: digits) }
    static var volts: UnitStyle { UnitStyle(unit: "V", digits: 1) }
    static var amperes: UnitStyle { UnitStyle(unit: "A", digits: 2) }
}
