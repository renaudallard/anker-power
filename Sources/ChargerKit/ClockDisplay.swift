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

/// What the clock on the display looks like.
package enum ClockFace: Hashable, Sendable {
    /// One of those built into the charger, counted from zero.
    case style(UInt8)
    /// One this app only knows from the charger, and can turn on and off.
    case other(kind: UInt8, id: UInt32, address: [UInt8])
    /// The picture of the user that this app keeps.
    case picture(id: UInt32)

    private static let names = ["icl_a2345_theme1.png", "icl_a2345_theme2.png",
                                "icl_a2345_theme3.webp"]
    private static let stockKind: UInt8 = 3
    private static let pictureKind: UInt8 = 5

    package static let styles = names.indices.map { ClockFace.style(UInt8($0)) }

    init?(kind: UInt8, id: UInt32, address: [UInt8]) {
        switch kind {
        case 0..<UInt8(Self.names.count): self = .style(kind)
        case Self.stockKind, Self.pictureKind:
            self = .other(kind: kind, id: id, address: address)
        default: return nil
        }
    }

    var kind: UInt8 {
        switch self {
        case .style(let number): number
        case .other(let kind, _, _): kind
        case .picture: Self.pictureKind
        }
    }

    var id: [UInt8] {
        switch self {
        case .style: []
        case .other(_, let id, _), .picture(let id): id.littleEndianBytes
        }
    }

    /// Whether this is a picture the user made, here or in the original app.
    package var isPicture: Bool { kind == Self.pictureKind }

    /// The checksum of the picture. The charger does not tell it, and the
    /// original app sends zero as well if it does not know it.
    var checksum: UInt32 {
        switch self {
        case .style, .other: 0
        case .picture(let id): id
        }
    }

    /// Where the charger finds the picture. It knows its own ones by their name
    /// in the original app.
    var address: [UInt8] {
        switch self {
        case .style(let number): Array("assets/img/a2345/\(Self.names[Int(number)])".utf8)
        case .other(_, _, let address): address
        // Nothing, so that it asks for the picture over Bluetooth.
        case .picture: Array(repeating: 0, count: 16)
        }
    }
}

/// When the clock is shown.
package struct ClockHours: Equatable, Sendable {
    package var start: TimeOfDay
    package var end: TimeOfDay
    package var days: Weekdays

    init?(_ bytes: [UInt8]?) {
        guard let bytes, bytes.count >= 5 else { return nil }
        start = TimeOfDay(hour: bytes[0], minute: bytes[1])
        end = TimeOfDay(hour: bytes[2], minute: bytes[3])
        days = Weekdays(rawValue: bytes[4])
    }

    var bytes: [UInt8] { [start.hour, start.minute, end.hour, end.minute, days.rawValue] }
}

/// The clock that replaces the display once that turns off.
package struct ClockDisplay: Equatable, Sendable {
    private static let onFlag: UInt8 = 0x80
    private static let holidayFlag: UInt8 = 0x40
    private static let kindMask: UInt8 = 0x3f

    package var isOn: Bool
    /// Shows other pictures on holidays.
    package var showsHolidays: Bool
    package var face: ClockFace
    /// Only counts for pictures the user made.
    package var showsTime: Bool?

    init?(_ fields: Fields) {
        guard let flags = fields.typed(0xa2)?.first,
              let face = ClockFace(kind: flags & Self.kindMask, id: fields.number(0xa3) ?? 0,
                                   address: fields.typed(0xa4) ?? [])
        else { return nil }
        isOn = flags & Self.onFlag != 0
        showsHolidays = flags & Self.holidayFlag != 0
        self.face = face
        showsTime = fields.byte(0xa6).map { $0 == 1 }
    }

    mutating func recognize(_ picture: ClockPicture) {
        if face.isPicture, face.id == picture.id.littleEndianBytes {
            face = .picture(id: picture.id)
        }
    }

    static func flags(isOn: Bool, _ face: ClockFace) -> UInt8 {
        (isOn ? onFlag : 0) | face.kind
    }
}
