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

@Suite struct FrameTests {
    private let connect = hex("""
        ff09200003000140010a823f23b55f79135d1b2d3c46c64bf78438c2a6340701
        """)

    @Test func readsRequest() throws {
        let frame = try #require(Frame(connect))
        #expect(frame.channel == Frame.negotiation)
        #expect(frame.message == 0x001)
        #expect(frame.encrypted)
        #expect(frame.fragment == nil)
        #expect(frame.payload == hex("0a823f23b55f79135d1b2d3c46c64bf78438c2a63407"))
    }

    @Test func writesRequest() {
        let frame = Frame(channel: Frame.negotiation, message: 0x001, encrypted: true,
                          payload: hex("0a823f23b55f79135d1b2d3c46c64bf78438c2a63407"))
        #expect(frame.bytes == connect)
    }

    @Test(arguments: [
        "ff090b00030001080100f6",
        "ff090e0003000fca00120102032c",
    ])
    func roundTrips(_ text: String) throws {
        let frame = try #require(Frame(hex(text)))
        #expect(frame.bytes == hex(text))
    }

    @Test func readsWhatTheChargerStarts() throws {
        let packet = hex("ff091b000301014827abab709a595a803dd04246b78a927453cf46")
        let frame = try #require(Frame(packet))
        #expect(frame.channel == Frame.negotiation)
        #expect(frame.message == 0x827)
        #expect(frame.payload.count == 17)
    }

    @Test func readsAnswerWithoutPayload() throws {
        let bytes = Frame(channel: Frame.session, message: 0xa07, encrypted: false,
                          payload: []).bytes
        #expect(bytes.count == 10)
        #expect(try #require(Frame(bytes)).payload.isEmpty)
    }

    @Test func rejectsEveryDamagedByte() {
        for index in connect.indices {
            for bit in 0..<8 {
                var damaged = connect
                damaged[index] ^= 1 << bit
                #expect(Frame(damaged) == nil)
            }
        }
    }

    @Test func rejectsEveryWrongLength() {
        for count in 0..<connect.count {
            #expect(Frame(Array(connect[..<count])) == nil)
        }
        #expect(Frame(connect + [0]) == nil)
    }

    /// The length and checksum are right but the fragment byte is missing or
    /// makes no sense.
    @Test(arguments: ["", "00", "02", "10", "32"])
    func rejectsBadFragment(_ body: String) {
        var bytes = Frame(channel: Frame.session, message: 0xa00, encrypted: false,
                          payload: hex(body)).bytes
        bytes[7] |= 0x80
        bytes[bytes.count - 1] ^= 0x80
        #expect(Frame(bytes) == nil)
    }
}

@Suite struct FrameAssemblerTests {
    private func part(_ index: Int, of total: Int, _ payload: [UInt8],
                      message: UInt16 = 0xa00) -> Frame {
        var frame = Frame(channel: Frame.session, message: message, encrypted: true,
                          payload: payload)
        frame.fragment = .init(index: index, total: total)
        return frame
    }

    @Test func joinsRecordedLayout() throws {
        var assembler = FrameAssembler()
        let first = try #require(Frame(hex("ff090e0003000fca00120102032c")))
        let second = try #require(Frame(hex("ff090d0003000fca002204051e")))
        #expect(assembler.add(first) == nil)
        var expected = first
        expected.fragment = nil
        expected.payload = [1, 2, 3, 4, 5]
        #expect(assembler.add(second) == expected)
    }

    @Test func passesOtherMessagesBetweenParts() {
        var assembler = FrameAssembler()
        let live = Frame(channel: Frame.session, message: 0x303, encrypted: true, payload: [9])
        #expect(assembler.add(part(1, of: 2, [1])) == nil)
        #expect(assembler.add(live) == live)
        #expect(assembler.add(part(2, of: 2, [2]))?.payload == [1, 2])
    }

    @Test func dropsMessageWithMissingPart() {
        var assembler = FrameAssembler()
        #expect(assembler.add(part(1, of: 3, [1])) == nil)
        #expect(assembler.add(part(3, of: 3, [3])) == nil)
        #expect(assembler.add(part(2, of: 3, [2])) == nil)
        #expect(assembler.add(part(3, of: 3, [3])) == nil)
    }

    @Test func startsOverOnFirstPart() {
        var assembler = FrameAssembler()
        #expect(assembler.add(part(1, of: 2, [1])) == nil)
        #expect(assembler.add(part(1, of: 2, [7])) == nil)
        #expect(assembler.add(part(2, of: 2, [8]))?.payload == [7, 8])
    }

    @Test func dropsPartOfAnotherLength() {
        var assembler = FrameAssembler()
        #expect(assembler.add(part(1, of: 3, [1])) == nil)
        #expect(assembler.add(part(2, of: 2, [2])) == nil)
    }

    @Test func forgetsAbandonedMessages() {
        var assembler = FrameAssembler()
        for message in UInt16(0)..<0x1000 {
            #expect(assembler.add(part(1, of: 2, [0], message: message)) == nil)
        }
        #expect(assembler.add(part(2, of: 2, [0], message: 0)) == nil)
        #expect(assembler.add(part(1, of: 1, [5]))?.payload == [5])
    }
}
