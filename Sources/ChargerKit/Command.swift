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

/// Everything this program can ask of the charger.
///
/// Two messages of the original app are left out on purpose. 020a tells the
/// charger which Anker account owns it, and 0201 resets it.
package enum Command: Equatable, Sendable {
    case readStatus
    /// Asks for live readings, which then arrive for ten seconds.
    case readLive
    case readClock
    case switchPort(PortGroup, on: Bool)
    /// Turns the port off after this time.
    case setTimer(PortGroup, on: Bool, seconds: UInt32)
    case setSchedule(PortGroup, turnsOn: Bool, Schedule)
    /// The power drops on all ports for a few seconds. The custom mode needs
    /// limits, so it is only reached through them.
    case setMode(ChargingMode)
    case setLimits(CustomLimits)
    /// Takes at most two USB-C ports.
    case setPriority(Set<PortGroup>)
    case setScreenTimeout(ScreenTimeout)
    case setBrightness(Int)
    case setKnobReversed(Bool)
    case set24Hours(Bool)
    /// The charger has no message for only one of these.
    case setClock(isOn: Bool, ClockFace)
    case setClockHours(ClockHours)
    case setHolidayPictures(Bool)
    case setTimeOnPicture(Bool)
    case announcePicture(id: UInt32, length: Int, partLength: Int, count: Int)
    case sendPart(index: Int, [UInt8])
    case setMaximumCompatibility(Bool)
    case setIdentification(Bool)

    package static let brightnessStep = 5
    package static let maximumPriorityPorts = 2
    /// The color of the time on the clock.
    private static let white: [UInt8] = [0xff, 0xff, 0xff, 0xff]
    /// Tells the charger that a picture is not one of the original app.
    private static let userPicture: UInt8 = 2

    var message: UInt16 {
        switch self {
        case .readStatus: 0x200
        case .readLive: 0x20b
        case .readClock: 0x202
        case .switchPort: 0x207
        case .setTimer: 0x209
        case .setSchedule: 0x208
        case .setMode, .setLimits: 0x206
        case .setPriority: 0x20c
        case .setScreenTimeout: 0x203
        case .setBrightness: 0x204
        case .setKnobReversed: 0x20e
        case .set24Hours: 0x210
        case .setClock: 0x205
        case .setClockHours: 0x213
        case .setHolidayPictures: 0x20f
        case .setTimeOnPicture: 0x222
        case .announcePicture: 0x220
        case .sendPart: 0x221
        case .setMaximumCompatibility: 0x214
        case .setIdentification: 0x223
        }
    }

    /// Adds the values of this command, as the model wants them.
    func write(to writer: inout FieldWriter, for model: ChargerModel) {
        if case .setTimer(let group, let on, let seconds) = self, model == .a2687 {
            // No time turns the timer off. The type is not the one for numbers.
            writer.typed(0xa2, [group.rawValue])
            writer.raw(0xa3, [FieldWriter.block] + (on ? seconds : 0).littleEndianBytes)
            return
        }
        for (tag, value) in fields(for: model) {
            writer.typed(tag, value)
        }
    }

    /// Asks the 160 W charger for live readings. With a single number instead,
    /// the same message turns its screen around.
    private static let liveReadings: [UInt8] = [1, 0, 3, 0x15, 1, 1, 0, 0, 0]

    private func fields(for model: ChargerModel) -> [(tag: UInt8, value: [UInt8])] {
        switch self {
        case .readLive where model == .a2687:
            [(0xa2, Self.liveReadings)]
        case .readStatus, .readLive, .readClock:
            []
        case .switchPort(let group, let on):
            [(0xa2, [group.rawValue]), (0xa3, [on ? 1 : 0])]
        case .setTimer(let group, let on, let seconds):
            [(0xa2, [group.rawValue]), (0xa3, [on ? 1 : 0] + seconds.littleEndianBytes)]
        case .setSchedule(let group, let turnsOn, let schedule):
            [(0xa2, [group.rawValue]), (0xa3, [turnsOn ? 1 : 0]), (0xa4, schedule.bytes)]
        case .setMode(let mode):
            [(0xa2, [mode.rawValue])]
        case .setLimits(let limits) where limits.protocolBytes.isEmpty:
            [(0xa2, [ChargingMode.custom.rawValue]), (0xa3, limits.bytes)]
        case .setLimits(let limits):
            [(0xa2, [ChargingMode.custom.rawValue]), (0xa3, limits.bytes),
             (0xa4, limits.protocolBytes)]
        case .setPriority(let groups):
            [(0xa2, [groups.filter(\.isUSBC).reduce(0) { $0 | 1 << $1.rawValue }])]
        case .setScreenTimeout(let timeout):
            [(0xa2, [UInt8(model.screenTimeouts.firstIndex(of: timeout) ?? 0)])]
        case .setBrightness(let percent):
            [(0xa2, [Self.valid(percent, in: model.brightnessRange)])]
        case .setClock(let isOn, let face):
            [(0xa2, [ClockDisplay.flags(isOn: isOn, face)]), (0xa3, face.id),
             (0xa4, face.checksum.littleEndianBytes), (0xa5, Self.white), (0xa6, face.address)]
        case .setClockHours(let hours):
            [(0xa2, hours.bytes)]
        case .announcePicture(let id, let length, let partLength, let count):
            [(0xa2, [Self.userPicture]), (0xa3, id.littleEndianBytes),
             (0xa4, id.littleEndianBytes), (0xa5, UInt32(length).littleEndianBytes),
             (0xa6, [UInt8(PictureTransfer.partsPerAnswer)]),
             (0xa7, UInt16(partLength).littleEndianBytes),
             (0xa8, UInt16(count).littleEndianBytes)]
        case .sendPart(let index, let part):
            [(0xa2, UInt16(index).littleEndianBytes), (0xa3, part)]
        case .setKnobReversed(let on), .set24Hours(let on), .setHolidayPictures(let on),
             .setTimeOnPicture(let on), .setIdentification(let on):
            [(0xa2, [on ? 1 : 0])]
        case .setMaximumCompatibility(let on):
            [(0xa2, [on ? 0 : 1])]
        }
    }

    private static func valid(_ percent: Int, in range: ClosedRange<Int>) -> UInt8 {
        let inRange = min(max(percent, range.lowerBound), range.upperBound)
        return UInt8(inRange / brightnessStep * brightnessStep)
    }
}
