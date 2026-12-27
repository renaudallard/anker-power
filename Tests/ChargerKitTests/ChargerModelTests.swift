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

/// What a 160 W charger sent, from the tests of SolixBLE.
private enum Recorded {
    /// The settings and the empty ports, which come after the readings.
    private static let settings = """
        a8020103 a9020150 aa020100 ab090400000f0f0f000000
        ac0d0401002c0100002c0100000300 ad0d0401002c0100002c0100000300
        ae0d0401002c0100002c0100000300
        af020100 b0020100 b1020101 b2020101 b3020101
        """
    static let idle = hex("""
        00 a10131 a20302e805 a303020000 a4020100
        a5080400000000000000 a6080400000000000000 a7080400000000000000
        \(settings)
        b40d04fafffbfffafffbfffafffbff b50d04ffffffffffffffffffffffff
        e0050408000000 e10b0480034b53000000000000 fe050300000000
        """)
    static let charging = hex("""
        00 a10131 a20302e805 a303020000 a4020100
        a5080401e01374003700 a608040108236c030b03 a7080401d81364003200
        \(settings)
        b40d0400000000e804000000000000 b50d04ffffffffffffffffffffffff
        e0050408000000 e10b0480034b53000000000000 fe050300000000
        """)
}

@Suite struct ChargerModelTests {
    private func status(_ answer: [UInt8] = Recorded.charging) throws -> ChargerStatus {
        let fields = try #require(Fields(answer))
        return try #require(ChargerStatus(fields, from: .a2687))
    }

    @Test(arguments: [
        ("A2345_TEST", "", ChargerModel.a2345), ("A2345", "ffff01", .a2345),
        ("ASTEST", "ffff 01 112233445566 01 b405 00", .a2687),
        ("ASTEST", "ffff 01 112233445566 01 b405", .a2687),
        ("ASTEST", "ffff 01 112233445566 01 b4", nil),
        ("ASTEST", "ffff 01 112233445566 01 b403", nil),
        ("ASTEST", "ffff", nil), ("ASTEST", "", nil),
        ("ASTEST", "4c00 01 112233445566 01 b405", nil),
        ("A2687_TEST", "", nil),
    ] as [(String, String, ChargerModel?)])
    func recognizes(_ name: String, _ data: String, _ model: ChargerModel?) {
        #expect(ChargerModel(name: name, manufacturerData: hex(data)) == model)
    }

    @Test func readsPorts() throws {
        let status = try status()
        #expect(status.firmware == "1.5.1.2")
        #expect(status.errorCode == 0)
        #expect(status.faults.isEmpty)
        #expect(!status.isUpdating)
        #expect(Set(status.readings.keys) == [.c1, .c2, .c3])
        #expect(status.readings[.c1]?.volts == 5.088)
        #expect(status.readings[.c1]?.amperes == 0.116)
        #expect(status.readings[.c1]?.watts == 0.55)
        #expect(status.readings[.c2]?.volts == 8.968)
        #expect(status.readings[.c2]?.amperes == 0.876)
        #expect(status.readings[.c2]?.watts == 7.79)
        #expect(status.readings[.c3]?.watts == 0.5)
        #expect(abs(status.watts - 8.84) < 0.001)
        #expect(status.vendors == [.c2: 0x04e8])
        #expect(status.models.isEmpty)
    }

    /// With and without the type byte, and one that is too short.
    @Test(arguments: [
        ("b40d04 ac050100 ac050200 fafffbff", [.c1: 0x05ac, .c2: 0x05ac]),
        ("b40c ac050100 ac050200 fafffbff", [.c1: 0x05ac, .c2: 0x05ac]),
        ("b40c fafffbff ac050200 fafffbff", [.c2: 0x05ac]),
        ("b40b ac050100 ac050200 fafffb", [:]),
    ] as [(String, [ChargerPort: UInt16])])
    func readsVendors(_ field: String, _ vendors: [ChargerPort: UInt16]) throws {
        let start = try #require(Recorded.idle.firstRange(of: [0xb4, 0x0d, 0x04]))
        let answer = Recorded.idle[..<start.lowerBound] + hex(field)
        #expect(try status(Array(answer)).vendors == vendors)
    }

    @Test func endsTimerWithPower() throws {
        var status = try status()
        status.apply(.setTimer(.c1, on: true, seconds: 900))
        status.apply(.switchPort(.c1, on: false))
        #expect(status.controls[.c1]?.timerIsOn == false)
        #expect(status.controls[.c1]?.timerRemaining == 0)
        status.apply(.switchPort(.c1, on: true))
        status.letPass(seconds: 1000)
        #expect(status.controls[.c1]?.isOn == true)
    }

