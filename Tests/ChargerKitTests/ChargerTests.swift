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
import Observation
import Testing
@testable import ChargerKit

@MainActor @Suite final class ChargerTests {
    private static let token = "known"

    /// The app does not give up or ask again by itself, however slow the
    /// machine is. A test about one of these times sets it.
    private static var patient: Charger.Timing {
        var timing = Charger.Timing()
        timing.answer = .seconds(600)
        timing.poll = .seconds(600)
        timing.silence = .seconds(600)
        timing.memory = .seconds(600)
        timing.picture = .seconds(600)
        return timing
    }

    private let radio = FakeRadio()
    private let charger: Charger
    private let defaults: UserDefaults
    private let suite = "ChargerTests-\(UUID())"

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(Self.token, forKey: "token")
        var timing = Self.patient
        timing.confirmationGrace = .milliseconds(20)
        timing.refresh = .milliseconds(5)
        timing.retry = .milliseconds(1)
        timing.part = .milliseconds(1)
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

    private var switching: [PortGroup] { PortGroup.allCases.filter(charger.isSwitching) }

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
        var timing = Self.patient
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
        #expect(charger.settings == nil)
        #expect(charger.calmStatus == nil)
        radio.failures = 0
        try await wait { charger.status != nil }
    }

    @Test func keepsStatusAfterShortLoss() async throws {
        var timing = Self.patient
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
        var timing = Self.patient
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
        var timing = Self.patient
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
        var timing = Self.patient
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
        #expect(radio.connections == 3)
    }

    @Test(arguments: [(0x001, "01"), (0x021, ""), (0x200, "00 a10131")] as [(UInt16, String)])
    func connectsAfterOddAnswers(_ message: UInt16, _ answer: String) async throws {
        radio.charger.oddAnswers[message] = Array(repeating: hex(answer), count: 2)
        try await becomeReady()
        #expect(radio.connections == 3)
        // Only those in a row count.
        radio.charger.oddAnswers[0x001] = [[1], [1]]
        radio.post(.disconnected)
        try await wait { radio.connections == 6 && charger.state == .ready }
    }

    @Test func stopsAtOddAnswerToTheDial() async throws {
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { if case .confirming = charger.state { true } else { false } }
        radio.post(.received(try radio.charger.seal(Frame.negotiation, 0x827, [])))
        try await wait { if case .failed = charger.state { true } else { false } }
        #expect(charger.state == .failed(.notUnderstood))
        #expect(radio.connections == 1)
    }

    @Test func givesUpAfterManyOddAnswers() async throws {
        radio.charger.oddAnswers[0x001] = Array(repeating: [1], count: 5)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.state == .failed(.notUnderstood) }
        #expect(radio.connections == 3)
        charger.start()
        try await wait { charger.status != nil }
        #expect(radio.connections == 6)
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

    /// A live message with this much power on the first port.
    private func push(centiwatts: UInt16) throws {
        try radio.push(0x303, "a2080401204e8813"
            + centiwatts.littleEndianBytes.map { String(format: "%02x", $0) }.joined())
    }

    private func readyCharger(calm: Duration, poll: Duration) async throws -> Charger {
        var timing = Self.patient
        timing.calm = calm
        timing.poll = poll
        timing.refresh = .milliseconds(5)
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status?.clock != nil }
        return charger
    }

    /// Drawing these again takes most of the time the app needs.
    @Test func leavesOutReadingsForSettingsAndMenuBar() async throws {
        let charger = try await readyCharger(calm: .seconds(600), poll: .milliseconds(20))
        let before = try #require(charger.calmStatus)
        // The answers to the many requests soon replace them in the status.
        var seen: Set<Double> = []
        charger.listener = { seen.insert($1.watts(of: .c1)) }
        await confirmation(expectedCount: 0) { isTold in
            withObservationTracking {
                _ = (charger.settings, charger.calmStatus, charger.isSwitching(.c1))
            } onChange: { isTold() }
            for centiwatts: UInt16 in [100, 200, 300] {
                try? push(centiwatts: centiwatts)
                try? await wait { seen.contains(Double(centiwatts) / 100) }
            }
            let count = radio.count(of: .readStatus)
            try? await wait { radio.count(of: .readStatus) > count + 3 }
        }
        #expect(charger.calmStatus == before)
        #expect(charger.settings == before.settings)
        #expect(radio.count(of: .readStatus) > 3)
    }

    /// Else all that shows the status would be drawn again for nothing.
    @Test func staysQuietWithoutNews() async throws {
        let charger = try await readyCharger(calm: .seconds(600), poll: .milliseconds(20))
        await confirmation(expectedCount: 0) { isTold in
            withObservationTracking { _ = charger.status } onChange: { isTold() }
            let count = radio.count(of: .readStatus)
            try? await wait { radio.count(of: .readStatus) > count + 3 }
        }
    }

    @Test func staysQuietWhileReadingsAreTheSame() async throws {
        let charger = try await readyCharger(calm: .seconds(600), poll: .seconds(600))
        var watts: [Double] = []
        charger.listener = { watts.append($1.watts(of: .c1)) }
        try push(centiwatts: 700)
        try await wait { watts == [7] }
        await confirmation(expectedCount: 0) { isTold in
            withObservationTracking { _ = charger.status } onChange: { isTold() }
            try? push(centiwatts: 700)
            try? await wait { watts == [7, 7] }
        }
        await confirmation { isTold in
            withObservationTracking { _ = charger.status } onChange: { isTold() }
            try? push(centiwatts: 701)
            try? await wait { watts == [7, 7, 7.01] }
        }
    }

    @Test func tellsSettingsAtOnce() async throws {
        let charger = try await readyCharger(calm: .seconds(600), poll: .seconds(600))
        try push(centiwatts: 700)
        try await wait { charger.status?.watts(of: .c1) == 7 }
        #expect(charger.calmStatus?.watts(of: .c1) != 7)
        for isOn in [false, true] {
            charger.perform(.switchPort(.c1, on: isOn))
            #expect(charger.settings?.controls[.c1]?.isOn == isOn)
            #expect(charger.settings?.readings.isEmpty == true)
            #expect(charger.calmStatus == charger.status)
        }
        #expect(charger.calmStatus?.watts(of: .c1) == 7)
    }

    /// Also the last ones before a pause.
    @Test func tellsMenuBarReadingsAfterWhile() async throws {
        let charger = try await readyCharger(calm: .milliseconds(200), poll: .seconds(600))
        for centiwatts: UInt16 in [700, 800, 900] {
            try push(centiwatts: centiwatts)
            try push(centiwatts: centiwatts + 1)
            try await wait { charger.calmStatus?.watts(of: .c1) == Double(centiwatts + 1) / 100 }
            #expect(charger.calmStatus == charger.status)
        }
    }

    /// The charger may take many seconds to follow.
    @Test(arguments: [true, false]) func tellsWhichPortsAreSwitching(byUser: Bool) async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) == 2 }
        charger.perform(.switchPort(.c1, on: false), byUser: byUser)
        charger.perform(.switchPort(.a, on: false), byUser: byUser)
        charger.perform(.setBrightness(80), byUser: byUser)
        #expect(switching == [.c1, .a])
        // This status and clock are older than the changes.
        for _ in 0..<2 {
            radio.releaseAnswer()
            #expect(switching == [.c1, .a])
        }
        await confirmation { isTold in
            withObservationTracking { _ = switching } onChange: { isTold() }
            radio.releaseAnswer()
        }
        #expect(switching == [.a])
        #expect(charger.status?.controls[.c1]?.isOn == false)
        radio.listener?(.disconnected)
        #expect(switching.isEmpty)
    }

    @Test func waitsForLastOfManySwitches() async throws {
        try await becomeReady()
        radio.holdsAnswers = true
        for isOn in [false, true, false] {
            charger.perform(.switchPort(.c1, on: isOn))
        }
        for _ in 0..<2 {
            radio.releaseAnswer()
            #expect(switching == [.c1])
            #expect(charger.status?.controls[.c1]?.isOn == false)
        }
        radio.releaseAnswer()
        #expect(switching.isEmpty)
    }

    @Test func endsWaitForRefusedSwitch() async throws {
        try await becomeReady()
        radio.charger.refused = [Command.switchPort(.c1, on: false).message]
        charger.perform(.switchPort(.c1, on: false))
        #expect(switching == [.c1])
        try await wait { charger.trouble == .refused }
        #expect(switching.isEmpty)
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

    // MARK: Picture

    /// For what depends on other times than usual.
    private func connect(with timing: Charger.Timing) async throws -> Charger {
        let charger = Charger(radio: radio, defaults: defaults, timing: timing)
        radio.charger.acceptedTokens = [Self.token]
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.post(.on)
        try await wait { charger.status != nil }
        return charger
    }

    /// Chooses a picture the charger does not have.
    private func choosePicture() async throws -> ClockPicture {
        try await becomeReady()
        return try choosePicture(on: charger)
    }

    private func choosePicture(on charger: Charger) throws -> ClockPicture {
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        try report(4, picture)
        return picture
    }

    /// Tells what became of a picture.
    private func report(_ state: UInt8, _ picture: ClockPicture) throws {
        let id = picture.id.littleEndianBytes.map { String(format: "%02x", $0) }.joined()
        try radio.push(0x311, "a20503\(id) a30201\(String(format: "%02x", state)) a4020105")
    }

    @Test func sendsPicture() async throws {
        let picture = try await choosePicture()
        try await wait { charger.pictureProgress == 1 }
        let parts = radio.charger.parts
        #expect(parts.map(\.index) == Array(0..<24))
        #expect(Array(parts.flatMap(\.bytes).prefix(3000)) == picture.jpeg)
        #expect(radio.longestPart <= radio.maximumPacketLength)
        #expect(radio.longestPart > radio.maximumPacketLength - 16)
        try report(1, picture)
        try await wait { charger.pictureProgress == nil }
        #expect(charger.trouble == nil)
        #expect(charger.state == .ready)
    }

    @Test func sendsPartsAgain() async throws {
        let picture = try await choosePicture()
        try await wait { charger.pictureProgress == 1 }
        radio.charger.parts = []
        try radio.push(0xa21, "a203021400")
        try await wait { radio.charger.parts.count == 4 && charger.pictureProgress == 1 }
        #expect(radio.charger.parts.map(\.index) == Array(20..<24))
        try report(1, picture)
        try await wait { charger.pictureProgress == nil }
    }

    /// The original app gives the charger the same time.
    @Test func pausesBetweenParts() async throws {
        var timing = Self.patient
        timing.part = .milliseconds(20)
        let charger = try await connect(with: timing)
        radio.charger.isTakingParts = false
        _ = try choosePicture(on: charger)
        try await wait { radio.partTimes.count == PictureTransfer.partsPerAnswer }
        for (time, next) in zip(radio.partTimes, radio.partTimes.dropFirst()) {
            #expect(time.duration(to: next) >= timing.part)
        }
    }

    /// The charger asks a moment after the user chose the picture.
    @Test(arguments: [true, false]) func followsLaterChoice(isOn: Bool) async throws {
        try await becomeReady()
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        charger.perform(.setClock(isOn: isOn, isOn ? .style(1) : .picture(id: picture.id)))
        let count = radio.count(of: .readStatus)
        try report(4, picture)
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) > count }
        #expect(charger.pictureProgress == nil)
        #expect(!radio.charger.requests.contains { $0.message == 0x220 })
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        try report(4, picture)
        try await wait { charger.pictureProgress == 1 }
    }

    @Test func announcesPictureOnce() async throws {
        radio.charger.isTakingParts = false
        let picture = try await choosePicture()
        try await wait { radio.charger.parts.count == PictureTransfer.partsPerAnswer }
        let count = radio.count(of: .readStatus)
        try report(4, picture)
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) > count }
        #expect(radio.charger.requests.count { $0.message == 0x220 } == 1)
        #expect(radio.charger.parts.count == PictureTransfer.partsPerAnswer)
    }

    /// Somebody else may turn the clock on again.
    @Test func sendsPictureShownAgain() async throws {
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        try await becomeReady()
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        charger.perform(.setClock(isOn: false, .picture(id: picture.id)))
        radio.charger.clock = hex("00 a10131 a2020185 a30503") + picture.id.littleEndianBytes
        try radio.push(0x30b)
        try await wait { charger.status?.clock?.isOn == true }
        try report(4, picture)
        try await wait { charger.pictureProgress == 1 }
        try report(0, picture)
        try await wait { charger.pictureProgress == nil }
        #expect(charger.trouble == nil)
    }

    /// The charger may tell the old style until it has the picture.
    @Test func showsChosenPictureWhileSending() async throws {
        radio.charger.isTakingParts = false
        let picture = try await choosePicture()
        try await wait { radio.charger.parts.count == PictureTransfer.partsPerAnswer }
        let count = radio.count(of: .readClock)
        try radio.push(0x30b)
        try await wait { radio.count(of: .readClock) > count }
        try report(4, picture)
        try radio.push(0x30b)
        try await wait { radio.count(of: .readClock) > count + 1 }
        #expect(charger.status?.clock?.face == .picture(id: picture.id))
        try report(0, picture)
        try await wait { charger.status?.clock?.face == .style(0) }
        #expect(charger.trouble == .noPicture)
    }

    /// The charger may ask for it long after the choice.
    @Test func showsChosenPictureFromTheStart() async throws {
        var timing = Self.patient
        timing.refresh = .milliseconds(5)
        let charger = try await connect(with: timing)
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        try await wait { charger.status?.clock?.face == .style(0) }
        try report(4, picture)
        try await wait { charger.pictureProgress != nil }
        #expect(charger.status?.clock?.face == .picture(id: picture.id))
    }

    @Test func readsClockAfterPicture() async throws {
        var timing = Self.patient
        timing.part = .milliseconds(1)
        timing.refresh = .milliseconds(5)
        let charger = try await connect(with: timing)
        let picture = try choosePicture(on: charger)
        // It also does so after the choice, which must not count.
        try await wait { charger.pictureProgress == 1 && radio.count(of: .readClock) == 2 }
        radio.charger.clock = hex("00 a10131 a20201c5 a30503") + picture.id.littleEndianBytes
        try report(1, picture)
        try await wait { charger.status?.clock?.showsHolidays == true }
        #expect(charger.status?.clock?.face == .picture(id: picture.id))
    }

    @Test(arguments: [("00", Charger.Trouble.noPicture), ("01", nil)])
    func noticesEndWithoutNumber(_ state: String, _ trouble: Charger.Trouble?) async throws {
        radio.charger.isTakingParts = false
        _ = try await choosePicture()
        try await wait { !radio.charger.parts.isEmpty }
        try radio.push(0x311, "a30201\(state)")
        try await wait { charger.pictureProgress == nil }
        #expect(charger.trouble == trouble)
    }

    /// The charger may be too busy with the picture to answer anything else.
    @Test func staysConnectedWhileSending() async throws {
        var timing = Self.patient
        timing.part = .milliseconds(60)
        timing.silence = .seconds(6)
        let charger = try await connect(with: timing)
        let picture = ClockPicture.test(length: 14_000)
        charger.picture = picture
        // A choice would lead to another status.
        try report(4, picture)
        for progress in [0.3, 0.6, 1] {
            try await wait { charger.pictureProgress ?? 0 >= progress }
        }
        #expect(radio.connections == 1)
        #expect(radio.count(of: .readStatus) == 1)
    }

    /// The choice may not have reached the charger, which then still asks.
    @Test func forgetsChoiceWithConnection() async throws {
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        try await becomeReady()
        charger.perform(.setClock(isOn: true, .style(1)))
        radio.listener?(.disconnected)
        try await wait { charger.state == .ready }
        try report(4, picture)
        try await wait { charger.pictureProgress == 1 }
    }

    /// The charger may still answer for the picture before.
    @Test func waitsForGoAhead() async throws {
        try await becomeReady()
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
        let id = picture.id.littleEndianBytes.map { String(format: "%02x", $0) }.joined()
        for (message, fields) in [(0x311, "a10131 a20503\(id) a3020104"),
                                  (0xa21, "00 a10131 a203020a00")] as [(UInt16, String)] {
            radio.listener?(.received(
                try radio.charger.seal(Frame.session, message, hex(fields))))
        }
        try await wait { charger.pictureProgress == 1 }
        #expect(radio.charger.parts.map(\.index) == Array(0..<24))
    }

    @Test func givesUpOnStandstill() async throws {
        radio.charger.isTakingParts = false
        _ = try await choosePicture()
        for count in 1...PictureTransfer.maximumRepeats + 1 {
            try await wait { radio.charger.parts.count >= 10 * count }
            #expect(charger.trouble == nil)
            try radio.push(0xa21, "a203020000")
        }
        try await wait { charger.trouble == .noPicture }
        #expect(charger.pictureProgress == nil)
    }

    /// The user did nothing, so there is nothing to tell.
    @Test(arguments: [true, false])
    func keepsQuietAboutPictureOfTheCharger(losesConnection: Bool) async throws {
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        try await becomeReady()
        radio.charger.isTakingParts = false
        try report(4, picture)
        try await wait { radio.charger.parts.count == PictureTransfer.partsPerAnswer }
        if losesConnection {
            radio.listener?(.disconnected)
        } else {
            try report(0, picture)
        }
        try await wait { charger.pictureProgress == nil }
        #expect(charger.trouble == nil)
        radio.charger.isTakingParts = true
        try await wait { charger.state == .ready }
        try report(4, picture)
        try await wait { charger.pictureProgress == 1 }
        #expect(charger.trouble == nil)
    }

    @Test func sendsOnlyItsOwnPicture() async throws {
        try await becomeReady()
        let count = radio.count(of: .readStatus)
        // The charger says this right after the first report.
        try report(4, .test(length: 100))
        try radio.push(0x301)
        try await wait { radio.count(of: .readStatus) > count }
        charger.picture = .test(length: 100)
        try report(4, .test(length: 100, seed: 2))
        try radio.push(0xa21, "a203020000")
        try report(0, .test(length: 100, seed: 2))
        try await wait { radio.count(of: .readStatus) > count + 1 }
        #expect(charger.pictureProgress == nil)
        #expect(radio.charger.parts.isEmpty)
        #expect(!radio.charger.requests.contains { $0.message == 0x220 })
        #expect(charger.trouble == nil)
    }

    /// What the charger says about the old one may come late.
    @Test func replacesPictureOnItsWay() async throws {
        radio.charger.isTakingParts = false
        let old = try await choosePicture()
        try await wait { !radio.charger.parts.isEmpty }
        let new = ClockPicture.test(length: 1000, seed: 2)
        charger.picture = new
        radio.charger.isTakingParts = true
        charger.perform(.setClock(isOn: true, .picture(id: new.id)))
        radio.charger.parts = []
        try report(4, new)
        try report(0, old)
        try report(1, old)
        try await wait { charger.pictureProgress == 1 }
        #expect(Array(radio.charger.parts.flatMap(\.bytes).prefix(1000)) == new.jpeg)
        #expect(charger.trouble == nil)
        try report(1, new)
        try await wait { charger.pictureProgress == nil }
        #expect(charger.trouble == nil)
    }

    @Test func tellsAboutFailedPicture() async throws {
        let picture = try await choosePicture()
        try await wait { charger.pictureProgress == 1 }
        try report(0, picture)
        try await wait { charger.trouble == .noPicture }
        #expect(charger.pictureProgress == nil)
        #expect(charger.state == .ready)
    }

    @Test(arguments: [0x220, 0x221] as [UInt16])
    func tellsAboutRefusedPicture(message: UInt16) async throws {
        radio.charger.refused = [message]
        _ = try await choosePicture()
        try await wait { charger.trouble == .noPicture }
        #expect(charger.pictureProgress == nil)
        #expect(radio.charger.parts.isEmpty)
    }

    @Test func givesUpOnSilentCharger() async throws {
        var timing = Self.patient
        timing.part = .milliseconds(1)
        timing.picture = .milliseconds(300)
        radio.charger.isTakingParts = false
        let charger = try await connect(with: timing)
        _ = try choosePicture(on: charger)
        try await wait { charger.trouble == .noPicture }
        #expect(charger.pictureProgress == nil)
        #expect(radio.charger.parts.count == PictureTransfer.partsPerAnswer)
        #expect(charger.state == .ready)
    }

    @Test func losesConnectionWhileSending() async throws {
        radio.charger.isTakingParts = false
        _ = try await choosePicture()
        try await wait { !radio.charger.parts.isEmpty }
        radio.listener?(.disconnected)
        #expect(charger.trouble == .lost)
        #expect(charger.pictureProgress == nil)
        radio.charger.parts = []
        try await wait { charger.state == .ready }
        try await Task.sleep(for: .milliseconds(50))
        #expect(radio.charger.parts.isEmpty)
    }

    @Test func stopsSendingForAnotherStyle() async throws {
        radio.charger.isTakingParts = false
        let picture = try await choosePicture()
        try await wait { radio.charger.parts.count == PictureTransfer.partsPerAnswer }
        charger.perform(.setClock(isOn: true, .style(1)))
        #expect(charger.pictureProgress == nil)
        try radio.push(0xa21, "a203020a00")
        try report(1, picture)
        try await Task.sleep(for: .milliseconds(400))
        #expect(radio.charger.parts.count == PictureTransfer.partsPerAnswer)
        #expect(charger.trouble == nil)
    }

    @Test func recognizesItsPicture() async throws {
        let picture = ClockPicture.test(length: 100)
        let id = picture.id.littleEndianBytes.map { String(format: "%02x", $0) }.joined()
        radio.charger.clock = hex("00 a10131 a2020185 a30503\(id) a4020400 a6020101")
        try await becomeReady()
        try await wait { charger.status?.clock != nil }
        #expect(charger.status?.clock?.face == .other(kind: 5, id: picture.id, address: [0]))
        #expect(charger.status?.clock?.showsTime == true)
        charger.picture = picture
        try radio.push(0x30b)
        try await wait { charger.status?.clock?.face == .picture(id: picture.id) }
        charger.picture = .test(length: 101)
        try radio.push(0x30b)
        try await wait { charger.status?.clock?.face != .picture(id: picture.id) }
    }

    @Test func readsStatusOnceForManyChanges() async throws {
        var timing = Self.patient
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
        var timing = Self.patient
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
