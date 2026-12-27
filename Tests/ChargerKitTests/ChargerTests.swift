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

@MainActor @Suite final class ChargerTests {
    private static let token = "known"

    private let radio = FakeRadio()
    private let charger: Charger
    private let defaults: UserDefaults
    private let suite = "ChargerTests-\(UUID())"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(Self.token, forKey: "token")
        var timing = Charger.Timing()
        timing.confirmationGrace = .milliseconds(20)
        timing.refresh = .milliseconds(5)
        timing.retry = .milliseconds(1)
        charger = Charger(radio: radio, defaults: defaults, timing: timing)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func wait(_ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation,
                      until isDone: () -> Bool) async throws {
        for _ in 0..<5000 where !isDone() {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(isDone(), comment ?? "stuck as \(charger.state)",
                     sourceLocation: sourceLocation)
    }

    /// Lets the charger accept and remember this client.
    private func becomeReady() async throws {
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        #expect(charger.state == .ready)
    }

    @Test func connectsForTheFirstTime() async throws {
        #expect(charger.state == .off(.notReady))
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        #expect(charger.state == .choosing)
        #expect(charger.found == [radio.nearby])
        #expect(radio.connections == 0)

        charger.choose(radio.nearby)
        #expect(charger.state == .waiting)
        try await wait { if case .confirming = charger.state { true } else { false } }
        #expect(defaults.string(forKey: "charger") == nil)

        try radio.pressDial()
        try await wait { charger.status != nil }
        #expect(charger.state == .ready)
        #expect(charger.status?.firmware == "2.1.1.6")
        #expect(defaults.string(forKey: "charger") == radio.nearby.id.uuidString)
        #expect(radio.count(of: .readLive) == 1)
    }

    @Test func returnsToKnownCharger() async throws {
        try await becomeReady()
        #expect(radio.searches == 0)
        #expect(radio.connections == 1)
    }

    @Test func looksAroundIfChargerIsUnknownToTheSystem() async throws {
        defaults.set(UUID().uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.state == .choosing }
        #expect(radio.connections == 0)
    }

    @Test func findsKnownChargerAgain() async throws {
        radio.isKnown = false
        try await becomeReady()
        #expect(radio.searches == 1)
        #expect(radio.connections == 1)
    }

    @Test func reconnects() async throws {
        try await becomeReady()
        radio.failures = 4
        radio.listener?(.disconnected)
        #expect(charger.state == .waiting)
        #expect(charger.status != nil)
        charger.perform(.setBrightness(80))
        #expect(charger.status?.brightness == 60)
        try await wait { charger.state == .ready }
        #expect(radio.connections == 6)
        #expect(radio.searches == 0)
    }

    @Test func forgetsStatusWhenConnectionStaysLost() async throws {
        var timing = Charger.Timing()
        timing.memory = .milliseconds(50)
        timing.retry = .milliseconds(1)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        radio.failures = .max
        radio.listener?(.disconnected)
        try await wait { charger.status == nil }
        radio.failures = 0
        try await wait { charger.status != nil }
    }

    @Test func keepsStatusAfterShortLoss() async throws {
        var timing = Charger.Timing()
        timing.memory = .milliseconds(300)
        timing.retry = .milliseconds(1)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        radio.listener?(.disconnected)
        try await wait { radio.count(of: .readStatus) == 2 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(charger.status != nil)
        #expect(charger.trouble == nil)
    }

    /// The charger cannot store more than the length byte allows.
    @Test(arguments: [0, 256]) func replacesBadToken(length: Int) async throws {
        defaults.set(String(repeating: "x", count: length), forKey: "token")
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { if case .confirming = charger.state { true } else { false } }
        #expect(defaults.string(forKey: "token")?.count == 36)
    }

    /// The user has to see that, and not the last status.
    @Test func asksForTheDialAfterLoss() async throws {
        try await becomeReady()
        radio.charger.acceptedTokens = []
        radio.listener?(.disconnected)
        #expect(charger.status != nil)
        try await wait { if case .confirming = charger.state { true } else { false } }
        #expect(charger.status == nil)
    }

    @Test func triesSameChargerAgain() async throws {
        radio.charger.window = 0
        radio.post(.on)
        try await wait { !charger.found.isEmpty }
        charger.choose(radio.nearby)
        try await wait { charger.state == .failed(.notConfirmed) }
        radio.charger.acceptedTokens = [Self.token]
        charger.start()
        #expect(charger.state == .waiting)
        try await wait { charger.state == .ready }
    }

    @Test func keepsTryingOnUnstableConnection() async throws {
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.failures = 8
        radio.post(.on)
        try await wait { charger.isUnstable }
        try await wait { charger.status != nil }
        #expect(radio.connections == 9)
        #expect(charger.isUnstable)
        try radio.push(0x303)
        try await wait { !charger.isUnstable }
    }

    @Test func triesAgainWithSilentCharger() async throws {
        var timing = Charger.Timing()
        timing.answer = .milliseconds(300)
        timing.retry = .milliseconds(1)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.answers = false
        radio.post(.on)
        try await wait { radio.connections >= 2 }
        radio.answers = true
        radio.charger.acceptedTokens = [Self.token]
        try await wait { charger.status != nil }
    }

    @Test func noticesWhenChargerFallsSilent() async throws {
        var timing = Charger.Timing()
        timing.silence = .seconds(1)
        timing.retry = .milliseconds(300)
        timing.poll = .milliseconds(10)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        radio.answers = false
        try await wait { charger.state != .ready }
        radio.answers = true
        try await wait { charger.state == .ready }
        #expect(radio.connections >= 2)
    }

    /// A charger that hangs up at once must not be called all the time.
    @Test func waitsLongerAfterEveryFailure() async throws {
        var timing = Charger.Timing()
        timing.retry = .milliseconds(20)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.dropsWhenReady = true
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { radio.connections >= 5 }
        let times = radio.connectionTimes
        for (index, pause) in [20, 40, 80, 160].enumerated() {
            #expect(times[index].duration(to: times[index + 1]) >= .milliseconds(pause))
        }
        charger.start()
        #expect(!charger.isUnstable)
    }

    @Test func stopsTryingWhenBluetoothIsOff() async throws {
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.failures = 1000
        radio.post(.on)
        try await wait { charger.isUnstable }
        radio.listener?(.off(.off))
        #expect(charger.state == .off(.off))
        let connections = radio.connections
        try await Task.sleep(for: .milliseconds(100))
        #expect(radio.connections == connections)
    }

    /// Asking again and again would only bother whoever sits at the charger.
    @Test(arguments: [true, false])
    func asksForTheDialOnce(_ losesConnection: Bool) async throws {
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.charger.window = losesConnection ? 30 : 0
        radio.post(.on)
        if losesConnection {
            try await wait { if case .confirming = charger.state { true } else { false } }
            radio.post(.disconnected)
        }
        try await wait { charger.state == .failed(.notConfirmed) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(charger.state == .failed(.notConfirmed))
        #expect(radio.connections == 1)
    }

    @Test func stopsAtUnknownKeyExchange() async throws {
        radio.charger.capabilities = "00 a10102 a202fd00 a30120 a40101 a50102"
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.state == .failed(.notUnderstood) }
        #expect(radio.connections == 1)
    }

    @Test func stopsAtUnknownStatus() async throws {
        radio.charger.status = hex("00 a10131")
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.state == .failed(.notUnderstood) }
    }

    @Test func showsCommandsAtOnce() async throws {
        try await becomeReady()
        charger.perform(.setBrightness(80))
        #expect(charger.status?.brightness == 80)
        #expect(radio.count(of: .setBrightness(80)) == 1)
        #expect(charger.trouble == nil)
        try await wait("no fresh status") { charger.status?.brightness == 60 }
    }

    /// The charger tells about its clock apart from all else.
    @Test func followsClock() async throws {
        try await becomeReady()
        try await wait { charger.status?.clock?.isOn == true }
        #expect(charger.status?.clock?.face == .style(0))
        radio.holdsAnswers = true
        try radio.push(0x30b)
        try await wait { radio.count(of: .readClock) == 2 }
        charger.perform(.setClock(isOn: false, .style(1)))
        charger.perform(.setHolidayPictures(true))
        for _ in 0..<2 {
            // The status first, then the clock.
            radio.releaseAnswer()
            #expect(charger.status?.clock?.isOn == false)
            #expect(charger.status?.clock?.face == .style(1))
            #expect(charger.status?.clock?.showsHolidays == true)
        }
        radio.releaseAnswer()
        #expect(charger.trouble == nil)
        #expect(charger.status?.clock?.isOn == false)
        radio.listener?(.disconnected)
        #expect(charger.trouble == .lost)
        // The charger only confirmed the first change.
        #expect(charger.status?.clock?.isOn == false)
        #expect(charger.status?.clock?.showsHolidays == false)
    }

    @Test func forgetsClockTheChargerDoesNotHave() async throws {
        try await becomeReady()
        try await wait { charger.status?.clock != nil }
        radio.charger.refused = [Command.readClock.message]
        try radio.push(0x30b)
        try await wait { charger.status?.clock == nil }
        #expect(charger.state == .ready)
        #expect(charger.trouble == nil)
    }

    @Test func tellsAboutRefusedCommand() async throws {
        try await becomeReady()
        radio.charger.refused = [Command.setBrightness(80).message]
        charger.perform(.setBrightness(80))
        try await wait { charger.trouble == .refused }
        try await wait { charger.status?.brightness == 60 }
        #expect(charger.state == .ready)
        // A rule must neither hide that nor lead to the same.
        charger.perform(.setBrightness(90), byUser: false)
        #expect(charger.trouble == .refused)
        charger.trouble = nil
        try await wait { charger.status?.brightness == 60 }
        #expect(charger.trouble == nil)
        charger.perform(.setBrightness(80))
        try await wait { charger.trouble == .refused }
        charger.perform(.set24Hours(false))
        #expect(charger.trouble == nil)
    }

    /// The answer to a status request may be older than a change.
    @Test(arguments: [true, false]) func keepsChangeDuringRequest(byUser: Bool) async throws {
        try await becomeReady()
        radio.charger.refused = [Command.setBrightness(80).message]
        radio.holdsAnswers = true
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        charger.perform(.setPriority([.c1]), byUser: byUser)
        charger.perform(.setBrightness(80), byUser: byUser)
        radio.releaseAnswer()
        #expect(charger.status?.brightness == 80)
        #expect(charger.status?.controls[.c1]?.hasPriority == true)
        radio.releaseAnswer()
        radio.releaseAnswer()
        #expect(charger.trouble == nil)
        radio.releaseAnswer()
        #expect(charger.trouble == (byUser ? .refused : nil))
    }

    /// The next status tells whether the charger followed.
    @Test func settlesCommandWithoutAnswer() async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        charger.perform(.setBrightness(80))
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        radio.loseAnswer()
        #expect(charger.status?.brightness == 80)
        radio.releaseAnswer()
        #expect(charger.status?.brightness == 60)
        radio.listener?(.disconnected)
        #expect(charger.trouble == nil)
    }