    @Test func readsSettings() throws {
        let status = try status(Recorded.idle)
        #expect(status.watts == 0)
        #expect(status.vendors.isEmpty)
        #expect(status.brightness == 80)
        #expect(status.screenTimeout == .thirtyMinutes)
        #expect(Set(status.controls.keys) == [.c1, .c2, .c3])
        let control = try #require(status.controls[.c1])
        #expect(control.isOn)
        #expect(!control.timerIsOn)
        #expect(control.timerSeconds == 300)
        #expect(control.turnOn == nil)
        #expect(control.turnOff == nil)
        #expect(!control.hasPriority)
        // The other charger has other things in these places.
        #expect(status.mode == nil)
        #expect(status.limits == nil)
        #expect(status.knobIsReversed == nil)
        #expect(status.uses24Hours == nil)
        #expect(status.maximumCompatibility == nil)
        #expect(status.identifiesDevices == nil)
        #expect(!status.takesPictures)
    }

    @Test func readsTimer() throws {
        let control = try #require(PortControl(hex("00 01 100e0000 2c010000 02 00"), from: .a2687))
        #expect(!control.isOn)
        #expect(control.timerIsOn)
        #expect(control.timerSeconds == 3600)
        #expect(control.timerRemaining == 300)
        // A two in this place says something about the cable.
        #expect(!control.hasPriority)
        #expect(PortControl(hex("01 01 100e0000 2c010000"), from: .a2687) == nil)
    }

    /// These are abilities, which would be faults of the other charger.
    @Test func readsError() throws {
        var fields = try #require(Fields(hex("00 a10131 a20302e805 a303023f00 a4020107")
            + Recorded.idle[18...]))
        #expect(fields.byte(0xa4) == 7)
        let status = try #require(ChargerStatus(fields, from: .a2687))
        #expect(status.errorCode == 7)
        #expect(status.faults.isEmpty)
        fields = try #require(Fields(Recorded.idle))
        #expect(ChargerStatus(fields, from: .a2345) == nil)
    }

    /// Cuts every value short in turn. None may crash, whatever is missing.
    @Test func survivesShortValues() throws {
        let answer = Recorded.charging
        var index = 1
        while index < answer.count {
            let length = Int(answer[index + 1])
            for kept in 0..<length {
                let cut = answer[..<index] + [answer[index], UInt8(kept)]
                    + answer[(index + 2)..<(index + 2 + kept)] + answer[(index + 2 + length)...]
                let fields = try #require(Fields(Array(cut)))
                _ = ChargerStatus(fields, from: .a2687)
                var status = try status()
                status.update(live: fields)
            }
            index += 2 + length
        }
    }

    @Test func takesLiveReadings() throws {
        var status = try status(Recorded.idle)
        let fields = try #require(Fields(Recorded.charging))
        #expect(Report(0x300, fields, from: .a2687) == .live(fields))
        #expect(Report(0x303, fields, from: .a2687) == .changed)
        #expect(Report(0x300, fields, from: .a2345) == .changed)
        status.update(live: fields)
        #expect(status.readings[.c2]?.watts == 7.79)
        #expect(status.vendors == [.c2: 0x04e8])
    }

    /// Picks the picture message of the other charger apart no more.
    @Test func wantsNoPicture() throws {
        let fields = try #require(Fields(hex("a20503 01020304 a3020104")))
        #expect(Report(0x311, fields, from: .a2687) == .changed)
        #expect(Report(0x311, fields, from: .a2345) == .wantsPicture(id: 0x04030201))
    }

    @Test(arguments: [
        (Command.switchPort(.c1, on: true), "a2020100 a3020101"),
        (.switchPort(.c3, on: false), "a2020102 a3020100"),
        (.setTimer(.c1, on: true, seconds: 300), "a2020100 a305042c010000"),
        (.setTimer(.c2, on: false, seconds: 300), "a2020101 a3050400000000"),
        (.setScreenTimeout(.thirtySeconds), "a2020100"),
        (.setScreenTimeout(.twelveHours), "a2020104"),
        (.setBrightness(1), "a2020119"), (.setBrightness(64), "a202013c"),
        (.setBrightness(100), "a2020164"), (.readStatus, ""),
        (.readLive, "a20a04010003150101000000"),
    ] as [(Command, String)])
    func encodes(_ command: Command, _ expected: String) {
        var writer = FieldWriter()
        command.write(to: &writer, for: .a2687)
        #expect(writer.bytes == hex(expected))
        #expect(ChargerModel.a2687.supports(command))
    }

    /// On this charger 0202 changes the language.
    @Test(arguments: [
        Command.readClock, .setMode(.automatic), .setPriority([]),
        .switchPort(.c4, on: true), .switchPort(.a, on: false),
        .setTimer(.a, on: true, seconds: 1),
        .setSchedule(.c1, turnsOn: true, Schedule(isOn: true, hour: 0, minute: 0, days: 0)),
        .setKnobReversed(true), .set24Hours(true), .setMaximumCompatibility(true),
        .setIdentification(true), .setClock(isOn: true, .style(0)), .setHolidayPictures(true),
        .setTimeOnPicture(true), .sendPart(index: 0, []),
        .announcePicture(id: 0, length: 0, partLength: 16, count: 0),
    ])
    func refuses(_ command: Command) {
        #expect(!ChargerModel.a2687.supports(command))
        #expect(ChargerModel.a2345.supports(command))
    }

    @Test func knowsItsPorts() {
        #expect(ChargerModel.a2345.groups == PortGroup.allCases)
        #expect(ChargerModel.a2345.ports == ChargerPort.allCases)
        #expect(ChargerModel.a2687.ports == [.c1, .c2, .c3])
        for model in ChargerModel.allCases {
            #expect(model.brightnessRange.lowerBound % Command.brightnessStep == 0)
            #expect(model.brightnessRange.upperBound % Command.brightnessStep == 0)
        }
    }
}

