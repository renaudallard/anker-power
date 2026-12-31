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
import Testing
@testable import ChargerKit

private actor FakeThermometer: Thermometer {
    private(set) var count = 0
    private var next: Double?
    private var pause: Duration?

    init(_ first: Double?) { next = first }

    func set(_ temperature: Double?) { next = temperature }

    func sleep(for duration: Duration, then temperature: Double) {
        next = temperature
        pause = duration
    }

    func temperature() async -> Double? {
        count += 1
        let temperature = next
        if let pause {
            self.pause = nil
            try? await Task.sleep(for: pause)
        }
        return temperature
    }
}

private actor FakePorts {
    private var devices: [USBDevice]?

    init(_ devices: [USBDevice]?) { self.devices = devices }

    func set(_ devices: [USBDevice]?) { self.devices = devices }

    func connected() -> [USBDevice]? { devices }
}

@MainActor @Suite final class ThermostatTests {
    private nonisolated static let screen = USBDevice(vendor: 1, product: 2, serial: "A",
                                                      name: "Screen")
    private nonisolated static let others = [
        USBDevice(vendor: 1, product: 2, serial: "B", name: "Screen"),
        USBDevice(vendor: 1, product: 2, serial: nil, name: "Screen"),
        USBDevice(vendor: 1, product: 3, serial: "A", name: "Screen"),
        USBDevice(vendor: 3, product: 2, serial: "A", name: "Screen"),
    ]

    private let radio = FakeRadio()
    private let charger: Charger
    private let defaults: UserDefaults
    private let suite = "ThermostatTests-\(UUID())"
    private var thermometer = FakeThermometer(50)
    private var thermometers = 0
    private let ports = FakePorts([])

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("known", forKey: "token")
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.charger.acceptedTokens = ["known"]
        charger = Charger(radio: radio, defaults: defaults, timing: Charger.Timing())
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func makeThermostat(pause: Duration = .seconds(60),
                                gap: Duration = .seconds(20)) -> Thermostat {
        let timing = Thermostat.Timing(interval: .milliseconds(1), pause: pause, gap: gap)
        return Thermostat(charger: charger, defaults: defaults, timing: timing,
                          devices: { [ports] in await ports.connected() }) {
            self.thermometers += 1
            return self.thermometer
        }
    }

    private func connect() async throws {
        radio.post(.on)
        try await wait { self.charger.status != nil }
    }

