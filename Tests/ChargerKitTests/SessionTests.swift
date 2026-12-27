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

@Suite struct SessionTests {
    private static let token = "0d6f1c1e-3a52-4c5e-9d0f-6a7b8c9d0e1f"

    private func session(_ model: ChargerModel = .a2345) -> Session {
        Session(model: model, token: Self.token) {
            ClockReading(time: 0x6553_f100, secondsWest: -3600,
                         zone: "CET-1CEST,M3.5.0,M10.5.0/3")
        }
    }

    /// Passes packets back and forth until one side has nothing to say.
    private func talk(_ session: inout Session, _ charger: inout FakeCharger)
        throws -> [Session.Event] {
        var events: [Session.Event] = []
        var next: [UInt8]? = try session.opening()
        while let packet = next, let reply = try charger.answer(packet) {
            let output = try session.receive(reply)
            if let event = output.event { events.append(event) }
            next = output.send
        }
        return events
    }

    @Test func connectsKnownClient() throws {
        var session = session()
        var charger = FakeCharger(acceptedTokens: [Self.token])
        #expect(try talk(&session, &charger) == [.ready])
        #expect(session.isReady)
    }

    @Test func waitsForDialOnFirstUse() throws {
        var session = session()
        var charger = FakeCharger()
        #expect(try talk(&session, &charger) == [.confirmationNeeded(seconds: 30)])
        #expect(!session.isReady)
        #expect(throws: SessionError.notReady) { try session.packet(for: .readStatus) }

        let output = try session.receive(charger.pressDial())
        #expect(output.event == .ready)
        #expect(output.send == nil)
        #expect(session.isReady)
    }

