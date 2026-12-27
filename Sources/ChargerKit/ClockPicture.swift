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

/// A picture of the user for the clock.
package struct ClockPicture: Equatable, Sendable {
    package static let width = 480
    package static let height = 200
    /// In bytes. The original app makes no bigger ones.
    package static let maximumLength = 96 * 1024

    package let jpeg: [UInt8]
    /// Also the checksum of the file.
    package let id: UInt32

    package init?(jpeg: [UInt8]) {
        guard jpeg.starts(with: [0xff, 0xd8]), jpeg.count <= Self.maximumLength else { return nil }
        self.jpeg = jpeg
        id = Self.checksum(of: jpeg)
    }

    /// The CRC-32 that zip files use.
    static func checksum(of bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(UInt32.max) { sum, byte in
            (0..<8).reduce(sum ^ UInt32(byte)) { sum, _ in
                sum >> 1 ^ (sum & 1 == 0 ? 0 : 0xedb8_8320)
            }
        }
    }
}

/// A picture on its way to the charger, which takes it in parts and tells after
/// every few of them where to go on.
struct PictureTransfer {
    static let partsPerAnswer = 10
    /// How often in a row the charger may ask for parts it already asked for.
    static let maximumRepeats = 10
    /// The charger takes no longer packets, whatever Bluetooth can do.
    private static let maximumPacketLength = 240
    /// What a packet needs besides the part.
    private static let overhead = 44
    /// Parts are a multiple of this long.
    private static let step = 16

    let picture: ClockPicture
    let partLength: Int
    /// The part the charger waits for, counted from zero. Nil until it agrees to
    /// take the picture.
    private(set) var position: Int?
    private var furthest = -1
    private var repeats = 0

    init(_ picture: ClockPicture, packetLength: Int) {
        self.picture = picture
        let space = min(packetLength, Self.maximumPacketLength) - Self.overhead
        partLength = max(space / Self.step, 1) * Self.step
    }

    var count: Int { (picture.jpeg.count + partLength - 1) / partLength }
    var progress: Double { Double(position ?? 0) / Double(count) }

    /// Returns false if the charger does not get any further.
    mutating func goOn(from index: Int) -> Bool {
        let index = min(index, count)
        repeats = index > furthest ? 0 : repeats + 1
        furthest = max(furthest, index)
        position = index
        return repeats <= Self.maximumRepeats
    }

    var announcement: Command {
        .announcePicture(id: picture.id, length: picture.jpeg.count, partLength: partLength,
                         count: count)
    }

    /// Those to send before the charger answers again.
    var nextParts: [Command] {
        let start = position ?? 0
        return (start..<min(start + Self.partsPerAnswer, count)).map { index in
            let part = picture.jpeg.dropFirst(index * partLength).prefix(partLength)
            let padding = Array(repeating: UInt8(0), count: partLength - part.count)
            return .sendPart(index: index, part + padding)
        }
    }
}