/// The way from the search to the switches of a 160 W charger.
@MainActor @Suite final class SmallChargerTests {
    private static let account = "0123456789abcdef0123456789abcdef01234567"
    /// Made from the token below.
    private static let stranger = "a441b15fe9a3cf56661190a0b93b9dec7d041272"

    private let radio = FakeRadio()
    private let defaults: UserDefaults
    private let suite = "SmallChargerTests-\(UUID())"
    private var charger: Charger

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("random", forKey: "token")
        radio.charger = FakeCharger(model: .a2687, status: Recorded.charging,
                                    serial: "A2687TESTSERIAL0")
        radio.nearby = FoundCharger(id: UUID(), name: "ASTEST", model: .a2687)
        charger = Charger(radio: radio, defaults: defaults, timing: Self.timing)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Does not give up by itself, as the Mac may be busy with other tests.
    private static var timing: Charger.Timing {
        var timing = Charger.Timing()
        timing.answer = .seconds(600)
        timing.poll = .milliseconds(10)
        timing.silence = .seconds(600)
        timing.confirmationGrace = .milliseconds(20)
        timing.refresh = .milliseconds(5)
        timing.spacing = .milliseconds(2)
        timing.retry = .milliseconds(1)
        return timing
    }

    private func wait(sourceLocation: SourceLocation = #_sourceLocation,
                      until isDone: () -> Bool) async throws {
        for _ in 0..<5000 where !isDone() {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(isDone(), "stuck as \(charger.state)", sourceLocation: sourceLocation)
    }

    private var tokens: [String] {
        radio.charger.requests.filter { $0.message == 0x027 }
            .map { String(decoding: $0.fields.raw(0xa2) ?? [], as: UTF8.self) }
    }

    private func becomeReady() async throws {
        radio.charger.acceptedTokens = ["random", Self.stranger]
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(charger.found[0])
        try await wait { charger.status != nil }
        #expect(charger.state == .ready)
    }

    @Test func connectsAndSwitches() async throws {
        #expect(charger.model == .a2345)
        try await becomeReady()
        #expect(charger.model == .a2687)
        #expect(charger.status?.model == .a2687)
        #expect(charger.status?.readings[.c2]?.watts == 7.79)
        charger.perform(.switchPort(.c2, on: false))
        #expect(charger.status?.controls[.c2]?.isOn == false)
        #expect(charger.isSwitching(.c2))
        try await wait { !charger.isSwitching(.c2) }
        #expect(charger.trouble == nil)
        charger.perform(.setTimer(.c1, on: true, seconds: 900))
        charger.perform(.setBrightness(50))
        charger.perform(.setScreenTimeout(.twelveHours))
        try await wait { radio.count(of: .setScreenTimeout(.never)) == 1 }
        #expect(tokens == [Self.stranger])
        #expect(Set(radio.charger.requests.map(\.message)) == [
            0x001, 0x003, 0x029, 0x005, 0x021, 0x022, 0x027, 0x200, 0x203, 0x204, 0x207, 0x209,
            0x20b,
        ])
    }

    @Test func asksForReadings() async throws {
        try await becomeReady()
        try await wait { radio.count(of: .readStatus) >= 5 && radio.count(of: .readLive) >= 5 }
        // It may leave them out, but a status alone can come before a loss.
        radio.failures = 8
        radio.post(.disconnected)
        try await wait { charger.isUnstable }
        try await wait { radio.connections == 10 && charger.state == .ready }
        try await wait { !charger.isUnstable }
    }

    @Test func givesTimeBetweenRequests() async throws {
        var timing = Self.timing
        timing.spacing = .seconds(600)
        charger = Charger(radio: radio, defaults: defaults, timing: timing)
        try await becomeReady()
        try await Task.sleep(for: .milliseconds(20))
        #expect(radio.count(of: .readStatus) == 1)
        #expect(radio.count(of: .readLive) == 0)
    }

    /// It goes on telling the settings it had when the connection began.
    @Test func keepsSettings() async throws {
        try await becomeReady()
        #expect(charger.status?.brightness == 80)
        charger.perform(.setBrightness(50))
        charger.perform(.setScreenTimeout(.oneMinute))
        charger.perform(.switchPort(.c2, on: false))
        charger.perform(.setTimer(.c1, on: true, seconds: 900))
        try radio.push(0x300, "a5080401e01374006400 b40d04ac050000e804000000000000")
        try await wait { radio.count(of: .setTimer(.c1, on: true, seconds: 0)) == 1 }
        let count = radio.count(of: .readStatus)
        try await wait { radio.count(of: .readStatus) > count + 5 }
        #expect(charger.status?.brightness == 50)
        #expect(charger.status?.screenTimeout == .oneMinute)
        #expect(charger.status?.controls[.c2]?.isOn == false)
        #expect(charger.status?.controls[.c1]?.timerSeconds == 900)
        #expect(charger.status?.controls[.c3]?.isOn == true)
        #expect(charger.status?.readings[.c1]?.watts == 1)
        #expect(charger.status?.vendors == [.c1: 0x05ac, .c2: 0x04e8])

        // What it refuses must not stay.
        radio.charger.refused = [Command.setBrightness(0).message]
        charger.perform(.setBrightness(25))
        try await wait { charger.trouble == .refused && charger.status?.brightness == 50 }

        // A new connection tells what is true.
        radio.charger.status = Recorded.idle
        radio.post(.disconnected)
        try await wait { charger.status?.brightness == 80 }
        #expect(charger.status?.controls[.c2]?.isOn == true)
        #expect(charger.status?.watts == 0)
    }

    /// The charger turns the port off then, but may not tell.
    @Test func countsTimersDown() async throws {
        try await becomeReady()
        charger.perform(.setTimer(.c1, on: true, seconds: 900))
        charger.perform(.setTimer(.c3, on: true, seconds: 2))
        try await wait { charger.status?.controls[.c3]?.timerIsOn == false }
        #expect(charger.status?.controls[.c3]?.isOn == false)
        #expect(charger.status?.controls[.c3]?.timerRemaining == 0)
        let control = try #require(charger.status?.controls[.c1])
        #expect(control.isOn)
        #expect(control.timerIsOn)
        #expect(control.timerSeconds == 900)
        #expect((880...898).contains(control.timerRemaining))
        charger.perform(.switchPort(.c3, on: true))
        try await wait { !charger.isSwitching(.c3) }
        let count = radio.count(of: .readStatus)
        try await wait { radio.count(of: .readStatus) > count + 5 }
        #expect(charger.status?.controls[.c3]?.isOn == true)
    }

    /// Firmware that tells changes must be believed, also about old values.
    @Test func followsSettings() async throws {
        try await becomeReady()
        let old = Recorded.charging
        let new = hex(old.map { String(format: "%02x", $0) }.joined()
            .replacingOccurrences(of: "a9020150", with: "a902013c"))
        for (status, brightness) in [(new, 60), (old, 80), (new, 60)] {
            radio.charger.told = status
            try await wait { charger.status?.brightness == brightness }
        }
        charger.perform(.setBrightness(100))
        try await wait { radio.count(of: .setBrightness(0)) == 1 }
        radio.charger.told = old
        try await wait { charger.status?.brightness == 80 }
    }

    @Test(arguments: [[0x022], [0x027], [0x022, 0x027]] as [Set<UInt16>])
    func goesOnWithoutAnswers(_ ignored: Set<UInt16>) async throws {
        var timing = Self.timing
        timing.answer = .milliseconds(200)
        charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.ignored = ignored
        try await becomeReady()
        #expect(tokens == [Self.stranger])
        #expect(radio.connections == 1)
    }

    @Test func goesOnAfterRefusedClock() async throws {
        radio.charger.refused = [0x022]
        try await becomeReady()
        #expect(tokens == [Self.stranger])
    }

    @Test func takesReadingsItSends() async throws {
        radio.charger.status = Recorded.idle
        try await becomeReady()
        radio.answers = false
        #expect(charger.status?.watts == 0)
        try radio.push(0x300, "a5080401e01374003700")
        try await wait { charger.status?.readings[.c1]?.watts == 0.55 }
        #expect(charger.status?.controls.count == 3)
    }

    @Test func keepsModel() async throws {
        try await becomeReady()
        let known = radio.nearby.id
        #expect(defaults.string(forKey: "model") == "A2687")
        charger = Charger(radio: radio, defaults: defaults, timing: Self.timing)
        #expect(charger.model == .a2687)
        radio.post(.on)
        try await wait { charger.status != nil }
        #expect(charger.id == known)
        #expect(charger.model == .a2687)
        #expect(radio.searches == 1)

        // The cloud only has the other one, and must not change what is kept.
        let cloud = FakeRadio()
        cloud.isCloud = true
        cloud.charger.isCloud = true
        charger.use(cloud)
        #expect(charger.model == .a2345)
        cloud.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(cloud.nearby)
        try await wait { charger.status != nil }
        #expect(charger.model == .a2345)
        #expect(charger.status?.readings.count == 6)
        charger.forget()
        charger.use(radio)
        #expect(charger.model == .a2687)

        charger.forget()
        #expect(charger.model == .a2345)
        #expect(defaults.string(forKey: "model") == nil)
    }

    /// The system may not know the chosen charger any more after a pause.
    @Test func forgetsModelWithCharger() async throws {
        radio.answers = false
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(charger.found[0])
        #expect(charger.model == .a2687)
        radio.post(.off(.off))
        try await wait { charger.state == .off(.off) }
        radio.isKnown = false
        radio.post(.on)
        try await wait { charger.state == .choosing }
        #expect(charger.id == nil)
        #expect(charger.model == .a2345)
    }

    /// Chargers of both models one after the other.
    @Test func changesModel() async throws {
        try await becomeReady()
        radio.charger = FakeCharger(acceptedTokens: ["random"], status: StatusTests.answer)
        radio.nearby = FoundCharger(id: UUID(), name: "A2345_TEST")
        charger.forget()
        try await wait { !charger.found.isEmpty }
        charger.choose(radio.nearby)
        try await wait { charger.status != nil }
        #expect(charger.model == .a2345)
        #expect(charger.status?.readings.count == 6)
        #expect(defaults.string(forKey: "model") == "A2345")
    }

    @Test func tellsAccountOfOwner() async throws {
        radio.charger.acceptedTokens = [Self.account]
        radio.charger.window = 0
        var user: String?
        charger.account = { user }
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(radio.nearby)
        try await wait { charger.state == .failed(.notConfirmed) }
        #expect(tokens == [Self.stranger])
        #expect(radio.count(of: .readStatus) == 0)
        user = Self.account
        charger.start()
        try await wait { charger.status != nil }
        #expect(tokens == [Self.stranger, Self.account])
        #expect(defaults.string(forKey: "token") == "random")
    }

    /// It may ask on its screen like the other one, and then tells for how long.
    @Test func waitsForPersonAtCharger() async throws {
        radio.charger.window = 1
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(radio.nearby)
        try await wait { if case .confirming = charger.state { true } else { false } }
        try await wait { charger.state == .failed(.notConfirmed) }
        #expect(radio.count(of: .readStatus) == 0)
    }

    /// An account says nothing to the other charger, which knows this Mac.
    @Test func keepsAccountFromOtherCharger() async throws {
        radio.charger = FakeCharger(acceptedTokens: ["random"], status: StatusTests.answer)
        radio.nearby = FoundCharger(id: UUID(), name: "A2345_TEST")
        var questions = 0
        charger.account = {
            questions += 1
            return Self.account
        }
        try await becomeReady()
        #expect(tokens == ["random"])
        #expect(questions == 0)
    }
}
