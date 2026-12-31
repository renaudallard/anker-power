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
import Observation

package protocol Thermometer: Sendable {
    /// In degrees Celsius. Nil if it cannot be read.
    func temperature() async -> Double?
}

/// Switches a port by temperature. With the higher temperature to turn on it
/// suits a fan, with the lower one it takes load off a hot computer.
package struct TemperatureRule: Codable, Equatable, Sendable {
    package static let choices = Array(stride(from: 30, through: 100, by: 5))

    package var isOn = false
    /// Nil stands for never.
    package var turnOnAt: Int? = 70
    package var turnOffAt: Int? = 70
    /// Has to be connected to this Mac to turn the port on.
    package var device: USBDevice?

    /// A new rule is not, so it does nothing until the user made a choice.
    package var isValid: Bool { turnOnAt != turnOffAt }

    /// Nil between the two temperatures, where the port stays as it is. Never
    /// is below them all, so a single one counts when it gets hot.
    func wantsPower(at temperature: Double) -> Bool? {
        guard isValid else { return nil }
        let on = turnOnAt ?? .min
        let off = turnOffAt ?? .min
        if temperature >= Double(max(on, off)) { return on > off }
        if temperature <= Double(min(on, off)) { return on < off }
        return nil
    }
}

/// Follows the temperature while a rule is on, and switches the ports.
@MainActor @Observable package final class Thermostat {
    struct Timing {
        var interval: Duration = .seconds(5)
        /// The least time between two switches of a port, also if the charger
        /// does not follow.
        var pause: Duration = .seconds(60)
        /// Readings further apart do not belong together, as after sleep.
        var gap: Duration = .seconds(20)
    }

    private static let key = "temperatureRules"
    /// Short peaks are normal for a processor, so use the average of these.
    nonisolated static let averaged = 6

    /// Nil until measured.
    package private(set) var temperature: Double?
    package private(set) var isUnreadable = false
    /// On the USB ports of this Mac. Nil until looked up, or if that failed.
    package private(set) var devices: [USBDevice]?
    package private(set) var areDevicesUnreadable = false
    /// For each charger, as another one may serve other devices.
    private var rules: [UUID: [PortGroup: TemperatureRule]] = [:]

    @ObservationIgnored private let charger: Charger
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let makeThermometer: () -> any Thermometer
    @ObservationIgnored private let findDevices: @Sendable () async -> [USBDevice]?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var readings: [Double] = []
    @ObservationIgnored private var lastReading = ContinuousClock.now
    @ObservationIgnored private var switched: [PortGroup: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var measuring: Task<Void, Never>?

    package convenience init(charger: Charger,
                             devices: @escaping @Sendable () async -> [USBDevice]?,
                             thermometer: @escaping () -> any Thermometer) {
        self.init(charger: charger, defaults: .standard, timing: Timing(), devices: devices,
                  thermometer: thermometer)
    }

    init(charger: Charger, defaults: UserDefaults, timing: Timing,
         devices: @escaping @Sendable () async -> [USBDevice]?,
         thermometer: @escaping () -> any Thermometer) {
        self.charger = charger
        self.defaults = defaults
        self.timing = timing
        makeThermometer = thermometer
        findDevices = devices
        if let data = defaults.data(forKey: Self.key),
           let rules = try? JSONDecoder().decode(
               [UUID: [PortGroup: TemperatureRule]].self, from: data) {
            self.rules = rules
        }
        update()
    }

    package func rule(for group: PortGroup) -> TemperatureRule {
        currentRules[group] ?? TemperatureRule()
    }

    private var currentRules: [PortGroup: TemperatureRule] {
        charger.id.flatMap { rules[$0] } ?? [:]
    }

    /// Takes effect after a full round of readings, so the user has the time
    /// to choose both temperatures.
    package func set(_ rule: TemperatureRule, for group: PortGroup) {
        guard let id = charger.id else { return }
        rules[id, default: [:]][group] = rule
        defaults.set(try? JSONEncoder().encode(rules), forKey: Self.key)
        readings = []
        update()
    }

    /// Measures without a rule too, until the calling task is cancelled.
    package func measure() async {
        viewers += 1
        update()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        viewers -= 1
        update()
    }

    private func update() {
        let isNeeded = viewers > 0 || rules.values.joined().contains { $0.value.isOn }
        if !isNeeded {
            measuring?.cancel()
            measuring = nil
            readings = []
            temperature = nil
            devices = nil
            areDevicesUnreadable = false
        } else if measuring == nil {
            measuring = Task { [weak self, timing, findDevices,
                                thermometer = makeThermometer()] in
                while !Task.isCancelled {
                    let reading = await thermometer.temperature()
                    let devices = await findDevices()
                    guard !Task.isCancelled, self?.take(reading, devices) != nil else { return }
                    try? await Task.sleep(for: timing.interval)
                }
            }
        }
    }

    private func take(_ reading: Double?, _ devices: [USBDevice]?) {
        if devices != self.devices { self.devices = devices }
        areDevicesUnreadable = devices == nil
        isUnreadable = reading == nil
        guard let reading else {
            readings = []
            temperature = nil
            return
        }
        if lastReading.duration(to: .now) > timing.gap { readings = [] }
        lastReading = .now
        readings = (readings + [reading]).suffix(Self.averaged)
        let average = readings.reduce(0, +) / Double(readings.count)
        temperature = average
        guard readings.count == Self.averaged else { return }
        for (group, rule) in currentRules where rule.isOn {
            follow(rule, for: group, at: average)
        }
    }

    private func follow(_ rule: TemperatureRule, for group: PortGroup, at temperature: Double) {
        guard charger.state == .ready, let status = charger.status, !status.isUpdating,
              let isOn = status.controls[group]?.isOn,
              let isWanted = rule.wantsPower(at: temperature), isWanted != isOn else { return }
        if isWanted, let device = rule.device, devices?.contains(device) != true { return }
        if let last = switched[group], last.duration(to: .now) < timing.pause { return }
        switched[group] = .now
        charger.perform(.switchPort(group, on: isWanted), byUser: false)
    }
}