    @Test func noticesLossDuringRequest() async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        charger.perform(.setBrightness(80))
        radio.releaseAnswer()
        radio.listener?(.disconnected)
        #expect(charger.trouble == .lost)
        #expect(charger.status?.brightness == 60)
    }

    /// The charger has it, so the old value would be wrong.
    @Test func keepsAcceptedChangeAfterLoss() async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        charger.perform(.setBrightness(80))
        radio.releaseAnswer()
        radio.listener?(.disconnected)
        #expect(charger.status?.brightness == 80)
        #expect(charger.trouble == nil)
    }

    @Test(arguments: [true, false])
    func tellsAboutLostCommandWithoutBluetooth(_ losesConnectionFirst: Bool) async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        charger.perform(.setBrightness(80))
        if losesConnectionFirst { radio.listener?(.disconnected) }
        radio.listener?(.off(.off))
        #expect(charger.trouble == .lost)
        radio.holdsAnswers = false
        radio.listener?(.on)
        try await wait { charger.state == .ready }
        #expect(charger.trouble == .lost)
        charger.forget()
        #expect(charger.trouble == nil)
    }

    @Test func tellsAboutLostCommand() async throws {
        try await becomeReady()
        radio.answers = false
        charger.perform(.setBrightness(80), byUser: false)
        charger.perform(.setBrightness(90))
        radio.listener?(.disconnected)
        #expect(charger.trouble == .lost)
        #expect(charger.status?.brightness == 60)
        charger.trouble = nil
        charger.perform(.setBrightness(80), byUser: false)
        #expect(charger.trouble == nil)
        charger.perform(.setBrightness(80))
        #expect(charger.trouble == .lost)
    }

    /// Only what the user asked for may lead to an alert.
    @Test func keepsQuietAboutItsOwnRequests() async throws {
        try await becomeReady()
        radio.charger.refused = [Command.readStatus.message, Command.readLive.message]
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(charger.trouble == nil)
        #expect(charger.state == .ready)
        #expect(charger.status?.brightness == 60)
    }

    @Test func ignoresLaterBadStatus() async throws {
        try await becomeReady()
        radio.charger.status = hex("00 a10131")
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(charger.state == .ready)
        #expect(charger.status?.brightness == 60)
    }

    @Test func readsStatusOnceForManyChanges() async throws {
        var timing = Charger.Timing()
        timing.refresh = .milliseconds(300)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        for message: UInt16 in 0x301...0x311 where message != 0x303 {
            try radio.push(message)
        }
        try await wait { radio.count(of: .readStatus) == 2 }
        try await Task.sleep(for: .milliseconds(400))
        #expect(radio.count(of: .readStatus) == 2)
    }

    @Test func pollsAsLongAsItIsConnected() async throws {
        var timing = Charger.Timing()
        timing.poll = .milliseconds(10)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { radio.count(of: .readLive) >= 3 }
        #expect(abs(radio.count(of: .readStatus) - radio.count(of: .readLive)) <= 1)
        radio.post(.off(.off))
        try await wait { charger.state == .off(.off) }
        let count = radio.charger.requests.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(radio.charger.requests.count == count)
    }

    @Test func survivesBluetoothSwitch() async throws {
        try await becomeReady()
        radio.post(.off(.notAllowed))
        try await wait { charger.state == .off(.notAllowed) }
        #expect(charger.status == nil)
        charger.perform(.setBrightness(80))
        #expect(radio.count(of: .setBrightness(80)) == 0)
        radio.post(.on)
        try await wait { charger.status != nil }
    }

    @Test func forgetsCharger() async throws {
        try await becomeReady()
        charger.forget()
        #expect(charger.state == .choosing)
        #expect(charger.status == nil)
        #expect(defaults.string(forKey: "charger") == nil)
        #expect(defaults.string(forKey: "token") == Self.token)
        try await wait { charger.found == [radio.nearby] }
    }

    @Test func keepsOneToken() async throws {
        defaults.removeObject(forKey: "token")
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.charger.window = 0
        radio.post(.on)
        try await wait { charger.state == .failed(.notConfirmed) }
        let token = try #require(defaults.string(forKey: "token"))
        #expect(token.count == 36)
        charger.start()
        try await wait { radio.charger.requests.count { $0.message == 0x027 } == 2 }
        let sent = radio.charger.requests.filter { $0.message == 0x027 }.map { $0.fields.raw(0xa2) }
        #expect(sent == [Array(token.utf8), Array(token.utf8)])
    }
}

@Suite struct ClockTests {
    @Test func readsRule() {
        let rule = "CET-1CEST,M3.5.0,M10.5.0/3"
        #expect(ClockReading.rule(in: Array("TZif2 data\ndata\n\(rule)\n".utf8)) == rule)
    }

    @Test(arguments: ["", "TZif", "TZif2", "TZif2\n", "TZif2\n\n", "text\nCET-1\n", "TZif2\nCET-1",
                      "TZif2\nC T\n"])
    func rejectsOtherFiles(_ text: String) {
        #expect(ClockReading.rule(in: Array(text.utf8)) == nil)
    }

    @Test(arguments: [(0, "<+0000>-0:00"), (-19800, "<+0530>-5:30"), (10800, "<-0300>3:00"),
                      (-45900, "<+1245>-12:45")])
    func buildsFixedRule(_ west: Int, _ rule: String) {
        #expect(ClockReading.fixedRule(secondsWest: west) == rule)
    }

    @Test func readsClock() {
        let now = ClockReading.now()
        #expect(abs(Date.now.timeIntervalSince1970 - Double(now.time)) < 5)
        #expect(Int(now.secondsWest) == -TimeZone.current.secondsFromGMT())
        #expect(!now.zone.isEmpty)
    }
}
