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

extension ClockPicture {
    /// Something that only looks like a picture.
    static func test(length: Int, seed: UInt8 = 1) -> ClockPicture {
        let rest = (2..<length).map { UInt8(truncatingIfNeeded: $0 * 7) ^ seed }
        return ClockPicture(jpeg: [0xff, 0xd8] + rest)!
    }
}

@Suite struct PictureTests {
    @Test func computesChecksum() {
        #expect(ClockPicture.checksum(of: Array("123456789".utf8)) == 0xcbf4_3926)
        #expect(ClockPicture.checksum(of: []) == 0)
    }

    @Test func takesOnlyWhatTheChargerTakes() {
        #expect(ClockPicture(jpeg: []) == nil)
        #expect(ClockPicture(jpeg: Array("\u{89}PNG".utf8)) == nil)
        let longest = [0xff, 0xd8] + [UInt8](repeating: 1, count: ClockPicture.maximumLength - 2)
        #expect(ClockPicture(jpeg: longest) != nil)
        #expect(ClockPicture(jpeg: longest + [1]) == nil)
    }

    /// The first three are what the original app does on such connections.
    @Test(arguments: [(169, 112), (182, 128), (244, 192), (512, 192), (20, 16), (0, 16)])
    func choosesPartLength(packet: Int, part: Int) {
        let transfer = PictureTransfer(.test(length: 100), packetLength: packet)
        #expect(transfer.partLength == part)
    }

    @Test(arguments: [2, 15, 16, 17, 159, 160, 161, 5000]) func splitsPicture(length: Int) {
        let picture = ClockPicture.test(length: length)
        var transfer = PictureTransfer(picture, packetLength: 0)
        var sent: [UInt8] = []
        var index = 0
        // The macro cannot change the transfer itself.
        func goOn(from index: Int) -> Bool { transfer.goOn(from: index) }
        #expect(transfer.progress == 0)
        while index < transfer.count {
            #expect(goOn(from: index))
            #expect(transfer.progress < 1)
            let parts = transfer.nextParts
            #expect((1...PictureTransfer.partsPerAnswer).contains(parts.count))
            for part in parts {
                guard case .sendPart(index, let bytes) = part else {
                    Issue.record("not part \(index)")
                    return
                }
                #expect(bytes.count == 16)
                sent += bytes
                index += 1
            }
        }
        #expect(goOn(from: index))
        #expect(sent.starts(with: picture.jpeg))
        #expect(sent.dropFirst(length).allSatisfy { $0 == 0 })
        #expect(sent.count - length < 16)
        #expect(transfer.progress == 1)
        #expect(transfer.nextParts.isEmpty)
        #expect(goOn(from: Int(UInt32.max)))
        #expect(transfer.nextParts.isEmpty)
        #expect(transfer.progress == 1)
    }

    @Test func noticesStandstill() {
        var transfer = PictureTransfer(.test(length: 1000), packetLength: 0)
        func goOn(from index: Int) -> Bool { transfer.goOn(from: index) }
        // As long as it gets further it may ask twice.
        for index in stride(from: 0, to: transfer.count, by: 2) {
            #expect(goOn(from: index))
            #expect(goOn(from: index))
        }
        #expect(goOn(from: transfer.count))
        for index in 0..<PictureTransfer.maximumRepeats {
            #expect(goOn(from: index))
        }
        #expect(!goOn(from: 11))
    }
}