    private func wait(until isDone: () async -> Bool) async throws {
        for _ in 0..<5000 {
            if await isDone() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("stuck")
    }

    /// Switches the first port when it gets hot, whether it is on or off now.
    private func ruleForHeat() throws -> TemperatureRule {
        let control = try #require(charger.status?.controls[.c1])
        return TemperatureRule(isOn: true, turnOnAt: control.isOn ? 60 : 75,
                               turnOffAt: control.isOn ? 75 : 60)
    }

    /// Waits until the thermostat had the chance to act several times.
    private func settle() async throws {
        let count = await thermometer.count
        try await wait { await self.thermometer.count > count + 3 * Thermostat.averaged }
    }

    private var switches: [[UInt8]] {
        radio.charger.requests.filter { $0.message == 0x207 }.map { $0.fields.typed(0xa2) ?? [] }
    }

    /// Whether the last switch turned its port on.
    private var turnedOn: Bool? {
        radio.charger.requests.last { $0.message == 0x207 }?.fields.byte(0xa3).map { $0 == 1 }
    }

    @Test(arguments: [
        (75, 60, 80.0, true), (75, 60, 75, true), (75, 60, 74.9, nil), (75, 60, 60.1, nil),
        (75, 60, 60, false), (75, 60, 20, false), (60, 75, 80, false), (60, 75, 75, false),
        (60, 75, 70, nil), (60, 75, 60, true), (70, 70, 70, nil), (70, 70, 90, nil),
        (75, nil, 75, true), (75, nil, 74.9, nil), (75, nil, 0, nil),
        (nil, 75, 75, false), (nil, 75, 74.9, nil), (nil, 75, 0, nil),
        (nil, nil, 0, nil), (nil, nil, 100, nil),
    ] as [(Int?, Int?, Double, Bool?)])
    func decides(on: Int?, off: Int?, temperature: Double, wanted: Bool?) {
        let rule = TemperatureRule(isOn: true, turnOnAt: on, turnOffAt: off)
        #expect(rule.wantsPower(at: temperature) == wanted)
    }

    /// The user has to choose the temperatures first.
    @Test(arguments: [20.0, 70, 100]) func newRuleDoesNothing(temperature: Double) {
        #expect(TemperatureRule(isOn: true).wantsPower(at: temperature) == nil)
    }

    @Test func switchesPortOnceWhenHot() async throws {
        try await connect()
        let wasOn = charger.status?.controls[.c1]?.isOn
        let thermostat = makeThermostat()
        thermostat.set(try ruleForHeat(), for: .c1)
        await thermometer.set(65)
        try await settle()
        #expect(switches.isEmpty)
        await thermometer.set(90)
        try await wait { !self.switches.isEmpty }
        // The fake charger does not follow, so the old value comes back.
        try await wait { self.charger.status?.controls[.c1]?.isOn == wasOn }
        try await settle()
        #expect(switches.count == 1)
    }

    /// Nobody asked for the switch, so nobody needs to hear of it.
    @Test func keepsQuietAboutRefusal() async throws {
        try await connect()
        let wasOn = charger.status?.controls[.c1]?.isOn
        radio.charger.refused = [0x207]
        await thermometer.set(90)
        let thermostat = makeThermostat()
        thermostat.set(try ruleForHeat(), for: .c1)
        try await wait { !self.switches.isEmpty }
        try await wait { self.charger.status?.controls[.c1]?.isOn == wasOn }
        #expect(charger.trouble == nil)
    }

    @Test func leavesOtherChargerAlone() async throws {
        try await connect()
        let thermostat = makeThermostat()
        thermostat.set(try ruleForHeat(), for: .c1)
        let first = radio.nearby
        radio.nearby = FoundCharger(id: UUID(), name: "A2345_NEXT")
        charger.forget()
        try await wait { !self.charger.found.isEmpty }
        charger.choose(radio.nearby)
        try await wait { self.charger.status != nil }
        #expect(!thermostat.rule(for: .c1).isOn)
        await thermometer.set(90)
        try await settle()
        #expect(switches.isEmpty)

        radio.nearby = first
        charger.forget()
        try await wait { !self.charger.found.isEmpty }
        charger.choose(first)
        try await wait { !self.switches.isEmpty }
    }

    @Test func leavesPortsAloneDuringUpdate() async throws {
        let index = try #require(StatusTests.answer.firstRange(of: [0xb2, 3, 4, 0, 0])).lowerBound
        radio.charger.status[index + 3] = 1
        try await connect()
        #expect(charger.status?.isUpdating == true)
        await thermometer.set(90)
        let thermostat = makeThermostat()
        thermostat.set(try ruleForHeat(), for: .c1)
        try await settle()
        #expect(switches.isEmpty)
    }

    /// The Mac may have cooled down while it slept.
    @Test func startsAnewAfterSleep() async throws {
        await thermometer.set(95)
        let thermostat = makeThermostat(gap: .milliseconds(100))
        thermostat.set(TemperatureRule(isOn: true), for: .c1)
        try await wait { thermostat.temperature == 95 }
        await thermometer.sleep(for: .milliseconds(200), then: 40)
        try await wait { thermostat.temperature != 95 }
        #expect(thermostat.temperature == 40)
    }

    @Test func triesAgainAfterPause() async throws {
        try await connect()
        await thermometer.set(90)
        let thermostat = makeThermostat(pause: .milliseconds(20))
        thermostat.set(try ruleForHeat(), for: .c1)
        // The status of the fake charger never changes.
        try await wait { self.switches.count >= 3 }
    }

    /// A switch that cannot be sent must not count as one.
    @Test func catchesUpAfterShortLoss() async throws {
        try await connect()
        let thermostat = makeThermostat()
        thermostat.set(try ruleForHeat(), for: .c1)
        await thermometer.set(65)
        try await settle()
        radio.listener?(.disconnected)
        #expect(charger.state == .waiting)
        await thermometer.set(90)
        try await settle()
        try await wait { self.switches.count == 1 }
    }

    @Test func ignoresPeaks() async throws {
        try await connect()
        let thermostat = Thermostat(
            charger: charger, defaults: defaults,
            timing: Thermostat.Timing(interval: .milliseconds(1), pause: .zero),
            devices: { [] }) { Peaks() }
        thermostat.set(try ruleForHeat(), for: .c1)
        try await wait { thermostat.temperature != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(switches.isEmpty)
    }

    @Test func leavesPortsAloneWithoutTemperature() async throws {
        try await connect()
        thermometer = FakeThermometer(nil)
        let thermostat = makeThermostat(pause: .zero)
        for group in PortGroup.allCases {
            thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60), for: group)
        }
        try await wait { thermostat.isUnreadable }
        try await settle()
        #expect(thermostat.temperature == nil)
        #expect(switches.isEmpty)
    }

