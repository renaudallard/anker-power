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

import Testing
@testable import ChargerKit

@Suite struct StatusTests {
    /// What a charger with firmware 2.1.1.6 sent, with two devices plugged in
    /// and both USB-A ports switched off.
    static let answer = hex("""
        00 a10131 a203024408 a303020000
        a4080400000014000000 a5080400000014000000
        a60804 01843aba009500 a70804 019c1314000a00
        a8080400000000000000 a9080400000000000000
        aa140401ff0c0000ff0c000000580200000000000000
        ab140401ff0c0000ff0c000000580200000000000000
        ac140401ff0c0000ff0c000000580200000000000000
        ad140401ff0c0000ff0c000000580200000000000000
        ae140400ff0c0000ff0c000000580200000000000000
        af0604c300000000 b0020101 b1020101 b203040000 b302013c b4020100 b5020101
        b6020101 b70302ff06 b80804010046412d2d18 b906040900 15007f
        ba0d043b00003b00003b00003b0000 bb020101 bc020101
        bd1104fafffbfffafffbffac050871ac050078
        be1104ffffffffffffffff01002500ffffffff bf020101 fe050300f15365
        """)

    private func status(_ answer: [UInt8] = Self.answer) throws -> ChargerStatus {
        let fields = try #require(Fields(answer))
        return try #require(ChargerStatus(fields, from: .a2345))
    }