    @Test func sendsWhatTheAppSends() throws {
        var session = session()
        var charger = FakeCharger(acceptedTokens: [Self.token])
        _ = try talk(&session, &charger)

        let time = "a10400f15365"
        #expect(charger.requests.map(\.message)
            == [0x001, 0x003, 0x029, 0x005, 0x021, 0x022, 0x027])
        let fields = charger.requests.map(\.fields)
        #expect(fields[0] == Fields(hex(time)))
        #expect(fields[1] == Fields(hex(time + "a30120a40200f0")))
        #expect(fields[2] == Fields(hex(time)))
        #expect(fields[3] == Fields(hex(time + "a30120a402fd00a50144a60102")))
        #expect(fields[4].raw(0xa1)?.count == 64)
        #expect(fields[5].raw(0xa3) == hex("f0f1ffff"))
        #expect(fields[5].raw(0xa5) == Array("CET-1CEST,M3.5.0,M10.5.0/3".utf8))
        #expect(fields[5].raw(0xa2) == nil)
        #expect(fields[6].raw(0xa2) == Array(Self.token.utf8))
    }

    @Test func exchangesCommands() throws {
        var session = session()
        var charger = FakeCharger(acceptedTokens: [Self.token])
        _ = try talk(&session, &charger)

        let reply = try #require(try charger.answer(
            try session.packet(for: .switchPort(.c1, on: true))))
        let expected = try #require(Fields(hex("a10121a2020100a3020101fe050300f15365")))
        #expect(charger.requests.last?.fields == expected)

        let answer = try #require(Fields(hex("00a10131")))
        #expect(try session.receive(reply).event == .message(0xa07, answer))
    }

    /// The 160 W charger may answer in the open before it knows the client.
    @Test(arguments: [0x0f, 0x11] as [UInt8]) func readsOtherChannel(channel: UInt8) throws {
        var session = session(.a2687)
        var charger = FakeCharger(model: .a2687, acceptedTokens: [Self.token])
        _ = try talk(&session, &charger)
        let fields = try #require(Fields(hex("00a10131")))
        let sealed = try charger.seal(channel, 0xa00, hex("00a10131"))
        #expect(try session.receive(sealed).event == .message(0xa00, fields))
        let open = Frame(channel: channel, message: 0xa00, encrypted: false,
                         payload: hex("00a10131")).bytes
        #expect(try session.receive(open).event == .message(0xa00, fields))
        let other = try charger.seal(0x12, 0xa00, hex("00a10131"))
        #expect(try session.receive(other).event == nil)
    }

    @Test func sendsOnlyWhatIsKnown() throws {
        var session = session(.a2687)
        var charger = FakeCharger(model: .a2687, acceptedTokens: [Self.token])
        _ = try talk(&session, &charger)
        #expect(throws: SessionError.unsupported) { try session.packet(for: .readClock) }
        _ = try charger.answer(try session.packet(for: .setTimer(.c1, on: true, seconds: 300)))
        #expect(charger.requests.last?.fields
            == Fields(hex("a10121a2020100a305042c010000fe050300f15365")))
    }

    /// Only the last two answers may be left out, and only by this charger.
    @Test(arguments: ChargerModel.allCases)
    func goesOnWithoutAnswers(model: ChargerModel) throws {
        var session = session(model)
        var charger = FakeCharger(model: model, acceptedTokens: [Self.token])
        var next = try session.opening()
        while try #require(Frame(next)).message != 0x022 {
            #expect(try session.skip() == nil)
            let reply = try #require(try charger.answer(next))
            next = try #require(try session.receive(reply).send)
        }
        guard model == .a2687 else {
            #expect(try session.skip() == nil)
            return
        }
        let late = try #require(try charger.answer(next))
        next = try #require(try session.skip()?.send)
        #expect(try session.receive(late) == Session.Output())
        _ = try charger.answer(next)
        #expect(charger.requests.last?.message == 0x027)
        #expect(charger.requests.last?.fields.raw(0xa2) == Array(Self.token.utf8))
        #expect(try session.skip() == Session.Output(event: .ready))
        #expect(session.isReady)
        #expect(try session.skip() == nil)
    }

    @Test func shortensToken() throws {
        var session = Session(model: .a2687, token: String(repeating: "x", count: 300)) {
            ClockReading(time: 0, secondsWest: 0, zone: "")
        }
        var charger = FakeCharger(model: .a2687)
        var next = try session.opening()
        while try #require(Frame(next)).message != 0x027 {
            let reply = try #require(try charger.answer(next))
            next = try #require(try session.receive(reply).send)
        }
        _ = try charger.answer(next)
        #expect(charger.requests.last?.fields.raw(0xa2)?.count == 255)
    }

    @Test(arguments: ["01", "0a", "09", "09a1020000"]) func tellsRefusal(answer: String) throws {
        var session = session(.a2687)
        var charger = FakeCharger(model: .a2687, acceptedTokens: [Self.token])
        var next = try session.opening()
        while try #require(Frame(next)).message != 0x027 {
            let reply = try #require(try charger.answer(next))
            next = try #require(try session.receive(reply).send)
        }
        _ = try charger.answer(next)
        let refusal = try charger.seal(Frame.negotiation, 0x827, hex(answer))
        #expect(throws: SessionError.notAccepted) { try session.receive(refusal) }
        #expect(!session.isReady)
    }

    @Test func readsPush() throws {
        var session = session()
        var charger = FakeCharger(acceptedTokens: [Self.token])
        _ = try talk(&session, &charger)
        let push = try charger.seal(Frame.session, 0x303, hex("a2080401881388135a02"))
        guard case .message(0x303, let fields)? = try session.receive(push).event else {
            Issue.record("no message")
            return
        }
        #expect(fields.status == nil)
        #expect(fields.typed(0xa2) == hex("01881388135a02"))
    }

    @Test(arguments: [
        "00 a10102 a202fd00 a30100 a50102",
        "00 a10102 a202fd00 a30120 a50102",
        "00 a10102 a202fd00 a30144",
        "00",
    ])
    func refusesOldKeyExchange(_ capabilities: String) throws {
        var session = session()
        var charger = FakeCharger(capabilities: capabilities)
        #expect(throws: SessionError.unsupported) { try talk(&session, &charger) }
    }

    @Test func reportsRefusal() throws {
        var session = session()
        let charger = FakeCharger()
        #expect(throws: SessionError.refused(message: 0x001, status: 4)) {
            try session.receive(try charger.seal(Frame.negotiation, 0x801, [4]))
        }
    }

    @Test func rejectsBadPublicKey() throws {
        var session = session()
        let charger = FakeCharger()
        for (message, payload) in [(0x801, "00"), (0x803, "00a30144a50102"),
                                   (0x829, "00a40141"), (0x805, "00")] {
            _ = try session.receive(
                try charger.seal(Frame.negotiation, UInt16(message), hex(payload)))
        }
        #expect(throws: SessionError.badAnswer(message: 0x021)) {
            let zero = [0, 0xa1, 64] + [UInt8](repeating: 0, count: 64)
            _ = try session.receive(try charger.seal(Frame.negotiation, 0x821, zero))
        }
    }

    @Test func ignoresWhatItDidNotAskFor() throws {
        var session = session()
        let charger = FakeCharger()
        #expect(try session.receive([]) == .init())
        #expect(try session.receive(hex("ff0900")) == .init())
        #expect(try session.receive(charger.pressDial()) == .init())
        #expect(try session.receive(charger.seal(Frame.session, 0x303, [])) == .init())
        #expect(!session.isReady)
    }
}
