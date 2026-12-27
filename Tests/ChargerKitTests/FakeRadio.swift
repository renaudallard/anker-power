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
@testable import ChargerKit

/// Hands events over later, like the real radio.
@MainActor final class FakeRadio: Radio {
    var listener: ((RadioEvent) -> Void)?
    var isCloud = false
    var charger = FakeCharger(status: StatusTests.answer)
    var nearby = FoundCharger(id: UUID(), name: "A2345_TEST")
    /// Makes this many connections fail before they are of any use.
    var failures = 0
    var answers = true
    /// Keeps answers back until they are released.
    var holdsAnswers = false
    private var held: [[UInt8]] = []
    /// The system can only connect to what it knows.
    var isKnown = true
    /// Loses the connection at the first status request.
    var dropsWhenReady = false
    var maximumPacketLength = 182
    /// The longest packet with a part of a picture.
    private(set) var longestPart = 0
    private(set) var partTimes: [ContinuousClock.Instant] = []
    private(set) var searches = 0
    private(set) var connections = 0
    private(set) var connectionTimes: [ContinuousClock.Instant] = []
    private var connection = 0

    func post(_ event: RadioEvent) {
        let current = connection
        Task {
            if current == connection { listener?(event) }
        }
    }

    func search() {
        searches += 1
        isKnown = true
        post(.found(nearby))
        post(.found(nearby))
    }

    func connect(to id: UUID) -> Bool {
        guard isKnown, id == nearby.id else { return false }
        connection += 1
        connections += 1
        connectionTimes.append(.now)
        charger.cipher = .opening
        charger.told = nil
        post(.reached)
        if failures > 0 {
            failures -= 1
            post(.disconnected)
        } else {
            post(.connected)
        }
        return true
    }

    func send(_ packet: [UInt8]) {
        guard answers else { return }
        let answer = try? charger.answer(packet)
        if charger.requests.last?.message == 0x221 {
            longestPart = max(longestPart, packet.count)
            partTimes.append(.now)
        }
        guard let answer else { return }
        if holdsAnswers {
            held.append(answer)
            return
        }
        let isReady = charger.requests.last?.message == Command.readStatus.message
        post(isReady && dropsWhenReady ? .disconnected : .received(answer))
    }

    func releaseAnswer() {
        listener?(.received(held.removeFirst()))
    }

    func loseAnswer() {
        held.removeFirst()
    }

    func disconnect() {
        connection += 1
    }

    func pressDial() throws {
        post(.received(try charger.pressDial()))
    }

    func push(_ message: UInt16, _ fields: String = "") throws {
        let status = message & Frame.response != 0 ? "00" : ""
        post(.received(try charger.seal(
            charger.channel, message, hex(status + "a10131" + fields))))
    }

    func count(of command: Command) -> Int {
        charger.requests.count { $0.message == command.message }
    }
}