    /// Each feature hangs on its own bit.
    @Test(arguments: 0..<16) func readsCapabilities(bit: Int) throws {
        var answer = Self.answer
        let start = try #require(answer.indices.first {
            answer[$0...].starts(with: hex("b70302ff06"))
        })
        answer.replaceSubrange(start + 3..<start + 5,
                               with: UInt16(1 << bit).littleEndianBytes)
        let status = try status(answer)
        #expect((status.limits != nil) == (bit == 0))
        #expect((status.uses24Hours != nil) == (bit == 1))
        #expect((status.clockHours != nil) == (bit == 1))
        #expect((status.maximumCompatibility != nil) == (bit == 5))
        #expect(status.takesPictures == (bit == 7))
        #expect((status.identifiesDevices != nil) == (bit == 9))
    }

    @Test func readsPorts() throws {
        let status = try status()
        #expect(status.firmware == "2.1.1.6")
        #expect(status.faults.isEmpty)
        #expect(!status.isUpdating)
        #expect(status.readings[.c1]?.isActive == false)
        let c3 = try #require(status.readings[.c3])
        #expect(c3.isActive)
        #expect(c3.volts == 14.98)
        #expect(c3.amperes == 0.186)
        #expect(c3.watts == 1.49)
        #expect(abs(status.watts - 1.59) < 0.001)
        #expect(status.vendors == [.c3: 0x05ac, .c4: 0x05ac])
        #expect(status.models == [.c3: DeviceModel(brand: 0x01, number: 0x25)])
    }

    @Test func readsControls() throws {
        let status = try status()
        #expect(PortGroup.allCases.map { status.controls[$0]?.isOn }
            == [true, true, true, true, false])
        let c1 = try #require(status.controls[.c1])
        #expect(c1.turnOn == nil)
        #expect(c1.turnOff == nil)
        #expect(!c1.timerIsOn)
        #expect(c1.timerSeconds == 600)
        #expect(c1.timerRemaining == 0)
        #expect(!c1.hasPriority)
    }

    @Test func readsSettings() throws {
        let status = try status()
        #expect(status.mode == .automatic)
        #expect(status.limits?.watts == [.c1: 70, .c2: 65, .c3: 45, .c4: 45, .a: 24])
        #expect(status.limits?.protocolBytes == hex("3b00003b00003b00003b0000"))
        #expect(status.screenTimeout == .thirtySeconds)
        #expect(status.brightness == 60)
        #expect(status.knobIsReversed == false)
        #expect(status.uses24Hours == true)
        #expect(status.clockHours?.start == TimeOfDay(hour: 9, minute: 0))
        #expect(status.clockHours?.end == TimeOfDay(hour: 21, minute: 0))
        #expect(status.clockHours?.days == 0x7f)
        #expect(status.maximumCompatibility == false)
        #expect(status.identifiesDevices == true)
        #expect(status.takesPictures)
    }

    @Test func readsSchedulesTimerAndPriority() throws {
        let control = try #require(PortControl(
            hex("0101071e1f00163b7f01100e0000 2c010000 02"), from: .a2345))
        #expect(control.turnOn == Schedule(isOn: true, hour: 7, minute: 30, days: 0x1f))
        #expect(control.turnOff == Schedule(isOn: false, hour: 22, minute: 59, days: 0x7f))
        #expect(control.timerIsOn)
        #expect(control.timerSeconds == 3600)
        #expect(control.timerRemaining == 300)
        #expect(control.hasPriority)
    }

    @Test func readsFaults() {
        #expect(ChargerStatus.Faults(rawValue: 0x01) == .overheating)
        #expect(ChargerStatus.Faults(rawValue: 0x02) == .port(.c1))
        #expect(ChargerStatus.Faults(rawValue: 0x20) == .port(.a))
    }

    @Test func takesLiveReadings() throws {
        var status = try status()
        let settings = status.settings
        let live = try #require(Fields(hex("""
            a10131 a2080401204e88131027 a3080400000000000000
            a81104ac050871fafffbff0000000000000000
            a911040a000400ffffffffffffffff02000000
            """)))
        status.update(live: live)
        #expect(status.readings[.c1]?.watts == 100)
        #expect(status.readings[.c1]?.volts == 20)
        #expect(status.readings[.c1]?.amperes == 5)
        #expect(status.readings[.c3]?.watts == 1.49)
        #expect(status.vendors == [.c1: 0x05ac])
        #expect(status.models == [.c1: DeviceModel(brand: 0x0a, number: 0x04),
                                  .c4: DeviceModel(brand: 0x02, number: 0x00)])
        #expect(status.brightness == 60)
        #expect(status.settings == settings)
        #expect(settings.brightness == 60)
    }

    /// Every command must show up in the status at once and in the same place
    /// where the charger reports it.
    @Test func appliesCommands() throws {
        var status = try status()
        let schedule = Schedule(isOn: true, hour: 7, minute: 30, days: 0x1f)
        var draft = LimitsDraft(try #require(status.limits))
        draft[watts: .c1] = 20
        let hours = try #require(ClockHours(hex("1530060f41")))
        for command: Command in [
            .readStatus, .readLive, .switchPort(.c2, on: false),
            .setTimer(.c3, on: true, seconds: 900), .setSchedule(.a, turnsOn: true, schedule),
            .setSchedule(.c1, turnsOn: false, schedule), .setMode(.priority),
            .setPriority([.c1, .c4]), .setScreenTimeout(.never), .setBrightness(80),
            .setKnobReversed(true), .set24Hours(false), .setMaximumCompatibility(true),
            .setIdentification(false), .setClockHours(hours),
        ] {
            status.apply(command)
        }
        #expect(PortGroup.allCases.map { status.controls[$0]?.isOn }
            == [true, false, true, true, false])
        #expect(status.controls[.c3]?.timerIsOn == true)
        #expect(status.controls[.c3]?.timerRemaining == 900)
        #expect(status.controls[.a]?.turnOn == schedule)
        #expect(status.controls[.a]?.turnOff == nil)
        #expect(status.controls[.c1]?.turnOff == schedule)
        #expect(PortGroup.allCases.map { status.controls[$0]?.hasPriority }
            == [true, false, false, true, false])
        #expect(status.mode == .priority)
        #expect(status.screenTimeout == .never)
        #expect(status.brightness == 80)
        #expect(status.knobIsReversed == true)
        #expect(status.uses24Hours == false)
        #expect(status.maximumCompatibility == true)
        #expect(status.identifiesDevices == false)
        #expect(status.clockHours == hours)
        let stored = status.limits
        status.apply(.setLimits(draft.limits))
        #expect(status.mode == .custom)
        #expect(status.limits == stored)
    }

    @Test func keepsUnknownSettingsUnknown() throws {
        let status = try status(Array(Self.answer.prefix(74)))
        #expect(status.firmware == "2.1.1.6")
        #expect(status.controls.isEmpty)
        #expect(status.mode == nil)
        #expect(status.limits == nil)
        #expect(status.brightness == nil)
        #expect(status.maximumCompatibility == nil)
        #expect(status.vendors.isEmpty)
        #expect(status.models.isEmpty)
    }

    /// Cuts every value short in turn. None may crash, whatever is missing.
    @Test func survivesShortValues() throws {
        var index = 1
        while index < Self.answer.count {
            let length = Int(Self.answer[index + 1])
            for kept in 0..<length {
                let cut = Self.answer[..<index] + [Self.answer[index], UInt8(kept)]
                    + Self.answer[(index + 2)..<(index + 2 + kept)]
                    + Self.answer[(index + 2 + length)...]
                let fields = try #require(Fields(Array(cut)))
                _ = ChargerStatus(fields, from: .a2345)
                var status = try status()
                status.update(live: fields)
            }
            index += 2 + length
        }
    }
}

@Suite struct ClockDisplayTests {
    private func clock(_ fields: String) throws -> ClockDisplay? {
        ClockDisplay(try #require(Fields(hex("00 a10131" + fields))))
    }

    @Test func readsClock() throws {
        let picture = try #require(try clock("""
            a20201c3 a3050344332211 a40300 6869 a5020101 a6020101
            """))
        #expect(picture.isOn)
        #expect(picture.showsHolidays)
        #expect(picture.face == .other(kind: 3, id: 0x11223344, address: Array("hi".utf8)))
        #expect(!picture.face.isPicture)
        #expect(picture.showsTime == true)
        let own = try #require(try clock("a2020105 a30503ffffffff"))
        #expect(!own.isOn)
        #expect(!own.showsHolidays)
        #expect(own.face == .other(kind: 5, id: 0xffffffff, address: []))
        #expect(own.face.isPicture)
        #expect(own.showsTime == nil)
        #expect(try clock("a2020182 a3050344332211")?.face == .style(2))
        #expect(try clock("a2020144")?.face == nil)
        #expect(try clock("a20101") == nil)
        #expect(try clock("") == nil)
    }

    @Test(arguments: UInt8.min...UInt8.max) func survivesEveryKind(flags: UInt8) throws {
        let clock = try clock("a20201" + String(format: "%02x", flags))
        #expect((clock != nil) == [0, 1, 2, 3, 5].contains(flags & 0x3f))
        if let clock {
            #expect(ClockDisplay.flags(isOn: clock.isOn, clock.face) == flags & 0xbf)
        }
    }
}

@Suite struct CommandTests {
    private func payload(_ command: Command, for model: ChargerModel = .a2345) -> [UInt8] {
        var writer = FieldWriter()
        command.write(to: &writer, for: model)
        return writer.bytes
    }

    @Test(arguments: [
        (Command.readStatus, 0x200, ""),
        (.readLive, 0x20b, ""),
        (.switchPort(.c1, on: true), 0x207, "a2020100a3020101"),
        (.switchPort(.a, on: false), 0x207, "a2020104a3020100"),
        (.setTimer(.c1, on: true, seconds: 300), 0x209, "a2020100a306040 12c010000"),
        (.setTimer(.c2, on: false, seconds: 7200), 0x209, "a2020101a3060400201c0000"),
        (.setSchedule(.c3, turnsOn: false,
                      Schedule(isOn: true, hour: 23, minute: 5, days: 0x7f)),
         0x208, "a2020102a3020100a4050301 17057f"),
        (.setMode(.dualLaptop), 0x206, "a2020103"),
        (.setPriority([.c1, .c4]), 0x20c, "a2020109"),
        (.setPriority([]), 0x20c, "a2020100"),
        (.setScreenTimeout(.thirtyMinutes), 0x203, "a2020104"),
        (.setBrightness(60), 0x204, "a202013c"),
        (.setBrightness(3), 0x204, "a2020114"),
        (.setBrightness(1000), 0x204, "a2020164"),
        (.setBrightness(64), 0x204, "a202013c"),
        (.setKnobReversed(true), 0x20e, "a2020101"),
        (.set24Hours(false), 0x210, "a2020100"),
        (.readClock, 0x202, ""),
        (.setHolidayPictures(true), 0x20f, "a2020101"),
        (.setTimeOnPicture(true), 0x222, "a2020101"),
        (.announcePicture(id: 0x04030201, length: 0x17fff, partLength: 128, count: 768), 0x220, """
            a2020102 a3050301020304 a4050301020304 a50503ff7f0100 a602010a a703028000 a803020003
            """),
        (.sendPart(index: 258, Array(repeating: 7, count: 16)), 0x221,
         "a203020201 a31104 07070707070707070707070707070707"),
        (.setClock(isOn: false, .other(kind: 3, id: 0x11223344, address: Array("hi".utf8))), 0x205,
         "a2020103 a3050344332211 a4050300000000 a50503ffffffff a603026869"),
        (.setClock(isOn: true, .picture(id: 0x04030201)), 0x205, """
            a2020185 a3050301020304 a4050301020304 a50503ffffffff
            a61104 00000000000000000000000000000000
            """),
        (.setMaximumCompatibility(true), 0x214, "a2020100"),
        (.setMaximumCompatibility(false), 0x214, "a2020101"),
        (.setIdentification(true), 0x223, "a2020101"),
    ] as [(Command, UInt16, String)])
    func encodes(_ command: Command, _ message: UInt16, _ expected: String) {
        #expect(command.message == message)
        #expect(payload(command) == hex(expected))
    }

    @Test(arguments: ["theme1.png", "theme2.png", "theme3.webp"].enumerated().map { ($0, $1) })
    func encodesStyles(_ number: Int, _ name: String) {
        let address = Array("assets/img/a2345/icl_a2345_\(name)".utf8)
        #expect(payload(.setClock(isOn: true, ClockFace.styles[number]))
            == hex("a20201") + [0x80 + UInt8(number)] + hex("a30104 a4050300000000 a50503ffffffff")
                + [0xa6, UInt8(address.count + 1), 4] + address)
    }

    @Test func encodesClockHours() throws {
        let hours = try #require(ClockHours(hex("1530060f41")))
        #expect(hours.start == TimeOfDay(hour: 21, minute: 48))
        #expect(hours.end == TimeOfDay(hour: 6, minute: 15))
        #expect(hours.days[0] && hours.days[6] && !hours.days[1])
        #expect(Command.setClockHours(hours).message == 0x213)
        #expect(payload(.setClockHours(hours)) == hex("a20604 1530060f41"))
        #expect(ClockHours(hex("1530060f")) == nil)
    }

    @Test func encodesLimits() throws {
        let limits = try #require(CustomLimits(
            limits: hex("0100 0f1619140f"), protocols: hex("0200000b00000b0000020000")))
        #expect(limits.isValid)
        #expect(payload(.setLimits(limits)) == hex("""
            a2020105 a308040 1000f1619140f a40d040200000b00000b0000020000
            """))
        let plain = try #require(CustomLimits(limits: hex("0201 4641 2d2d18"), protocols: nil))
        #expect(payload(.setLimits(plain)) == hex("a2020105 a30804020146412d2d18"))
    }

    @Test func neverClaimsOrResetsTheCharger() throws {
        let limits = try #require(CustomLimits(limits: hex("010046412d2d18"), protocols: nil))
        let messages: [Command] = [
            .setLimits(limits),
            .readStatus, .readLive, .switchPort(.c1, on: true),
            .setTimer(.c1, on: true, seconds: 1),
            .setSchedule(.c1, turnsOn: true, Schedule(isOn: true, hour: 0, minute: 0, days: 0)),
            .setMode(.automatic), .setPriority([]), .setScreenTimeout(.never),
            .setBrightness(20), .setKnobReversed(true), .set24Hours(true),
            .setMaximumCompatibility(true), .setIdentification(true), .readClock,
            .setClock(isOn: true, .style(0)), .setHolidayPictures(true),
            .setClockHours(try #require(ClockHours([0, 0, 0, 0, 0]))), .setTimeOnPicture(true),
            .announcePicture(id: 0, length: 0, partLength: 16, count: 0), .sendPart(index: 0, []),
        ]
        #expect(messages.allSatisfy { $0.message != 0x201 && $0.message != 0x20a })
    }
}