    /// The USB-A ports are off at first, the others on.
    @Test(arguments: [[], others, nil] as [[USBDevice]?])
    func turnsOnOnlyWithDevice(connected: [USBDevice]?) async throws {
        try await connect()
        await ports.set(connected)
        await thermometer.set(90)
        let thermostat = makeThermostat()
        thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60,
                                       device: Self.screen), for: .a)
        try await settle()
        #expect(switches.isEmpty)
        #expect(thermostat.areDevicesUnreadable == (connected == nil))
        #expect(thermostat.devices == connected)
        await ports.set(Self.others + [Self.screen])
        try await wait { !self.switches.isEmpty }
        #expect(switches == [[PortGroup.a.rawValue]])
        #expect(turnedOn == true)
    }

    /// What was connected before must not count.
    @Test(arguments: [[], nil] as [[USBDevice]?])
    func forgetsDevice(connected: [USBDevice]?) async throws {
        try await connect()
        await ports.set([Self.screen])
        await thermometer.set(65)
        let thermostat = makeThermostat()
        thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60,
                                       device: Self.screen), for: .a)
        try await wait { thermostat.devices == [Self.screen] }
        try await settle()
        await ports.set(connected)
        try await wait { thermostat.devices == connected }
        await thermometer.set(90)
        try await settle()
        #expect(switches.isEmpty)
        #expect(thermostat.areDevicesUnreadable == (connected == nil))
        thermostat.set(TemperatureRule(), for: .a)
        #expect(!thermostat.areDevicesUnreadable)
    }

    /// The fan has to stop after the Mac was taken away.
    @Test(arguments: [[], nil] as [[USBDevice]?])
    func turnsOffWithoutDevice(connected: [USBDevice]?) async throws {
        try await connect()
        await ports.set(connected)
        await thermometer.set(40)
        let thermostat = makeThermostat()
        thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60,
                                       device: Self.screen), for: .c1)
        try await wait { !self.switches.isEmpty }
        #expect(switches == [[PortGroup.c1.rawValue]])
        #expect(turnedOn == false)
        #expect(thermostat.devices == connected)
    }

    @Test func tellsDevicesApart() {
        #expect(!Self.others.contains(Self.screen))
        #expect(Self.screen == USBDevice(vendor: 1, product: 2, serial: "A", name: "Monitor"))
        let all = Self.others + [Self.screen]
        #expect(Set(all + all).count == 5)
        #expect(Set(all.map(\.mark)).count == 5)
        #expect(USBDevice(vendor: 1, product: 2, serial: nil, name: " Hub \n").name == "Hub")
        for name in [nil, "", "  "] {
            #expect(USBDevice(vendor: 0x43e, product: 0x9a39, serial: "A", name: name).name
                == "Device 043e:9a39")
        }
    }

    @Test func waitsForConnection() async throws {
        await thermometer.set(90)
        radio.failures = .max
        radio.post(.on)
        let thermostat = makeThermostat()
        for group in PortGroup.allCases {
            thermostat.set(TemperatureRule(isOn: true), for: group)
            thermostat.set(TemperatureRule(isOn: true, turnOnAt: 60, turnOffAt: 75), for: group)
        }
        try await settle()
        #expect(radio.charger.requests.isEmpty)
        let fields = try #require(Fields(StatusTests.answer))
        let status = try #require(ChargerStatus(fields, from: .a2345))
        let isOn = status.controls.values.count(where: \.isOn)
        try #require(isOn > 0)
        radio.failures = 0
        try await connect()
        try await wait { self.switches.count >= isOn }
        try await settle()
        #expect(switches.count == isOn)
    }

    @Test(arguments: [(55, 90), (55, nil), (nil, 90)] as [(Int?, Int?)])
    func remembersRules(on: Int?, off: Int?) {
        let rule = TemperatureRule(isOn: true, turnOnAt: on, turnOffAt: off)
        makeThermostat().set(rule, for: .a)
        let next = makeThermostat()
        #expect(next.rule(for: .a) == rule)
        #expect(next.rule(for: .c1) == TemperatureRule())
        for device in Self.others {
            var rule = rule
            rule.device = device
            next.set(rule, for: .a)
            #expect(makeThermostat().rule(for: .a) == rule)
            #expect(makeThermostat().rule(for: .a).device?.name == "Screen")
        }
        defaults.set(Data("nonsense".utf8), forKey: "temperatureRules")
        #expect(makeThermostat().rule(for: .a) == TemperatureRule())
    }

    /// These always had both temperatures and no device.
    @Test func readsRulesOfOlderVersions() {
        let saved = """
            ["\(radio.nearby.id)", [4, {"isOn": true, "turnOnAt": 55, "turnOffAt": 90}]]
            """
        defaults.set(Data(saved.utf8), forKey: "temperatureRules")
        #expect(makeThermostat().rule(for: .a)
            == TemperatureRule(isOn: true, turnOnAt: 55, turnOffAt: 90))
    }

    @Test func measuresOnlyWhenNeeded() async throws {
        let thermostat = makeThermostat()
        try await Task.sleep(for: .milliseconds(20))
        #expect(thermometers == 0)

        let viewer = Task { await thermostat.measure() }
        try await wait { thermostat.temperature == 50 }
        #expect(thermostat.devices == [])
        viewer.cancel()
        try await wait { thermostat.temperature == nil }
        #expect(thermostat.devices == nil)

        thermostat.set(TemperatureRule(isOn: true), for: .c2)
        try await wait { thermostat.temperature == 50 }
        thermostat.set(TemperatureRule(), for: .c2)
        #expect(thermostat.temperature == nil)
        let count = await thermometer.count
        try await Task.sleep(for: .milliseconds(20))
        #expect(await thermometer.count <= count + 1)
        #expect(thermometers == 2)
    }
}

/// Mostly cool, with one hot reading at the start of each round.
private actor Peaks: Thermometer {
    private var count = 0

    func temperature() -> Double? {
        count += 1
        return count % Thermostat.averaged == 1 ? 100 : 64
    }
}
